#!/usr/bin/env bash
set -euo pipefail

UPSTREAM_REPO="deepseek-ai/deepseek-harness"
TAG=""
PATTERN="dsh-v*"
PREPARE_ONLY=0
while [ $# -gt 0 ]; do
	case "$1" in
	--tag)
		TAG="${2:?--tag needs a value}"
		shift 2
		;;
	--pattern)
		PATTERN="${2:?--pattern needs a value}"
		shift 2
		;;
	--prepare-only)
		PREPARE_ONLY=1
		shift
		;;
	*)
		echo "update-dsh.sh: unknown argument: $1" >&2
		exit 2
		;;
	esac
done

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"

# Check the relative-input prerequisite before retargeting or locking sources.
nix_version=$(nix --version | awk '{ print $3 }')
if [ "$(printf '%s\n%s\n' '2.26' "$nix_version" | sort -V | head -1)" != '2.26' ]; then
	echo "update-dsh.sh: Nix >= 2.26 required for relative test-flake inputs (got $nix_version)" >&2
	exit 2
fi

emit() {
	# $1 KEY, $2 VALUE — stdout always, GITHUB_OUTPUT when present.
	printf '%s=%s\n' "$1" "$2"
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
	fi
}

set_readme_version() {
	python3 - "$1" <<'PY_README'
import pathlib, re, sys
path = pathlib.Path("README.md")
text = path.read_text()
version = sys.argv[1]
updated, count = re.subn(r'(current package is `)[^`]*(`)', lambda m: m.group(1) + version + m.group(2), text, count=1)
if count != 1:
    raise SystemExit("README.md: expected exactly one current package version marker")
path.write_text(updated)
PY_README
}

set_version() {
	python3 - "$1" <<'PY_VERSION'
import pathlib, re, sys
path = pathlib.Path("pkgs/dsh.nix")
text = path.read_text()
version = sys.argv[1]
updated, count = re.subn(r'(?m)^(\s*version = ")[^"]*(";)', lambda m: m.group(1) + version + m.group(2), text, count=1)
if count != 1:
    raise SystemExit("pkgs/dsh.nix: expected exactly one version assignment")
path.write_text(updated)
PY_VERSION
}

set_hash() {
	python3 - "$1" "$2" <<'PY_HASH'
import pathlib, re, sys
path = pathlib.Path("pkgs/dsh.nix")
text = path.read_text()
system, value = sys.argv[1], sys.argv[2]
arch = "x86_64" if system == "x86_64-linux" else "aarch64"
pattern = rf'(?m)^(\s*{re.escape(arch)} = ")[^"]*(";)$'
updated, count = re.subn(pattern, lambda m: m.group(1) + value + m.group(2), text, count=1)
if count != 1:
    raise SystemExit(f"pkgs/dsh.nix: could not locate {system} pnpm hash")
path.write_text(updated)
PY_HASH
}

discover_hash() {
	system=$1
	case "$system" in
	x86_64-linux) arch=x86_64 ;;
	aarch64-linux) arch=aarch64 ;;
	*)
		echo "update-dsh.sh: unsupported pnpm arch ${system}" >&2
		return 1
		;;
	esac
	log="$UPDATE_TMP/${system}-pnpm.log"
	# Probe with an empty hash so Nix reports the real hash.  The probe runs on
	# the current host even when the target architecture differs; the FOD fetch
	# itself is architecture-independent.
	nix build --no-link --accept-flake-config --no-update-lock-file --no-write-lock-file \
		".#packages.${SYSTEM}.dsh.passthru.pnpmDepsProbe.${arch}" -L >/dev/null 2>"$log" || true
	got=$(grep -oE 'got:[[:space:]]+sha256-[A-Za-z0-9+/=]+' "$log" | tail -1 | sed -E 's/^got:[[:space:]]+//')
	if [ -z "$got" ]; then
		cat "$log" >&2
		echo "update-dsh.sh: could not discover pnpm hash for ${system}" >&2
		return 1
	fi
	echo "pnpm hash for ${system}: ${got}"
	set_hash "$system" "$got"
	if ! nix build --no-link --accept-flake-config --no-update-lock-file --no-write-lock-file \
		".#packages.${SYSTEM}.dsh.passthru.pnpmDepsCross.${arch}" -L >/dev/null 2>"$log"; then
		cat "$log" >&2
		echo "update-dsh.sh: cross pnpm deps verification failed for ${system}" >&2
		return 1
	fi
}

