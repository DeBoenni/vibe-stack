# Plan: test-suite performance round 2 — tiered checks, process-parallel runner, engine fixed cost

> **Historical record — Phases 0–3 landed 2026-12-24/25; Phase 4 decision 2026-12-25: NOT
> implemented — merge Phases 0–3 as-is (see section 5 Phase 4 entry for rationale).**
> Revision 1 proposed three phases
> (parallel guard suite, parallel runner, render cache). Review of the six research
> paradigms (section 9) adopted paradigms 2, 3 and 4 as the new phase structure
> (section 5); paradigm 6 deferred, 1 and 5 are environment options. Human decisions
> locked in section 8: implement Phases 0–3 on this branch and stop after Phase 3
> for review, then decide on Phase 4; throttle fixed at 4; per-edit check is
> structural-only; floor-guard wiring lands as its own change in Phase 0.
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
   **6.8 s per edit** (up to 16–17 s under machine load — see section 2).
2. **Per-review-round wait.** The `run-tests-after-test-engineer` post_agent hook
   runs the full suite (`pwsh -NoProfile -File test/run-tests.ps1`) after every
   test-engineer turn: **175–212 s**. Agents also run it manually after changes.

Targets (to be confirmed against a median-of-5 re-baseline in Phase 0):

| Metric | Today | Target |
|---|---|---|
| Per-edit fast check (guard suite, structural mode) | 6.8–17 s | < 1 s |
| Full suite (127 tests) | 175–212 s | < 60 s (stretch < 30 s) |

## 2. Baseline (measured 2026-12-24, Windows + Git Bash)

Machine context: bash 5.3.20, gawk 5.4.2, jq 1.8.2 (WinGet link), pwsh 7.7.1.
Single runs vary widely on this machine (a concurrent session was active; the guard
suite measured 6.8 s and 16–17 s on the same day), so **every committed before/after
claim uses medians of 5** (`benchmark-checklist`); Phase 0 re-baselines.

