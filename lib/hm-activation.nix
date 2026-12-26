{
  lib,
  cfg,
  checkedArtifacts,
  buildPkgs,
  mergePatch,
}:
let
  # Keep artifact references in the activation closure. The old generation
  # supplies the exact baseline for local edits during a subsequent switch.
  manage = name: artifact: ''
    manage_profile ${lib.escapeShellArg name} "$HOME/.dsh/profiles"/${lib.escapeShellArg name} ${lib.escapeShellArg (toString artifact)}
  '';
  seed = lib.optionalString (cfg.settings != { }) ''
    settings="$HOME/.dsh/settings.yaml"
    if [[ ! -e $settings ]]; then
      [[ ! -L $settings ]] || refuse "$settings"
      (set -C; printf '%s\n' ${lib.escapeShellArg (builtins.toJSON cfg.settings)} > "$settings")
    fi
  '';
  script = mode: ''
    set -e
    (
      set -euo pipefail
      umask 077
      export PATH=${
        lib.makeBinPath (
          with buildPkgs;
          [
            coreutils
            diffutils
            rsync
            jq
          ]
        )
      }:"$PATH"
      mergePatch=${mergePatch}
      mode=${mode}
      if [[ -v DRY_RUN ]]; then mode=check; fi
      removeOrphanProfiles=${if cfg.removeOrphanProfiles then "1" else "0"}
      current=( ${lib.escapeShellArgs (lib.attrNames checkedArtifacts)} )
      ${builtins.readFile ./hm-activation.sh}
      ${lib.concatStringsSep "\n" (lib.mapAttrsToList manage checkedArtifacts)}
      if [[ $mode == apply ]]; then
        update_manifest
        ${seed}
      fi
    )
  '';
in
{
  preflightScript = script "check";
  activationScript = script "apply";
}
