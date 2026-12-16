# Upstream built-dsh e2e targets

`TARGETS` lists the upstream `apps/cli/tests` files that execute the built dsh
CLI. The files are not stored in this repository: `scripts/run-upstream-dsh-e2e.sh`
copies the complete upstream test tree from the pinned dsh dev output and runs
the selected files, one at a time, against the requested dsh executable. CI's
`hm-e2e-shard` jobs pass the production package output
`.#packages.<system>.dsh`; local `scripts/hm-e2e.sh` can pass the
Home-Manager-installed executable instead. Test-only fixtures and test-support
packages come from the dev output; the executable passed on the command line is
authoritative for the CLI itself.

`UNPORTED` records the audited upstream e2e files that do not execute the built
CLI through `apps/cli/lib/bin.js` (source execution, in-process composition,
browser-only surfaces, and fixtures). The runner verifies that every upstream
`*.e2e.ts` file is classified in exactly one of `TARGETS` or `UNPORTED`; a new
or renamed upstream file fails the run until it is explicitly classified.

Every target is run without a test-name filter. The runner continues after a
failing file so the complete failure inventory is available in `vitest.log`,
then exits non-zero if any file failed or timed out. An entry in `TARGETS` or
`UNPORTED` that is absent from the current pinned dev output is a hard error.
Preclassify files for a future pin in `TARGETS_NEXT` or `UNPORTED_NEXT`: those
entries are warnings while absent, and join the corresponding list once they
appear in the pinned tree. Every file present in the pinned tree must still be
classified.
