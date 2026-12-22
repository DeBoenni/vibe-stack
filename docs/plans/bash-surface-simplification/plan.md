# Plan: bash surface simplification

> **Status: proposed (2026-12-22).** Not implemented. Precondition: the remaining bash-audit
> slices land first on `fix/bash-surface-audit-findings` (section 2). Implementation goes on a
> new branch after those slices merge. Performance numbers were measured on 2026-12-22 on
> Windows + Git Bash (bash 5.3.20, gawk 5.4.2, jq absent, 20 cores), one run each unless
> noted, so treat them as ballpark. Prior records are cited inline.

## 1. Goal

Combine three approved directions into one plan:

1. Option A: make jq a required prerequisite of the project surface and delete the awk JSON
   fallback in `stack/hooks/lib.sh`. This re-opens the jq-optional invariant (ADR-002 D5,
   re-confirmed in `docs/plans/bash-modernization-followup/plan.md` section 8).
2. Option C: enforce bash >= 5.2 at init and delete the bash <= 4.3 compatibility idioms. The
   human declared bash <= 4.3 out of scope on 2026-12-22; this plan encodes that decision as a
   checked prerequisite.
3. Perf options 1 to 3: cut the external-process count inside hooks, batch the rendered
   guard-suite sample matrix, and parallelize the pwsh test runner. The measured limiter is
   spawn count times per-spawn cost (section 3).

## 2. Precondition: remaining audit slices

At HEAD `361065b` two audit slices are still open:

- Slice 8: the guard-shell protected-dir rule denies legitimate reads from
  `skills/vibe-stack-init/references/`. Planned in
  `docs/plans/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md` (line 191). No
  fix commit yet.
- Slice 10: M-9 (force-push rule over-denies compound commands), M-10 (bare `git push`
  bypasses the push-to-default rule), M-11 (`rm -rf` dot-targets bypass the root-delete rule).
  Planned in the same file (line 215). No fix commit yet.

Already landed: slice 7 closed as no-finding (`d07126f`), slice 9 (M-8 hexval) in `dc95f9f`,
S1 awk dedup in `ea772d`, S2 builtins in `4d50d70`, `e8d9323`, `89d9069`.

This plan starts only after slices 8 and 10 merge, because slice 10 edits the same hook
templates that task D4 refactors.

## 3. Measured baseline (2026-12-22)

| Measurement | Result | Per unit |
|---|---|---|
| 20x `bash -c true` | 0.464 s | ~23 ms per bash spawn |
| 20x awk spawn | 0.429 s | ~21 ms per awk spawn |
| 10x `git --version` | 0.305 s | ~30 ms per git spawn |
| 3x pwsh cold start | 0.646 s | ~215 ms per pwsh spawn |
| Full engine render (138 files) | 1.9 s | the engine is not the bottleneck |
| 10x one guard-hook run with a payload | 3.0 s | ~300 ms per hook run, about 10 to 13 spawns |
| One rendered guard suite run (24 tests) | 11.7 s | 24/24 pass |
| Full repo suite at HEAD `361065b` | 239 s, 117 passed / 0 failed | one run; a second suite ran concurrently from 15:23:29 and contaminated the last portion. Prior solo record: 185 s at slice-6c HEAD (`docs/analyses/test-suite-performance-fix-branch.md`) |

The limiter is spawn count times per-spawn cost. One hook run costs ~300 ms because
`stack/hooks/lib.sh` spawns jq or awk per JSON helper call, plus `head`, `sed` in
`regex_escape`, and `cat` for the stdin payload in every hook. Each end-to-end guard-suite
test costs about 2 s render plus ~12 s guard suite. On Linux the same spawns cost 1 to 2 ms
(`docs/plans/test-suite-performance/plan.md` section 1), so the spawn-bound parts run 10 to
20x faster there.

## 4. Decisions proposed

### D1: jq required (option A)

- `vibe-stack-init` checks `command -v jq` before rendering and aborts with per-OS install
  commands: `winget install jqlang.jq` on Windows, `apt install jq` on Debian/Ubuntu,
  `dnf install jq` on Fedora, `brew install jq` on macOS. jq is a ~4 MB static binary and is
  not shipped with Git for Windows (verified absent on the measured machine).
- `stack/hooks/lib.sh` deletes the awk JSON scanner and the `_JSON_TOPSCAN` machinery, the
  `command -v jq` branch in every JSON helper, the `declare -F` degradation guards for JSON
  helpers, and the jq-conditional test assertions. JSON extraction becomes single-pass: one
  jq call per hook run emits every key the hook needs.
