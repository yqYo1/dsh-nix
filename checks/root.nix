{
  pkgs,
  dshNix,
  treefmt-nix,
  ...
}:
let
  treefmtEval = treefmt-nix.lib.evalModule pkgs (dshNix.outPath + "/treefmt.nix");
in
{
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
}
