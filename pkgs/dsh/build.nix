{
  lib,
  stdenv,
  nodejs,
  pnpm_11,
  pnpmConfigHook,
  python3,
  node-gyp,
  jq,
  typescript,
  src,
  version,
  pnpmDeps,
  patchedAddon,
  dshCommitHash,
  snippets,
}:

# Build-time tree: devDependencies, TypeScript, node-gyp and tests are wanted
# here. It feeds the test harness and profile composition, never the runtime.
stdenv.mkDerivation {
  pname = "dsh-build";
  inherit version src;

  nativeBuildInputs = [
    nodejs
    pnpm_11
    pnpmConfigHook
    python3
    node-gyp
    jq
    typescript
  ];
  inherit pnpmDeps;
  env.DSH_CLIENT_COMMIT_HASH = dshCommitHash;

  buildPhase = ''
    runHook preBuild
    pnpm install --offline --frozen-lockfile
    # node-pty ships no linux prebuild, so node-gyp has to produce pty.node
    # and the unix spawn-helper that the dsh patch loads from build/Release.
    (
      nodepty=$(cd packages/subprocess/subprocess-local && node -p "require.resolve('node-pty/package.json')")
      cd "$(dirname "$nodepty")"
      export HOME="$TMPDIR"
      export npm_config_nodedir=${nodejs}
      export npm_config_python=python3
      node-gyp rebuild
    )
    pnpm run build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -r . "$out/"
    rm -rf "$out/.git" "$out/.github" "$out/website" \
      "$out/.agents" "$out/.claude" \
      "$out/node_modules/.pnpm/node_modules/@deepseek-ai/website" \
      "$out/node_modules/.cache"
    ${snippets.bundlesIndex}
    compat=$(mktemp -d)
    cp "${../dsh-builtin-compat.ts}" "$compat/dsh-builtin-compat.ts"
    (cd "$compat" && tsc --target ES2022 --module commonjs --skipLibCheck \
      --outDir "$compat" dsh-builtin-compat.ts)
    install -Dm444 "$compat/dsh-builtin-compat.js" "$out/lib/dsh-builtin-compat.cjs"
    cp "${../../lib/read-profile-template.ts}" "$out/lib/read-profile-template.ts"
    (cd "$out/lib" && tsc --ignoreConfig --target ES2022 --module ESNext --moduleResolution bundler --skipLibCheck \
      --outDir "$out/lib" read-profile-template.ts)
    rm "$out/lib/read-profile-template.ts"
    mv "$out/lib/read-profile-template.js" "$out/lib/read-profile-template.mjs"
    ${lib.optionalString (patchedAddon != null) (
      snippets.patchAddon {
        label = "dsh-build";
        addon = patchedAddon;
      }
    )}
    runHook postInstall
  '';

  passthru.pnpmDeps = pnpmDeps;
}