- Runtime behavior when jq is missing on an initialized project (proposed): one
  system_message warning, then fail open per the hook contract. See open question 2.
- Decision record: a new ADR-xxx (take the next free number and use it for the rest of this plan)
  supersedes ADR-002 D5 and the followup plan section 8 decision. The justification is H-2: the 
  awk fallback mangled `\uXXXX` escapes and silently bypassed every deny rule on a default Git
  for Windows install (`docs/analyses/bash-project-surface-audit-walkthrough.md`, theme 2).
  The zero-extra-install invariant already failed on the primary platform.
- The render engine keeps awk (ADR-003). D1 does not touch the engine.

### D2: bash >= 5.2 enforced (option C)

- `vibe-stack-init` checks `BASH_VERSINFO` and aborts below 5.2 with a clear message. No new
  install: Git Bash 5.3.20, Debian 12 5.2.15, Ubuntu 24.04 5.2.21 (measured).
- Deletes the L-14 empty-array idiom `${arr[@]+"${arr[@]}"}` at its code sites
  (`templates/hooks/Guard-Git-Commit.sh.template:91`,
  `templates/hooks/Guard-Shell-Command.sh.template:67`,
  `templates/hooks/Validate-Subagent-Spawn.sh.template:54,71`) and the old-bash comments.
- Recorded in the same ADR-xxx.

### D3: spawn reduction inside hooks (perf option 1)

- Single-pass JSON extraction from D1 removes the per-key spawns.
- Replace the `sed` spawn in `regex_escape` (`stack/hooks/lib.sh:299`) with a bash builtin or
  precomputed escaped patterns.
- Replace `payload=$(cat)` in every hook with a builtin stdin read, and drop the `head -n 1`
  spawns on the jq path.
- S2 (tr/sed/cut/wc to builtins) already landed (`4d50d70`, `e8d9323`, `89d9069`); verify
  during implementation that no hot-path sites remain.
- Target: one hook run from ~300 ms to under 100 ms on Git Bash, re-measured per the
  benchmark checklist (median of 5 runs).

### D4: batch the guard-suite sample matrix (perf option 2)

- Refactor the six hook templates into functions plus thin wrappers, so the production
  invocation `bash .vibe/hooks/<Name>.sh` is unchanged.
- The rendered guard suite (`templates/tests/vibe-config.tests.sh.template`) drives the sample
  matrix inside one bash process (source `lib.sh` once, call the hook functions in-process)
  instead of spawning a hook per sample. Keep one true end-to-end spawn per hook as a smoke
  test, so the production path stays tested.
- Share one render plus guard-suite run across the repo tests that currently each re-run it
  (`test/templates.tests.ps1` lines 879, 899, 923) where the assertions allow.
- Gate: per-sample deny/allow outcomes stay identical, and the production invocation path
  remains covered.

### D5: parallelize the pwsh runner (perf option 3)

- Isolation audit first: list the tests that touch a real git index (the guard-git-commit
  M-1/M-2 tests) or regenerate the manifest, and serialize those or give them own clones.
- `test/run-tests.ps1` runs independent cases with `ForEach-Object -Parallel` (runspaces,
  explicit ThrottleLimit).
- Target: suite from 185 to 239 s down to under 60 s on a 20-core machine, bounded by the
  longest single test (~14 s). Re-measured per the benchmark checklist.

## 5. Scope boundaries

- The render engine keeps awk (ADR-003). No engine changes are planned. The ADR-003 D4
  golden-diff gate applies if that ever changes.
- WSL2 test legs and Defender exclusions (perf options 4 and 5) are out of scope. They are
  environment mitigations, not repo changes.
- macOS stays out of scope (ADR-002 accepted trades).
- Deny-matrix semantics (ADR-006) are not touched here, except that slice 10 lands first.

## 6. Blast radius

| File | Change |
|---|---|
| `docs/adr/ADR-xxx-jq-required-bash-floor.md` (new) | Records D1 and D2, supersedes ADR-002 D5 |
| `docs/adr/ADR-002-bash-project-surface.md` | Accepted-trades update |
| `docs/runtime-environments.md` | Prerequisites: jq required, bash >= 5.2; hook-writing rules |
| `README.md`, `CHANGELOG.md`, `docs/troubleshooting.md` | Prerequisite docs |
| `stack/manifest.json` | Minor version bump plus migrations note (no deployed projects, ADR-002 D4) |
| `skills/vibe-stack-init/SKILL.md` | Prerequisite checks: bash version, `command -v jq` |
| `stack/hooks/lib.sh` | Delete the awk JSON fallback, single-pass jq extraction, builtin `regex_escape`, no `cat` |
| `templates/hooks/*.sh.template` (6 files) | Function refactor (D4), jq extraction (D1, D3), L-14 idiom removal (D2) |
| `templates/tests/vibe-config.tests.sh.template` | In-process driver (D4), delete jq-absent paths |
| `test/vibe-config.tests.sh`, `.vibe/` copies | Dogfood refresh (also a known stale-copy follow-up) |
| `test/run-tests.ps1` | Parallel runner (D5) |
| `test/templates.tests.ps1` | Delete jq-conditional assertions, share guard-suite runs, isolation markers (D5) |

