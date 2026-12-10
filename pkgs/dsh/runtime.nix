{
  lib,
  stdenv,
  nodejs,
  pnpm_11,
  pnpmConfigHook,
  makeBinaryWrapper,
  jq,
  python3,
  version,
  pnpmDeps,
  patchedAddon,
  dshBuild,
  snippets,
  meta,
  passthru,
}:

let
  # Only the built apps, packages and metadata the runtime needs. Dangling
  # package-local links are expected until the production install recreates
  # them; the final derivation checks the closure after installation.
  runtimeSrc = stdenv.mkDerivation {
    pname = "dsh-runtime-src";
    inherit version;
    src = dshBuild;
    dontCheckForBrokenSymlinks = true;
    nativeBuildInputs = [ python3 ];

    installPhase = ''
      runHook preInstall
      python3 ${../../lib/copy-runtime-workspace.py} --source "$src" --out "$out"
      chmod -R u+w "$out"
      runHook postInstall
    '';
  };
in
stdenv.mkDerivation {
  pname = "dsh";
  inherit version;
  src = runtimeSrc;
  outputs = [
    "out"
    "profileMeta"
  ];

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
    # Keep the package-local node_modules views: they carry workspace peer
    # links that the recursive production install does not recreate.
    rm -rf "$sourceRoot/node_modules"
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/apps"
    cp -r "$src/apps/cli" "$src/apps/web" "$out/apps/"
    cp -r "$src/packages" "$src/vendor" "$src/native" \
      "$src/package.json" "$src/pnpm-lock.yaml" "$src/pnpm-workspace.yaml" \
      "$src/patches" "$out/"
    chmod -R u+w "$out"
    pnpm --dir "$out" --recursive --prod install --offline --frozen-lockfile \
      --ignore-scripts --config.confirm-modules-purge=false

    # The source carries a native workspace package per platform; only the
    # host one is a runtime dependency.
    other_native="${if stdenv.hostPlatform.isAarch64 then "linux-x64" else "linux-arm64"}"
    rm -rf "$out/native/system/packages/$other_native" \
      "$out/native/system/packages/darwin-arm64" "$out/native/system/packages/darwin-x64"
    find "$out" -type d -path "*/prebuilds/$other_native" -prune -exec rm -rf {} +
    find "$out" -type d -path '*/prebuilds/darwin-*' -prune -exec rm -rf {} +
    find "$out" -type l -lname "*$other_native*" -delete
    find "$out" -type l -lname '*darwin-*' -delete

    # Drop test-runner views that the package-local pnpm layout carries along.
    find "$out" -path '*/node_modules/.pnpm/*' \
      \( -name 'vitest*' -o -name '@vitest*' -o -name 'playwright*' \
         -o -name 'jsdom*' -o -name '@testing-library*' -o -name 'fast-check*' \) \
      -prune -exec rm -rf {} + || true
    find "$out" -path '*/node_modules/.bin/vitest' -delete || true
    find "$out" -type d \
      \( -name 'vitest' -o -name '@vitest' -o -name 'playwright' \
         -o -name 'jsdom' -o -name '@testing-library' -o -name 'fast-check' \) \
      -prune -exec rm -rf {} + || true

    # Dangling links left by pnpm are only pruned when they are not declared
    # dependencies; a missing declared dependency fails closed.
    python3 ${../../lib/prune-dangling-links.py} --root "$out"

    # dsh-web imports zod without declaring it, and pnpm keeps the only copy
    # under .pnpm; expose that one copy at the runtime root.
    mapfile -t zod_dirs < <(find "$out/node_modules/.pnpm" -maxdepth 1 -type d -name 'zod@*' -print | sort)
    if [ "''${#zod_dirs[@]}" -ne 1 ]; then
      echo "dsh runtime: expected exactly one zod version, found ''${#zod_dirs[@]}: ''${zod_dirs[*]}" >&2
      exit 1
    fi
    zod_dir="''${zod_dirs[0]}"
    if [ ! -e "$out/node_modules/zod" ] && [ ! -L "$out/node_modules/zod" ]; then
      ln -s ".pnpm/$(basename "$zod_dir")/node_modules/zod" "$out/node_modules/zod"
    fi

    ${lib.optionalString (patchedAddon != null) (
      snippets.patchAddon {
        label = "dsh runtime";
        addon = patchedAddon;
      }
    )}

    rm -f "$out/pnpm-lock.yaml" "$out/pnpm-workspace.yaml"
    rm -rf "$out/patches"

    ${snippets.bundlesIndex}

    mkdir -p "$out/bin" "$out/lib"
    install -Dm444 "${dshBuild}/lib/dsh-builtin-compat.cjs" "$out/lib/dsh-builtin-compat.cjs"
    install -Dm444 "${dshBuild}/lib/read-profile-template.mjs" "$out/lib/read-profile-template.mjs"
    # With the patched addon the wrapper needs no Node internals; profileMeta
    # still uses the compat preload.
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

    mkdir -p "$profileMeta/share/dsh-nix"
    node --expose-internals --require "${dshBuild}/lib/dsh-builtin-compat.cjs" \
      "${dshBuild}/lib/read-profile-template.mjs" "${dshBuild}" \
      > "$profileMeta/share/dsh-nix/profile-templates.json"
    runHook postInstall
  '';

  inherit meta passthru;
}
