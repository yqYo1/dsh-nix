# Upstream built-dsh e2e

This directory contains the `apps/cli/tests/built-bin.e2e.ts` suite adapted
from the dsh tag pinned by this repository (MIT License, Copyright (c) 2026
DeepSeek). The suite is run by `scripts/run-upstream-built-e2e.sh` against the
`dsh` executable installed by Home Manager, not against a source checkout.

The full upstream suite is retained, including `testProfileResolution`; the
runner links the installed package's `packages/` view at the test root so the
built-module assertions resolve against the HM output. The Node shim created by
the runner forwards the suite's built-CLI invocations to the activated
`$HOME/.nix-profile/bin/dsh`. dsh-nix's launcher adds `dsh-builtin-compat`
preload flags, so the profile-resolution assertion receives those expected
flags through `DSH_TEST_LIB_EXEC_ARGV` instead of assuming the upstream plain
Node shape.
