# AGENTS.md

## Scope

This repository packages DeepSeek Harness (`dsh`) with Nix and provides the
Home Manager module, profile builder, bundle packages, tests, and release
automation. Public usage, supported platforms, and user-facing behavior belong
in `README.md`; architecture and terminology belong in `docs/architecture.md`;
test procedures and the upstream-suite boundary belong in `TESTING.md`.

This file contains long-lived operating rules only. Do not put current
versions, current defects, problem inventories, test counts, required-check
snapshots, or other values that change as work progresses here.

## Verification

Run the narrowest relevant check first, then the repository gates:

```sh
nix fmt
nix flake check
bash scripts/test.sh
```

Current check names, FOD details, and the heavier host Home Manager E2E
commands are maintained in `TESTING.md` and, when present,
`.agent-notes/operations.md`. Do not copy their changing values into this file.

Do not claim a test passed from a cached derivation alone. Fixed-output
derivations must be verified with substituters disabled through the
repository's FOD gate. Treat test-only generated output as local: use a
gitignored repository path or `$TMPDIR`; do not create it in `$HOME` or outside
the repository. Report exact commands, failures, and evidence; do not substitute
a plausible result for an execution that did not happen.

Upstream built-dsh e2e has directory-specific rules in
`tests/upstream-dsh-e2e/AGENTS.md`. Read that file before changing the runner,
`TARGETS`, or `UNPORTED`.

## Git and review workflow

- The ghq root stays on the default branch; all work happens in a `.worktree/`
  branch. The repository's `git-workflow` skill is an optional convenience; the
  rules below are authoritative.
- Use signed commits. Do not override the repository identity.
- Open a pull request for changes; never push directly to `main`.
- Required CI checks must pass and must not be bypassed. Do not use `--admin`,
  raw merge APIs, or ruleset weakening.
- The configured merge method is squash; keep the PR title as the commit
  subject and leave the merge body empty unless the user asks otherwise.
- Do not merge without the user's merge instruction unless the task explicitly
  authorizes automatic merging.
- After a PR merge, synchronize the default branch and remove the merged local
  worktree and branch.

## CI and release automation

- The repository ruleset defines the required checks. Do not duplicate the
  current check list here; the workflow files and, when present,
  `.agent-notes/operations.md` hold the local snapshot.
- No workflow may bypass required checks, required signatures, or branch
  protection. Approval of an `action_required` run is a queue operation, not a
  bypass.
- Automation that is explicitly designed to merge may do so only after its
  defined checks pass. Other automation, including the dsh release updater,
  stops at a Draft PR or a review gate.
- Advance the `dsh` pin through every supported upstream RC in order. Alpha
  tags are ignored, but every `dsh-v*-rc.*` tag between the current pin and
  the newest available RC needs its own CI-created `update-dsh.yml` PR, merged
  before the next RC is targeted, so the post-merge tag workflow creates each
  `dsh-<version>` tag. Dispatch `update-dsh.yml` only for the immediate next
  RC; never pass a newer `dsh_tag` that skips an intermediate RC.
- Treat `flake.lock` as CI-owned for input updates. Do not run `nix flake update` or otherwise manually refresh existing locked inputs as a normal workflow: `update-flake-lock.yml` owns every root flake input except `dsh` (currently `nixpkgs`, `systems`, `treefmt-nix`, and `flake-parts`), and `update-dsh.yml` owns `dsh` plus the tests lock re-sync. Adding a new input may add only that input's lock entry; do not refresh unrelated existing inputs. Rebasing onto main and resolving lock conflicts by taking main's current lock side are normal git workflow, not manual lock updates; preserve CI-owned lock updates when rebasing. If an input cannot be updated by CI, record the gap in `.agent-notes/problems.md` rather than hand-editing unrelated entries.
- Before merging any PR, rebase it onto the current base branch, resolve conflicts without reverting CI-owned updates, and verify the rebased head and required checks. Do not merge a branch that is behind the base.
- Keep authorization boundaries in the workflow: do not add `--admin`, raw
  merge APIs, direct `main` pushes, or ruleset weakening.
- Current workflow behavior and post-merge limitations belong in the workflow
  files and, when present, `.agent-notes/operations.md`, not in this file.

## Public documentation

User-facing behavior belongs in `README.md`; architecture and terminology in
`docs/architecture.md`; tests and the upstream-suite boundary in `TESTING.md`.
Do not put administrator-only or internal audit material in the public docs.

## Working notes (optional)

If the gitignored `.agent-notes/` directory exists, its fixed destinations are:

- `.agent-notes/problems.md` — active defects, missing capabilities,
  regressions, test gaps, documentation mismatches, and automation gaps.
- `.agent-notes/constraints.md` — permanent boundaries that cannot be removed
  within the current requirements.
- `.agent-notes/design-decisions.md` — confirmed design choices.
- `.agent-notes/operations.md` — transient runbook: current baseline,
  versions, supported test platforms, commands, check names, test inventory,
  and automation behavior.
- `.agent-notes/todo.md` — pointer only; it is not a second backlog.

Record defects in `problems.md` at discovery time. Record permanent boundaries
in `constraints.md`; do not schedule them as fixes unless the requirement
changes. Record confirmed design choices in `design-decisions.md`. Keep these
notes active-only: update the baseline when it changes, include impact, evidence,
and next action for problems, and remove an entry when resolved. Do not append
incident history. For the current problem list, also check GitHub issues.
Before planning test, CI, or release work, read `TESTING.md` and, when present,
`problems.md` and `operations.md`. If `.agent-notes/` is absent, use the tracked
documentation and GitHub issues; do not block on the missing local notes.

These notes are a local convenience, not a required dependency for a fresh
clone or an external agent. If `.agent-notes/` is absent, use `TESTING.md`,
`docs/`, GitHub issues, and the workflow files; do not block work on the missing
notes.
