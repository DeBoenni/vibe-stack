# Plan: test-suite performance round 2 — parallel guard suite + parallel runner

> **Status: draft (proposed 2026-12-24), awaiting human scope decision (section 8).**
> Branch `feat/test-suite-performance` (base: local `dev` @ `cde2c8c`), worktree
> `~/.vibe/worktrees/vibe-stack-08bec661d6a3/test-suite-performance`.
> Supersedes the performance chapter of
> `docs/analyses/test-suite-performance-fix-branch.md` (2026-12-21, branch
> `fix/bash-surface-audit-findings` @ `013394e`); round 1 (`../plan.md`, executed
> 2026-12-21) took the suite 326 s → 33 s at 34 tests by eliminating engine spawns.
> This round attacks what grew back as the suite went 34 → 127 tests.

## 1. Goal

Remove the two waits that dominate agent workflows on Windows + Git Bash:

1. **Per-edit wait.** The `run-fast-checks` post_tool hook runs
   `bash test/vibe-config.tests.sh` after *every* `write_file`/`edit`:
   **6.8 s per edit** (measured, section 2).
2. **Per-review-round wait.** The `run-tests-after-test-engineer` post_agent hook
   runs the full suite (`pwsh -NoProfile -File test/run-tests.ps1`) after every
   test-engineer turn: **175–208 s**. Agents also run it manually after changes.

Targets (to be confirmed against a median-of-5 re-baseline in Phase 0):

| Metric | Today | Target |
|---|---|---|
| Per-edit fast check (repo guard suite) | 6.8 s | < 3 s |
| Full suite (127 tests) | 175–208 s | < 60 s |

## 2. Baseline (measured 2026-12-24, Windows + Git Bash)

Machine context: bash 5.3.20, gawk 5.4.2, jq 1.8.2 (WinGet link), pwsh 7.7.1.
All numbers single-run unless noted; a concurrent session was active in the main
checkout during the re-baseline, so Phase 0 re-measures with medians of 5
(`benchmark-checklist`).

