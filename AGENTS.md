# AGENTS.md

## Scope

This repository packages DeepSeek Harness (`dsh`) with Nix and provides the
Home Manager module, profile builder, bundle packages, tests, and release
automation. Supported platforms are `x86_64-linux` and `aarch64-linux`.

Keep this file to stable operating rules. Put procedures in skills, public
usage in `README.md`, architecture in `docs/architecture.md`, and test
commands/coverage in `TESTING.md`.

## Working notes: problems and constraints

Active working notes live in `.agent-notes/`, which is intentionally gitignored.

- **Every defect, missing capability, regression, test gap, documentation
  mismatch, or automation gap discovered during review, CI, or implementation
  must be recorded in `.agent-notes/problems.md` at discovery time.** Do not
  leave it only in chat, a PR comment, or an unrecorded thought.
- Record permanent boundaries in `.agent-notes/constraints.md`; do not schedule
  them as fixes unless the requirement changes.
- Record confirmed design choices in `.agent-notes/design-decisions.md`.
- Keep both documents active-only: update the baseline (`main` revision and
  pinned dsh version), add the evidence and next action when a gap is found,
  and remove or rewrite an entry when it is resolved. Do not append incident
  history.
- A problem entry must state: impact, evidence, and next action. A constraint
  entry must state why it cannot be removed within the current requirements.
- `.agent-notes/todo.md` is not a second backlog; active work points to the
  problem IDs.

Current active gaps are the P1–P8 entries in `.agent-notes/problems.md`.
Review that file before planning test or automation work.

## Git and review workflow

- Use the repository's `git-workflow` skill: the ghq root stays on the default
  branch; all work happens in a `.worktree/` branch.
- Use signed commits. Do not override the repository identity.
- Open a pull request for changes; never push directly to `main`.
- Required CI checks must pass and must not be bypassed. Do not use `--admin`,
  raw merge APIs, or ruleset weakening.
- The configured merge method is squash; keep the PR title as the commit
  subject and leave the merge body empty unless the user asks otherwise.
- Do not merge without the user's merge instruction unless the task explicitly
  authorizes automatic merging (for example the flake-lock automation).
- After a PR merge, synchronize the default branch and remove the merged local
  worktree/branch.

## Tests and evidence

Run the narrowest relevant checks first, then the repository gates:

```sh
nix fmt
nix flake check
nix flake check ./tests
scripts/check-fods.sh x86_64-linux
nix develop ./tests -c bash scripts/hm-e2e.sh
```

- Do not claim a test passed from a cached derivation alone. For FODs, verify
  with substituters disabled; `scripts/check-fods.sh` is the repository gate.
- `scripts/check-fods.sh` covers tracked flake roots, reachable outputs, and
  the requested supported system. It does not cover external flake inputs,
  user-specific Home Manager configurations, unreachable definitions, or new
  systems; record any required extension as a problem.
- Keep test-only generated output under a gitignored repository path such as
  `target/` or `$TMPDIR`; do not create it in `$HOME` or outside the repository.

## Upstream built-dsh e2e boundary

- Test source is not vendored. `scripts/run-upstream-dsh-e2e.sh` copies
  `apps/cli/tests` from the pinned `dshPackage.dev` output at run time.
- `TARGETS` contains the 32 files that execute the built CLI through
  `apps/cli/lib/bin.js`.
- `UNPORTED` contains the 23 audited files that do not execute the built CLI;
  they are not executed by this suite.
- Existing listed-file content changes follow the pinned dev output. New or
  renamed upstream `*.e2e.ts` files fail the runner until classified in
  `TARGETS` or `UNPORTED`; do not silently omit them.
- The executable under test is the Home Manager-installed `dsh`; test-support
  packages and fixtures are an explicit dev-output exception.
- The upstream suite is network-open. It is not a no-network test; proxy
  variables are cleared, but no egress namespace is established.
- Run each target independently and preserve the complete failure inventory;
  do not replace a failing file with a test-name filter.

## CI and release automation

- The required status checks are `root-checks`, `tests-checks`, `hm-e2e`,
  `aarch64-eval`, `aarch64-runtime`, and `dsh_build`.
- `update-dsh.yml` creates a Draft PR only after the FOD gate, build, flake
  checks, and host HM E2E pass. It does not merge, retag, or push to `main`.
- `update-flake-lock.yml` recreates the automation branch from current `main`,
  approves the PR's `pull_request` CI/build runs, waits for the required
  checks, and then auto-merges. Dispatched workflow runs do not attach check
  runs to the PR and are not a substitute for the PR runs.
- `GITHUB_TOKEN`-created PRs start their `pull_request` runs in
  `action_required`; that approval is a queue operation, not a check bypass.
- A token-authenticated auto-merge does not trigger a second push-triggered
  `main` workflow; PR required checks are the merge evidence unless a
  post-merge verification is explicitly dispatched.
- `tag-dsh-version` tags merged `main`; it must not run a bypass merge.

## Public documentation

User-facing behavior belongs in `README.md`; architecture and terminology in
`docs/architecture.md`; tests and the upstream-suite boundary in `TESTING.md`.
Do not put administrator-only or internal audit material in the public docs.
