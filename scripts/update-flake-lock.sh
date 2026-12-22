#!/usr/bin/env bash
# Update only the non-dsh flake inputs and their lock graphs.
#
# dsh is owned by scripts/update-dsh.sh and is deliberately excluded here:
# this job updates nixpkgs (the channel), systems, treefmt-nix and flake-parts, then keeps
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

# Update only the inputs that are not owned by the dsh RC workflow.
nix flake update nixpkgs systems treefmt-nix flake-parts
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
