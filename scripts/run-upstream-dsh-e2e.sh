#!/usr/bin/env bash
# Run the upstream dsh e2e targets that exercise the built CLI against the
# requested dsh executable. CI shards pass the production package output;
# local hm-e2e.sh may pass the Home-Manager-installed executable.
#
# No test source is vendored here.  The complete upstream apps/cli/tests tree
# is copied from the pinned dsh dev output at run time, and TARGETS selects the
# files that execute the built dsh CLI.  A Node shim at the path the upstream
# suite expects forwards every invocation to the requested executable.
# E2e-specific agent rules live in tests/upstream-dsh-e2e/AGENTS.md.
set -euo pipefail

dsh_bin=${1:?usage: run-upstream-dsh-e2e.sh <dsh-bin> <dev-output> <work-dir> <node-bin>}
dev_root=${2:?missing dev output}
work=${3:?missing work directory}
node_bin=${4:?missing node binary}
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
manifest_dir=${DSH_E2E_MANIFEST_DIR:-"$repo_root/tests/upstream-dsh-e2e"}
targets_file="$manifest_dir/TARGETS"
unported_file="$manifest_dir/UNPORTED"
next_targets_file="$manifest_dir/TARGETS_NEXT"
next_unported_file="$manifest_dir/UNPORTED_NEXT"

test -x "$dsh_bin" || {
	echo "upstream dsh e2e: dsh binary is not executable: $dsh_bin" >&2
	exit 2
}
dsh_install=$(cd "$(dirname "$(readlink -f "$dsh_bin")")/.." && pwd)
test -d "$dsh_install/packages" || {
	echo "upstream dsh e2e: installed dsh has no packages view: $dsh_install" >&2
	exit 2
}
test -f "$targets_file" || {
	echo "upstream dsh e2e: target manifest is missing" >&2
	exit 2
}
test -f "$unported_file" || {
	echo "upstream dsh e2e: unported manifest is missing" >&2
	exit 2
}
test -d "$dev_root/apps/cli/tests" || {
	echo "upstream dsh e2e: dev output has no upstream tests: $dev_root" >&2
	exit 2
}
test -d "$dev_root/apps/cli/node_modules" || {
	echo "upstream dsh e2e: dev output has no CLI node_modules: $dev_root" >&2
	exit 2
}
test -d "$dev_root/node_modules" || {
	echo "upstream dsh e2e: dev output has no root node_modules: $dev_root" >&2
	exit 2
}
test -x "$node_bin" || {
	echo "upstream dsh e2e: node binary is not executable: $node_bin" >&2
	exit 2
}

