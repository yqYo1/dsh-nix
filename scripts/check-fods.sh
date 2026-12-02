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

echo "fod-check: enumerating derivations for $system"
nix flake show --json "${nix_flags[@]}" --system "$system" >"$tmp/root.json"
(
	cd "$repo_root/tests"
	nix flake show --json "${nix_flags[@]}" --system "$system"
) >"$tmp/tests.json"

python3 - "$system" "$tmp/root.json" "$tmp/tests.json" >"$tmp/installables.txt" <<'PY'
import json
import sys


def leaves(node, path):
    if isinstance(node, dict):
        if node.get("type") == "derivation":
            yield ".".join(path)
            return
        for key, value in node.items():
            yield from leaves(value, path + [str(key)])


system, *files = sys.argv[1:]
installables = []
for file in files:
    root = json.load(open(file, encoding="utf-8"))
    prefix = "." if file.endswith("/root.json") else "./tests"
    for attr in ("packages", "checks", "devShells", "formatter"):
        value = root.get(attr)
        if not isinstance(value, dict):
            continue
        current = value.get(system)
        if current is None:
            continue
        installables.extend(
            f"{prefix}#{attr}.{system}.{item}"
            for item in leaves(current, [])
        )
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