After any edit under `stack/`: regenerate the manifest with
`pwsh -NoProfile -File test/regenerate-manifest.ps1` and run the suite. Historical plans are
never rewritten; the supersession of the followup plan section 8 is recorded in ADR-xxx and
the CHANGELOG. The `docs/README.md` index is selective (in-flight plans such as
`bash-surface-audit-fix` are not listed), so no index edit is needed.

## 7. Task list

The checkboxes are the progress record. Implement top to bottom; each task leaves the suite
green. Tasks marked L are split into per-file subtasks at implementation time if they exceed
one session.

### Phase 0: decision records (human approves first)

- [ ] Task 0.1: write ADR-xxx (D1 + D2), update the ADR-002 accepted trades,
  `docs/runtime-environments.md`, `README.md`, `CHANGELOG.md`, and the manifest version plus
  migrations note.
  - Acceptance: ADR-xxx approved by the human; docs state jq required and bash >= 5.2;
    manifest version bumped with a migrations note.
  - Verification: `pwsh -NoProfile -File test/run-tests.ps1` green (docs-only change).
  - Dependencies: none. Files: `docs/adr/`, `docs/runtime-environments.md`, `README.md`,
    `CHANGELOG.md`, `stack/manifest.json`. Scope: M.

### Phase 1: D2 bash floor (independent, cheap)

- [ ] Task 1.1: init checks `BASH_VERSINFO` >= 5.2 and aborts loud; delete the L-14 idiom
  sites and the old-bash comments.
  - Acceptance: a failing-first test proves init aborts on a simulated bash < 5.2; grep audit
    shows zero `${arr[@]+` sites; suite green.
  - Verification: suite plus rendered guard suite on Windows and Debian.
  - Dependencies: Task 0.1. Files: `skills/vibe-stack-init/SKILL.md`,
    `templates/hooks/*.sh.template`, `stack/hooks/lib.sh`. Scope: M.

### Phase 2: D1 jq required

- [ ] Task 2.1: init checks `command -v jq` and aborts with the per-OS install commands.
  - Acceptance: a failing-first test proves init aborts when jq is absent from PATH; the
    error text names the install command per OS.
  - Dependencies: Task 0.1. Files: `skills/vibe-stack-init/SKILL.md`. Scope: S.
- [ ] Task 2.2: single-pass jq extraction in `lib.sh`; delete the awk fallback, the
  per-helper branching, and the `declare -F` JSON guards.
  - Acceptance: every JSON helper issues at most one jq call per hook run; the H-2 attack
    payload (`\u002d\u002dforce`) is still denied; suite green.
  - Dependencies: Task 2.1. Files: `stack/hooks/lib.sh`, `templates/hooks/*.sh.template`.
    Scope: L.
- [ ] Task 2.3: delete the jq-conditional assertions and jq-absent test paths; refresh the
  dogfood copies.
  - Acceptance: no test branches on jq presence; `test/vibe-config.tests.sh` and the `.vibe/`
    copies match the templates; suite green on Windows and Debian with jq present.
  - Dependencies: Task 2.2. Files: `test/templates.tests.ps1`,
    `templates/tests/vibe-config.tests.sh.template`, `test/vibe-config.tests.sh`, `.vibe/`.
    Scope: M.
- Checkpoint 2: suite green on Windows + Debian (mawk) with jq present; rendered guard suite
  green; the H-2 payload is denied via the jq path.

### Phase 3: D3 spawn reduction

- [ ] Task 3.1: builtin `regex_escape`, builtin stdin read, drop the `head` spawns; verify no
  S2 leftovers in hot paths.
  - Acceptance: one hook run spawns at most the jq call plus git where needed; grep audit of
    the hook hot paths shows no `cat`, `head`, `sed`.
  - Dependencies: Task 2.2. Files: `stack/hooks/lib.sh`, `templates/hooks/*.sh.template`.
    Scope: M.
- [ ] Task 3.2: re-measure one hook run (target under 100 ms, median of 5 runs per the
  benchmark checklist) and record the result in `docs/analyses/`.
  - Dependencies: Task 3.1. Files: `docs/analyses/` (new record). Scope: S.
