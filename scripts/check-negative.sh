#!/usr/bin/env bash
# Assert that the negative profile fixtures fail for the intended reason.
# A Nix flake check cannot express "this derivation must fail to build", so
# this gate builds the negative outputs and inspects the failure signature.
set -euo pipefail

system=${1:?usage: check-negative.sh <system>}
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"

nix_flags=(
	--accept-flake-config
	--no-update-lock-file
	--no-write-lock-file
)

fail=0
check_failure() {
	local name=$1 expected=$2 log
	log=$(mktemp)
	if nix build "./tests#packages.${system}.${name}" --no-link "${nix_flags[@]}" >"$log" 2>&1; then
		echo "negative-profile: ${name} unexpectedly succeeded" >&2
		cat "$log" >&2
		fail=1
		return
	fi
	if ! grep -Eq "$expected" "$log"; then
		echo "negative-profile: ${name} failed without the expected signature (${expected})" >&2
		cat "$log" >&2
		fail=1
		return
	fi
	echo "negative-profile: ${name} failed as expected"
}

check_failure negative-profile-regression-duplicate 'duplicate bundle|packageNames must be unique'
check_failure negative-user-npm-missing 'no package.json|no installed package'
check_failure negative-user-npm-collision 'duplicate bundle|packageNames must be unique'

if ((fail != 0)); then
	exit 1
fi
