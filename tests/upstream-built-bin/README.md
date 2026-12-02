# Upstream built-dsh e2e

This directory contains the `apps/cli/tests/built-bin.e2e.ts` suite adapted
from the dsh tag pinned by this repository (MIT License, Copyright (c) 2026
DeepSeek). The suite is run by `scripts/run-upstream-built-e2e.sh` against the
`dsh` executable installed by Home Manager, not against a source checkout.

The `testProfileResolution` probe is omitted: it asserts the upstream
source/workspace package layout (including `packages/core/tools/lib`) and is not
an assertion about an HM installation. The Node shim created by the runner
forwards the suite's built-CLI invocations to the activated `$HOME/.nix-profile/bin/dsh`.
