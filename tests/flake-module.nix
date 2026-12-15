{ inputs, self, ... }:
{
  perSystem =
    {
      system,
      pkgs,
      lib,
      ...
    }:
    let
      dshNix = self;
      rootChecks = import ../checks/root.nix {
        inherit pkgs dshNix;
        inherit (inputs) treefmt-nix;
      };
      testSet = import ./check-set.nix {
        inherit
          pkgs
          lib
          system
          dshNix
          ;
        homeManager = inputs.home-manager;
      };
    in
    {
      checks = rootChecks // testSet.checks;
    };
}