- Checkpoint 3: hook run under 100 ms measured; suite green.

### Phase 4: D4 batch the guard-suite matrix (riskiest; after slice 10)

- [ ] Task 4.1: refactor the six hook templates into functions plus thin wrappers; production
  behavior unchanged.
  - Acceptance: smoke payloads through `bash .vibe/hooks/<Name>.sh` produce byte-identical
    answers before and after.
  - Dependencies: Task 2.2, slice 10 merged. Files: `templates/hooks/*.sh.template`. Scope: L.
- [ ] Task 4.2: in-process driver in the rendered guard suite; keep one end-to-end spawn per
  hook as smoke.
  - Acceptance: per-sample deny/allow outcomes identical to the pre-change suite; the
    production invocation path is still executed at least once per hook.
  - Dependencies: Task 4.1. Files: `templates/tests/vibe-config.tests.sh.template`. Scope: M.
- [ ] Task 4.3: share one render plus guard-suite run across the repo tests at
  `test/templates.tests.ps1` lines 879, 899, 923 where assertions allow.
  - Acceptance: those tests no longer each re-run the full suite; coverage unchanged.
  - Dependencies: Task 4.2. Files: `test/templates.tests.ps1`. Scope: M.
- Checkpoint 4: rendered guard suite outcomes identical; production path still tested; suite
  green on Windows and Debian.

### Phase 5: D5 parallelize the runner

- [ ] Task 5.1: isolation audit; write the list of state-touching tests into this plan.
  - Acceptance: every test that touches a real git index or regenerates the manifest is
    listed with its serialization strategy.
  - Dependencies: none (can start earlier). Files: this plan. Scope: S.
- [ ] Task 5.2: `ForEach-Object -Parallel` in `test/run-tests.ps1` with explicit
  ThrottleLimit; serialize the audited tests.
  - Acceptance: suite green 5 consecutive runs; no flaky failures attributable to parallelism.
  - Dependencies: Task 5.1. Files: `test/run-tests.ps1`, `test/templates.tests.ps1`. Scope: M.
- [ ] Task 5.3: re-measure the suite (target under 60 s on 20 cores, median of 5 runs) and
  record it in `docs/analyses/`.
  - Dependencies: Task 5.2. Files: `docs/analyses/` (new record). Scope: S.
- Checkpoint 5: suite under target, green 5x, on Windows and Debian.

## 8. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| jq missing on user machines | init aborts; hooks degrade | loud init error with install commands; one-time warning plus fail open at runtime; docs |
| D1 reverses a recorded decision (ADR-002 D5, followup plan section 8) | process risk | ADR-xxx carries the H-2 evidence; human approval is open question 1 |
| D4 refactor changes what the tests prove | high | one end-to-end spawn per hook stays; per-sample outcomes identical; golden comparison of suite output |
| D5 parallel tests share state | flaky suite | isolation audit first; serialize git-index and manifest tests; 5 consecutive green runs required |
| mawk still required by the engine | engine tests on Debian | the Debian run stays in verification; mawk remains in scope for engine awk only |
| perf targets missed | partial delivery | benchmark checklist: name the limiter before claiming a win; targets are hypotheses until measured |

## 9. Verification (standing gates)

- Every behavioral change gets a failing-first test (repo convention).
- `pwsh -NoProfile -File test/run-tests.ps1` green after each task, plus
  `bash test/vibe-config.tests.sh` in a fresh render.
- After any edit under `stack/`: `pwsh -NoProfile -File test/regenerate-manifest.ps1`, then
  the suite.
- The Debian (mawk) run stays mandatory for the engine awk; jq is required everywhere after
  D1.
- Performance numbers follow the benchmark checklist: median of 5 alternating runs, range,
  and the named limiter.
- The ADR-003 D4 golden diff applies if the engine is ever touched (not planned here).

## 10. Open questions for the human

1. Confirm re-opening the jq-optional invariant (ADR-002 D5 and the followup plan section 8).
   This plan assumes yes; ADR-xxx is the decision record and needs human approval.
2. Runtime behavior when jq is missing on an initialized project: one-time warning plus fail
   open (proposed), or a hard refuse.
3. Engine phase 2 (jq inside the render engine under the ADR-003 golden-diff gate): later, or
   never.
4. Is the D4 hook refactor acceptable, or should the plan keep per-sample spawns and rely on
   D3 + D5 only.
5. Version bump: minor with a migrations note, no migration needed (no deployed projects per
   ADR-002 D4). Confirm.
6. Confirm the sequencing: this plan starts only after audit slices 8 and 10 merge.
