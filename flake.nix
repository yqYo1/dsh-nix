{
  description = "Nix-native DSH profile builder";

  nixConfig = {
    extra-substituters = [
      "https://yqyo1.cachix.org"
    ];
    # The cache proxies the nix-community and devenv caches, so Cachix
    # advertises their keys too.
    extra-trusted-public-keys = [
      "yqyo1.cachix.org-1:8v2GAv9lm0AURGOHo92N4+lgAhVE0+v8ou3DFT7hDEg="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
    ];
  };

  inputs.nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
  inputs.systems.url = "github:nix-systems/default-linux";
  inputs.treefmt-nix = {
    url = "github:numtide/treefmt-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };
  inputs.dsh = {
    url = "github:deepseek-ai/deepseek-harness/dsh-v0.2.2-rc.5";
    flake = false;
  };

  outputs =
    {
      self,
      nixpkgs,
      systems,
      treefmt-nix,
      dsh,
    }:
    let
      inherit (nixpkgs) lib;
      # Linux-only system declarations come from the dedicated nix-systems set.
      supportedSystems = import systems;
      forAllSystems = f: lib.genAttrs supportedSystems f;
      treefmtEval = forAllSystems (
        system: treefmt-nix.lib.evalModule nixpkgs.legacyPackages.${system} ./treefmt.nix
      );

      # The pnpm-deps FOD uses the channel's fetch implementation.  Keep the
      # hash under review when the channel moves.
      fetchPnpmDepsFor = system: nixpkgs.legacyPackages.${system}.fetchPnpmDeps;

      plugins = import ./lib/plugins.nix { inherit lib; };
      profilesLib = import ./lib/profiles.nix { inherit lib; };
      officialBundles = import ./lib/official-bundles.nix { inherit lib; };

      # The official on-demand bundles are not installation dependencies.
      # They are separate Nix bundle packages; no npm fetch, version pin,
      # lockfile, or pnpm-store hash is maintained separately.
      onDemandBundles = officialBundles.onDemand;

      # The official bundles shipped by the dsh installation: every bundle in
      # the shipped profile templates plus the shipped optional bundles.
      # Mirrors upstream PROFILE_TEMPLATES + OPTIONAL_BUNDLES; the
      # `official-bundles` check fails on drift with the pinned source.
      inherit (officialBundles) inBoxNames;

      # The Claude provider package is architecture-specific.  Keep the
      # virtual-store lookup in one place so the overlay and packages outputs
      # cannot drift to different providers.
      claudeProviderPath =
        pkgs:
        if pkgs.stdenv.hostPlatform.isAarch64 then
          "node_modules/.pnpm/node_modules/@anthropic-ai/claude-agent-sdk-linux-arm64"
        else
          "node_modules/.pnpm/node_modules/@anthropic-ai/claude-agent-sdk-linux-x64";

      # Shipped profile templates (dsh `PROFILE_TEMPLATES`).  The module
      # installs one profile per name by default; the bundles come from the
      # dsh installation at build time, never from user configuration.
      profileTemplates = officialBundles.profileTemplateNames;

      homeManagerModules.dsh = import ./modules/home-manager/dsh.nix {
        inherit
          profilesLib
          inBoxNames
          profileTemplates
          onDemandBundles
          ;
        buildPkgsFor = system: nixpkgs.legacyPackages.${system};
        dshPackageFor = system: self.packages.${system}.dsh;
        onDemandPackagesFor = system: {
          "@deepseek-ai/dsh-subagent-codex" = self.packages.${system}.dshBundleCodex;
          "@deepseek-ai/dsh-subagent-claude-code" = self.packages.${system}.dshBundleClaudeCode;
        };
        dshSrc = dsh;
        inherit fetchPnpmDepsFor;
      };

      # `pkgs.dsh` for any consumer applying the overlay.  The deps FOD is
      # built from the pinned fetch support so this path keeps the hash
      # valid under consumer nixpkgs overrides.
      overlay =
        final: _prev:
        let
          patchedAddon = final.callPackage ./pkgs/node-addon-require-builtin.nix { };
        in
        {
          inherit patchedAddon;
          dsh = final.callPackage ./pkgs/dsh.nix {
            src = dsh;
            fetchPnpmDeps = fetchPnpmDepsFor final.stdenv.hostPlatform.system;
            inherit patchedAddon;
          };
          dshBundleCodex = final.callPackage ./pkgs/dsh-bundle.nix {
            inherit (final) dsh;
            dshBuild = final.dsh.dev;
            name = "@deepseek-ai/dsh-subagent-codex";
            packagePath = "packages/subagent/subagent-codex";
          };
          dshBundleClaudeCode = final.callPackage ./pkgs/dsh-bundle.nix {
            inherit (final) dsh;
            dshBuild = final.dsh.dev;
            name = "@deepseek-ai/dsh-subagent-claude-code";
            packagePath = "packages/subagent/subagent-claude-code";
            # pnpm's virtual-store layout is an implementation detail of the
            # pinned dsh workspace; this is the platform provider package.
            extraProviderPaths = [
              (claudeProviderPath final)
            ];
          };
        };
    in
    {
      inherit
        lib
        plugins
        profilesLib
        officialBundles
        homeManagerModules
        ;
      inherit overlay;

      overlays.default = overlay;

      # Convenience: importing this NixOS module wires the overlay into
      # nixpkgs, so `pkgs.dsh` resolves everywhere on the system.
      nixosModules.default = _: {
        nixpkgs.overlays = [ overlay ];
      };

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          patchedAddon = pkgs.callPackage ./pkgs/node-addon-require-builtin.nix { };
          dshPackage = pkgs.callPackage ./pkgs/dsh.nix {
            src = dsh;
            fetchPnpmDeps = fetchPnpmDepsFor system;
            inherit patchedAddon;
          };
        in
        {
          # The default package is the primary user-facing DSH CLI. This
          # keeps `nix build` and `nix run .` useful without an attribute.
          default = dshPackage;
          dsh = dshPackage;
          dshBundleCodex = pkgs.callPackage ./pkgs/dsh-bundle.nix {
            dsh = dshPackage;
            dshBuild = dshPackage.dev;
            name = "@deepseek-ai/dsh-subagent-codex";
            packagePath = "packages/subagent/subagent-codex";
          };
          dshBundleClaudeCode = pkgs.callPackage ./pkgs/dsh-bundle.nix {
            dsh = dshPackage;
            dshBuild = dshPackage.dev;
            name = "@deepseek-ai/dsh-subagent-claude-code";
            packagePath = "packages/subagent/subagent-claude-code";
            extraProviderPaths = [
              (claudeProviderPath pkgs)
            ];
          };
          patched-addon = patchedAddon;

        }
      );

      formatter = forAllSystems (system: treefmtEval.${system}.config.build.wrapper);

      # Non-test checks only: formatting and version lockstep.  All
      # test/profile checks live in the tests subflake (tests/checks.nix,
      # owned by tests/flake.nix); test-only dependencies are owned there,
      # not by this closure.
      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          # treefmt-nix: Nix/shell/JS/YAML/Markdown formatting; shellcheck,
          # actionlint, statix and deadnix are configured in treefmt.nix.
          treefmt = treefmtEval.${system}.config.build.check self;

          # Keep the user-visible version labels and the pinned input in
          # lockstep.  The package version is the source of truth; a tag
          # update that forgets the README fails here.
          version-consistency =
            pkgs.runCommand "dsh-version-consistency-check"
              {
                nativeBuildInputs = [ pkgs.gnugrep ];
                package = ./pkgs/dsh.nix;
                rootFlake = ./flake.nix;
                readme = ./README.md;
              }
              ''
                version=$(sed -n 's/^[[:space:]]*version = "\([^"]*\)";/\1/p' "$package")
                test -n "$version" || { echo "version-consistency: package version missing" >&2; exit 1; }
                grep -Fq "dsh-v$version" "$rootFlake" \
                  || { echo "version-consistency: flake input tag != package version $version" >&2; exit 1; }
                grep -Fq "current package is \`$version\`" "$readme" \
                  || { echo "version-consistency: README version != package version $version" >&2; exit 1; }
                echo "version consistency: $version"
                touch "$out"
              '';
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              nodejs
              pnpm_11
              yq-go
              treefmtEval.${system}.config.build.wrapper
            ];
          };
        }
      );
    };
}
