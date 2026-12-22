# Test-suite performance — `fix/bash-surface-audit-findings` (2026-12-21)

> **Measurement record** — Windows + Git Bash, bash 5.3.20, gawk 5.4.2, jq absent.
> Branch HEAD: `013394e` (slice 6c). Uncommitted: Slice 6c test merge into
> `test/templates.tests.ps1` (~577 lines added, `zzz-slice6c.tests.ps1` deleted).

## Results

| Metric | Value |
|---|---|
| Full suite (`pwsh -NoProfile -File test/run-tests.ps1`) | **185 s**, 117 passed / 0 failed |
| Single full engine render (138 files) | **1.8 s** |
| Test count | 117 (34 at audit baseline + ~83 from audit-fix slices 6a/6b/6c) |

## Context

The engine optimizations from `feat/bash-project-surface` (commits `6ba1082`,
`0fbd7ee` — batched awk render, one-pass hashing, tar staged write, copy-tree
preservation) are ancestors of this branch and remain effective: a single full
render is **1.8 s** (vs 41 s pre-optimization, 26x faster).

The suite total grew from 33 s (34 tests, `feat/bash-project-surface`) to 185 s
(117 tests) because the audit-fix slices added ~83 tests, many of which execute
the rendered guard suite end-to-end. The engine itself has not regressed.

## Slowest tests (per-test stopwatch)

| Test | Time | Why |
|---|---|---|
| L-7 pin: default render passes the rendered guard suite | 13.8 s | Executes rendered `vibe-config.tests.sh` end-to-end |
| DENY_PUSH_SAMPLES … master | 13.4 s | Same — full render + guard suite execution |
| L-7: empty DENY_SHELL_SAMPLES render fails guard suite | 11.7 s | Same — expects non-zero exit from rendered suite |
| L-8: Run-Fast-Checks silent/surfaces/silent | 6.2 s | Renders + executes hook across three scenarios |
| engine exits 2 (no stack root found) | 5.6 s | Windows directory-walk from deep temp path (AV overhead per `[[ -f ]]` check) |
| guard-git-commit denies M-1 push bypasses | 5.0 s | Renders + executes hook against real git index |
| guard-shell denies M-1 force-push bypasses | 4.9 s | Renders + executes hook across multiple bypass vectors |

The dominant cost is now **end-to-end guard-suite execution** (render + run the
rendered `vibe-config.tests.sh`), not engine spawn overhead. Each such test spends
most of its time in the rendered suite's own bash process spawns, which is
inherent to what those tests verify.

## Comparison

| Branch | Tests | Suite time | Engine render |
|---|---|---|---|
| `dev` (pre-optimization) | 34 | ~235–326 s | ~41 s |
| `feat/bash-project-surface` (optimized) | 34 | ~33 s | ~1.6 s |
| `fix/bash-surface-audit-findings` (this branch) | 117 | ~185 s | ~1.8 s |
