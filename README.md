# dsh-nix

Build [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (`dsh`) with Nix and manage profiles and Home Manager configuration declaratively.
The DSH source is pinned as a flake input; the current package is `0.3.0-rc.4`.

Supported systems are `x86_64-linux` and `aarch64-linux`. Darwin is not built or tested.

- **`pkgs.dsh`**: the CLI package, built from the pnpm monorepo.
- **profile builder**: composes profiles from bundles, Nix packages, and plugin paths at build time.
- **official plugins (bundles)**: every official bundle — the installable plugin unit in dsh — is usable by profile name: in-box dsh bundles resolve from the dsh installation, and on-demand dsh bundles are provided by separate bundle Nix packages and linked into the profile by name. Official plugin packages that ship without a bundle of their own mount through profile patch rows. For official packages, users package nothing.
- **built-in profile templates**: the shipped templates are installed by default as profiles, can be extended in place, replaced by a same-named user profile, or disabled individually.
- **`programs.dsh`**: the Home Manager module managing profile composition under `~/.dsh`. Its scope is separated from user data such as sessions, settings, and credentials.

## Contents

- [Plugins](#plugins)
- [Usage](#usage)
- [Repository layout](#repository-layout)
- [Architecture](docs/architecture.md)
- [Maintenance](docs/maintenance.md)
- [Testing](TESTING.md)
- [Notes](#notes)

## Plugins

DSH has two units. A **cordis plugin** is a runtime component; every part of the product is one, and patch rows mount plugins. A **bundle** is the installable plugin unit: a package that declares `dsh.bundle`, whose patch file is an ordered layer of rows. `dsh plugin` and the plugin market only act on bundles, and a package without `dsh.bundle` installs as a plain dependency (no layer).

The `plugins` list follows that model: an entry that declares `dsh.bundle` contributes a layer, and a package without it is a dependency that rows can name. Entries are set in `programs.dsh.templates.<name>.extraPlugins` or `programs.dsh.profiles.<name>.plugins`/`extraPlugins` (see [Profiles and templates](#profiles-and-templates)); a plugin that is not an official bundle must be a Nix package or plugin path, and bare package names or pnpm spec strings are rejected.

The following forms are accepted, mixed in declaration order:

- **official bundle**: a name such as `"@deepseek-ai/dsh-base"` — nothing to package (see [Official bundles](#official-bundles)).
- **Nix package**: an out-of-tree derivation such as `pkgs.buildNpmPackage { ... }`; linked into the profile with its built dependency closure intact.
- **Nix path literal**: a prebuilt plugin directory referenced by a Nix path expression, such as `./my-plugin`; required runtime dependencies must be contained in that directory.

### Official bundles

The official installable plugin set is the catalog maintained in `lib/official-bundles.nix`, aligned with upstream `PROFILE_TEMPLATES` + `OPTIONAL_BUNDLES` + `ON_DEMAND_BUNDLES`. Every official bundle is accepted by name; users never package or hash them. Installation bundles are in-box names: they resolve from the `dsh` derivation's `out` output and never enter the dsh profile's dependencies.

- **bundles of the shipped profile templates** (upstream `PROFILE_TEMPLATES`, read through `dsh.profileMeta`):
  - `@deepseek-ai/dsh-base`
  - `@deepseek-ai/dsh-acp-app`
  - `@deepseek-ai/dsh-web-app`
  - `@deepseek-ai/dsh-headless`
  - `@deepseek-ai/dsh-sdk-app`
  - `@deepseek-ai/dsh-sdk-preset`
  - `@deepseek-ai/dsh-sdk-minimal`
  - `@deepseek-ai/dsh-cua-mcp`
    The `cua-mcp` profile template is included in the catalog, but its Computer Use provider targets macOS and Windows; on Linux the profile starts without a provider.
- **optional bundles** (upstream `OPTIONAL_BUNDLES`, shipped switched off):
  - `@deepseek-ai/dsh-timeline`
  - `@deepseek-ai/dsh-office-frame-forwarding-bundle`
  - `@deepseek-ai/dsh-experimental-session-search`
  - `@deepseek-ai/dsh-experimental-ralph-bundle`
  - `@deepseek-ai/dsh-experimental-terminal-bundle`
  - `@deepseek-ai/dsh-experimental-badge-skill-bundle`
  - `@deepseek-ai/dsh-experimental-session-titles-bundle`
  - `@deepseek-ai/dsh-experimental-voice-input-bundle`
  - `@deepseek-ai/dsh-read-aloud-bundle`
  - `@deepseek-ai/dsh-experimental-cot-translation-bundle`
  - `@deepseek-ai/dsh-experimental-auto-review`
  - `@deepseek-ai/dsh-experimental-inspector-profile`
  - `@deepseek-ai/dsh-experimental-liveshare`
  - `@deepseek-ai/dsh-experimental-plugin-market-bundle`
  - `@deepseek-ai/dsh-experimental-tool-worktree`
  - `@deepseek-ai/dsh-experimental-forge-bundle`
  - `@deepseek-ai/dsh-session-auto-resume`
  - `@deepseek-ai/dsh-client-ui-connectors`
  - `@deepseek-ai/dsh-client-ui-exec-host`
- **on-demand official bundles** (not installation dependencies; the pinned dsh source builds each bundle as a separate Nix package and the profile links that package root, provider binaries included — no npm fetch, version pin, lockfile, or store hash is maintained):
  - `@deepseek-ai/dsh-subagent-claude-code`
  - `@deepseek-ai/dsh-subagent-codex`

In-box dsh bundles are npm-installation dependencies, so their names resolve without any dsh profile link.
On-demand bundles are catalog-only (not installation dependencies), so the separately packaged bundle root is linked into the dsh profile when named; without that link dsh would skip the bundle.

```nix
programs.dsh.profiles.research = {
  plugins = [
    "@deepseek-ai/dsh-base"
    "@deepseek-ai/dsh-web-app"
    "@deepseek-ai/dsh-experimental-session-search" # shipped optional bundle
    "@deepseek-ai/dsh-subagent-codex"              # on-demand, linked from the dsh source
  ];
};
```

The official catalog is defined in `lib/official-bundles.nix`; the drift checks compare it with the pinned DSH source. Unsupported bundle names are rejected.

### Out-of-tree plugins (Nix packages and paths)

dsh-nix does not accept pnpm/Git spec strings or compute dependency hashes for you: a plugin that is not an official bundle must be built as a Nix derivation (or provided as a plugin path) and passed in `plugins` or `extraPlugins`.
A `pkgs.buildNpmPackage` derivation is passed directly there; its source, `package-lock.json`, `npmDepsHash`, and build settings are owned by that declaration. The same entry can extend a shipped template (`templates.<name>.extraPlugins`) or be part of a fully custom profile (`profiles.<name>.plugins`).

The example below is a Home Manager configuration. `./my-plugin` is an npm project containing `package.json`, `package-lock.json`, the patch referenced by `dsh.bundle.patch`, and the runtime source.

```nix
{ inputs, pkgs, ... }:
let
  myPlugin = pkgs.buildNpmPackage {
    pname = "my-plugin";
    version = "1.0.0";
    src = ./my-plugin;
    npmDepsHash = pkgs.lib.fakeHash; # replace with the got: value from the first build
    dontNpmBuild = true; # for plugins that need no compilation
  };
in
{
  imports = [ inputs.dsh-nix.homeManagerModules.dsh ];
  programs.dsh = {
    enable = true;
    profiles.custom.plugins = [ "@deepseek-ai/dsh-base" myPlugin ];
  };
}
```

`src` may also be a source input pinned in the user's flake.
Put the real hash reported by the first build's `got:` into `npmDepsHash`, then rebuild the same declaration to confirm success.
For plugins that need compilation, omit `dontNpmBuild` so the required npm build scripts run.

The plugin's effective root is resolved at build time.
If the plugin directory has `package.json` at its top level, that directory is preferred; otherwise the direct package under `lib/node_modules/<name>/package.json` (including scoped packages) is searched.
Zero or multiple candidates fail the build.
The package name is read from the selected `package.json` `name`, not the derivation `pname`.
Set `packageName` on a raw derivation when it is known: without it, duplicate names can only be detected when the profile is built, not during evaluation.
The plugin's `node_modules` is preserved without moving or flattening, so transitive dependencies resolve from the plugin's existing layout.

### Plugin packages without a bundle

Not every official plugin package is a bundle: a cordis plugin such as `@deepseek-ai/dsh-tool-str-replace-editor` ships in `dsh.out` with no `dsh.bundle` of its own, and upstream's own README composes it by row. The profile's `userPatches` layer can insert that row by package name; the name resolves from `dsh.out`, so it needs no Nix packaging either.

Because the package declares no `dsh.bundle`, `dsh plugin` treats it as a plain dependency and activates no layer — the row is the mount point. Use this for plugin packages rather than expecting a layer:

```nix
programs.dsh.templates.web.userPatches = [
  {
    insert = [
      { id = "str-replace-editor"; name = "@deepseek-ai/dsh-tool-str-replace-editor"; }
    ];
  }
];
```

### Composition rules

Each entry that declares `dsh.bundle.patch` contributes a layer.
Bundle declaration order is the layer order.
Scoped packages are linked per package inside their scope directory, so they coexist with Nix-provided plugins in the same scope.
If two entries share a package name, the build fails.

## Usage

### Overlay

```nix
imports = [ inputs.dsh-nix.nixosModules.default ];
# Or add the overlay directly:
nixpkgs.overlays = [ inputs.dsh-nix.overlays.default ];

environment.systemPackages = [ pkgs.dsh ];
```

The Home Manager module defaults to the flake's pinned `packages.<system>.dsh`; an explicitly specified `package` is never replaced or rewrapped.

### Home Manager

```nix
inputs.dsh-nix.url = "github:yqYo1/dsh-nix";
# For the dsh-nix binary cache, omit this follows: it rebuilds dsh against
# your nixpkgs and therefore misses the cached dsh derivation.  Add it only
# when you intentionally want one nixpkgs evaluation for every input.
# inputs.dsh-nix.inputs.nixpkgs.follows = "nixpkgs";

imports = [ inputs.dsh-nix.homeManagerModules.dsh ];

programs.dsh = {
  enable = true;
  # telemetry.enable = true; # opt in to upstream telemetry behavior
  # The shipped templates are installed by default as profiles of the
  # same name, each taking its bundles from the dsh installation; disable one
  # individually.
  templates.acp.enable = false;
  # Add or override only what you name on the web template profile.
  templates.web.extraPlugins = [ "@deepseek-ai/dsh-experimental-session-search" ];
  templates.web.userPatches = [
    {
      insert = [
        { id = "str-replace-editor"; name = "@deepseek-ai/dsh-tool-str-replace-editor"; }
      ];
    }
  ];
  # A user-defined profile that extends a shipped template; this works even
  # while that template profile is disabled.
  profiles.research = {
    extends = "web";
    extraPlugins = [ "@deepseek-ai/dsh-experimental-session-search" ];
  };
  # A fully custom profile: no template; `plugins` is the whole composition.
  # Non-official plugins are Nix packages or paths (see [Out-of-tree plugins](#out-of-tree-plugins-nix-packages-and-paths)).
  profiles.custom = {
    plugins = [ "@deepseek-ai/dsh-base" "@deepseek-ai/dsh-experimental-session-search" ];
    userPatchesFile = ./patches.yml;
  };
  homePatchesFile = ./home-patches.yml;
  # settings = { ... }; # seeds ~/.dsh/settings.yaml only when it does not exist
};
```

#### Profiles and templates

The shipped profile templates (upstream `PROFILE_TEMPLATES`) default to enabled; their bundle list is read from the installed dsh at build time, so it is never maintained here.
`templates.<name>.enable = false` removes an unmodified template profile when `programs.dsh.removeOrphanProfiles = true`; with the default `false`, the profile is retained and reported. Disabling all shipped templates installs no template profiles on a fresh activation.
`templates.<name>.extraPlugins` and `templates.<name>.userPatches` add entries or override only the rows they name. `extraPlugins` accepts the same forms as `plugins`. A bundle already contributed by the template cannot be listed again (the build fails), whether extending it in place or through `extends`; template bundles cannot be removed.
`profiles.<name>` declares a user-defined profile and must set either `plugins` (full custom composition) or `extends = "<template>"` (template bundles and settings with `extraPlugins`/`userPatches` applied on top), not both. For a user profile, `extraPlugins` requires `extends`; `profiles.<name>.enable = false` removes an unmodified user profile when `removeOrphanProfiles = true`, otherwise retains it. `profiles` starts empty; the shipped templates above are the only profiles installed by default.

The template profile and a user profile of the same name are exclusive: `profiles.web` requires `templates.web.enable = false`, otherwise evaluation fails. An `extends` reference does not require the template profile to be enabled, so `profiles.research.extends = "web"` works with `templates.web.enable = false`.

An existing configuration that declared `profiles.web.plugins = [...]` is a fully custom profile and now clashes with the default `templates.web`; set `templates.web.enable = false` to keep it, or move the additions to `templates.web.extraPlugins`/`userPatches`.

Profile names are single path components under `~/.dsh/profiles`. Empty names, `.`, `..`, `node_modules`, names containing a slash, a backslash, or a control character are rejected.
`userPatches` is JSON-serialisable only; use `userPatchesFile` for `!!js` expressions.
The home-level patch (`homePatchesFile`) is applied after each profile's own patch layer.
`dsh --profile <name> --dump-config` prints the effective composition for inspection.

#### Module options

- `programs.dsh.enable` — install the CLI and run profile activation.
- `programs.dsh.telemetry.enable` — allow upstream telemetry behavior (default `false`).
- `programs.dsh.package` — the `dsh` Nix derivation; defaults to `pkgs.dsh` via the overlay or the bundled build. Default dsh profile templates read `dsh.profileMeta`; in-box installation bundles resolve from `dsh.out`; on-demand bundles resolve from their separate bundle packages.
- `programs.dsh.removeOrphanProfiles` — remove unmodified profiles previously managed by the module when they are no longer declared (default `false`; with `false`, they are retained and reported).
- `programs.dsh.templates.<name>` — a shipped template profile: `enable` (default `true`), `extraPlugins`, `userPatches`/`userPatchesFile`.
- `programs.dsh.profiles.<name>` — a user-defined profile: `enable` (default `true`), `extends`, `extraPlugins`, `plugins`, `userPatches`/`userPatchesFile`.
- `programs.dsh.homePatchesFile` — machine-level `cordis.patch.yml`, applied after each profile's patch layer.
- `programs.dsh.settings` — seed-only `settings.yaml` content, written only when the file does not exist.

#### Telemetry

With `programs.dsh.enable = true`, Home Manager disables the session exporter, session-log and plugin-inventory extensions on inference requests, desktop product telemetry and product analytics. This is a machine-level policy: the module appends the five overrides to `homePatchesFile` or creates `~/.dsh/cordis.patch.yml` with only those overrides. It does not edit your profile settings. An existing unmanaged home patch must be moved aside first; migrate only **non-secret** declarations to Nix. Headless profiles lack the two desktop rows, so `--dump-config` can warn about those missing entries.

To opt in, set `programs.dsh.telemetry.enable = true;`, switch and restart DSH. This removes the module's overrides; it does not undo other opt-outs. Remove previous hand-written telemetry overrides if you want the switch to be authoritative. Re-enabling the session-log extension may upload earlier local history when you resume a session.

This is not a network block. Normal inference requests, including their identifiers, still go to the provider. The home patch takes precedence over per-profile settings, but a later `--patch` overlay can override it. Removing the home link also removes this protection. Standalone installations and other `DSH_HOME` directories do not inherit a Home Manager file from this directory.

#### Activation

Activation installs the generated manifest, plugins and dependencies under `~/.dsh/profiles/<name>`. With an unchanged artifact, the profile stays in place. Across updates it carries forward local `cordis.patch.yml` edits, including ordinary UI preferences. If the Nix patch also changed, activation combines independent row edits when safe. It stops rather than discarding an ambiguous edit, an unmanaged profile or a changed package tree.

Stop writers before switching. The module carries local `compatibility.json` grants without widening their version scope. Use Nix for package changes: installing plugins with DSH or migrating a legacy manifest can change the package tree and block its next replacement. If both sides edit the patch, only independent overrides with unique IDs and compatible ordering can be combined. Changes to insertions, conflicting edits to a single row, or ambiguous YAML require manual reconciliation.

On a conflict, back up the affected profile outside `~/.dsh/profiles`, compare the local patch with the old artifact named in `.dsh-nix-stamp`, and reconcile the competing settings before retrying. If the old store path is gone, move the whole profile aside and reapply the local settings after activation. Do not delete just the stamp to force replacement. Retire downstream checks that reject every edited profile patch before using this behavior.

Only unmodified, previously managed profiles are eligible for `removeOrphanProfiles = true`. The module does not replace session logs, credentials, workspaces or attachments. Running an agent requires credentials.

```sh
dsh --profile headless "task"
dsh --profile web # http://127.0.0.1:3080
```

### Building standalone

```sh
nix build --accept-flake-config .#dsh
```

dsh profile composition is managed by the Home Manager module; standalone dsh profile derivations are not a public output.
The `default` package is `dsh`.
Accepting the flake configuration enables the public binary cache `yqyo1.cachix.org`.
The public key for signature verification is pinned in `flake.nix`; downloads need no token.

## Repository layout

For readers working with the code:

- `flake.nix` / `flake.lock` — flake inputs and outputs: the CLI package, overlay, NixOS/Home Manager modules and checks.
- `pkgs/` — the dsh package build, its pnpm-deps fixed-output support and the Node builtin shim.
- `lib/` — profile composition, plugin classification and build-time helpers.
- `modules/home-manager/` — the `programs.dsh` Home Manager module.
- `scripts/` — repository helper commands: the profile checker, host E2E and the dsh updater.
- `tests/` — the dedicated test flake, fixtures and Home Manager harnesses; not needed to use dsh.

## Notes

- `nixpkgs` tracks the `nixos-unstable` channel tarball; `flake.lock` records the resolved channel revision. Use `nix flake update nixpkgs` to advance it. The `deepseek-harness-pnpm-deps` fixed-output derivation uses the locked channel's `fetchPnpmDeps`, so changing nixpkgs may require revalidating that FOD hash. The nixpkgs that builds the package must provide `pnpmConfigHook` and pnpm 11.

## License

MIT