| Measurement | Value | Where measured |
|---|---|---|
| Full suite, 127 tests | **175 s**, 125 pass / 2 fail | `feat/bash-surface-simplification` @ `8eaed7c` (ancestor of `dev`; the 2 failures — a worktree CRLF pin and a manifest sha mismatch — were fixed by dev's `.gitattributes` LF fix `e0bbfaa` plus a clean checkout) |
| Full suite, 127 tests | **208 s**, 127/127 pass | `dev` @ `cde2c8c`, fresh worktree (this branch's base) |
| Full engine render (136 files) | 1.8 s | both |
| Reduced 3-file render (mini map) | **1.18 s** | both — fixed startup dominates |
| One hook invocation (bash + lib.sh + jq) | 300–360 ms | both |
| Repo guard suite `test/vibe-config.tests.sh` | 6.8 s (3 runs: 6.84/6.89/6.84) | main checkout |
| Spawns: bash / jq / git / awk / grep | 15–26 / 68 / 30 / 22 / 41 ms | both |

Per-test stopwatch (instrumented runner, since removed) at `8eaed7c`:

- Top 3 tests = **35 s (20%)**: L-7 default render 12.7 s, DENY_PUSH_SAMPLES
  master 12.3 s, L-7 empty DENY_SHELL_SAMPLES 10.0 s — each is a full render +
  `git init` + running the *entire* rendered guard suite end-to-end.
- Top 25 tests ≈ 104 s (60%); the remaining 102 tests ≈ 70 s (avg 0.7 s) — a
  long, highly parallelizable tail.

## 3. Findings — where the time goes

1. **~100 s (57%) of the suite is pure rendering.** `test/templates.tests.ps1`
   invokes the engine **77 times** (18 full-map @ 1.8 s + ~59 reduced @ 1.18 s).
   The mini/reduced-map optimization from the audit slices is exhausted: a 3-file
   render costs 1.18 s vs 1.8 s for 136 files because the engine's *fixed
   startup* dominates. The engine is already internally spawn-optimized (one
   `sha256sum` call, one batched awk, tar staged write — round 1); a timestamped
   trace shows the fixed cost is dozens of small spawns with no single hotspot.
2. **Hook invocations cost 300–360 ms each** (bash startup + `lib.sh` + one jq
   call + rule evaluation), and everything that checks hook behavior pays this
   per sample, per scenario, per test. The repo guard suite's 6.8 s is ~10
   sequential hook invocations plus a temp git repo setup (~0.8 s).
3. **The three end-to-end whales (35 s)** each re-render and re-run the whole
   rendered guard suite for three *different* values configurations
   (default / `DEFAULT_BRANCH=master` / empty `DENY_SHELL_SAMPLES`) — they
   cannot share one run, but each run itself is sequential where it could be
   parallel.
4. **Bash spawns alone are cheap** (15–26 ms); the cost is cumulative spawns
   per operation, which is why "the bash process speeds" feel like the floor
   but are not actually the floor — parallelism multiplies through them.
5. **The waits are hook-driven, not only suite-driven**: the per-edit 6.8 s and
   the per-turn 175–208 s come from `.vibe/hooks.toml` wiring, so speeding up
   the suite alone does not fix the per-edit wait.

## 4. Options considered

| # | Option | Estimated win | Risk | Verdict |
|---|---|---|---|---|
| A | Parallelize the sample hook invocations inside the rendered guard-suite template (`templates/tests/vibe-config.tests.sh.template`): background jobs + `wait`, results via temp files | Guard suite 6.8 s → ~2–3 s; also speeds the 3 whales and every rendered project's suite | `templates/` change; must preserve output shape, fail counting, exit codes; golden-diff verified | **Phase 1** |
| B | Parallelize the pwsh runner (`Start-ThreadJob` over test cases, registration mode + ordered aggregation) | Suite 175–208 s → est. 30–60 s (whale floor ~13 s, tail parallelizes) | Refactor of runner + `templates.tests.ps1` shared state (see Risks); flakiness detection needed | **Phase 2** |
| C | Render cache keyed by (map + values + engine) content hash, pristine copy-on-use | Est. 40–60 s (77 renders → ~30 unique; the default full render is produced identically at least twice) | Tests mutate rendered trees (`git init`, staging) — cache must stay pristine | **Phase 3 (optional)** |
| D | Batch k hook invocations per test into one bash driver process | Would cut spawn count per test | Blocked by the hook contract (one payload per process); changing it is an ADR-level design change | Rejected for this round |
| E | Per-edit check runs structural checks only, full suite on demand | Per-edit wait → ~1 s | Weakens a check; `CONSTRAINTS.md` forbids without human decision | Rejected unless the human decides otherwise (section 8) |
| F | Group tests to share one render | Limited: most tests need distinct values | — | Folded into C (cache covers identical inputs) |

## 5. Phases

Each phase: failing-first test (red-green-refactor per `test-driven-development`),
before/after medians of 5 per `benchmark-checklist`, and the Definition of Done
(`.vibe/references/definition-of-done.md`). No phase weakens any existing check.

**Phase 0 — re-baseline + permanent opt-in timing.**
Add a `-Timing` switch to `test/run-tests.ps1` (per-test stopwatch, top-N
summary at end; default output unchanged so hook-emitted transcripts stay
stable). Re-baseline the suite and the guard suite as medians of 5 on this
branch's base. Deliverable: the numbers section 2 turns into medians.

**Phase 1 — parallel guard-suite template (option A).**
In `templates/tests/vibe-config.tests.sh.template`, run the Part-2 sample hook
invocations (currently a sequential `while read` loop spawning `bash $hook` per
sample) as background jobs writing one result file per sample, `wait`, then
assert from the collected results. Preserve exactly: PASS/FAIL line shape,
pass/fail counts, exit codes, `set -u` behavior, fail-open semantics, and the
L-7 empty-list guards (the red pins — empty `DENY_SHELL_SAMPLES` must still
fail the rendered suite). Verify with a golden diff of full suite output
pre/post change (identical PASS lines), `bash -n`, the repo guard tests, and
the L-7/L-8 render tests in `test/templates.tests.ps1`. Note: the dogfooded
`.vibe/` refresh in the main checkout is human-initiated (per the
simplification plan record); fresh renders in tests pick the template up
automatically.

**Phase 2 — parallel pwsh runner (option B).**
Registration mode: `Test-Case` records (name, scriptblock, source file) instead
of executing when a runner-level flag is set; the runner then executes the
recorded cases via `Start-ThreadJob -ThrottleLimit N` (default
`[Environment]::ProcessorCount`, cap 8; `-Serial` switch forces the current
sequential behavior and replays failures for flake detection). Each job
re-runs the test file's scope setup (all temp dirs are GUID-unique per
process, so this is safe) and returns (name, outcome, ms); the runner prints
results in original registration order. The ~15 tests that read the shared
`$tmp` full default render (created by the first test) get a lazy per-job
`Ensure-SharedRender` (one extra 1.8 s render per job that needs it) — correctness
first, optimize in Phase 3 if the cache lands.

**Phase 3 (optional) — render cache (option C).**
Content-hash-keyed cache of pristine renders under the temp root; each use
copies from the pristine cache (tests that mutate their tree never touch the
cache). Only if Phase 2 measurements show rendering still dominates.

## 6. Risks and mitigations

- **Parallel interference**: all test temp dirs are GUID-unique; git operations
  run in each test's own temp repo. Mitigation: `-Serial` replay of failures;
  treat any pass-serial/fail-parallel result as a bug to fix, not a flake to
  ignore.
- **Windows AV variance**: single runs vary (175 s vs 208 s measured same day).
  Mitigation: medians of 5 for every before/after claim.
- **Shared `$tmp` dependency** in `test/templates.tests.ps1` (~15 tests read
  the default full render produced by the first test): handled by per-job lazy
  render in Phase 2; must be enumerated explicitly during implementation.
- **Guard-suite template change ships to every rendered project**: golden-output
  diff + the L-7 red pins are the safety net; output shape must stay
  byte-identical.
- **Output determinism**: results aggregated and printed in registration order,
  never in completion order.

## 7. Non-goals

- Hook contract changes (multi-payload hooks, option D).
- Engine rewrite or further engine spawn elimination (round 1 exhausted it;
  the fixed cost is inherent spawn count).
- Weakening or skipping any check (option E) without an explicit human decision.
- Changing what `run-fast-checks` or `run-tests-after-test-engineer` run.

## 8. Open questions for the human

1. **Scope**: Phase 1 only, Phases 1+2, or 1+2+3?
2. May `run-fast-checks` keep running the full guard suite per edit (just
   faster via Phase 1), or should the per-edit command itself change?
3. Parallel throttle default: `[Environment]::ProcessorCount` (cap 8) or a
   fixed lower number for laptop work?
