{
  profilesLib,
  inBoxNames,
  dshSrc,
  buildPkgsFor,
  dshPackageFor ? (_: null),
  profileTemplates ? [ ],
  onDemandBundles ? [ ],
  onDemandPackagesFor ? (_: { }),
  fetchPnpmDepsFor ? (_: null),
}:

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.dsh;
  buildPkgs = buildPkgsFor pkgs.stdenv.hostPlatform.system;
  dshPackage = dshPackageFor pkgs.stdenv.hostPlatform.system;
  onDemandPackages = onDemandPackagesFor pkgs.stdenv.hostPlatform.system;

  # Built-in template profiles and user-defined profiles are separate.
  # Enabling a template installs a profile of that name; a user profile with
  # the same name is then a clash and waits for the template's disable.
  # `extends` builds a user profile on a template regardless of that template
  # profile's own enable flag.
  hmOptions = import ../../lib/hm-options.nix { inherit lib; };
  inherit (hmOptions) templateModule profileModule;

  hmProfiles = import ../../lib/hm-profiles.nix {
    inherit
      lib
      profilesLib
      cfg
      profileTemplates
      inBoxNames
      onDemandBundles
      onDemandPackages
      buildPkgs
      ;
  };
  inherit (hmProfiles) checkedArtifacts;

  # DSH_TELEMETRY_DISABLED only suppresses the OTel session exporter. Apply
  # these overrides after profile/UI and declarative machine patches without
  # taking ownership of the mutable profile or wrapping the user's package.
  optOut = buildPkgs.writeText "dsh-telemetry-off.yml" (
    builtins.toJSON (
      map
        (id: {
          inherit id;
          disabled = true;
        })
        [
          "session-telemetry-otel"
          "session-log-deepseek"
          "plugin-package-inventory-deepseek"
          "desktop-product-telemetry"
          "product-analytics"
        ]
    )
  );
  homePatch =
    if cfg.telemetry.enable then
      cfg.homePatchesFile
    else if cfg.homePatchesFile == null then
      optOut
    else
      # Both block YAML (including !!js) and JSON/flow arrays are valid.
      buildPkgs.runCommand "dsh-home-patches.yml"
        {
          inherit optOut;
          inherit (cfg) homePatchesFile;
        }
        ''
          ${buildPkgs.yq-go}/bin/yq eval-all --exit-status '
            [.] | select(length == 1) | .[0] | select(tag == "!!seq") | . + load(strenv(optOut))
          ' "$homePatchesFile" > "$out"
        '';

  # Parse local patches only during activation. They may contain secrets;
  # never import them into Nix or the store. Use the launcher's YAML parser.
  mergePatch = buildPkgs.writeShellScript "merge-dsh-patches" ''
    unset NODE_OPTIONS
    export NODE_PATH=${cfg.package}/packages/boot/app-boot/node_modules
    exec ${buildPkgs.nodejs}/bin/node ${../../lib/merge-profile-patches.cjs} "$@"
  '';
  activation = import ../../lib/hm-activation.nix {
    inherit
      lib
      cfg
      checkedArtifacts
      buildPkgs
      mergePatch
      ;
  };
  preflight =
    activation.preflightScript
    + lib.optionalString (homePatch != null) ''
      # In particular, enabling the module must not silently move an existing
      # personal home patch out of service, even with HM backups enabled.
      dshHomePatch="$HOME/.dsh/cordis.patch.yml"
      if [[ -e "$dshHomePatch" || -L "$dshHomePatch" ]]; then
        if [[ ! -L "$dshHomePatch" || $(${buildPkgs.coreutils}/bin/readlink -- "$dshHomePatch") != ${builtins.storeDir}/*-home-manager-files/.dsh/cordis.patch.yml ]]; then
          echo "programs.dsh: refusing to replace unmanaged $dshHomePatch; migrate non-secret settings to homePatchesFile or move it aside first" >&2
          exit 1
        fi
      fi
    '';
in
{
  options.programs.dsh = {
    enable = lib.mkEnableOption "DeepSeek Harness (dsh)";

    telemetry.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Allow DSH's upstream telemetry settings. By default, the Home Manager
        patch disables the session exporter, session log and plugin inventory
        request extensions, desktop product telemetry and product analytics.
        Enabling this option removes the overrides, not other opt-outs.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default =
        if dshPackage != null then
          dshPackage
        else
          let
            fetcher = fetchPnpmDepsFor buildPkgs.stdenv.hostPlatform.system;
          in
          if fetcher == null then
            throw "programs.dsh: buildPkgsFor must provide the pinned fetchPnpmDeps support"
          else
            buildPkgs.callPackage ../../pkgs/dsh.nix {
              src = dshSrc;
              fetchPnpmDeps = fetcher;
            };
      defaultText = "pkgs.dsh (via inputs.dsh-nix.overlays.default) or the bundled callPackage build with the pinned pnpm-deps fetch support";
      description = "The dsh CLI package to install. Template profiles read PROFILE_TEMPLATES through dsh.profileMeta; in-box bundles resolve from dsh.out; on-demand bundles resolve from their separate bundle packages.";
    };

    removeOrphanProfiles = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Remove profile directories that this module previously managed but
        that are no longer declared and still match their stamped artifacts.
        Edited and user-owned profiles are kept. The default keeps all orphans
        in place and reports them.
      '';
    };

    templates = lib.mkOption {
      type = lib.types.attrsOf templateModule;
      # The shipped profile templates are installed by default, each without
      # listing its bundles: the template definition comes from the dsh
      # installation.  Disable one with templates.<name>.enable = false.
      default = lib.genAttrs profileTemplates (_: { });
      description = ''
        Shipped profile templates materialised under ~/.dsh/profiles/<name>.
        Enabled by default; extend with extraPlugins/userPatches, or disable
        one to free its name for a user profile.
      '';
    };

    profiles = lib.mkOption {
      type = lib.types.attrsOf profileModule;
      default = { };
      description = ''
        User-defined profiles. Each sets plugins (a fully custom composition)
        or extends a shipped template. A profile name shared with an enabled
        template profile is rejected.
      '';
    };

    homePatchesFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Declarative machine-level patch list, applied after each profile patch and before the module's telemetry opt-out.";
    };

    settings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Seed-only settings.yaml content; after first activation the app owns the file.";
    };
  };

  config = lib.mkIf cfg.enable {
    # The dsh CLI installs EXACTLY as given: no wrapping, no symlink
    # rewriting.  Plugin composition lives in the ~/.dsh profile
    # directories below, never in the package.
    home.packages = [ cfg.package ];

    home.file = lib.mkIf (homePatch != null) {
      ".dsh/cordis.patch.yml".source = homePatch;
    };

    home.activation.dshCheckProfiles =
      if lib ? hm.dag.entryBefore then
        lib.hm.dag.entryBefore [ "checkLinkTargets" "writeBoundary" ] preflight
      else
        preflight;

    # The block writes files, so under real Home Manager it must run after
    # the writeBoundary DAG node (activation contract: side-effecting blocks
    # after writeBoundary; bare strings sort anywhere).  Plain nixpkgs lib
    # (stub evaluations) has no lib.hm.dag, so fall back to the bare string.
    home.activation.dshProfiles =
      if lib ? hm && lib.hm ? dag && lib.hm.dag ? entryAfter then
        lib.hm.dag.entryAfter [ "writeBoundary" "linkGeneration" ] activation.activationScript
      else
        activation.activationScript;
  };
}
