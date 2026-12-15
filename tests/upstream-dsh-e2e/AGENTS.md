# Upstream built-dsh e2e

These rules apply to the upstream e2e harness and its classification files.
Current executable subject, coverage, inventory, and network boundary belong in
`../../TESTING.md` and, when present, `../../.agent-notes/operations.md`.

- Do not vendor upstream test source. The runner copies the test tree from the
  pinned dsh development output at run time.
- `TARGETS` and `UNPORTED` are the current-pin classification source of truth.
  `TARGETS_NEXT` and `UNPORTED_NEXT` hold preclassification for a future pin;
  absent entries there are warnings, and entries that appear in the current
  pin join the corresponding current list. Do not duplicate their contents or
  counts here.
- New or renamed upstream `*.e2e.ts` files must be explicitly classified. A
  missing current-pin entry is a hard error, and the runner is fail-closed on
  an unclassified file; do not omit either silently.
- Run each target independently and preserve the complete failure inventory.
  Do not hide a failing target with a test-name filter.
- The current executable subject and test-support exception are documented in
  `TESTING.md`; read that file before changing the runner or classification.
