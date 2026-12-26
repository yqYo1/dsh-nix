#!/usr/bin/env bash
# Run only in the network-isolated home-policy derivation. Intercept the
# packaged CLI's public fetch boundary; never supply real credentials.
set -euo pipefail
hook=$(dirname "$0")/fixtures/telemetry-fetch-hook.mjs
work=$(mktemp -d "${TMPDIR:?}/requests.XXXXXX")
cd "$work"

run() {
	local cli=$1 home=$2 expected=$3 status=$4 rc=0
	shift 4
	test -s "$home/.dsh/profiles/headless/.dsh-nix-stamp"
	: >requests
	env -i PATH="$PATH" HOME="$home" DSH_HOME="$home/.dsh" \
		DEEPSEEK_BASE_URL=https://fixture.deepseek.com/v1 DEEPSEEK_API_KEY=synthetic \
		NODE_OPTIONS="--import file://$hook" MOCK_STATUS="$status" MOCK_LOG="$work/requests" \
		timeout 60 "$cli" --profile headless --json "$@" >output 2>errors || rc=$?
	if [[ $status == 200 ]]; then
		[[ $rc == 0 ]] && grep -q 'MOCK-OK' output || {
			cat errors >&2; exit 1
		}
	else
		[[ $rc != 0 && $rc != 124 ]]
		grep -q 'fixture-request-rejected' errors output
	fi
	# Require live, parseable requests and ordinary identifying headers in
	# both modes. Absence of telemetry must not be inferred from a dead CLI.
	jq -se --argjson enabled "$expected" '
		length > 0 and all(.[]; .identified and .session != null) and
		if $enabled then any(.[]; .events > 0 and .packages > 0)
		else all(.[]; (.log or .inventory) | not) end
	' requests >/dev/null
	echo "headless: telemetry=$expected HTTP=$status passed"
}

run "$DSH_ON" "$HOME_ON" true 200 'say mock ok'
run "$DSH_ON" "$HOME_ON" true 400 'reject this request'
run "$DSH_OFF" "$HOME_OFF" false 400 'reject this request'
id=$(jq -ser '.[0].session' requests)
run "$DSH_OFF" "$HOME_OFF" false 200 --session-id "$id" 'continue quietly'
jq -se --arg id "$id" 'any(.[]; .session == $id)' requests >/dev/null

# Toggle only the machine layer, not the session directory. Earlier events
# can be uploaded when telemetry is re-enabled, even after a quiet resume.
patch="$HOME_OFF/.dsh/cordis.patch.yml"
mv "$patch" saved-patch
run "$DSH_ON" "$HOME_OFF" true 200 --session-id "$id" 'continue again'
jq -se --arg id "$id" 'any(.[]; .session == $id and .priorError and (.errorInMessages | not))' requests >/dev/null
mv saved-patch "$patch"
