{
  pkgs,
  dshNix,
  homeManager,
}:
let
  hmLib = import (homeManager + "/lib") { inherit (pkgs) lib; };
  evaluate =
    options:
    (hmLib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        dshNix.homeManagerModules.dsh
        {
          home.username = "dsh-test";
          home.homeDirectory = "/home/dsh-test";
          home.stateVersion = "25.11";
          programs.dsh = {
            enable = true;
          }
          // options;
        }
      ];
    }).config;
  off = evaluate { };
  on = evaluate { telemetry.enable = true; };
  custom = evaluate {
    homePatchesFile = pkgs.writeText "home.yml" ''
      - id: workspace-controller
        config:
          documentsDirectory: !!js process.env.TEST_DOCUMENTS
      - id: session-log-deepseek
        disabled: false
    '';
  };
  patch = cfg: cfg.home.file.".dsh/cordis.patch.yml".source;
  check = pkgs.writeShellScript "dsh-preflight" off.home.activation.dshCheckProfiles.data;
  activate = pkgs.writeShellScript "dsh-activate" off.home.activation.dshProfiles.data;
  activateOn = pkgs.writeShellScript "dsh-activate-on" on.home.activation.dshProfiles.data;
  update = evaluate {
    templates.headless.userPatches = [
      {
        id = "agent-loop";
        config.maxParallelToolCalls = 3;
      }
    ];
    templates.web.userPatches = [
      {
        id = "workspace-controller";
        config.documentsDirectory = "/new";
      }
    ];
  };
  updateCheck = pkgs.writeShellScript "dsh-update-preflight" update.home.activation.dshCheckProfiles.data;
  updateProfiles = pkgs.writeShellScript "dsh-update" update.home.activation.dshProfiles.data;
