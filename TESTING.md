# Testing dsh-nix

The root flake is the single check entry point. It uses a flake-parts
`tests` partition, so `nix flake check` runs both the production checks
(`treefmt`, `version-consistency`) and the test/profile/Home Manager checks.
The production checks are defined in the root-owned `checks/root.nix`; the
test checks are shared by the partition and the standalone tests flake via
`tests/check-set.nix`. Test-only dependencies are recorded in
`tests/flake.lock`; the root `flake.lock` does not contain them. CI still
evaluates and builds the standalone `tests/` flake outputs as a compatibility
gate.

## Commands

```sh
# Formatting, version consistency, profile/bundle/module checks, and the
# pinned Home Manager harness.
nix flake check

# Real Home Manager activation regression (three generations).
tests/hm-activation-contract.sh

# Host-level Home Manager E2E (real activation, profile install, dsh boot and
# the upstream built-dsh e2e suite).
nix develop ./tests -c bash scripts/hm-e2e.sh

# CI split: the HM activation/base checks run once in `hm-host` with
# DSH_HM_E2E_SKIP_UPSTREAM=1; the upstream suite runs in four independent
# shards via DSH_E2E_SHARD and DSH_E2E_SHARD_COUNT, using
# scripts/run-upstream-ci.sh.
```

Local flake checks read Git-tracked files only. `scripts/test.sh` rejects
untracked, non-ignored files before running the root flake check and the
negative-profile checks.

## Test files

- `tests/checks.nix` — profile composition, separate on-demand bundle packages, bundle resolution, official
  catalog, boot checks and the runtime-artifact cleanliness guard.
- `tests/hm-real.nix` — real `lib.homeManagerConfiguration` evaluation and
  activation across multiple generations, including local settings, refusal
  and orphan cleanup; run by `tests/hm-activation-contract.sh`.
- `tests/home-policy.nix` — the `home-policy` check exercises the packaged CLI
  against isolated Home Manager profiles. It inspects effective Web and headless
  configuration, intercepts inference requests for both switch positions without
  network access and exercises patch reconciliation on a CLI-written profile.
- `tests/hm-host.nix` — host fixture for `scripts/hm-e2e.sh`; real packaged
  dsh, real Home Manager and the host Nix CLI.
- `tests/profile-regression.nix` — offline dsh profile derivation composition,
  patch projection, ordering and duplicate-name failures.
- `tests/plugin-roots.nix` — production plugin-root and patch selection.
- `tests/user-npm.nix` — raw `buildNpmPackage` plugin roots and closure.
- `tests/home-module.nix` — module evaluation, template/profile separation
  and activation-script structure.
- `tests/boot-checker.nix` and `tests/boot-checker-wiring.mjs` — checker
  contract wiring; separate from real-package boot checks.

`boot-checker-wiring.mjs` installs only the public `runProfile()` entrypoint
and launch-environment snapshot, then verifies argument forwarding, disposal,
and failure propagation. The checker no longer mocks or imports the private
`app-boot` compose/boot sequence; real-package boot remains covered by the
profile checks above. The real headless runner path is covered by the separate
`profile-runner-no-network` and `profile-runner-success` checks in
`tests/checks.nix`; the latter uses a loopback Messages/SSE mock and asserts
`MOCK-OK` plus exit 0.

- `tests/test-flake-contract.nix` — the root/tests flake separation contract.

## Upstream built-dsh e2e

`scripts/hm-e2e.sh` runs the upstream `apps/cli/tests` files selected by
`tests/upstream-dsh-e2e/TARGETS` against the `dsh` executable installed by
Home Manager in a local run. The test tree is copied from the pinned dsh dev
output at run time; no test source is vendored in this repository. Content
changes in already-listed files are followed automatically, but a new or
renamed upstream `*.e2e.ts` file fails until it is classified in `TARGETS` or
`UNPORTED`. Test-only dependencies, fixtures, and test-support packages come
from the dsh dev output; the installed package view is used for the local CLI
under test. A Node shim at the suite's expected `apps/cli/lib/bin.js` path
forwards each invocation to the activated `dsh`. The run realises the full
dev/test closure (roughly 2.5 GiB) and is therefore heavier than the other host
checks.

In CI, `hm-host` runs this script with `DSH_HM_E2E_SKIP_UPSTREAM=1`; the four
`hm-e2e-shard` jobs use `scripts/run-upstream-ci.sh` with the production
`.#packages.<system>.dsh` executable and the dev test tree. The production
package is the e2e subject in CI; HM activation is covered separately by
`hm-host`. The shard jobs do not rebuild the HM generation.

## Evidence contracts

- `scripts/check-negative.sh` matches stable diagnostic signatures
  (`duplicate bundle`, `packageNames must be unique`, and missing-package
  messages). Treat an intentional diagnostic wording change as a contract
  update and adjust the expected signatures in the same change.
- The HM and shard upload steps retain only text and log files
  (`*.txt`, `*.log`, and `vitest.log`). The full generation/profile tree is
  intentionally not uploaded because pnpm symlink loops make artifact
  traversal fail; use the local artifact directory for a full tree.
