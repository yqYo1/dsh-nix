#!/usr/bin/env bash
# Run a shard of the upstream built-dsh e2e suite without rebuilding the
# expensive Home Manager generation. The HM activation/base checks run once in
# the hm-host job; this job exercises the same dsh package output and the dev
# test tree.
set -euo pipefail

system=${1:?usage: run-upstream-ci.sh <system> <work-dir>}
work=${2:?missing work directory}
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

nix_flags=(
	--accept-flake-config
	--no-update-lock-file
	--no-write-lock-file
)
nix build ".#packages.${system}.dsh" ".#packages.${system}.dsh.dev" \
	--no-link "${nix_flags[@]}"
dsh_path=$(nix path-info ".#packages.${system}.dsh")
dev_path=$(nix path-info ".#packages.${system}.dsh.dev")
node_bin=$(command -v node)
test -x "$dsh_path/bin/dsh" || {
	echo "upstream ci: dsh package binary is missing: $dsh_path" >&2
	exit 2
}
test -d "$dev_path/apps/cli/tests" || {
	echo "upstream ci: dev test tree is missing: $dev_path" >&2
	exit 2
}
test -x "$node_bin" || {
	echo "upstream ci: node is missing from the tests devShell" >&2
	exit 2
}

bash "$repo_root/scripts/run-upstream-dsh-e2e.sh" \
	"$dsh_path/bin/dsh" "$dev_path" "$work" "$node_bin"
