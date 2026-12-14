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
      testChecks = import ./checks.nix {
        inherit pkgs lib system;
        inherit dshNix;
        rootSrc = dshNix.outPath;
      };
      treefmtEval = inputs.treefmt-nix.lib.evalModule pkgs (dshNix.outPath + "/treefmt.nix");
      testsCheckNames = builtins.attrNames testChecks ++ [
        "home-manager-integration"
        "test-flake-contract"
      ];
    in
    {
      checks = testChecks // {
        treefmt = treefmtEval.config.build.check dshNix;

        version-consistency =
          pkgs.runCommand "dsh-version-consistency-check"
            {
              nativeBuildInputs = [ pkgs.gnugrep ];
              package = dshNix.outPath + "/pkgs/dsh.nix";
              rootFlake = dshNix.outPath + "/flake.nix";
              readme = dshNix.outPath + "/README.md";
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

        home-manager-integration =
          let
            inherit (dshNix) officialBundles;
            inBoxNames = lib.unique (
              lib.concatLists (lib.attrValues officialBundles.profileTemplates) ++ officialBundles.optional
            );
          in
          (import (dshNix.outPath + "/tests/hm-real.nix") {
            inherit pkgs inBoxNames;
            hmPath = inputs.home-manager;
          }).check;

        test-flake-contract = import ./test-flake-contract.nix {
          inherit pkgs lib system;
          inherit dshNix;
          rootSrc = dshNix.outPath;
          inherit testsCheckNames;
          testsLock = builtins.fromJSON (builtins.readFile ./flake.lock);
        };
      };
    };
}
