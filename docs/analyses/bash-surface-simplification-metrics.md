# Bash surface simplification — before/after metrics (plan Task 5.1)

Date: 2026-12-23. Branch: `feat/bash-surface-simplification`. Machine: Windows + Git Bash
(bash 5.3.20, gawk 5.4.2, jq 1.8.2). Debian (mawk) run still outstanding — no Linux host
in session (standing gap, plan section 11).

All after-column timings are **median of 5 runs** per the benchmark checklist; ranges given.
The before-column suite figures are single-run records from plan section 3 (annotated in the
table). The "before" column uses the plan section 3 baseline where one exists and says so when
it does not; the section 3 baseline was measured 2026-12-22 jq-absent and predates audit
slices 8/10/11, so it is a ballpark, not a controlled comparison.

## Results

| Metric | Before | After (HEAD `62da99d`) | Delta |
|---|---|---|---|
| Hook-surface bash lines (`stack/hooks/*.sh` + `templates/hooks/*.sh.template`) | 842 (branch base `c857b7f`) | 556 | −286 (−34%) |
| `stack/hooks/lib.sh` lines | 341 | 177 | −164 (−48%) |
| Hook count (rendered `.vibe/hooks.toml`; the repo's dogfood `.vibe/hooks.toml` still lists 7 — stale per human decision 2026-12-23) | 7 | 5 | −2 (D6 + D8; D7 kept per Task 4.1(c)) |
| Hook-side JSON implementations | 2 (jq path + awk fallback in lib.sh) | 1 (jq only, ADR-008 D1) | −1 |
| One `Guard-Shell-Command` run, allow payload, median of 5 | 195.7 ms pre-Task-3.1 (range 182.5–204.3, `hook-spawn-reduction-benchmark.md`; same timing primitives, cross-session — see method note); section 3 ballpark ~300 ms (jq-absent era, 10–13 spawns — **not comparable**) | **126 ms** (range 125–133) | −36% vs the pre-3.1 number (cross-session; the drift-controlled interleaved comparison remains 195.7 → 131.2 ms per the Task 3.2 record) |
| Full repo suite wall time, median of 5 | 239 s (single contaminated run) / 185 s (single prior solo record), 117 tests (section 3) | **252.8 s** (range 249.7–262.2), 127 tests | slower in wall seconds — see honest notes |
| Rendered guard suite wall time, median of 5 | 11.7 s (single run), 24 tests (section 3, awk era) | **12.9 s** (range 12.8–13.0), 20 tests | slower despite fewer tests — see honest notes |

Per-file line counts (before → after): `Session-Context.sh` 39 → 42, `lib.sh` 341 → 177,
`Guard-Git-Commit.sh.template` 169 → 160, `Guard-Shell-Command.sh.template` 142 → 127,
`Run-Fast-Checks.sh.template` 28 → 28, `Run-Tests-After-Test-Engineer.sh.template` 22 → 22,
`Validate-Subagent-Spawn.sh.template` 82 → deleted, `Review-Verdict-Notice.sh.template`
19 → deleted. The render engine (`render-templates.sh`) is out of scope for this plan
(rewrite deferred, plan section 6): 906 → 905 lines.

## Method (benchmark-checklist)

- **Hook run**: same timing primitives as `docs/analyses/hook-spawn-reduction-benchmark.md`
  — freshly rendered project (`/tmp/vibe-stack-demo`, default values), rendered
  `.vibe/hooks/Guard-Shell-Command.sh`, allow payload `{"tool_input":{"command":"git status"}}`
  via file redirect, `EPOCHREALTIME` (bash builtin, no spawn) brackets each single run,
  ms conversion outside the timed region, 1 unrecorded warmup + 5 recorded runs. Raw runs:
  126, 128, 133, 126, 125 ms. **Drift control: not replicated** — the Task 3.2 record
  interleaved A/B sides within one session; this is a single-side cross-session
  measurement, so cross-session drift is not cancelled. The drift-controlled comparison
  remains that record's 195.7 → 131.2 ms; 126 vs 131.2 ms on byte-identical hook code is
  within the recorded cross-session drift. Correctness spot-checked once (not per timed
  run): the allow payload produces no deny and the deny payload produces exactly one deny,
  so the timed runs do real parse + match work. Phase 4 provably did not touch the measured hook: `git diff 42b26f2..62da99d --
  stack/hooks templates/hooks` shows only the two deleted templates and
  `hooks.toml.template`; `Guard-Shell-Command.sh.template` and `lib.sh` are byte-identical
  to the Task 3.2 post side (131.2 ms median there; the 126 vs 131 ms difference is
  cross-session drift on the same machine, same code).
- **Full suite**: `pwsh -NoProfile -File test/run-tests.ps1` from Git Bash, 5 sequential
  runs, wall time per run via `date +%s%N` outside the suite process. Raw runs (s):
  262.2, 253.8, 250.8, 249.7, 252.8. All runs exit 0, 127 passed / 0 failed.
- **Rendered guard suite**: `bash test/vibe-config.tests.sh` in the fresh render, 5 runs,
  same wall-clock method. Raw runs (s): 12.8, 13.0, 12.8, 12.9, 13.0. All 20/0.
- **Limiter (hook run)**: jq startup ~57 ms + bash startup ~25 ms (Task 3.2 limiter
  probes, same machine) + ~44 ms script work (json_load construction + ERE rule
  matching) ≈ 126 ms. The Task 3.2 record computed ~50 ms script work for the same
  byte-identical code at 131.2 ms; the ~6 ms residual difference is cross-session drift.
  Removing the jq spawn would mean abandoning jq — decided against
  (plan section 12 decision 1).

## Honest notes (what did NOT improve)

1. **Full suite wall time went up, not down** (185 s prior solo → 252.8 s median). Two
   causes, both outside this plan's scope: the suite grew (117 → 127 tests — audit slices
   8/10/11 and this branch added pins, net of the Phase-4 deletions), and every hook run
   the suite executes now spawns jq (~57 ms) where the awk fallback cost ~21 ms — the
   decided D1 tradeoff (strict parsing + one implementation over spawn cost). Test-speed
   work remains the deferred D4/D5 follow-up (plan section 6); this plan simplified the
   hook runtime surface, not suite wall time.
2. **Rendered guard suite got slightly slower despite fewer tests** (11.7 s / 24 tests →
   12.9 s / 20 tests): same jq-vs-awk per-run cost tradeoff inside the suite's many hook
   invocations.
3. **The 100 ms hook-run target (Checkpoint 3) remains missed**: 126 ms median on this
   machine; limiter decomposition in the Method bullet above (jq + bash startup, both
   irreducible without abandoning jq or bash — decisions 1 and the ADR-002 bash surface).
