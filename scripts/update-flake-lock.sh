#!/usr/bin/env bash
# Update every non-dsh flake input and its lock graph.
#
# dsh is owned by scripts/update-dsh.sh and is deliberately excluded here:
# this job updates every root input except dsh, then keeps
# the tests subflake lock in sync.  Auto-merge is handled by the workflow only
# after the normal CI gates pass.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"

emit() {
	printf '%s=%s\n' "$1" "$2"
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
	fi
}

dsh_before=$(nix flake metadata --no-update-lock-file --no-write-lock-file --json |
	jq -r '.locks.nodes.dsh.locked.rev')
if [ -z "$dsh_before" ] || [ "$dsh_before" = "null" ]; then
	echo "update-flake-lock.sh: could not read the pinned dsh revision" >&2
	exit 1
fi

# Update every input that is not owned by the dsh RC workflow.  Deriving the
# list from the root lock prevents newly added inputs from being forgotten.
mapfile -t update_inputs < <(
	nix flake metadata --no-update-lock-file --no-write-lock-file --json |
		jq -r '.locks.nodes.root.inputs | keys[] | select(. != "dsh")'
)
if [ "${#update_inputs[@]}" -eq 0 ]; then
	echo "update-flake-lock.sh: root flake has no non-dsh inputs" >&2
	exit 1
fi
nix flake update "${update_inputs[@]}"
nix flake lock ./tests --update-input dsh-nix

dsh_after=$(nix flake metadata --no-update-lock-file --no-write-lock-file --json |
	jq -r '.locks.nodes.dsh.locked.rev')
if [ "$dsh_before" != "$dsh_after" ]; then
	echo "update-flake-lock.sh: dsh input changed (${dsh_before} -> ${dsh_after}); refusing to mix updates" >&2
	exit 1
fi

STRAY=""
while IFS= read -r -d "" entry; do
	path=${entry:3}
	case "$path" in
	flake.lock | tests/flake.lock) ;;
	*) STRAY="${STRAY}${path}"$'\n' ;;
	esac
done < <(git status --porcelain=v1 -z)
if [ -n "$STRAY" ]; then
	echo "update-flake-lock.sh: unexpected modifications:" >&2
	printf '%s' "$STRAY" >&2
	exit 1
fi

git add flake.lock tests/flake.lock
if git diff --cached --quiet; then
	emit changed false
	echo "flake.lock is already current"
else
	emit changed true
	echo "flake.lock update prepared"
fi