# Current pin, rev-form or tag-form.
CURRENT_REF=$(grep -o "github:${UPSTREAM_REPO}/[^\"]*" flake.nix | head -1)
CURRENT_REF=${CURRENT_REF#"github:${UPSTREAM_REPO}/"}
CURRENT_TAG="$CURRENT_REF"
if [[ $CURRENT_TAG != dsh-v* ]]; then
	# A rev pin carries the package version, not the tag.  Reconstruct the
	# version tag so the updater can still choose the next release, never the
	# latest release.
	CURRENT_VERSION=$(sed -n 's/^[[:space:]]*version = "\([^"]*\)";/\1/p' pkgs/dsh.nix | head -1)
	CURRENT_TAG="dsh-v${CURRENT_VERSION}"
fi
echo "current pin: ${CURRENT_REF} (ordering tag: ${CURRENT_TAG})"

if [ -z "$TAG" ]; then
	# Scheduled execution: choose the IMMEDIATE next tag after the current pin,
	# not the latest tag.  Only RC tags are eligible; alpha tags are ignored.  A newer RC must be rolled forward one at a time
	# so each tag/draft PR remains individually reviewable.
	TAGS=$(git ls-remote --tags "https://github.com/${UPSTREAM_REPO}.git" "$PATTERN" |
		awk '$2 !~ /\^\{\}$/ { sub("refs/tags/", "", $2); print $2 }' |
		grep -E '^dsh-v[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$' |
		sort -V)
	if [ -z "$TAGS" ]; then
		echo "update-dsh.sh: no tags matching '$PATTERN' in ${UPSTREAM_REPO}" >&2
		exit 1
	fi
	if ! grep -Fxq "$CURRENT_TAG" <<<"$TAGS"; then
		echo "update-dsh.sh: current pin ${CURRENT_TAG} is not in the upstream tag list; refusing to guess a successor" >&2
		exit 1
	fi
	TAG=$(printf '%s\n' "$TAGS" | awk -v current="$CURRENT_TAG" 'found { print; exit } $0 == current { found = 1 }')
	if [ -z "$TAG" ]; then
		echo "update-dsh.sh: current pin ${CURRENT_TAG} is already the newest tag; nothing to do" >&2
		emit changed false
		emit tag "$CURRENT_TAG"
		exit 0
	fi
fi
if [[ ! $TAG =~ ^dsh-v[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$ ]]; then
	echo "update-dsh.sh: refusing non-RC tag ${TAG}; this updater only advances RC releases" >&2
	exit 1
fi
echo "target tag: ${TAG}"

# True source version: package.json AT the tag, not floating main HEAD.
VERSION=$(curl -sfL "https://raw.githubusercontent.com/${UPSTREAM_REPO}/${TAG}/apps/cli/package.json" |
	jq -r .version)
if [ -z "$VERSION" ] || [ "$VERSION" = "null" ]; then
	echo "update-dsh.sh: could not read version for tag ${TAG}" >&2
	exit 1
fi

# Tag -> commit SHA (peeled), for the lock-verification step below.
SHA=$(git ls-remote --tags "https://github.com/${UPSTREAM_REPO}.git" "$TAG" |
	awk -v tag="refs/tags/${TAG}^{}" '$2 == tag { print $1 }' | head -1)
if [ -z "$SHA" ]; then
	# Lightweight tag: the ref line itself is the commit.
	SHA=$(git ls-remote --tags "https://github.com/${UPSTREAM_REPO}.git" "$TAG" |
		awk -v tag="refs/tags/${TAG}" '$2 == tag { print $1 }' | head -1)
fi
if [ ! "$SHA" ] || [ "${#SHA}" -ne 40 ]; then
	echo "update-dsh.sh: could not resolve tag ${TAG} to a commit SHA" >&2
	exit 1
fi
echo "target sha: ${SHA:0:12} version: ${VERSION}"

if [ "$CURRENT_REF" != "$TAG" ]; then
	tmp_file=$(mktemp)
	sed "s|github:${UPSTREAM_REPO}/[^\"]*|github:${UPSTREAM_REPO}/${TAG}|" flake.nix >"$tmp_file"
	mv "$tmp_file" flake.nix
	echo "flake.nix retargeted to ${TAG}"
fi

nix flake lock --update-input dsh

# Re-sync the tests subflake graph against the retargeted root WITHOUT
# bumping Home Manager or any unrelated input (never `nix flake update`
# here). The moved input must be named explicitly: the tests flake's
# `path:../.` input records no narHash, so a plain lock cannot observe
# that the parent graph changed and leaves the child pins stale.
nix flake lock ./tests --update-input dsh-nix

# The lock must resolve the tag to the exact immutable commit.
LOCKED_REV=$(nix flake metadata --no-update-lock-file --no-write-lock-file --json | jq -r '.locks.nodes.dsh.locked.rev')
if [ "$LOCKED_REV" != "$SHA" ]; then
	echo "update-dsh.sh: lock rev ${LOCKED_REV} != expected ${SHA}" >&2
	exit 1
fi
echo "lock verified: ${LOCKED_REV:0:12}"

# Owner-file guard: only the files this updater owns may change.
# tests/flake.nix is owned by the test-flake author and is never touched here.
# Parse porcelain v1 with NUL separators so spaces and non-ASCII paths are
# preserved; never rely on `awk '{print $2}'`.
check_owner_paths() {
	STRAY=""
	while IFS= read -r -d "" entry; do
		path=${entry:3}
		case "$path" in
		flake.nix | flake.lock | tests/flake.lock | pkgs/dsh.nix | lib/official-bundles.json | README.md) ;;
		*) STRAY="${STRAY}${path}"$'\n' ;;
		esac
	done < <(git status --porcelain=v1 -z)
	if [ -n "$STRAY" ]; then
		echo "update-dsh.sh: refusing to proceed with stray modifications:" >&2
		printf '%s' "$STRAY" >&2
		exit 1
	fi
}

