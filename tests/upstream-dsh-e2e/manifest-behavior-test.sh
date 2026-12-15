#!/usr/bin/env bash
set -euo pipefail

repo_root=${1:?usage: manifest-behavior-test.sh <repo-root>}
runner="$repo_root/scripts/run-upstream-dsh-e2e.sh"
tmp=$(mktemp -d "${TMPDIR:?}/upstream-e2e-manifest.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

install="$tmp/install"
dev="$tmp/dev"
mkdir -p "$install/bin" "$install/packages" "$dev/apps/cli/tests" "$dev/apps/cli/node_modules" "$dev/node_modules"
printf '#!/bin/sh\nexit 0\n' > "$install/bin/dsh"
printf '#!/bin/sh\nexit 0\n' > "$tmp/node"
chmod +x "$install/bin/dsh" "$tmp/node"
touch "$dev/apps/cli/tests/target.e2e.ts"

run_case() {
  local name=$1 expected=$2
  local dir="$tmp/$name"
  mkdir -p "$dir"
  printf '%s\n' "${case_targets[@]}" > "$dir/TARGETS"
  : > "$dir/UNPORTED"
  if [ "${#case_unported[@]}" -gt 0 ]; then printf '%s\n' "${case_unported[@]}" > "$dir/UNPORTED"; fi
  if [ "${#case_next_targets[@]}" -gt 0 ]; then printf '%s\n' "${case_next_targets[@]}" > "$dir/TARGETS_NEXT"; fi
  if [ "${#case_next_unported[@]}" -gt 0 ]; then printf '%s\n' "${case_next_unported[@]}" > "$dir/UNPORTED_NEXT"; fi
  local out="$tmp/$name.log" rc
  if DSH_E2E_MANIFEST_DIR="$dir" DSH_E2E_MANIFEST_ONLY=1 \
    bash "$runner" "$install/bin/dsh" "$dev" "$tmp/work-$name" "$tmp/node" >"$out" 2>&1; then
    rc=0
  else
    rc=$?
  fi
  if [ "$rc" -ne "$expected" ]; then
    echo "manifest test $name: expected exit $expected, got $rc" >&2
    cat "$out" >&2
    exit 1
  fi
  echo "$out"
}

case_targets=(target.e2e.ts); case_unported=(); case_next_targets=(); case_next_unported=()
run_case current-ok 0 >/dev/null

case_targets=(missing.e2e.ts); case_unported=(); case_next_targets=(); case_next_unported=()
run_case current-target-missing 2 >/dev/null

case_targets=(target.e2e.ts); case_unported=(missing.e2e.ts); case_next_targets=(); case_next_unported=()
run_case current-unported-missing 2 >/dev/null

case_targets=(target.e2e.ts); case_unported=(); case_next_targets=(missing.e2e.ts); case_next_unported=()
out=$(run_case next-missing 0)
grep -q 'next-pin entries not present' "$out" || { echo "manifest test next-missing: warning not emitted" >&2; exit 1; }

touch "$dev/apps/cli/tests/future.e2e.ts"
case_targets=(target.e2e.ts); case_unported=(); case_next_targets=(future.e2e.ts); case_next_unported=()
run_case next-target-present 0 >/dev/null
case_targets=(target.e2e.ts); case_unported=(); case_next_targets=(); case_next_unported=(future.e2e.ts)
run_case next-unported-present 0 >/dev/null
rm "$dev/apps/cli/tests/future.e2e.ts"

touch "$dev/apps/cli/tests/unclassified.e2e.ts"
case_targets=(target.e2e.ts); case_unported=(); case_next_targets=(); case_next_unported=()
run_case unclassified 2 >/dev/null
