{
  description = "Test-only Home Manager harness for dsh-nix (dev-flake separation a la catppuccin/nix)";

  nixConfig = {
    extra-substituters = [
      "https://yqyo1.cachix.org"
    ];
    extra-trusted-public-keys = [
      "yqyo1.cachix.org-1:8v2GAv9lm0AURGOHo92N4+lgAhVE0+v8ou3DFT7hDEg="
    ];
  };

  # WARN: `path:../.` needs Nix >= 2.26 for correct relative-path handling
  # in flakes (cf. catppuccin/nix dev/flake.nix).
  inputs.dsh-nix.url = "path:../.";
  inputs.nixpkgs.follows = "dsh-nix/nixpkgs";
  inputs.home-manager = {
    url = "github:nix-community/home-manager/d9d750e4fc11c10cab2da677bdd31e427f3a3a71";
    inputs.nixpkgs.follows = "nixpkgs";
  };
  inputs.treefmt-nix = {
    url = "github:numtide/treefmt-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      dsh-nix,
      nixpkgs,
      home-manager,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      # Supported systems always track the parent flake — no flake-utils,
      # no independent systems pin. The parent uses default-linux.
      supportedSystems = import dsh-nix.inputs.systems;
      forAllSystems = f: lib.genAttrs supportedSystems f;
    in
    {
      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          # Test/profile checks moved out of the root flake live here;
          # canonical values (profilesLib, officialBundles, packages, dsh
          # source) come from the parent flake via dsh-nix.
          testChecks = import ./checks.nix {
            inherit pkgs lib system;
            dshNix = dsh-nix;
            rootSrc = dsh-nix.outPath;
          };
        in
        {
          # NOTE: the test file (tests/hm-real.nix) is reached through the
          # parent source tree (dsh-nix.outPath), not a literal
          # ./hm-real.nix: a subflake source tree contains only
          # tests/, so the test's own ../lib and ../modules imports would
          # escape the flake boundary under pure evaluation.
          # Importing the identical file via the path input keeps every
          # relative import inside the parent tree.
          home-manager-integration =
            let
              inherit (dsh-nix) officialBundles;
              inBoxNames = lib.unique (
                lib.concatLists (lib.attrValues officialBundles.profileTemplates) ++ officialBundles.optional
              );
            in
            (import (dsh-nix.outPath + "/tests/hm-real.nix") {
              inherit pkgs inBoxNames;
              hmPath = home-manager;
            }).check;

          test-flake-contract = import ./test-flake-contract.nix {
            inherit
              pkgs
              lib
              system
              ;
            dshNix = dsh-nix;
            rootSrc = dsh-nix.outPath;
            testsCheckNames = builtins.attrNames testChecks ++ [
              "home-manager-integration"
              "test-flake-contract"
            ];
            testsLock = builtins.fromJSON (builtins.readFile ./flake.lock);
          };
        }
        // testChecks
      );

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          dshPackage = dsh-nix.packages.${system}.dsh;
          checkProfile = pkgs.callPackage (dsh-nix.outPath + "/scripts/check-profile.nix") { };
        in
        {
          negative-profile-regression-duplicate =
            (import ./profile-regression.nix { inherit pkgs; }).duplicateArtifact;
          negative-user-npm-missing =
            (import ./user-npm.nix {
              inherit pkgs dshPackage;
              checker = "${checkProfile}/bin/check-profile.mjs";
            }).negativeMissingArtifact;
          negative-user-npm-collision =
            (import ./user-npm.nix {
              inherit pkgs dshPackage;
              checker = "${checkProfile}/bin/check-profile.mjs";
            }).negativeCollisionArtifact;
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            inputsFrom = [ dsh-nix.devShells.${system}.default ];
            packages = with pkgs; [
              bash
              jq
              nix
            ];
          };
        }
      );
    };
}