case "$work" in
"${TMPDIR:?TMPDIR must point at the scratch directory}"/*) ;;
*)
	echo "upstream dsh e2e: work directory must be below TMPDIR: $work" >&2
	exit 2
	;;
esac
if [ -e "$work" ]; then
	echo "upstream dsh e2e: work directory already exists: $work" >&2
	exit 2
fi

targets=()
while IFS= read -r target; do
	target=${target%$'\r'}
	case "$target" in
	'' | '#'*) continue ;;
	esac
	if [ ! -f "$dev_root/apps/cli/tests/$target" ]; then
		echo "upstream dsh e2e: target is missing: $target" >&2
		exit 2
	fi
	targets+=("$target")
done <"$targets_file"
if [ "${#targets[@]}" -eq 0 ]; then
	echo "upstream dsh e2e: target manifest has no entries for the pinned dev output" >&2
	exit 2
fi

unported=()
while IFS= read -r target; do
	target=${target%$'\r'}
	case "$target" in
	'' | '#'*) continue ;;
	esac
	if [ ! -f "$dev_root/apps/cli/tests/$target" ]; then
		echo "upstream dsh e2e: UNPORTED entry is missing: $target" >&2
		exit 2
	fi
	unported+=("$target")
done <"$unported_file"

# Preclassify files for a future pin here; entries absent from the current pin
# are warnings, and entries present in the current pin join the run.
missing_next=()
if [ -f "$next_targets_file" ]; then
	while IFS= read -r target; do
		target=${target%$'\r'}
		case "$target" in
		'' | '#'*) continue ;;
		esac
		if [ -f "$dev_root/apps/cli/tests/$target" ]; then
			targets+=("$target")
		else
			missing_next+=("$target")
		fi
	done <"$next_targets_file"
fi
if [ -f "$next_unported_file" ]; then
	while IFS= read -r target; do
		target=${target%$'\r'}
		case "$target" in
		'' | '#'*) continue ;;
		esac
		if [ -f "$dev_root/apps/cli/tests/$target" ]; then
			unported+=("$target")
		else
			missing_next+=("$target")
		fi
	done <"$next_unported_file"
fi
if [ "${#missing_next[@]}" -gt 0 ]; then
	printf 'upstream dsh e2e: next-pin entries not present in this pin (ignored): %s\n' "${missing_next[*]}" >&2
fi

declare -A known
for target in "${targets[@]}" "${unported[@]}"; do
	[ -z "${known[$target]:-}" ] || {
		echo "upstream dsh e2e: duplicate manifest entry: $target" >&2
		exit 2
	}
	known["$target"]=1
done
upstream_count=0
while IFS= read -r candidate; do
	relative=${candidate#"$dev_root/apps/cli/tests/"}
	[ -n "${known[$relative]:-}" ] || {
		echo "upstream dsh e2e: upstream e2e file is not classified in TARGETS or UNPORTED: $relative" >&2
		exit 2
	}
	upstream_count=$((upstream_count + 1))
done < <(find "$dev_root/apps/cli/tests" -name '*.e2e.ts' -print)
expected_count=$((${#targets[@]} + ${#unported[@]}))
if [ "$upstream_count" -ne "$expected_count" ]; then
	echo "upstream dsh e2e: classified $expected_count files but found $upstream_count upstream e2e files" >&2
	exit 2
fi
if [ "${DSH_E2E_MANIFEST_ONLY:-0}" = 1 ]; then
	exit 0
fi

shard=${DSH_E2E_SHARD:-0}
shard_count=${DSH_E2E_SHARD_COUNT:-1}
case "$shard" in '' | *[!0-9]*)
	echo "upstream dsh e2e: invalid DSH_E2E_SHARD: $shard" >&2
	exit 2
	;;
esac
case "$shard_count" in '' | *[!0-9]*)
	echo "upstream dsh e2e: invalid DSH_E2E_SHARD_COUNT: $shard_count" >&2
	exit 2
	;;
esac
if [ "$shard_count" -lt 1 ]; then
	echo "upstream dsh e2e: DSH_E2E_SHARD_COUNT must be >= 1" >&2
	exit 2
fi
if [ "$shard_count" -eq 1 ]; then
	if [ "$shard" != 0 ] && [ "$shard" != 1 ]; then
		echo "upstream dsh e2e: DSH_E2E_SHARD must be 0 or 1 when DSH_E2E_SHARD_COUNT=1" >&2
		exit 2
	fi
fi
if [ "$shard_count" -gt 1 ]; then
	if [ "$shard" -lt 1 ] || [ "$shard" -gt "$shard_count" ]; then
		echo "upstream dsh e2e: DSH_E2E_SHARD must be between 1 and $shard_count" >&2
		exit 2
	fi
	filtered=()
	for index in "${!targets[@]}"; do
		if ((index % shard_count == shard - 1)); then
			filtered+=("${targets[$index]}")
		fi
	done
	targets=("${filtered[@]}")
	if [ "${#targets[@]}" -eq 0 ]; then
		echo "upstream dsh e2e: shard ${shard}/${shard_count} has no targets" >&2
		exit 2
	fi
	echo "upstream dsh e2e: shard ${shard}/${shard_count} selected ${#targets[@]} targets"
fi

mkdir -p "$work/apps/cli/lib" "$work/apps/cli/node_modules/@deepseek-ai" "$work/tmp" "$work/home"
chmod 700 "$work" "$work/tmp" "$work/home"
cp -a "$dev_root/apps/cli/package.json" "$work/apps/cli/package.json"
chmod u+w "$work/apps/cli/package.json"
cp -a "$dev_root/apps/cli/tests" "$work/apps/cli/tests"
# The suite reads the CLI version from ../package.json.  Derive it from the
# executable under test so the expectation follows the HM-installed package.
version=$("$dsh_bin" --version)
case "$version" in
*[!0-9A-Za-z.+-]* | '')
	echo "upstream dsh e2e: could not read dsh --version: $version" >&2
	exit 2
	;;
esac
python3 - "$work/apps/cli/package.json" "$version" <<'PY'
import json
import sys

path, version = sys.argv[1:]
with open(path, encoding="utf-8") as handle:
    package = json.load(handle)
package["version"] = version
package["type"] = "module"
with open(path, "w", encoding="utf-8") as handle:
    json.dump(package, handle)
    handle.write("\n")
PY
chmod -R u+w "$work/apps/cli"

# The suite resolves test dependencies from the CLI workspace view.  Build a
# writable view of the dev output plus the test-support packages that the CLI
# workspace does not depend on at runtime.
for entry in "$dev_root/apps/cli/node_modules"/*; do
	name=$(basename "$entry")
	[ "$name" = "@deepseek-ai" ] && continue
	ln -s "$entry" "$work/apps/cli/node_modules/$name"
done
for entry in "$dev_root/apps/cli/node_modules"/.*; do
	name=$(basename "$entry")
	case "$name" in . | ..) continue ;; esac
	ln -s "$entry" "$work/apps/cli/node_modules/$name"
done
for entry in "$dev_root/apps/cli/node_modules/@deepseek-ai"/*; do
	ln -s "$entry" "$work/apps/cli/node_modules/@deepseek-ai/$(basename "$entry")"
done
for entry in "$dev_root/packages/test-support"/*; do
	[ -f "$entry/package.json" ] || continue
	name=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("name", ""))' "$entry/package.json")
	case "$name" in
	@deepseek-ai/*) ln -sfn "$entry" "$work/apps/cli/node_modules/$name" ;;
	esac
done

ln -s "$dev_root/node_modules" "$work/node_modules"
# Keep the installed package view, but expose the dev tree's test directories
# (fixtures, harnesses) without replacing installed production package files.
python3 - "$dsh_install/packages" "$dev_root/packages" "$work/packages" <<'PY'
import os
import sys

installed, dev, destination = sys.argv[1:]
os.makedirs(destination, exist_ok=True)
for name in os.listdir(installed):
    os.symlink(os.path.join(installed, name), os.path.join(destination, name))


def materialize(path):
    """Turn symlinked package directories along path into writable unions."""
    current = destination
    for component in path.split(os.sep):
        if not component:
            continue
        target = os.path.join(current, component)
        if os.path.islink(target):
            source = os.readlink(target)
            os.unlink(target)
            os.makedirs(target)
            for entry in os.listdir(source):
                os.symlink(os.path.join(source, entry), os.path.join(target, entry))
        elif not os.path.exists(target):
            os.makedirs(target)
        current = target


for root, directories, _files in os.walk(dev):
    if os.path.basename(root) != "tests":
        continue
    relative = os.path.relpath(root, dev)
    if relative.split(os.sep)[0] == "test-support":
        directories[:] = []
        continue
    materialize(os.path.dirname(relative))
    target = os.path.join(destination, relative)
    if os.path.lexists(target):
        continue
    os.symlink(root, target)
    directories[:] = []

test_support = os.path.join(dev, "test-support")
if os.path.isdir(test_support):
    target = os.path.join(destination, "test-support")
    if os.path.lexists(target):
        os.unlink(target)
    os.symlink(test_support, target)
PY
ln -s "$dev_root/scripts" "$work/scripts"
ln -s "$dev_root/docs" "$work/docs"
ln -s "$dev_root/vendor" "$work/vendor"
ln -s "$dev_root/snapshots" "$work/snapshots"
ln -s "$dev_root/apps/cli/src" "$work/apps/cli/src"
ln -s "$dev_root/apps/cli/config" "$work/apps/cli/config"
ln -s "$dev_root/apps/web" "$work/apps/web"
ln -s "$dev_root/vitest.shared.ts" "$work/vitest.shared.ts"
ln -s "$dev_root/tsconfig.base.json" "$work/tsconfig.base.json"
for tsconfig in "$dev_root"/tsconfig*.json; do
	[ "$(basename "$tsconfig")" = "tsconfig.base.json" ] && continue
	ln -s "$tsconfig" "$work/$(basename "$tsconfig")"
done

cat >"$work/test-proxy-setup.ts" <<'EOF'
// Keep ambient proxy settings from changing loopback fixtures and subprocesses.
for (const name of [
  'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY',
  'http_proxy', 'https_proxy', 'all_proxy', 'no_proxy',
  'NODE_USE_ENV_PROXY',
]) {
  delete process.env[name];
}
EOF

cat >"$work/keyless-compat.ts" <<'EOF'
import { chmod, readdir } from 'node:fs/promises'
import { join } from 'node:path'

/** Make a copied skill tree removable after the test. */
export async function makeWritable(root: string): Promise<void> {
  await chmod(root, 0o755)
  for (const entry of await readdir(root, { withFileTypes: true })) {
    const target = join(root, entry.name)
    if (entry.isDirectory()) await makeWritable(target)
    else await chmod(target, 0o644)
  }
}
EOF

