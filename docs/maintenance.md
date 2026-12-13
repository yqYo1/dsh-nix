# Maintenance scripts

## update-dsh.sh

Retargets the root `dsh` flake input to a released `dsh-v*` tag and re-locks the
root and tests subflakes. It has two modes:

- The default full-gate mode verifies the locked commit and evaluated package
  version, then runs the package build, root/tests flake checks, and host Home
  Manager E2E.
- `--prepare-only` makes only the deterministic changes: the tag input, both
  locks, the package/README version strings, and formatting. It deliberately
  skips pnpm hash discovery, package builds, bundle-catalog generation, flake
  checks, and host E2E. The release-monitoring workflow uses this mode so a
  draft pull request and working branch are created even when the resulting
  package or tests need follow-up work.

The updater owns and may modify exactly these paths: `flake.nix`,
`flake.lock`, `tests/flake.lock`, `pkgs/dsh.nix`,
`lib/official-bundles.json`, and `README.md`. `modules/`, `lib/` other than the
generated catalog, profiles, and `tests/flake.nix` are never edited. Any other
tracked change aborts the run. Build evidence stays outside the repository.

Usage:

```sh
scripts/update-dsh.sh [--tag TAG] [--pattern 'dsh-v*'] [--prepare-only]
```

It emits `tag`, `sha`, `version` and `changed` KEY=VALUE lines to
`GITHUB_OUTPUT` when that file exists. In `--prepare-only` mode, exit 0 means
the automated changes were prepared or the pin was already current; non-zero
means preparation itself failed. In the default mode, non-zero also means a
gate failed. The release-monitoring workflow intentionally does not wait for
the full gates before opening its Draft PR; CI on that PR reports the remaining
work.

Commits created by automation from this result are signed with the repository's
CI SSH key (`DSH_TAG_SIGNING_KEY`). Automation must fail closed if the key is
not configured; never invent keys or bypass protection.

## check-profile

`scripts/check-profile.ts` calls the installed launcher's public
`runProfile()` entrypoint with the same layered process/project/user
environment, forwards the supplied app arguments, and disposes the returned
tree. A non-zero exit means the profile could not compose or boot, the tree
could not be disposed, or the app requested a non-zero exit. It intentionally does not import
`packages/boot/app-boot` internals or reproduce the launcher's boot sequence;
the installed launcher is the contract being exercised. The check proves boot
and disposal, not that a plugin avoided fire-and-forget work.

Usage: `check-profile <dsh-install> <profile-name> <dsh-home> [args...]`. The compiled entry point is `check-profile.mjs`.
See [TESTING.md](../TESTING.md) for how the checks invoke it.
