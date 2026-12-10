#!/usr/bin/env bash
# Reuse an existing updater branch without losing the dirty updater tree.
# The caller has already run scripts/update-dsh.sh and exported the tag/SHA/version.
set -euo pipefail

TAG=${1:?usage: prepare-updater-branch.sh <tag> <sha> <version>}
SHA=${2:?missing commit sha}
VER=${3:?missing source version}

if [[ ! "$TAG" =~ ^dsh-v[0-9A-Za-z._-]+$ ]]; then
	echo "invalid dsh tag for automation branch: ${TAG}" >&2
	exit 1
fi
BRANCH="automation/bump-${TAG}"
if [ "$BRANCH" = "main" ] || ! git check-ref-format --branch "$BRANCH" >/dev/null; then
	echo "refusing invalid automation branch: ${BRANCH}" >&2
	exit 1
fi

# A retry may already have the updater branch on the remote (even without a
# PR). Reuse only that updater branch; never touch main. Commit the dirty
# updater tree on a temporary branch, then transplant only that bump commit
# onto the existing remote branch.
TMP_BRANCH="automation/tmp-bump-${TAG}-${SHA:0:12}-${GITHUB_RUN_ID:-$$}"
BASE=$(git rev-parse HEAD)
if [ "${DSH_UPDATER_SKIP_SIGN:-0}" = "1" ]; then
	git config commit.gpgsign false
else
	git config commit.gpgsign true
fi
git checkout -b "$TMP_BRANCH"
git add flake.nix flake.lock tests/flake.lock pkgs/dsh.nix lib/official-bundles.json README.md
if git diff --cached --quiet; then
	echo "no updater changes to commit" >&2
	exit 1
fi
commit_args=()
if [ "${DSH_UPDATER_SKIP_SIGN:-0}" != "1" ]; then
	commit_args=(-S)
fi
git commit "${commit_args[@]}" -m "chore(dsh): retarget input to ${TAG} (${SHA:0:12}, version ${VER})"
if git ls-remote --exit-code --heads origin "$BRANCH" >/dev/null; then
	git fetch origin "refs/heads/${BRANCH}:refs/remotes/origin/${BRANCH}"
	rebase_args=(--onto "origin/$BRANCH" "$BASE")
	if [ "${DSH_UPDATER_SKIP_SIGN:-0}" != "1" ]; then
		rebase_args=(--gpg-sign "${rebase_args[@]}")
	fi
	if ! git rebase "${rebase_args[@]}"; then
		echo "updater changes conflict with ${BRANCH}; refusing to rewrite history" >&2
		git rebase --abort || true
		exit 1
	fi
else
	git branch -m "$BRANCH"
fi
# Explicit refspec: only the updater branch moves. No --force.
git push origin "HEAD:refs/heads/${BRANCH}"
