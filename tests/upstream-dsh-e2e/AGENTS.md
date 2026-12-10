# Upstream built-dsh e2e

These rules apply to the upstream e2e harness and its classification files.
Current executable subject, coverage, inventory, and network boundary belong in
`../../TESTING.md` and, when present, `../../.agent-notes/operations.md`.

- Do not vendor upstream test source. The runner copies the test tree from the
  pinned dsh development output at run time.
- `TARGETS` and `UNPORTED` are the classification source of truth. Do not
  duplicate their contents or counts here.
- New or renamed upstream `*.e2e.ts` files must be explicitly classified. The
  runner is fail-closed on an unclassified file; do not omit it silently.
- Run each target independently and preserve the complete failure inventory.
  Do not hide a failing target with a test-name filter.
- The current executable subject and test-support exception are documented in
  `TESTING.md`; read that file before changing the runner or classification.
