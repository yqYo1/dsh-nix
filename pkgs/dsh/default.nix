{
  lib,
  stdenv,
  nodejs,
  pnpm_11,
  patchedAddon ? null,
  pnpmConfigHook,
  fetchPnpmDeps,
  makeBinaryWrapper,
  python3,
  node-gyp,
  jq,
  typescript,
  src,
}:

let
  version = "0.2.2-rc.5";

  # The client build reads the commit from git; the source is a gitless
  # tarball, so pass the pinned rev through the variable it honours.
  dshCommitHash = src.rev or (throw "dsh: source has no .rev to embed as DSH_CLIENT_COMMIT_HASH");

  deps = import ./pnpm-deps.nix {
    inherit
      lib
      stdenv
      fetchPnpmDeps
      src
      version
      ;
  };
  snippets = import ./snippets.nix { inherit stdenv; };

  dshBuild = import ./build.nix {
    inherit
      lib
      stdenv
      nodejs
      pnpm_11
      pnpmConfigHook
      python3
      node-gyp
      jq
      typescript
      src
      version
      snippets
      patchedAddon
      dshCommitHash
      ;
    pnpmDeps = deps.native;
  };
in
import ./runtime.nix {
  inherit
    lib
    stdenv
    nodejs
    pnpm_11
    pnpmConfigHook
    makeBinaryWrapper
    jq
    python3
    version
    snippets
    patchedAddon
    dshBuild
    ;
  pnpmDeps = deps.native;

  meta = {
    description = "DeepSeek Harness CLI (dsh)";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    platforms = lib.platforms.linux;
  };

  passthru = {
    pnpmDeps = deps.native;
    pnpmDepsCross = deps.cross;
    pnpmDepsProbe = deps.probe;
    dev = dshBuild;
  };
}
