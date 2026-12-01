#!/usr/bin/env bash
# Refresh every tracked flake.lock, including nested flakes.
#
# This re-resolves all inputs of each lock.  flake.nix is not modified, so the
# dsh input remains the tag-pinned URL; refreshing a lock never changes that
# tag.  If the tag itself moves to a new commit, the lock records the tag's
# current revision.  Auto-merge is handled by the workflow only after the
# normal CI gates pass.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"

emit() {
	printf '%s=%s\n' "$1" "$2"
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
	fi
}

mapfile -t locks < <(git ls-files '*flake.lock' | sort)
if [ "${#locks[@]}" -eq 0 ]; then
	echo "update-flake-lock.sh: no tracked flake.lock files found" >&2
	exit 1
fi

for lock in "${locks[@]}"; do
	dir=$(dirname "$lock")
	echo "updating $lock"
	(cd "$dir" && nix flake update)
done

STRAY=""
while IFS= read -r -d "" entry; do
	path=${entry:3}
	case "$path" in
	flake.lock | */flake.lock) ;;
	*) STRAY="${STRAY}${path}"$'\n' ;;
	esac
done < <(git status --porcelain=v1 -z)
if [ -n "$STRAY" ]; then
	echo "update-flake-lock.sh: unexpected modifications:" >&2
	printf '%s' "$STRAY" >&2
	exit 1
fi

git add -- "${locks[@]}"
if git diff --cached --quiet; then
	emit changed false
	echo "all flake.lock files are already current"
else
	emit changed true
	echo "flake.lock update prepared"
fi