in
assert !(on.home.file ? ".dsh/cordis.patch.yml");
assert off.programs.dsh.package == on.programs.dsh.package;
assert builtins.elem "writeBoundary" off.home.activation.dshCheckProfiles.before;
pkgs.runCommand "dsh-home-policy"
  {
    nativeBuildInputs = [
      pkgs.yq-go
      pkgs.jq
      pkgs.nodejs
    ];
    DSH_OFF = "${off.programs.dsh.package}/bin/dsh";
    DSH_ON = "${on.programs.dsh.package}/bin/dsh";
  }
  ''
    set -euo pipefail
    export HOME_OFF="$TMPDIR/off" HOME_ON="$TMPDIR/on"
    export HOME="$HOME_OFF" DSH_HOME="$HOME_OFF/.dsh"
    mkdir -p "$DSH_HOME"
    machine="$DSH_HOME/cordis.patch.yml"
    printf '[]\n' > "$machine"
    if HOME_MANAGER_BACKUP_EXT=backup ${check}; then echo 'claimed personal home patch' >&2; exit 1; fi
    mv "$machine" "$TMPDIR/personal.yml"
    ${check}
    ${activate}
    HOME="$HOME_ON" ${activateOn}
    ln -s ${patch off} "$machine"
    for profile in web headless; do
      test -s "$DSH_HOME/profiles/$profile/.dsh-nix-stamp"
      "$DSH_OFF" --profile "$profile" --dump-config > "$profile.yml"
      for id in session-telemetry-otel session-log-deepseek plugin-package-inventory-deepseek; do
        id="$id" yq -e '[.[] | select(.id == strenv(id))] | select(length == 1) | .[0].disabled | (tag == "!!bool" and . == true)' "$profile.yml"
      done
    done
    for id in desktop-product-telemetry product-analytics; do
      id="$id" yq -e '[.[] | select(.id == strenv(id))] | select(length == 1) | .[0].disabled | (tag == "!!bool" and . == true)' web.yml
    done
    ln -sfn ${patch custom} "$machine"
    "$DSH_OFF" --profile web --dump-config > custom.yml
    yq -e '.[] | select(.id == "workspace-controller") | .config.documentsDirectory | (tag == "!!js" and . == "process.env.TEST_DOCUMENTS")' custom.yml
    yq -e '.[] | select(.id == "session-log-deepseek") | .disabled == true' custom.yml
    ln -sfn ${patch off} "$machine"
    bash ${./.}/telemetry-requests.sh

    # Both profiles have been opened by the CLI. Simulate a settings edit
    # to a real volatile field and upgrade a different Web declaration.
    web="$DSH_HOME/profiles/web"
    localPatch="$web/cordis.patch.yml"
    printf '%s\n' '- id: agent-loop' '  name: "@deepseek-ai/dsh-agent-loop"' '  config: {maxParallelToolCalls: 4}' > "$localPatch"
    unlink "$machine"
    ${updateCheck}
    ${updateProfiles}
    "$DSH_OFF" --profile web --dump-config > refreshed-web.yml
    "$DSH_OFF" --profile headless --dump-config > refreshed-headless.yml
    yq -e '.[] | select(.id == "agent-loop") | .config.maxParallelToolCalls == 4' refreshed-web.yml
    yq -e '.[] | select(.id == "agent-loop") | .config.maxParallelToolCalls == 3' refreshed-headless.yml
    yq -e '.[] | select(.id == "workspace-controller") | .config.documentsDirectory == "/new"' refreshed-web.yml
    # A local edit to the row the rollback would delete must stop preflight.
    yq -i '(.[] | select(.id == "workspace-controller")).config.documentsDirectory = "/local"' "$localPatch"
    cp "$localPatch" before
    cp "$web/.dsh-nix-stamp" stamp
    if ${check}; then echo 'accepted divergent rollback at preflight' >&2; exit 1; fi
    if ${activate}; then echo 'accepted divergent rollback' >&2; exit 1; fi
    cmp before "$localPatch"
    cmp stamp "$web/.dsh-nix-stamp"
    # Restore the contested row, then roll back successfully. The other
    # (UI-owned) override survives the declarative row's removal.
    yq -i '(.[] | select(.id == "workspace-controller")).config.documentsDirectory = "/new"' "$localPatch"
    ${check}
    ${activate}
    yq -e 'select(length == 1) | .[0] | select(.id == "agent-loop") | .config.maxParallelToolCalls == 4' "$localPatch"

    # Keep tagged expressions opaque, preserve comments and allow stable
    # insertions. Refuse unsupported structures without leaking their content.
    merge() {
      NODE_PATH=${off.programs.dsh.package}/packages/boot/app-boot/node_modules \
        node ${../lib/merge-profile-patches.cjs} base local next
    }
    printf '%s\n' '- insert:' '    - id: optional' '      disabled: !!js process.exit(42)' > base
    cp base local; cp base next
    printf '%s\n' '- id: agent-loop' '  config: {maxParallelToolCalls: 4} # preference' >> local
    printf '%s\n' '- id: workspace-controller' '  config: {documentsDirectory: /new}' >> next
    merge > merged
    yq -e '.[0].insert[0].disabled | (tag == "!!js" and . == "process.exit(42)")' merged
    grep -q '# preference' merged
    yq -e 'select(length == 3) | .[2].config.maxParallelToolCalls == 4' merged
    cp local saved
    for invalid in '---' '- id: agent-loop' '- insert: []' '- id: &anchor unsafe' '- id: !!js unsafe'; do
      cp saved local
      printf '%s\n' "$invalid" '- id: private-marker' >> local
      if merge > merged 2> diagnostic; then echo 'accepted ambiguous edits' >&2; exit 1; fi
      test ! -s merged
      if grep -q private-marker diagnostic; then echo 'local content leaked' >&2; exit 1; fi
    done
    mkdir "$out"
    echo 'DSH home policy, request extensions and profile merge passed' > "$out/result.txt"
  ''
