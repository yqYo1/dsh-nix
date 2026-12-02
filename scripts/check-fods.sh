#!/usr/bin/env bash
# Verify every fixed-output derivation reachable from this repository's flake
# outputs.  A fixed-output path can be substituted from Cachix without Nix
# proving that its recorded hash matches the fetched content, so a plain
# `nix flake check` can be green with stale hashes.  Realise the graph, collect
# every FOD from it, then force a local rebuild with substituters disabled.
set -euo pipefail

system=${1:-}
case "$system" in
x86_64-linux | aarch64-linux) ;;
*)
	echo "check-fods: usage: check-fods.sh <x86_64-linux|aarch64-linux>" >&2
	exit 2
	;;
esac

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/dsh-fod-check.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

nix_flags=(
	--accept-flake-config
	--no-update-lock-file
	--no-write-lock-file
)

echo "fod-check: discovering flake roots and derivations for $system"
# Do not maintain a list of flakes, outputs, or FODs here.  Every tracked
# flake root is evaluated, and the JSON walk below collects every derivation
# reachable from any output it exposes.  A new flake or output is therefore
# picked up automatically.
mapfile -t flake_dirs < <(
	git -C "$repo_root" ls-files '*flake.nix' |
		sed 's#/flake\.nix$##; s#^flake\.nix$##' |
		sort -u
)
if [ "${#flake_dirs[@]}" -eq 0 ]; then
	echo "fod-check: no tracked flake.nix files found" >&2
	exit 1
fi

: >"$tmp/flake-manifest.txt"
index=0
for flake_dir in "${flake_dirs[@]}"; do
	(
		cd "$repo_root/$flake_dir"
		nix flake show --json "${nix_flags[@]}" --system "$system"
	) >"$tmp/flake-$index.json"
	printf '%s\t%s\n' "$flake_dir" "$tmp/flake-$index.json" >>"$tmp/flake-manifest.txt"
	index=$((index + 1))
done

python3 - "$tmp/flake-manifest.txt" >"$tmp/installables.txt" <<'PY'
import json
import sys


def leaves(node, path):
    if isinstance(node, dict):
        if node.get("type") == "derivation":
            yield ".".join(path)
            return
        for key, value in node.items():
            yield from leaves(value, path + [str(key)])


installables = []
for line in open(sys.argv[1], encoding="utf-8"):
    flake_dir, manifest = line.rstrip("\n").split("\t", 1)
    root = json.load(open(manifest, encoding="utf-8"))
    prefix = "." if flake_dir == "" else f"./{flake_dir}"
    for output in leaves(root, []):
        installables.append(f"{prefix}#{output}")

for item in sorted(set(installables)):
    print(item)
PY

if [ ! -s "$tmp/installables.txt" ]; then
	echo "fod-check: no derivations found" >&2
	exit 1
fi
mapfile -t installables <"$tmp/installables.txt"
echo "fod-check: evaluating ${#installables[@]} flake outputs"

nix derivation show -r "${nix_flags[@]}" "${installables[@]}" >"$tmp/derivations.json"
jq -r '
  .derivations
  | to_entries[]
  | select([.value.outputs[]?.hash] | map(select(. != null)) | length > 0)
  | .key
  | if startswith("/nix/store/") then . else "/nix/store/" + . end
' "$tmp/derivations.json" | sort -u >"$tmp/fods.txt"

mapfile -t fods <"$tmp/fods.txt"
if [ "${#fods[@]}" -eq 0 ]; then
	echo "fod-check: no fixed-output derivations found" >&2
	exit 1
fi
echo "fod-check: found ${#fods[@]} FODs"
if [ "${DSH_FOD_CHECK_LIST:-0}" = "1" ]; then
	cat "$tmp/fods.txt"
	exit 0
fi

# Realise the complete graph with normal substituters.  This only makes the
# dependencies available; the FODs themselves are rebuilt below.
echo "fod-check: realising FODs and dependencies"
nix build --no-link "${nix_flags[@]}" "${fods[@]}" >"$tmp/realise.log" 2>&1 || {
	cat "$tmp/realise.log" >&2
	echo "fod-check: FOD realisation failed" >&2
	exit 1
}

# Empty both the normal and extra substituter lists: cached FOD outputs must not
# satisfy the check.  --rebuild forces the builder to run again and compare the
# result with the recorded hash.
echo "fod-check: rebuilding ${#fods[@]} FODs without substituters"
if ! nix build --no-link --rebuild \
	--option substituters "" \
	--option extra-substituters "" \
	"${nix_flags[@]}" "${fods[@]}" >"$tmp/rebuild.log" 2>&1; then
	cat "$tmp/rebuild.log" >&2
	echo "fod-check: FOD hash verification failed" >&2
	exit 1
fi

echo "fod-check: ${#fods[@]} FODs passed hash verification"
