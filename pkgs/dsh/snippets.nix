{ stdenv }:

let
  addonAbi = if stdenv.hostPlatform.isAarch64 then "linux-arm64-gnu" else "linux-x64-gnu";
in
{
  # Name -> package-root index used by dsh profile composition.
  bundlesIndex = ''
    mkdir -p "$out/share/dsh-nix"
    find "$out" -path '*/node_modules' -prune -o -name package.json -print \
      | while IFS= read -r manifest; do
          name=$(jq -r '.name // empty' "$manifest" 2>/dev/null) || continue
          [ -n "$name" ] || continue
          printf '%s\t%s\n' "$name" "$(dirname "$manifest")"
        done \
      | sort -u > "$out/share/dsh-nix/bundles.tsv"
  '';

  # Swap the prebuilt node-addon-require-builtin for the GCC 16 build; the
  # prebuilt one does not load on this toolchain.
  patchAddon =
    { label, addon }:
    ''
      addon_pkg=$(find "$out/node_modules/.pnpm" -type d \
        -path "*/node_modules/node-addon-require-builtin-${addonAbi}" -print -quit)
      if [ -z "$addon_pkg" ]; then
        echo "${label}: node-addon-require-builtin-${addonAbi} not found" >&2
        exit 1
      fi
      if [ ! -e "$addon_pkg/prebuilt/${addonAbi}-napi-v9.node" ]; then
        echo "${label}: expected prebuilt/${addonAbi}-napi-v9.node is missing" >&2
        find "$addon_pkg/prebuilt" -maxdepth 1 -type f -print >&2 || true
        exit 1
      fi
      install -Dm444 "${addon}/lib/require_builtin.node" \
        "$addon_pkg/prebuilt/${addonAbi}-napi-v9.node"
    '';
}
