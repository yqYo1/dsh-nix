{
  pkgs,
  lib,
  system,
  dshNix,
  homeManager,
}:
let
  testChecks = import ./checks.nix {
    inherit pkgs lib system;
    inherit dshNix;
    rootSrc = dshNix.outPath;
  };
  testsCheckNames = builtins.attrNames testChecks ++ [
    "home-manager-integration"
    "home-policy"
    "test-flake-contract"
  ];
in
{
  inherit testsCheckNames;

  checks = testChecks // {
    home-policy = import ./home-policy.nix { inherit pkgs dshNix homeManager; };

    home-manager-integration =
      let
        inherit (dshNix) officialBundles;
        inBoxNames = lib.unique (
          lib.concatLists (lib.attrValues officialBundles.profileTemplates) ++ officialBundles.optional
        );
      in
      (import (dshNix.outPath + "/tests/hm-real.nix") {
        inherit pkgs inBoxNames;
        profileTemplates = officialBundles.profileTemplateNames;
        dshPackage = dshNix.packages.${system}.dsh;
        hmPath = homeManager;
      }).check;

    test-flake-contract = import ./test-flake-contract.nix {
      inherit pkgs lib system;
      inherit dshNix;
      rootSrc = dshNix.outPath;
      inherit testsCheckNames;
      testsLock = builtins.fromJSON (builtins.readFile ./flake.lock);
    };
  };
}
