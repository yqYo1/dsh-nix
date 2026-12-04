# AGENTS.md

## Scope

This repository packages DeepSeek Harness (`dsh`) with Nix and provides the
Home Manager module, profile builder, bundle packages, tests, and release
automation. Public usage, supported platforms, and user-facing behavior belong
in `README.md`; architecture and terminology belong in `docs/architecture.md`.

This file contains long-lived operating rules only. Do not put current
versions, current defects, problem inventories, test counts, required-check
snapshots, or other values that change as work progresses here.

## Working notes and current state

The gitignored `.agent-notes/` directory has fixed destinations:

- `.agent-notes/problems.md` — active defects, missing capabilities,
  regressions, test gaps, documentation mismatches, and automation gaps.
- `.agent-notes/constraints.md` — permanent boundaries that cannot be removed
  within the current requirements.
- `.agent-notes/design-decisions.md` — confirmed design choices.
- `.agent-notes/operations.md` — transient runbook: current baseline,
  versions, supported test platforms, commands, check names, test inventory,
  and automation behavior.
- `.agent-notes/todo.md` — pointer only; it is not a second backlog.

Rules:

- **When a defect or gap is discovered, record it in
  `.agent-notes/problems.md` at discovery time.** Do not leave it only in chat,
  a PR comment, a review, or an unrecorded thought.
- Record permanent boundaries in `.agent-notes/constraints.md`; do not schedule
  them as fixes unless the requirement changes.
- Record confirmed design choices in `.agent-notes/design-decisions.md`.
- Keep these notes active-only. Update the baseline when it changes, include
  impact/evidence/next action for problems, and remove an entry when resolved.
  Do not append incident history.
- For the current problem list, also check GitHub issues. The local
  `problems.md` is the fixed local mirror for unreported or repo-internal gaps.
- Before planning test, CI, or release work, read
  `.agent-notes/operations.md` and the relevant problem entries. Do not copy
  their changing values into this file.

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
  authorizes automatic merging.
- After a PR merge, synchronize the default branch and remove the merged local
  worktree/branch.

## Tests and evidence

- Run the narrowest relevant checks first, then the repository gates. The
  current commands are maintained in `.agent-notes/operations.md` and
  `TESTING.md`.
- Do not claim a test passed from a cached derivation alone. Fixed-output
  derivations must be verified with substituters disabled through the
  repository's FOD gate.
- Treat test-only generated output as local: use a gitignored repository path or
  `$TMPDIR`; do not create it in `$HOME` or outside the repository.
- Report exact commands, failures, and evidence. Do not substitute a plausible
  result for an execution that did not happen.

## Upstream built-dsh e2e

- Do not vendor upstream test source. The runner copies the test tree from the
  pinned dsh development output at run time.
- `tests/upstream-dsh-e2e/TARGETS` and `UNPORTED` are the classification
  source of truth; do not duplicate their contents or counts in this file.
- New or renamed upstream e2e files must be explicitly classified. Do not omit
  them silently; the runner is fail-closed.
- The executable under test is the Home Manager-installed `dsh`. Test-support
  packages and fixtures are an explicit development-output exception.
- Run each target independently and preserve the complete failure inventory;
  do not hide a failing target with a test-name filter.
- The current network boundary and test inventory are recorded in
  `.agent-notes/operations.md`, not assumed to be permanent.

## CI and release automation

- The repository ruleset defines the required checks. Do not duplicate the
  current check list here; see `.agent-notes/operations.md` for the local
  snapshot.
- No workflow may bypass required checks, required signatures, or branch
  protection. Approval of an `action_required` run is a queue operation, not a
  bypass.
- Automation that is explicitly designed to merge may do so only after its
  defined checks pass. Other automation, including the dsh release updater,
  stops at a Draft PR or a review gate.
- Keep authorization boundaries in the workflow: do not add `--admin`, raw
  merge APIs, direct `main` pushes, or ruleset weakening.
- Current workflow behavior and post-merge limitations belong in
  `.agent-notes/operations.md` and the workflow files, not in this file.

## Public documentation

User-facing behavior belongs in `README.md`; architecture and terminology in
`docs/architecture.md`; tests and the upstream-suite boundary in `TESTING.md`.
Do not put administrator-only or internal audit material in the public docs.