# Every target ultimately invokes the published CLI entry.  A fixed shim keeps
# the HM path authoritative even when a test replaces the child environment.
dsh_literal=$(python3 -c 'import json, sys; print(json.dumps(sys.argv[1]))' "$dsh_bin")
cat >"$work/apps/cli/lib/bin.js" <<EOF
#!/usr/bin/env node
import { spawn } from "node:child_process";
import { constants } from "node:os";

const dsh = $dsh_literal;
const ipc = typeof process.send === "function";
const inherited = [];
for (let index = 0; index < process.execArgv.length; index += 1) {
  const arg = process.execArgv[index];
  if (["--import", "--require", "--loader", "--conditions"].includes(arg)) {
    inherited.push(arg);
    const next = process.execArgv[index + 1];
    if (next !== undefined && !next.startsWith("--")) {
      inherited.push(next);
      index += 1;
    }
  } else if (/^--(import|require|loader|conditions)=/.test(arg) || /^(--experimental|--no-)/.test(arg)) {
    inherited.push(arg);
  }
}
const childEnv = { ...process.env };
if (inherited.length > 0) {
  childEnv.NODE_OPTIONS = [childEnv.NODE_OPTIONS, ...inherited].filter(Boolean).join(" ");
}
const child = spawn(dsh, process.argv.slice(2), {
  stdio: ipc ? ["inherit", "inherit", "inherit", "ipc"] : "inherit",
  env: childEnv,
});
if (ipc) {
  process.on("message", (message) => {
    if (child.connected) child.send(message);
  });
  child.on("message", (message) => {
    if (process.connected) process.send(message);
  });
}
for (const signal of ["SIGTERM", "SIGINT", "SIGHUP"]) {
  process.on(signal, () => {
    try {
      child.kill(signal);
    } catch {
      // The child may already have exited.
    }
  });
}
child.on("exit", (code, signal) => {
  if (signal !== null) {
    process.exit(128 + (constants.signals[signal] ?? 0));
  }
  process.exit(code ?? 1);
});
EOF
chmod +x "$work/apps/cli/lib/bin.js"