# Fail fast before the expensive build.
check_owner_paths

if [ "$PREPARE_ONLY" -eq 1 ]; then
	# The release-monitoring workflow owns branch/PR creation, not merge
	# readiness.  Produce only the deterministic, automatable changes here:
	# the tag input and locks are already updated, and the version strings and
	# formatting follow.  Package hashes, the generated bundle catalog, flake
	# checks, and the host E2E run on the resulting pull request instead.
	set_version "$VERSION"
	set_readme_version "$VERSION"
	nix fmt >/dev/null
	check_owner_paths
	if [ -n "$(git status --porcelain -- flake.nix flake.lock tests/flake.lock pkgs/dsh.nix lib/official-bundles.json README.md)" ]; then
		emit changed true
	else
		emit changed false
	fi
	emit tag "$TAG"
	emit sha "$SHA"
	emit version "$VERSION"
	exit 0
fi

case "$(uname -m)" in
x86_64) SYSTEM="x86_64-linux" ;;
aarch64) SYSTEM="aarch64-linux" ;;
*)
	echo "update-dsh.sh: unsupported arch: $(uname -m)" >&2
	exit 1
	;;
esac

# Update the owner package files before building: the evaluated package
# version must match the upstream tag, and both per-architecture pnpm FOD
# hashes must be rediscovered from a real hash mismatch.  Never guess or
# write an empty/fake hash into the final tree.
UPDATE_TMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dsh-update-$$"
mkdir -p "$UPDATE_TMP"
BUILD_LOG="$UPDATE_TMP/build.log"
RESULT_LINK="$UPDATE_TMP/result-dsh"
set_version "$VERSION"
set_readme_version "$VERSION"
discover_hash x86_64-linux
discover_hash aarch64-linux
# Validate every FOD before the final package build.  Building first would
# allow a stale FOD to be substituted into the build before the gate notices.
bash "$repo_root/scripts/check-fods.sh" "$SYSTEM"
EVAL_VERSION=$(nix eval --no-update-lock-file --no-write-lock-file --raw ".#packages.${SYSTEM}.dsh.version")
if [ "$EVAL_VERSION" != "$VERSION" ]; then
	echo "update-dsh.sh: evaluated package version ${EVAL_VERSION} != upstream ${VERSION}" >&2
	exit 4
fi
echo "package version verified: ${EVAL_VERSION}"
if nix build --no-update-lock-file --no-write-lock-file ".#packages.${SYSTEM}.dsh" --out-link "$RESULT_LINK" 2>"$BUILD_LOG"; then
	:
else
	rc=$?
	if grep -q "hash mismatch" "$BUILD_LOG"; then
		cat "$BUILD_LOG" >&2
		echo "update-dsh.sh: BLOCKED — pnpm store hash changed for ${TAG}." >&2
		echo "The updater could not obtain a stable pnpm hash; no PR is opened." >&2
		echo "Re-run after resolving the hash-discovery failure; do not commit a guessed hash." >&2
		exit 3
	fi
	cat "$BUILD_LOG" >&2
	exit "$rc"
fi
echo "build evidence: ${BUILD_LOG} ${RESULT_LINK}"

# Regenerate the catalog from the built installation, never from source text.
node --experimental-strip-types scripts/generate-official-bundles.ts "$RESULT_LINK"
echo "official bundle catalog regenerated"

# Keep generated JSON in the repository formatter's canonical shape so the
# same treefmt check that gates a normal PR also gates the updater.
nix fmt >/dev/null

# The owner-file invariant must be checked again after formatting and
# code-generation, not only before the build.
check_owner_paths

nix flake check --no-update-lock-file --no-write-lock-file --system "$SYSTEM"
nix flake check ./tests --no-update-lock-file --no-write-lock-file --system "$SYSTEM"

# Real host Home Manager gate (same command as CI): must pass AFTER both
# flake checks and BEFORE changed=true is emitted. No shims, no
# skips — a red gate fails closed and no PR is opened.
HM_E2E_TMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
TMPDIR="$HM_E2E_TMP" DSH_HM_E2E_ARTIFACT_DIR="$HM_E2E_TMP/dsh-hm-host-e2e" \
	nix develop ./tests --no-update-lock-file --no-write-lock-file -c bash scripts/hm-e2e.sh
echo "hm host e2e evidence: $HM_E2E_TMP/dsh-hm-host-e2e"

if [ -n "$(git status --porcelain -- flake.nix flake.lock tests/flake.lock pkgs/dsh.nix lib/official-bundles.json README.md)" ]; then
	emit changed true
else
	emit changed false
	echo "already tracking ${TAG}; nothing to do"
fi
emit tag "$TAG"
emit sha "$SHA"
emit version "$VERSION"
