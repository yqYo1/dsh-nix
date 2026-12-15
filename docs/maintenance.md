# Maintenance scripts

## update-dsh.sh

Retargets the root `dsh` flake input to a released `dsh-v*` tag and re-locks the
root and tests subflakes. It then updates the package and README version
strings and runs the repository formatter.

The updater deliberately stops after these deterministic changes. It does not
run a package build, pnpm hash discovery, bundle-catalog generation, flake
checks, or host E2E; those belong to the flake checks and the draft pull
request's CI. The release-monitoring workflow opens a draft PR immediately so
the branch and PR workflow exist even when the new release needs follow-up
package work.

The updater owns and may modify exactly these paths: `flake.nix`,
`flake.lock`, `tests/flake.lock`, `pkgs/dsh.nix`,
`lib/official-bundles.json`, and `README.md`. `modules/`, `lib/` other than the
generated catalog, profiles, and `tests/flake.nix` are never edited. Any other
tracked change aborts the run. Build evidence stays outside the repository.

Usage:

```sh
scripts/update-dsh.sh [--tag TAG] [--pattern 'dsh-v*']
```

It emits `tag`, `sha`, `version` and `changed` KEY=VALUE lines to
`GITHUB_OUTPUT` when that file exists. Exit 0 means the automated changes were
prepared or the pin was already current; non-zero means preparation itself
failed.

Verification is performed by the repository's flake checks and CI, not by this
script. Commits created by automation are signed with the repository's CI SSH
key (`DSH_TAG_SIGNING_KEY`); automation fails closed if the key is not
configured.

When a dsh release changes the official bundle catalog, regenerate the JSON and
README section from the built package before completing the update PR:

```sh
node --experimental-strip-types scripts/generate-official-bundles.ts "$(nix path-info .#packages.x86_64-linux.dsh)"
```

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
