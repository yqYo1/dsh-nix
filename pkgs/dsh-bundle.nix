{
  lib,
  python3,
  stdenv,
  nodejs,
  pnpm_11,
  pnpmConfigHook,
  dshBuild,
  dsh,
  name,
  packagePath,
  extraProviderPaths ? [ ],
}:

let
  inherit (dsh) version;
  safeName = lib.replaceStrings [ "@" "/" ] [ "" "-" ] name;
in
stdenv.mkDerivation {
  pname = "dsh-bundle-${safeName}";
  inherit version;

  # dshBuild is the full build/test workspace.  This derivation only uses it
  # as a build input; the resulting bundle package must not reference
  # dshBuild.out at runtime.
  src = dshBuild;
  nativeBuildInputs = [
    nodejs
    pnpm_11
    pnpmConfigHook
    python3
  ];
  inherit (dshBuild) pnpmDeps;
  env.CI = "true";
  env.pnpm_config_confirm_modules_purge = "false";
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    # pnpm deploy writes into the source workspace, so use a writable copy.
    cp -a . "$TMPDIR/workspace"
    chmod -R u+w "$TMPDIR/workspace"
    # The dsh workspace declares pnpm@11.28.5, while the pinned Nix pnpm is
    # newer/older in some nixpkgs revisions.  The workspace content is already
    # built; do not let pnpm try to download a package-manager shim.
    sed -i 's#"packageManager": "[^"]*"#"packageManager": "pnpm@${pnpm_11.version}"#' \
      "$TMPDIR/workspace/package.json"

    pnpm --dir "$TMPDIR/workspace" --filter ${lib.escapeShellArg name} \
      deploy --prod --offline --config.confirm-modules-purge=false "$out"

    # pnpm deploy copies workspace dependencies as file: packages.  Those are
    # the core dsh packages already provided by dsh.out; remove the copies and
    # point at the same core store path instead.
    python3 ${./dsh-bundle-postprocess.py} \
      --out "$out" \
      --core ${dsh} \
      --build "$TMPDIR/workspace" \
      --package ${lib.escapeShellArg packagePath} \
      ${lib.concatMapStringsSep " " (p: "--extra ${lib.escapeShellArg p}") extraProviderPaths}

    runHook postInstall
  '';

  passthru = {
    inherit name packagePath;
    core = dsh;
  };

  meta = {
    description = "On-demand dsh bundle ${name}";
    inherit (dsh.meta) homepage license;
    platforms = dsh.meta.platforms;
  };
}
