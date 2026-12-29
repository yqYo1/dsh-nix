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
  version = "0.4.0-rc.2";
  # The dsh client build embeds the source commit into client artifacts by
  # shelling out to `git rev-parse HEAD`.  The nix
  # build is a gitless tarball with no `git` in the environment, so we feed
  # the pinned rev instead — the dsh build script honours
  # DSH_CLIENT_COMMIT_HASH and skips the git call entirely.
  dshCommitHash = src.rev or (throw "dsh.nix: source has no .rev to embed as DSH_CLIENT_COMMIT_HASH");
  pnpmDepsFor =
    {
      arch,
      hash,
    }:
    fetchPnpmDeps (
      {
        pname = "deepseek-harness";
        inherit version src;
        fetcherVersion = 4;
        inherit hash;
      }
      // lib.optionalAttrs (arch == "aarch64") {
        prePnpmInstall = ''
          cat >> pnpm-workspace.yaml <<'DSH_ARCHES'
          supportedArchitectures:
            os: [linux]
            cpu: [arm64]
            libc: [glibc]
          DSH_ARCHES
        '';
      }
    );

  pnpmDepsHashes = {
    x86_64 = "sha256-qXFjxMTc58qLgii/vimhDyhx198V1Rcg5oeeYI5Tak4=";
    aarch64 = "sha256-qXFjxMTc58qLgii/vimhDyhx198V1Rcg5oeeYI5Tak4=";
  };

  pnpmDeps = pnpmDepsFor {
    arch = if stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64";
    hash = pnpmDepsHashes.${if stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64"};
  };

  # Probe derivations have an intentionally empty hash.  Building one makes
  # Nix print the real hash, including when the target architecture differs
  # from the host (the fetch itself is architecture-independent).
  pnpmDepsProbe = {
    x86_64 = pnpmDepsFor {
      arch = "x86_64";
      hash = "";
    };
    aarch64 = pnpmDepsFor {
      arch = "aarch64";
      hash = "";
    };
  };

  # Actual cross-target FODs, used by the updater to verify a discovered hash
  # without needing a native runner for the other architecture.
  pnpmDepsCross = {
    x86_64 = pnpmDepsFor {
      arch = "x86_64";
      hash = pnpmDepsHashes.x86_64;
    };
    aarch64 = pnpmDepsFor {
      arch = "aarch64";
      hash = pnpmDepsHashes.aarch64;
    };
  };

  # Build-time closure: devDependencies, TypeScript, node-gyp and tests are
  # all legitimate here.  Its output is the complete built workspace used by
  # the test harness and profile composition; it is never the user runtime.
  dshBuild = stdenv.mkDerivation {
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
    # The default local compiler is tsrs, whose optional npm binary is a
    # prebuilt executable with a host dynamic loader path.  Select the
    # supported pure-JavaScript TypeScript 6 compiler instead.
    env.DSH_TYPESCRIPT_COMPILER = "typescript6";

    buildPhase = ''
      runHook preBuild
      pnpm install --offline --frozen-lockfile
      # node-pty ships no linux prebuilds in its npm tarball, so its install
      # script must fall back to node-gyp — which needs python3 and the node
      # headers. Build it explicitly: pty.node and the unix spawn-helper both
      # come out of this rebuild, and the dsh patch loads both from
      # build/Release.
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
      mkdir -p "$out/share/dsh-nix"
      find "$out" -path '*/node_modules' -prune -o -name package.json -print \
        | while IFS= read -r manifest; do
            name=$(jq -r '.name // empty' "$manifest" 2>/dev/null) || continue
            [ -n "$name" ] || continue
            printf '%s\t%s\n' "$name" "$(dirname "$manifest")"
          done \
        | sort -u > "$out/share/dsh-nix/bundles.tsv"
      compat=$(mktemp -d)
      cp "${./dsh-builtin-compat.ts}" "$compat/dsh-builtin-compat.ts"
      (cd "$compat" && tsc --target ES2022 --module commonjs --skipLibCheck \
        --outDir "$compat" dsh-builtin-compat.ts)
      install -Dm444 "$compat/dsh-builtin-compat.js" "$out/lib/dsh-builtin-compat.cjs"
      cp "${../lib/read-profile-template.ts}" "$out/lib/read-profile-template.ts"
      (cd "$out/lib" && tsc --ignoreConfig --target ES2022 --module ESNext --moduleResolution bundler --skipLibCheck \
        --outDir "$out/lib" read-profile-template.ts)
      rm "$out/lib/read-profile-template.ts"
      mv "$out/lib/read-profile-template.js" "$out/lib/read-profile-template.mjs"
      ${
        if patchedAddon == null then
          ""
        else
          ''
            # The dev/test output feeds the upstream test-support drivers.
            # Apply the same GCC 16 addon patch here so those drivers do not
            # load the unpatched prebuild on this toolchain.
            addon_abi=${if stdenv.hostPlatform.isAarch64 then "linux-arm64-gnu" else "linux-x64-gnu"}
            addon_pkg=$(find "$out/node_modules/.pnpm" -type d \
              -path "*/node_modules/node-addon-require-builtin-''${addon_abi}" -print -quit)
            if [ -z "$addon_pkg" ]; then
              echo "dshBuild patched addon: node-addon-require-builtin-''${addon_abi} not found" >&2
              exit 1
            fi
            if [ ! -e "$addon_pkg/prebuilt/''${addon_abi}-napi-v9.node" ]; then
              echo "dshBuild patched addon: expected prebuilt/''${addon_abi}-napi-v9.node is missing" >&2
              find "$addon_pkg/prebuilt" -maxdepth 1 -type f -print >&2 || true
              exit 1
            fi
            install -Dm444 "${patchedAddon}/lib/require_builtin.node" \
              "$addon_pkg/prebuilt/''${addon_abi}-napi-v9.node"
          ''
      }
      runHook postInstall
    '';

    passthru = {
      inherit pnpmDeps;
    };
  };

  # Runtime source view: only the built apps, packages and metadata needed by
  # the user package.  Its direct input is small; the full dshBuild closure
  # remains a build/test input.
  dshRuntimeSrc = stdenv.mkDerivation {
    pname = "dsh-runtime-src";
    inherit version;
    src = dshBuild;
    # This is an intermediate workspace view.  Package-local production links
    # are resolved by the production install in the dsh derivation below, so
    # they may be temporarily dangling here.  The final derivation performs
    # the fail-closed dangling-link check after installation.
    dontCheckForBrokenSymlinks = true;
    nativeBuildInputs = [ python3 ];

    installPhase = ''
      runHook preInstall
      python3 ${../lib/copy-runtime-workspace.py} --source "$src" --out "$out"
      chmod -R u+w "$out"
      runHook postInstall
    '';
  };
in
stdenv.mkDerivation {
  pname = "dsh";
  inherit version;
  src = dshRuntimeSrc;
  outputs = [
    "out"
    "profileMeta"
  ];

  # Runtime build inputs only: no TypeScript, node-gyp, python3 or test tools.
  nativeBuildInputs = [
    nodejs
    pnpm_11
    pnpmConfigHook
    makeBinaryWrapper
    jq
    python3
  ];
  inherit pnpmDeps;
  env.CI = "true";
  pnpmInstallFlags = [ "--prod" ];
  postUnpack = ''
    # Keep package-local node_modules views; they carry workspace peer links
    # that the recursive production install does not recreate for every
    # workspace member.  Only the root view is rebuilt.
    rm -rf "$sourceRoot/node_modules"
  '';

  installPhase = ''
    runHook preInstall

    # Consume only the built workspace, and copy only the apps and packages
    # that the CLI runtime needs.  The full dshBuild output remains the
    # test/dev-only derivation.
    mkdir -p "$out/apps"
    cp -r "$src/apps/cli" "$src/apps/web" "$out/apps/"
    cp -r "$src/packages" "$src/vendor" "$src/native" \
      "$src/package.json" "$src/pnpm-lock.yaml" "$src/pnpm-workspace.yaml" \
      "$src/patches" "$out/"
    chmod -R u+w "$out"
    pnpm --dir "$out" --recursive --prod install --offline --frozen-lockfile \
      --ignore-scripts --config.confirm-modules-purge=false
    # The dsh source carries a native workspace package per platform.  Only
    # the host one is a runtime dependency; remove the other after the
    # production install so the output matches the declared target.
    other_native="${if stdenv.hostPlatform.isAarch64 then "linux-x64" else "linux-arm64"}"
    rm -rf "$out/native/system/packages/$other_native" \
      "$out/native/system/packages/darwin-arm64" "$out/native/system/packages/darwin-x64"
    find "$out" -type d -path "*/prebuilds/$other_native" -prune -exec rm -rf {} +
    find "$out" -type d -path '*/prebuilds/darwin-*' -prune -exec rm -rf {} +
    find "$out" -type l -lname "*$other_native*" -delete
    find "$out" -type l -lname '*darwin-*' -delete
    # Remove test-runner views that the production install may have carried
    # through the package-local pnpm layout.
    find "$out" -path '*/node_modules/.pnpm/*' \
      \( -name 'vitest*' -o -name '@vitest*' -o -name 'playwright*' \
         -o -name 'jsdom*' -o -name '@testing-library*' -o -name 'fast-check*' \) \
      -prune -exec rm -rf {} + || true
    find "$out" -path '*/node_modules/.bin/vitest' -delete || true
    find "$out" -type d \
      \( -name 'vitest' -o -name '@vitest' -o -name 'playwright' \
         -o -name 'jsdom' -o -name '@testing-library' -o -name 'fast-check' \) \
      -prune -exec rm -rf {} + || true
    # pnpm leaves peer/type links to packages outside the production closure.
    # Remove only dangling links that are not declared production dependencies;
    # a missing declared dependency fails closed.  Nix then validates the
    # resulting output with its normal dangling-link check.
    python3 ${../lib/prune-dangling-links.py} --root "$out"

    # `dsh-web` imports `zod` from its typert host/client entries without
    # declaring it as a direct dependency.  pnpm's isolated layout keeps it
    # under .pnpm only, so expose the single installed copy at the runtime
    # root; multiple versions would make the resolution ambiguous.
    mapfile -t zod_dirs < <(find "$out/node_modules/.pnpm" -maxdepth 1 -type d -name 'zod@*' -print | sort)
    if [ "''${#zod_dirs[@]}" -ne 1 ]; then
      echo "dsh runtime: expected exactly one zod version, found ''${#zod_dirs[@]}: ''${zod_dirs[*]}" >&2
      exit 1
    fi
    zod_dir="''${zod_dirs[0]}"
    if [ ! -e "$out/node_modules/zod" ] && [ ! -L "$out/node_modules/zod" ]; then
      ln -s ".pnpm/$(basename "$zod_dir")/node_modules/zod" "$out/node_modules/zod"
    fi

    ${
      if patchedAddon == null then
        ""
      else
        ''
          addon_abi=${if stdenv.hostPlatform.isAarch64 then "linux-arm64-gnu" else "linux-x64-gnu"}
          addon_pkg=$(find "$out/node_modules/.pnpm" -type d \
            -path "*/node_modules/node-addon-require-builtin-''${addon_abi}" -print -quit)
          if [ -z "$addon_pkg" ]; then
            echo "patched addon: node-addon-require-builtin-''${addon_abi} not found" >&2
            exit 1
          fi
          if [ ! -e "$addon_pkg/prebuilt/''${addon_abi}-napi-v9.node" ]; then
            echo "patched addon: expected prebuilt/''${addon_abi}-napi-v9.node is missing" >&2
            find "$addon_pkg/prebuilt" -maxdepth 1 -type f -print >&2 || true
            exit 1
          fi
          install -Dm444 "${patchedAddon}/lib/require_builtin.node" \
            "$addon_pkg/prebuilt/''${addon_abi}-napi-v9.node"
        ''
    }

    # Workspace package-manager metadata was needed for the production
    # install, but is not part of the normal dsh installation output.
    rm -f "$out/pnpm-lock.yaml" "$out/pnpm-workspace.yaml"
    rm -rf "$out/patches"

    # Package-name -> package-root index for dsh profile composition.  It is
    # generated from the runtime `out` store path, not from dshBuild.out, so
    # installation-backed dsh profiles resolve bundles under the same store
    # path as the runtime wrapper.
    mkdir -p "$out/share/dsh-nix"
    find "$out" -path '*/node_modules' -prune -o -name package.json -print \
      | while IFS= read -r manifest; do
          name=$(jq -r '.name // empty' "$manifest" 2>/dev/null) || continue
          [ -n "$name" ] || continue
          printf '%s\t%s\n' "$name" "$(dirname "$manifest")"
        done \
      | sort -u > "$out/share/dsh-nix/bundles.tsv"

    mkdir -p "$out/bin" "$out/lib"
    install -Dm444 "${dshBuild}/lib/dsh-builtin-compat.cjs" "$out/lib/dsh-builtin-compat.cjs"
    install -Dm444 "${dshBuild}/lib/read-profile-template.mjs" "$out/lib/read-profile-template.mjs"
    # When the patched addon is present (all flake packages supply it), its
    # decoder is the supported getter path: the launcher does not expose Node
    # internals or preload the JS fallback.  profileMeta is a separate
    # build-time consumer and keeps the compat preload.  runtime-no-compat-preload
    # pins this production decision.
    makeBinaryWrapper "${nodejs}/bin/node" "$out/bin/dsh" \
      ${
        if patchedAddon == null then
          ''--add-flags "--expose-internals" --add-flags "--require $out/lib/dsh-builtin-compat.cjs"''
        else
          ""
      } \
      --add-flags "$out/apps/cli/lib/bin.js" \
      --prefix PATH : "${
        lib.makeBinPath [
          pnpm_11
          nodejs
        ]
      }"

    # Small metadata for profile generation, derived from the full build
    # output rather than from the runtime installation.
    mkdir -p "$profileMeta/share/dsh-nix"
    node --expose-internals --require "${dshBuild}/lib/dsh-builtin-compat.cjs" \
      "${dshBuild}/lib/read-profile-template.mjs" "${dshBuild}" \
      > "$profileMeta/share/dsh-nix/profile-templates.json"
    runHook postInstall
  '';

  # Exposed so consumers and tests can target the pinned FOD and the full
  # build/test tree directly.
  passthru = {
    inherit pnpmDeps pnpmDepsCross pnpmDepsProbe;
    dev = dshBuild;
  };

  meta = {
    description = "DeepSeek Harness CLI (dsh)";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    platforms = lib.platforms.linux;
  };
}