| Measurement | Value | Where measured |
|---|---|---|
| Full suite, 127 tests | **175 s**, 125 pass / 2 fail | `feat/bash-surface-simplification` @ `8eaed7c` (ancestor of `dev`; the 2 failures — a worktree CRLF pin and a manifest sha mismatch — were fixed by dev's `.gitattributes` LF fix `e0bbfaa` plus a clean checkout) |
| Full suite, 127 tests | **208 s / 212 s**, 127/127 pass | `dev` @ `cde2c8c`, fresh worktree (this branch's base), two timed runs |
| Per-test distribution (212 s run) | 36 tests < 0.5 s = **5.7 s total**; 61 tests 0.5–2 s ≈ 67 s; 30 tests ≥ 2 s ≈ **137 s (65%)** | worktree timed run |
| Top 4 tests | L-7 default render 15.7 s, DENY_PUSH_SAMPLES master 14.4 s, slice-8 protected-dir 12.4 s, L-7 empty DENY_SHELL 11.4 s — each a full render + `git init` + the entire rendered guard suite | worktree timed run |
| Full engine render (136 files) | 1.8 s | both |
| Reduced 3-file render (mini map) | **1.18 s** (dry run ≈ full render: 1.17–1.21 s vs 1.30–1.32 s) — write phase is only ~100–150 ms; the rest is fixed validate/parse/startup | both |
| Engine phases (reduced render, phase-timed copy) | parse_inputs **340 ms**, manifest **333 ms**, embedded-awk heredoc writes **171 ms** (19 KB re-written to the work dir on *every* run), render 211 ms, build-op-list + validate ~50 ms | phase probe |
| One hook invocation (bash + lib.sh + jq) | 300–360 ms | both |
| Repo guard suite `test/vibe-config.tests.sh` | 6.8 s (3 runs: 6.84/6.89/6.84); **Part 1 structural only ≈ 0.1 s** — Part 2's ~10 sequential hook spawns are ~98% of it; plus a temp git repo (~0.8 s) | main checkout |
| Spawns: bash / jq / git / awk / grep | 15–26 / 68 / 30 / 22 / 41 ms | both |

## 3. Findings — where the time goes

1. **~100 s (57%) of the suite is pure rendering.** `test/templates.tests.ps1`
   invokes the engine **77 times** (18 full-map @ 1.8 s + ~59 reduced @ 1.18 s).
   The mini/reduced-map optimization is exhausted: a 3-file render costs 1.18 s
   vs 1.8 s for 136 files. The fixed cost is in the **validate/parse path, not the
   write path** (dry run ≈ full render); round 1 optimized the write path only.
   Phase attribution: parse_inputs 340 ms, manifest 333 ms, embedded-awk writes
   171 ms, render 211 ms.
2. **Hook invocations cost 300–360 ms each** (bash startup + `lib.sh` + one jq
   call + rule evaluation), and everything that checks hook behavior pays this
   per sample, per scenario, per test.
3. **The per-edit wait is the guard suite, not the pwsh suite.** The pwsh suite's
   own fast tier (36 tests < 0.5 s) is only 5.7 s total, while the per-edit hook
   runs the guard suite, whose Part 2 (hook samples) is ~98% of its 6.8 s.
   Tiering the pwsh suite per edit would buy nothing; tiering the *guard suite*
   (Part 1 vs Part 2) is the win.
4. **Bash spawns alone are cheap** (15–26 ms); the cost is cumulative spawns per
   operation — parallelism multiplies through them.
5. **The waits are hook-driven, not only suite-driven**: the per-edit 6.8 s and
   the per-turn 175–212 s come from `.vibe/hooks.toml` wiring, so speeding up the
   suite alone does not fix the per-edit wait.
6. **Wiring facts that shape Phase 1**: `FAST_CHECK_COMMAND` and the post_agent
   `TEST_COMMAND` are project-owned values rendered into the dogfooded
   `.vibe/hooks/*.sh` (the template default is a "not configured" stub), so
   retargeting the per-edit/per-turn hooks is a project decision recorded in the
   repo's own config, not a template change. The DoD
   (`.vibe/references/definition-of-done.md`) already requires the full
   `test/run-tests.ps1` before any change counts as done, so making the full suite
   the pre-PR gate defers checks, it does not drop them. CI as an automated gate
   is planned but not landed (go-public Gate 5: ubuntu-latest + pwsh
   `ci.yml`; no `.github/workflows/` exists yet). **Separate finding:**
   `floor-guard.mjs` is referenced only by its own reference doc — no hook
   invokes it today, so tiering does not drop it, but that wiring gap is worth a
   separate fix.

## 4. Options considered

| # | Option | Estimated win | Risk | Verdict (revision 2) |
|---|---|---|---|---|
| A | Parallelize the sample hook invocations inside the rendered guard-suite template (background jobs + `wait`) | Guard suite Part 2 6.8 s → ~2–3 s; lowers the 3 whale tests and pre-PR guard runs | `templates/` change; output shape/exit codes must stay identical; golden-diff verified | **Phase 4 (decision point after Phase 3)** |
| B | Parallelize the pwsh runner | Suite → est. 30–60 s | Thread jobs need a registration-mode refactor and per-job handling of the shared `$tmp` render | **Replaced by B′**: process-level group split (paradigm 3), Phase 2 |
| B′ | Split `templates.tests.ps1` into ~6 self-contained group files + shared `test/helpers.ps1`; runner spawns one `pwsh` process per group file in parallel | Suite 175–212 s → est. 45–60 s (floor = whale group 41.5 s; ~20 s after Phase 4) | Mechanical split of a 3247-line file; group maintenance | **Phase 2** |
| C | Render cache keyed by (map + values + engine) hash, pristine copy-on-use | Est. 40–60 s | Tests mutate rendered trees; cache must stay pristine | **Deferred** — Phase 3 (engine fixed cost) gets most of the win more safely |
| D | Batch k hook invocations per test into one bash driver | Would cut spawn count per test | Blocked by the hook contract (one payload per process); ADR-level change | Rejected |
| E | Per-edit check runs only the fast tier; full suite becomes the pre-PR/merge gate | Per-edit 6.8–17 s → < 1 s | Not a weakened check — DoD still requires the full suite before done; hook wiring is a human decision | **Adopted as Phase 1** (paradigm 2: guard-suite `--structural` mode) |
| F | Group tests to share one render | Limited: most tests need distinct values | — | Folded into the group split (B′) |
| G | Engine fixed-cost reduction: ship embedded awk as real files, batch parse_inputs, batch manifest phase | ~0.85 s × 77 renders ≈ **~60–65 s** off the suite, zero coverage change | Engine is security-sensitive (H-1 validation); semantics must stay byte-identical, golden-diff + 30+ validation tests | **Phase 3** (paradigm 4) |
| H | Sourceable engine (library + thin main) so validation-matrix tests share one bash process | Attacks render *count* | Invasive: no main guard today; integration → unit coverage; needs canaries | **Deferred** (paradigm 6) — Phase 3 gets most of the win first |

## 5. Phases

Each phase: failing-first test (red-green-refactor per `test-driven-development`),
before/after **medians of 5** per `benchmark-checklist`, and the Definition of Done
(`.vibe/references/definition-of-done.md`). No phase weakens or skips any existing
check; checks are only *scheduled* differently (Phase 1) or made cheaper (2, 3).

**Locked scope (decision 1, section 8): Phases 0–3 in order on
`feat/test-suite-performance`; stop after Phase 3 for review, then decide whether
to continue with Phase 4.**

**Phase 0 — re-baseline + permanent opt-in timing + floor-guard wiring.**
Add a `-Timing` switch to `test/run-tests.ps1` (per-test stopwatch, top-N summary
at end; default output unchanged so hook-emitted transcripts stay stable).
Re-baseline suite and guard suite as medians of 5 on this branch's base.
As its own change (own commit — decision 4): wire `floor-guard.mjs` into the
`run-fast-checks` hook so the CONSTRAINTS.md floor guard actually runs per edit;
today it is referenced only by its own reference doc (section 3, finding 6).

**Phase 1 — tiered checks (paradigm 2): per-edit structural mode.**
1. Add a `--structural` mode to `templates/tests/vibe-config.tests.sh.template`
   that runs Part 1 only (~0.1 s measured) and exits; default full runs keep the
   exact output contract (PASS/FAIL lines, counts, exit codes). Verify with a
   golden diff of full-run output and the L-7 red pins.
2. Confirmed project decision (decision 3, section 8; dogfooded values,
   human-owned rendered files): set this repo's `FAST_CHECK_COMMAND` to
   `bash test/vibe-config.tests.sh --structural` and retarget
   `run-tests-after-test-engineer`'s `TEST_COMMAND` to the same fast tier. The
   full suite remains the pre-PR gate per the DoD, and CI (go-public Gate 5,
   ubuntu) becomes the automated merge gate.
3. Result: per-edit wait 6.8–17 s → **< 1 s**; per-test-engineer-turn wait → fast
   tier; full suite runs before PR, not after every edit.

**Phase 2 — process-level parallel runner (paradigm 3, replaces old Phase 2).**
1. Extract shared helpers (Find-Bash, ConvertTo-BashPath, Invoke-Bash(Args),
   asserts, map fixtures) from `templates.tests.ps1` into `test/helpers.ps1`;
   split the remaining ~3200 lines into ~6 group `*.tests.ps1` files by
   test-family (whales L-7/DENY_PUSH; hook behavior L-1/L-2/M-1/M-9/M-10/M-11/
   slice-8/10; validation matrix H-1/L-3/L-9/L-17; L-8 coverage + pins; engine
   control-flow + adopt/analyze; the first ~13 tests that share the `$tmp` full
   default render — kept in one file sharing one render, as today).
2. Runner change: by default, spawn one `pwsh -NoProfile -File test/run-one.ps1
   <group>` process per group file in parallel (throttle fixed at 4 — decision 2,
   section 8), collect outputs and exit codes, print results in fixed file order;
   `-Serial` keeps the
   current dot-source behavior and replays failures per file (flake detection).
   Process isolation removes all shared-state concerns: every process gets its
   own GUID temp dirs.
3. Result: suite 175–212 s → est. **45–60 s** (floor = whale group 41.5 s).

**Phase 3 — engine fixed-cost reduction (paradigm 4).**
Measured phases of a reduced render: parse_inputs 340 ms, manifest 333 ms,
embedded-awk writes 171 ms (19 KB heredocs re-written per run), render 211 ms.
Levers, cheapest first:
1. Ship the embedded awk programs (`jsonlib.awk`, `hashjoin.awk`, …) as real
   files under `skills/vibe-stack-init/scripts/` instead of heredocs re-written
   to the work dir on every invocation (~13 s across 77 renders).
2. Batch `parse_inputs` into a single awk invocation over defaults + map +
   values (~25 s).
3. Batch the manifest phase's spawns (~25 s) while keeping the one-pass
   sha256sum/hashjoin semantics (L-13).
Safety: the engine's validation path is the H-1 security hardening — semantics
must stay byte-identical, proven by the 30+ validation-matrix tests plus a
golden diff of a full render (exit codes 0/1/2/143 paths are pinned by tests).
Result: with Phase 2, suite est. **30–40 s**.

**Phase 4 (decision point after Phase 3 — decision 1, section 8) — parallel
guard-suite Part 2 (old Phase 1, option A).**
Run the sample hook invocations in the rendered guard-suite template as
background jobs + `wait` (Part 2 6.8 s → ~2–3 s), lowering the whale group floor
(Phase 2) and pre-PR guard-suite time. Decide after the Phase 3 review: proceed
only if the Phase 2–3 measurements still show the whales dominating.

**Decision 2026-12-25: NOT implemented.** Rationale: (1) the primary goal is
already met — per-edit wait went 6.8–17 s → ~2.0 s (Phase 1 `--structural` mode)
and full suite 273.5 s → 94.0 s (−66%); (2) Phase 4 has the worst risk/reward
ratio — it modifies a security-sensitive template rendered into every downstream
project for a gain that only affects infrequent full-suite runs; (3) the Phase 4
estimate was already unreliable once (Phase 2's 45–60 s estimate was not
reachable at throttle 4); (4) better ROI exists in the deferred render cache
(Option C), which attacks ~60 s of pure rendering time without touching the
hook-invocation path. If further suite speedup is needed, spike Option C as a
new branch.

**Deferred**: paradigm 6 (sourceable engine — revisit only if validation-matrix
tests still dominate after Phases 2–3), render cache (old Phase 3), WSL/Linux
tiering and AV exclusions (paradigms 1/5 — environment options, measure first;
WSL Debian on this machine has bash 5.2.37 + mawk 1.3.4 but no pwsh, and a WSL
run would also close the standing Debian/mawk verification gate).

## 6. Risks and mitigations

- **Machine-load variance**: single runs swung 175/208/212 s (suite) and
  6.8/16 s (guard suite) on the same day. Mitigation: medians of 5 for every
  before/after claim; Phase 0 re-baseline.
- **Parallel interference**: all test temp dirs are GUID-unique per process;
  git operations run in each test's own temp repo. Mitigation: `-Serial`
  per-file replay of failures; treat pass-serial/fail-parallel as a bug, not a
  flake. Throttle fixed at 4 (decision 2, section 8) to avoid AV thrash on
  Windows; revisit only if medians show it has become the floor.
- **Shared `$tmp` dependency**: the ~13 tests reading the default full render
  stay in one group file (one shared render), exactly as today.
- **Group-split maintenance**: new tests must be added to the right group file;
  the runner's file-order output keeps reports stable. `test/helpers.ps1` is the
  single place for shared setup.
- **Guard-suite template change ships to every rendered project**: golden-output
  diff + L-7 red pins are the safety net; full-run output must stay byte-identical.
- **Engine changes are security-sensitive**: byte-identical semantics, proven by
  golden render diff + the validation-matrix tests; no behavior change in exit
  codes or error JSON.
- **Phase 1 retargets dogfooded hook values** (human-owned rendered files):
  recorded as a project decision; template defaults unchanged; the dogfooded
  `.vibe/` refresh in the main checkout remains human-initiated.
- **Output determinism**: results aggregated and printed in fixed file/registration
  order, never completion order.

## 7. Non-goals

- Hook contract changes (multi-payload hooks, option D).
- Engine *rewrite* — Phase 3 touches only fixed-cost mechanics with byte-identical
  semantics; the sourceable-library refactor (paradigm 6) is deferred, not
  approved.
- Weakening, skipping, or deleting any check. Phase 1 only changes *when* checks
  run (per-edit vs pre-PR); the DoD's full-suite requirement stands.
- Changing what the guard suite *verifies* — only how fast and in which mode.
- Environment changes (WSL, AV exclusions, RAM disk) — out of scope for this
  branch; recorded in section 9 as options to measure separately.

## 8. Decisions (locked 2026-12-24, human)

1. **Scope**: implement Phases 0–3 in that order on `feat/test-suite-performance`;
   stop after finishing Phase 3 for review, then decide whether to continue with
   Phase 4.
2. **Parallel throttle**: fixed at 4 (not `[Environment]::ProcessorCount`).
3. **Per-edit check**: yes — the repo's per-edit check is structural-only
   (`FAST_CHECK_COMMAND` = `bash test/vibe-config.tests.sh --structural`, and the
   post_agent `TEST_COMMAND` retargeted likewise); the full suite stays the
   pre-PR gate.
4. **Floor guard**: wire `floor-guard.mjs` into `run-fast-checks` as its own change
   (own commit) in Phase 0 — not bundled with the tiering change.

## 9. Research addendum — other ways of thinking (2026-12-24)

Recorded during planning; verdicts from the review are marked. Probes ran from
the main checkout and the WSL distro; no repo files were changed by the probes.

### Paradigm 1 — change *where* the suite runs (verdict: environment option, deferred)

Round 1 measured Linux spawns at **1–2 ms vs 30–70 ms on Windows/MSYS**; the
suite is spawn-bound, so it could be an order of magnitude faster on Linux. This
machine has **WSL Debian** (verified 2026-12-24: bash 5.2.37 — meets the ADR-008
D3 floor —, **mawk 1.3.4**, **no pwsh**), so a WSL run needs a pwsh install first
(environment change, human decision). Tiering proposal: WSL as the fast dev-loop
signal, Windows Git Bash retained as the release gate. Side benefit: closes the
standing **Debian/mawk verification gate** from the bash-surface-simplification
plan (revision 4) — with the caveat that mawk vs gawk differences may surface
either real bugs (the gate's purpose) or noise.

### Paradigm 2 — change *when* tests run (verdict: **adopted as Phase 1**)

Not weakening checks but scheduling them: per-edit hook runs the guard suite's
structural Part 1 only (~0.1 s measured vs 6.8–17 s full); the full suite becomes
the pre-PR/merge gate (DoD already requires it; CI per go-public Gate 5, ubuntu —
not landed yet). `CONSTRAINTS.md` forbids weakening checks, not choosing when they
run; the hook wiring is a human decision. Affected-test selection is deferred —
the Phase 2 group files are the manual approximation.

### Paradigm 3 — change the *unit* of parallelism: processes, not threads (verdict: **adopted as Phase 2**, replacing the thread-job design)

Split `templates.tests.ps1` into ~6 self-contained group files; run each as its
own `pwsh -File` process in parallel. Process isolation eliminates the shared
state entirely (each process gets its own GUID temp dirs); pwsh startup
(~0.5–1 s per process) is negligible against 175–212 s. Floor = largest group
(whales 41.5 s measured).

### Paradigm 4 — reduce the *work per engine invocation* (verdict: **adopted as Phase 3**)

Grounded 2026-12-24: **dry run ≈ full render** on a mini map (1.17–1.21 s vs
1.30–1.32 s) — the write/hash phase is only ~100–150 ms; the fixed cost is
validate/parse/startup, and the engine parses JSON with **awk, not jq**. Phase
attribution of a reduced render: parse_inputs 340 ms, manifest 333 ms, embedded
awk heredoc writes 171 ms (19 KB per run), render 211 ms. Levers: embedded awk as
real files (~13 s), batch parse_inputs (~25 s), batch manifest phase (~25 s) —
~60–65 s across 77 renders, no coverage change. Measured and rejected with data:
a persistent bash driver for test batches saves only the 15–26 ms outer spawn of
each 300–360 ms hook invocation.

### Paradigm 5 — environment-level (Windows) fixes (verdict: deferred, measure first)

- **Defender/AV exclusions** for the repo, temp root, and Git's `usr\bin`: the
  guard suite showed 3.2 s sys vs 2.8 s user time — consistent with real-time
  scanning, the classic MSYS slowdown cause. Needs admin + human decision;
  measure before/after before claiming anything.
- **RAM disk or AV-excluded SSD temp** for `$TMP`: tests write hundreds of files
  per suite run.
- Measured and rejected with data: the WinGet jq link adds no overhead
  (66 ms/spawn via link vs 63 ms via resolved target) — the jq cost is inherent
  Windows process creation, not the link.

### Paradigm 6 — test units, not the pipeline (verdict: **deferred**)

~30+ tests are input-validation matrices (H-1, L-3, L-9, L-17 families) that each
pay a full engine startup (~1.2–1.8 s) to check one rule — the bulk of the ~100 s
render cost. A sourceable engine (library + thin `main`) would let them share one
bash process per file, but the engine has no main guard today (arg parsing exits
at the top), the refactor is invasive and security-sensitive, and it trades
integration coverage for unit coverage (a few end-to-end renders must stay as
canaries). Phase 3 (paradigm 4) captures most of the win first; revisit paradigm 6
only if validation-matrix tests still dominate after Phases 2–3.

## 10. Execution record (implementation on `feat/test-suite-performance`)

Medians of 5 per `benchmark-checklist`; the raw measurement summary is committed at
`baseline-round2-phase0.txt` next to this plan (session temp copies were under
`/tmp/baseline-*.txt`). The machine ran under concurrent load all day (a second
session was active), so single runs are inflated vs the section 2 numbers — the
medians below are the committed before-numbers for the Phase 1–3 after-claims.

### Phase 0 (2026-12-24)

- `-Timing` added to `test/run-tests.ps1` (opt-in per-test stopwatch + top-10
  summary; default output byte-identical, golden-pinned) with 5 new self-tests in
  `test/runner.tests.ps1` — suite 127 → 132 tests. Commit `a2bc9cb`.
- Re-baseline on this branch (code identical to base `cde2c8c` plus opt-in `-Timing`):
  - Full suite (132 tests, `-Timing`): walls 269.0 / 271.7 / 273.5 / 275.8 / 277.7 s
    → **median 273.5 s**, 132/132 pass, exit 0 in all 5 runs.
  - Guard suite (`bash test/vibe-config.tests.sh`, 26 tests): walls 15.8 / 15.9 /
    16.7 / 16.7 / 16.9 s → **median 16.7 s**, 26/26 pass, exit 0 in all 5 runs.
  - Environment note: a fresh worktree lacks the untracked `references/` (gitignored
    vendored dir) and `docs/ideas/` (empty dir) that the main checkout has on disk,
    so the guard suite's AGENTS.md knowledge-map check fails there (2 MISSING,
    exit 1) until both dirs exist. The first guard batch measured exit 1 for that
    reason; the medians above are after `mkdir -p docs/ideas references` (no tracked
    file changed, `git status` clean). Pre-existing on the base, not a regression.
- Top-10 slowest tests (run 1, `-Timing`): slice-8 protected-dir 16.0 s, DENY_PUSH
  master 15.6 s, L-7 default render 15.3 s, L-7 empty DENY_SHELL 12.0 s, M-10
  refspec-less pushes 9.5 s, L-8 Run-Fast-Checks coverage 8.0 s, M-11 rm root-delete
  8.0 s, L-8 Run-Tests-After coverage 5.5 s, stack-root exit-2 5.3 s, M-1 force-push
  bypasses 5.0 s.
- Floor guard wired into `run-fast-checks` (decision 4, own commit): new
  `.vibe/hooks/floor-guard.mjs` (reference implementation from `floor-guard.md`,
  contract identical — exit 0/1/2, stack-adapted patterns, `.constraintsignore`
  support) plus wiring in `.vibe/hooks/Run-Fast-Checks.sh` that runs independently
  of `FAST_CHECK_COMMAND` (exit 2 warns loudly and never reads as clean; node
  absent warns). Base is `dev`, this repo's integration branch — `main` is the
  init stub (all 129 commits live on dev), so diffing against main would rescan
  the whole project history on every edit; this deviates from the reference doc's
  "default branch from AGENTS.md" guidance and is flagged for the review.
  Pins added to the guard suite (template + dogfooded, existence-guarded so
  rendered projects without the file see a skip note): Part 1 wiring pin + 5
  Part 2c behavioral pins — guard suite 26 → 32 tests. Dogfood-only wiring:
  shipping it in `templates/hooks/Run-Fast-Checks.sh.template` + the install map
  (which would make node a soft per-edit dependency of every rendered project)
  is recorded as an open question for the Phase 3 review.

### Phase 1 (2026-12-24)

- `--structural` mode added to `templates/tests/vibe-config.tests.sh.template` and the
  dogfooded `test/vibe-config.tests.sh`: flag parse + a shared `finish()` (summary +
  verdict) called early after part 1; the default full-run output is **byte-identical**
  (golden diff empty: dogfooded full run before/after, and a freshly rendered project's
  full run before/after). New pwsh pin in `test/templates.tests.ps1` (one render, both
  modes: part-1 markers present / part-2 markers absent in `--structural`, full run
  unchanged). `docs/template-spec.md` section 6 documents the mode.
- Dogfooded retarget (decision 3): `FAST_CHECK_COMMAND` in `.vibe/hooks/Run-Fast-Checks.sh`
  and `TEST_COMMAND` in `.vibe/hooks/Run-Tests-After-Test-Engineer.sh` both =
  `bash test/vibe-config.tests.sh --structural`. The floor guard keeps running per edit
  (wired in the hook script, independent of the command value). The full pwsh suite
  remains the pre-PR gate per the DoD — checks are rescheduled, not dropped.
- Per-edit wait, medians of 5 under the same concurrent load as the Phase 0 baseline
  (raw runs committed at `phase1-per-edit-timing.txt` next to this plan): before (full guard suite + floor guard) 18.0/17.7/
  17.7/17.7/17.4 s → **median 17.7 s**; after (`--structural` + floor guard) 2.0/2.0/
  2.2/2.2/2.2 s → **median 2.2 s**; hook end-to-end median 2.2 s. ~8× faster. The <1 s
  target is met on a quiet machine (section 2 measured part 1 ≈ 0.1 s) but not under
  this load — the remaining structural-mode cost is the AGENTS.md knowledge-map grep
  plus bash/lib.sh startup. Structural mode runs the 10 part-1 tests of the 32-test
  guard suite.

### Phase 2 (2026-12-25)

- Runner mechanics (commit `53ecda2`): new `test/helpers.ps1` (framework +
  verbatim shared helpers + `New-TestWorkspace`), new `test/run-one.ps1` (one group
  per process; machine data as JSON lines in a `-MetaFile`, never stdout/stderr),
  rewritten `test/run-tests.ps1` (parallel default, throttle fixed at 4, 900 s
  per-group timeout, Start-Process file redirection, missing result record =
  failed group, byte-writer output; `-Serial` byte-identical to the old runner).
  `test/runner.tests.ps1` grew 5 → 10 pins. Red-first demonstrated against the old
  runner from git HEAD. Design probed by the interrogator persona beforehand
  (13 findings, all mitigations implemented).
- Split (commit `94a28e6`): `templates.tests.ps1` (3272 lines, 121 tests) split
  into 11 group files `test/templates-01-hook-heavy.tests.ps1` …
  `test/templates-11-default-render.tests.ps1` by an index-based throwaway
  generator (verifies all 121 blocks covered exactly once, verbatim extraction);
  the whale group keeps the shared `$tmp` render in one file per the locked
  decision. Deviation from the plan's "~6 group files": 11 files measured — the
  ~6-family estimate did not survive contact with the per-test weight distribution
  (heaviest family C hook-behavior ≈ 80 s would have been a single 80 s group,
  above the throttle-4 floor); 11 groups keep every group under ~37 s. Gate after
  each slice: 138/138, exit 0.
- Comment-hunter trims applied (commit `142a513`); two MUST KILLs rejected and
  recorded as open questions (explicit-parameter fixture passing — out of the
  locked mechanical-split scope; routing serial mode through the parallel byte
  path — risks the pinned byte-identical-to-history invariant).
- Measured walls, medians of 5 interleaved parallel/serial runs on the same
  138-test tree @ `142a513` (raw record committed at `phase2-parallel-timing.txt`
  next to this plan): parallel **104.0 s** (99.4/103.5/104.0/108.0/111.0) vs
  -Serial **312.5 s** (298.6/303.1/312.5/320.0/322.2) — **3.0× wall reduction at
  the same test count**, all 10 runs 138/138 exit 0. The plan section 5 estimate
  of 45–60 s is **not reached at throttle 4**: the throttle-4 floor is
  max(heaviest group, total/4) ≈ 70 s plus pwsh startups, and the machine ran
  under concurrent load all day. Per-group walls (from the full timing dump):
  heaviest group `templates-01-hook-heavy` 36.8 s (the parallel floor), whales
  30.9 s / 26.9 s — the whale-group floor recorded for the Phase 4 decision.
  Phase 3 (engine fixed cost) attacks the per-render cost inside the heavy
  groups; revisit the 45–60 s target after Phase 3 measurements.

### Phase 3 (2026-12-25)

- Lever 1 (commit `fcc03dc`): the six embedded awk programs shipped as
  verbatim-extracted real files in `skills/vibe-stack-init/scripts/awk/`, loaded
  via `AWKDIR=$ScriptDir/awk`; a missing file exits 2 naming the path (new
  pinned failure mode). Test retargets accompanying the delivery change: L-13
  pins read the shipped hashjoin.awk, the VIBE_STACK_ROOT isolation test copies
  the scripts dir, skills.tests.ps1 pins file existence. Red-first demonstrated
  (4 intended failures, `/tmp/red-3a.txt`).
- Lever 2 (commit `b3808fb`): all JSON-input processing in ONE awk process —
  new `parse-inputs.awk` driver over jsonlib/json/validate/plan (`-v DRIVER=1`);
  json.awk library mode (OUT/perr/DRIVER guards), `validate_line`,
  `plan_line`/`plan_emit`; up-front output TSV creation preserves the M-3
  SIGTERM anchor; the FAILED_FILE marker protocol keeps the per-file ok:false
  messages byte-identical. Parse inputs: 6 awk spawns -> 1.
- Lever 3 (commit `936c576`): manifest-phase meta spawns batched
  (filesArray+STACK_NAME+STACK_VERSION in one awk read via `$(<file)`;
  SEEN/UNRESOLVED split in one awk). Manifest phase 11 -> 8 spawns; sha256sum,
  hashjoin (L-13), the manifest render and the rendered-manifest validation
  unchanged.
- Comment-hunter trims (commit `53ecb2e`); its MUST KILLs (explicit-parameter
  state threading, `!DRIVER` wrapper split, inline-awk extraction) rejected as
  redesigns of the security-sensitive parse path outside the locked scope —
  recorded as open questions.
- Reviews: code-reviewer **APPROVE** (independently re-verified golden diffs and
  ran the suite); security-auditor **no block** with 2 Low findings, both fixed
  in commit `e22b3ce`: control-char (TAB/newline/CR) input paths rejected at the
  boundary (exit 2, red-first pinned) so the SPEC transport cannot be forged;
  ANSWERED marker + generic ok:false fallback restores the stdout contract on
  markerless driver failure; getline read errors perr'd. Suite 140/140 at head.
- mawk/Debian verification via WSL (mawk 1.3.4, bash 5.2.37 — the standing
  Debian gate, smoke level since WSL has no pwsh): old-vs-new full renders
  byte-identical and deterministic; H-1, parse-error and boundary probes
  correct under mawk. Pre-existing cross-awk finding (the old engine behaves
  the same): the rendered manifest's file ORDER differs between mawk and gawk
  (`for (i in)` iteration order is implementation-defined) — open question.
- Measured (medians of 5; raw record committed at `phase3-engine-timing.txt`
  next to this plan):
  - Full render wall: old engine **2053 ms** -> new engine **1725 ms** median
    (−328 ms, ~16%; 5 interleaved pairs).
  - Suite wall A/B (branch-switched interleaved; base = phase-2 head `e969fc5`
    at 138 tests, head = `e22b3ce` at 140 tests): base **101.1 s** -> head
    **94.0 s** median (−7.1 s, ~7%). One base run was contaminated by a silent
    partial checkout (Windows file locks; L-13 heredoc failure signature),
    excluded and re-run clean with tree verification.
  - Guard suite at head: median **17.3 s** (32/32 ×5; phase-0 baseline 16.7 s —
    no drift; phase 3 does not touch the guard suite). Per-edit structural
    check: median **2.0 s** (phase-1 measured 2.2 s — consistent).
- Honest shortfall: the section 5 estimate of 60–65 s off the suite (from
  ~0.85 s × 77 renders, reduced-render attribution) is **not** reached — the
  full render's dominant costs (one sha256sum over 138 files, the tar write
  pipe, one bash -n spawn per rendered .sh target) are untouched by these
  levers, and many suite renders are reduced or error-path renders. The 30–40 s
  suite target is not reached at throttle 4; the measured floor remains the
  heaviest group (`templates-01-hook-heavy`, 36.8 s of test time) plus runner
  overhead. ADR-010 records the engine decisions.