python3 - "$work/vitest.config.ts" "$work" "${targets[@]}" <<'PY'
import json
import sys

config, work, *targets = sys.argv[1:]
body = """import tsconfigPaths from 'vite-tsconfig-paths';
import { defineConfig } from 'vitest/config';
import { standardDecoratorPlugin, vitestExecArgv } from './vitest.shared.ts';

function upstreamCompatibility() {
  return {
    name: 'dsh-nix-upstream-compatibility',
    enforce: 'pre' as const,
    transform(code: string, id: string) {
      if (!id.endsWith('/apps/cli/tests/profiles/sdk/keyless-smoke.e2e.ts')) return;
      return code
        .replace(
          "import { createServer } from 'node:http'",
          "import { makeWritable } from '__WORK__/keyless-compat.ts';\\nimport { createServer } from 'node:http'",
        )
        .replace(
          "const packagedSkills = join(repoRoot, 'packages/skill/skill-office/assets')",
          "const packagedSkills = join(process.env.DSH_TEST_PACKAGE_ROOT ?? repoRoot, 'packages/skill/skill-office/assets')",
        )
        .replace(
          "if (mode === 'python-only-patched') await cp(packagedSkills, patchedSkills, { recursive: true })",
          "if (mode === 'python-only-patched') { await cp(packagedSkills, patchedSkills, { recursive: true }); await makeWritable(patchedSkills); }",
        );
    },
  };
}

export default defineConfig({
  plugins: [upstreamCompatibility(), tsconfigPaths({ projects: ['./tsconfig.base.json'] }), standardDecoratorPlugin()],
  test: {
    execArgv: vitestExecArgv,
    setupFiles: ['./test-proxy-setup.ts'],
    include: """ + json.dumps(["apps/cli/tests/" + target for target in targets]) + """,
    testTimeout: 180_000,
    hookTimeout: 60_000,
    retry: 0,
    fileParallelism: false,
  },
});
"""
with open(config, "w", encoding="utf-8") as handle:
    handle.write(body.replace("__WORK__", work))
PY

node_dir=$(dirname "$node_bin")
log="$work/vitest.log"
: >"$log"
failed=0
for target in "${targets[@]}"; do
	printf '%s\n' "upstream dsh e2e: running $target" >>"$log"
	if ! env \
		PATH="$node_dir:$dev_root/node_modules/.bin:/usr/bin:/bin" \
		HOME="$work/home" \
		TMPDIR="$work/tmp" \
		DSH_BIN="$dsh_bin" \
		DSH_TEST_PACKAGE_ROOT="$dsh_install" \
		DSH_EXAMPLE_MODE=lib \
		DSH_TELEMETRY_DISABLED=1 \
		NO_COLOR=1 \
		FORCE_COLOR=0 \
		timeout -k 30 600 "$dev_root/node_modules/.bin/vitest" run \
		"apps/cli/tests/$target" --config "$work/vitest.config.ts" --root "$work" >>"$log" 2>&1; then
		failed=1
	fi
done
if ((failed != 0)); then
	cat "$log" >&2
	exit 1
fi

if grep -Eq 'Tests.*[0-9]+ failed|Test Files.*[0-9]+ failed|Failed Suites' "$log"; then
	echo "upstream dsh e2e: suite reported failed tests" >&2
	cat "$log" >&2
	exit 1
fi
echo "upstream dsh e2e: passed (${#targets[@]} target files)"
