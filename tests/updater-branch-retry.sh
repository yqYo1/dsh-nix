#!/usr/bin/env bash
# Regression test for the updater branch-reuse path.  It exercises the
# prepare-updater-branch.sh helper with a dirty worktree and an existing
# remote automation branch, then verifies that only the bump commit is
# transplanted and the remote change is preserved.
set -euo pipefail

helper=$(realpath "${1:?usage: updater-branch-retry.sh <prepare-updater-branch.sh>}")
scratch=$(mktemp -d "${TMPDIR:?}/dsh-updater-branch.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
export GIT_TERMINAL_PROMPT=0

remote="$scratch/remote.git"
seed="$scratch/seed"
work="$scratch/work"
git init --bare -q "$remote"

git init -q -b main "$seed"
git -C "$seed" config user.name test
git -C "$seed" config user.email test@example.invalid
for file in flake.nix flake.lock tests/flake.lock pkgs/dsh/default.nix lib/official-bundles.json README.md; do
	mkdir -p "$seed/$(dirname "$file")"
	printf 'base\n' >"$seed/$file"
done
git -C "$seed" add .
git -C "$seed" commit -q -m base
git -C "$seed" remote add origin "$remote"
git -C "$seed" push -q -u origin main

branch=automation/bump-dsh-v0.0.0-rc.1
git -C "$seed" checkout -q -b "$branch"
printf 'remote-change\n' >"$seed/README.md"
git -C "$seed" add README.md
git -C "$seed" commit -q -m remote-change
git -C "$seed" push -q -u origin "$branch"
git -C "$seed" checkout -q main

git clone -q "$remote" "$work"
git -C "$work" checkout -q main
git -C "$work" config user.name test
git -C "$work" config user.email test@example.invalid
printf 'local-change\n' >"$work/flake.nix"
sha=0123456789abcdef0123456789abcdef01234567
(
	cd "$work"
	DSH_UPDATER_SKIP_SIGN=1 bash "$helper" dsh-v0.0.0-rc.1 "$sha" 0.0.0
)

git -C "$work" fetch -q origin "$branch"
test "$(git -C "$work" show "origin/$branch:flake.nix")" = local-change
test "$(git -C "$work" show "origin/$branch:README.md")" = remote-change
count=$(git -C "$work" rev-list --count "origin/$branch")
test "$count" -eq 3
test "$(git -C "$work" show "origin/$branch:flake.lock")" = base
echo "updater-branch-retry: passed"
