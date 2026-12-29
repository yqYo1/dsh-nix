# Architecture

## Terms

- **Nix derivation**: a build recipe. `dshBuild` and `dsh` are derivations.
- **Nix output**: a named result of a derivation. The `dsh` derivation has
  the `out` and `profileMeta` outputs.
- **store path**: the immutable `/nix/store/...` path of a derivation output.
  "Nix path" is avoided because it is ambiguous with a Nix path literal.
- **input closure**: the transitive set of store paths a derivation needs.
- **binary-cache substitution**: fetching a store path from a binary cache.
- **dsh installation**: the npm installation tree produced by a normal dsh
  install. It is not a synonym for a Nix derivation output.
- **dsh bundle**: dsh's installable plugin unit; an npm package that declares
  `dsh.bundle`.
- **dsh profile**: the package.json manifest and `node_modules` view consumed
  by `dsh --profile`. Bare "profile" means a dsh profile here; Nix profiles
  are not used by this repository.
- **dsh profile template**: a template shipped by dsh and exposed through
  `PROFILE_TEMPLATES`.
- **on-demand dsh bundle**: a dsh bundle that is built from the pinned dsh
  source but is not an installation dependency.
- **npm package / package root**: a directory with a `package.json`; the
  package root is that directory, not its Nix store path.
- **node_modules layout / pnpm virtual store**: the npm/pnpm resolution
  layout under a dsh installation or dsh profile.
- **npm production dependency closure**: the runtime dependency set of the
  dsh CLI, without devDependencies or test-only packages.

## Check ownership and flake partitions

The root flake is the only check entry point. `flake-parts` evaluates a
`tests` partition, and the partition supplies the root `checks` output, so a
single `nix flake check` runs production checks and test/profile/Home Manager
checks. Production checks are root-owned in `checks/root.nix`; test checks are
shared through `tests/check-set.nix` so the partition and the standalone
`tests/` flake use the same assembly. The partition uses `extraInputs`:
`nixpkgs` and `treefmt-nix` are root inputs, while the Home Manager revision is
read from `tests/flake.lock` and fetched only for the partition. The root
`flake.lock` does not acquire test-only inputs; consequently, evaluating the
root `nix flake check` test partition requires the Home Manager source to be
available in the store or reachable over the network.

The `tests/` subflake may depend on the parent flake and follow its production
inputs; that is expected. The boundary is consumer-facing: a user evaluating
the root flake must not inherit development or test-only inputs. The tests
subflake owns those inputs and its own lock.

## Nix package layout

`pkgs/dsh.nix` defines three related derivations:

- `dsh-build` is the build-time derivation. Its `out` output installs the
  pnpm development closure, builds the workspace with TypeScript and
  node-gyp, and contains the full built tree for tests. It is not a dsh
  profile input.
- `dsh-runtime-src` copies only the built apps, packages and metadata needed
  by the `dsh` derivation. It drops workspace `devDependencies` entries that
  point at intentionally absent test-only packages from the copied manifests
  and lockfile importers, keeping present workspace links and peer metadata
  intact. This keeps pnpm's frozen-lockfile workspace-link validation valid
  without adding test-only packages to the runtime closure.
- `dsh` is the runtime derivation. Its `out` output installs the npm
  production dependency closure; its `profileMeta` output contains the
  small dsh profile-template metadata. The runtime wrapper and
  installation-backed dsh profile composition both use `dsh.out`.

The runtime wrapper uses Node and prefixes a private pnpm 11 for `dsh plugin`
child processes. When the patched addon is present, the wrapper invokes Node
directly; when it is absent, the wrapper adds `--expose-internals` and the
compat preload. The `profileMeta` generation always uses the compat preload.
The pnpm-deps fixed-output derivation uses the locked channel's `fetchPnpmDeps`
implementation; a nixpkgs update can change that implementation and therefore
requires revalidating the FOD hash.

## On-demand bundle packages

An **on-demand dsh bundle package** is a separate Nix derivation for a dsh
bundle that is not part of the normal dsh installation. It contains the bundle's
npm package root and its external provider packages, and references core dsh
packages through `dsh.out` rather than copying them. The dsh profile builder
accepts the selected bundle package paths explicitly; core `dsh.out` does not
contain those bundle roots or provider binaries.

## dsh profiles and bundles

A **dsh bundle** is an npm package directory with `package.json` and the patch
file declared by `dsh.bundle.patch`; dsh-nix imports it rather than
transcribing its rows. A **dsh profile** is an immutable package.json manifest
plus a `node_modules` view consumed by `dsh --profile`. Cordis remains dsh's
runtime. Nix-provided npm packages are recorded by logical name in the dsh
profile manifest (`*`); the resolved package is carried only by the dsh
profile's `node_modules` symlinks, so rebuilding a plugin does not rewrite the
manifest with a machine-local store path. Profile package-manager operations
remain outside the declarative boundary: the generated `dependencies` values
are logical markers, not pnpm lockfile specs.

## Home Manager module

The immutable profile in the store supplies package composition and a baseline
for the writable profile in `~/.dsh/profiles/<name>`. The stamp identifies the
last baseline, not a guarantee that the local copy is pristine. On refresh,
activation compares that baseline, the local profile and the next artifact.
The profile patch is shared with the DSH settings editor; the generated root
`cordis.yml` can also change on boot. Application-owned files outside the profile
(e.g. credentials, session logs, attachments and workspace records) are not
inputs to the comparison or staged replacement.

The optional declarative machine patch and default telemetry opt-out share
one Home Manager link, `~/.dsh/cordis.patch.yml`. This layer follows the
writable profile, so updating the policy does not require resetting any local
preference or changing the installed executable. DSH's environment opt-out
alone does not cover the two extensions on ordinary inference requests.

`plugins` and `extraPlugins` accept official dsh bundle names, Nix packages,
Nix path literals, and local plugin paths in one ordered list. Non-official
plugins must be supplied as Nix packages or path literals. A dsh profile with
`extends` starts from a shipped dsh profile template and appends entries; a
dsh profile with `plugins` is fully custom. `templates` installs the shipped
dsh profile templates themselves.

## Node builtin compatibility

On the Nix Node 22/24 closures, the bundled `node-addon-require-builtin`
backend cannot load the internal loader ids used by app-boot. The preload
captures the five real builtin objects through Node's own internals and wraps
the addon's `requireBuiltin` in place. It only falls back when the code is
exactly `Unsupported/no-getter` and the id is one of those five ids; all other
results and errors pass through unchanged. The preload fails loudly before
installing a partial wrapper.
