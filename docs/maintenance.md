# Maintenance scripts

## update-flake-lock.sh

Refreshes every tracked `flake.lock` (the root and `tests` subflake) with
`nix flake update`. It does not edit `flake.nix`; the `dsh` input therefore
stays tag-pinned, and a lock refresh never changes that tag. The scheduled
workflow dispatches CI and build on the generated branch and merges only after
both pass.

## update-dsh.sh

Retargets the root `dsh` flake input to a released `dsh-v*` tag, re-locks the
root and tests subflakes, verifies the locked commit and evaluated package
version, then runs the package build, root/tests flake checks and host Home
Manager E2E.

The script never edits package-owner files (`pkgs/dsh.nix`, `modules/`, `lib/`
or profiles) or `tests/flake.nix`. If the version or pnpm store hash is stale,
it fails closed with a pointer for the package owner. Only `flake.nix`,
`flake.lock` and `tests/flake.lock` may be modified; any other change aborts
the run. Build evidence stays outside the repository.

Usage:

```sh
scripts/update-dsh.sh [--tag TAG] [--pattern 'dsh-v*']
```

It emits `tag`, `sha`, `version` and `changed` KEY=VALUE lines to
`GITHUB_OUTPUT` when that file exists. Exit 0 means updated/already current;
non-zero means a gate failed.

Commits created by automation from this result are unsigned. Automation must
stop before push/PR if signed commits are required; never invent keys or
bypass protection.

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
