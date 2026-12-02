#!/usr/bin/env bash
# Run the ported upstream built-dsh e2e suite against a Home Manager-installed
# dsh.
#
# The suite lives in tests/upstream-built-bin and is adapted from the upstream
# apps/cli/tests/built-bin.e2e.ts at the pinned dsh tag.  The dsh dev output is
# still the source of the test-only dependencies.  A Node shim at the path the
# suite expects for the built CLI forwards every invocation to the HM-installed
# executable.
set -euo pipefail

dsh_bin=${1:?usage: run-upstream-built-e2e.sh <dsh-bin> <dev-output> <work-dir> <node-bin>}
dev_root=${2:?missing dev output}
work=${3:?missing work directory}
node_bin=${4:?missing node binary}
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

test -x "$dsh_bin" || {
	echo "upstream built e2e: dsh binary is not executable: $dsh_bin" >&2
	exit 2
}
dsh_install=$(cd "$(dirname "$(readlink -f "$dsh_bin")")/.." && pwd)
test -d "$dsh_install/packages" || {
	echo "upstream built e2e: installed dsh has no packages view: $dsh_install" >&2
	exit 2
}
test -f "$repo_root/tests/upstream-built-bin/built-bin.e2e.ts" || {
	echo "upstream built e2e: local built-bin suite is missing" >&2
	exit 2
}
test -d "$dev_root/apps/cli/node_modules" || {
	echo "upstream built e2e: dev output has no CLI node_modules: $dev_root" >&2
	exit 2
}
test -x "$node_bin" || {
	echo "upstream built e2e: node binary is not executable: $node_bin" >&2
	exit 2
}

case "$work" in
"${TMPDIR:?TMPDIR must point at the scratch directory}"/*) ;;
*)
	echo "upstream built e2e: work directory must be below TMPDIR: $work" >&2
	exit 2
	;;
esac
if [ -e "$work" ]; then
	echo "upstream built e2e: work directory already exists: $work" >&2
	exit 2
fi

mkdir -p "$work/apps/cli/lib" "$work/tmp" "$work/home"
cp -a "$repo_root/tests/upstream-built-bin" "$work/apps/cli/tests"
# The suite reads the CLI version from ../package.json.  Derive it from the
# executable under test so the expectation follows the HM-installed package.
version=$("$dsh_bin" --version)
case "$version" in
*[!0-9A-Za-z.+-]* | '')
	echo "upstream built e2e: could not read dsh --version: $version" >&2
	exit 2
	;;
esac
jq -n --arg version "$version" '{ version: $version, type: "module" }' >"$work/apps/cli/package.json"
chmod -R u+w "$work/apps/cli"

# The suite resolves its dependencies from the CLI workspace view.  Symlinks
# keep the ~2.5 GiB dev closure out of the scratch tree.
ln -s "$dev_root/node_modules" "$work/node_modules"
ln -s "$dev_root/apps/cli/node_modules" "$work/apps/cli/node_modules"
# profile-resolution asserts built package entrypoints from the installed tree.
ln -s "$dsh_install/packages" "$work/packages"

# The upstream suite invokes `node <repo>/apps/cli/lib/bin.js`; place a shim
# there that executes the HM-installed binary and forwards its exit status.
cat >"$work/apps/cli/lib/bin.js" <<'EOF'
#!/usr/bin/env node
import { spawn } from 'node:child_process'

const dsh = process.env.DSH_BIN
if (dsh === undefined || dsh === '') {
  console.error('DSH_BIN is not set')
  process.exit(2)
}
const child = spawn(dsh, process.argv.slice(2), { stdio: 'inherit', env: process.env })
for (const signal of ['SIGTERM', 'SIGINT', 'SIGHUP']) {
  process.on(signal, () => {
    try {
      child.kill(signal)
    } catch {
      // The child may already have exited.
    }
  })
}
child.on('exit', (code, signal) => {
  if (signal !== null) {
    process.kill(process.pid, signal)
    return
  }
  process.exit(code ?? 1)
})
EOF

cat >"$work/vitest.config.ts" <<'EOF'
import { defineConfig } from 'vitest/config'

export default defineConfig({
  test: {
    include: ['apps/cli/tests/built-bin.e2e.ts'],
    testTimeout: 120_000,
    hookTimeout: 30_000,
    retry: 0,
    fileParallelism: false,
  },
})
EOF

node_dir=$(dirname "$node_bin")
log="$work/vitest.log"
if ! env \
	PATH="$node_dir:$dev_root/node_modules/.bin:/usr/bin:/bin" \
	HOME="$work/home" \
	TMPDIR="$work/tmp" \
	DSH_BIN="$dsh_bin" \
	DSH_TELEMETRY_DISABLED=1 \
	NO_COLOR=1 \
	FORCE_COLOR=0 \
	timeout 600 "$dev_root/node_modules/.bin/vitest" run \
	--config "$work/vitest.config.ts" --root "$work" >"$log" 2>&1; then
	cat "$log" >&2
	exit 1
fi

if ! grep -Eq 'Test Files.*1 passed' "$log"; then
	echo "upstream built e2e: suite did not report one passing file" >&2
	cat "$log" >&2
	exit 1
fi
if grep -Eq 'Tests.*[0-9]+ failed' "$log"; then
	echo "upstream built e2e: suite reported failed tests" >&2
	cat "$log" >&2
	exit 1
fi
echo "upstream built e2e: passed ($(grep -E 'Tests.*[0-9]+ passed' "$log" | tail -1 | sed -E 's/^[[:space:]]*//'))"
