# Plan: repo-root-aware protected-dir target resolution

> **Status: SUPERSEDED (2026-12-25) — do not execute.** This plan was executed in full on branch
> `feat/root-aware-target-resolution` and abandoned unmerged on 2026-12-25. The measurements, the
> five review rounds and the phase records are ported to
> [analyses/root-aware-target-resolution.md](../../../analyses/root-aware-target-resolution.md);
> the replacement direction is
> [ADR-009](../../../adr/ADR-009-protected-dir-enforcement-in-harness-config.md) (protected dirs are
> harness configuration, the hook stops matching paths). The text below is kept unchanged as the
> decision trail; its unchecked boxes are not work to do.
>
> ~~**Status: DRAFT (2026-12-24) — decisions D1–D7 locked by the human (section 6); not
> started, no tasks ticked.** Base: HEAD `b0cddc8`. **Implementation must run on a new
> feature branch off `dev`** (human addition, 2026-12-24; one feature branch per change,
> PR + human approval into `main`).
> Companion analysis: [analyses/protected-dir-root-aware-matching.md](../../../analyses/protected-dir-root-aware-matching.md)
> (measured baseline, options, findings F1–F7 — read it first).
> Decision record: amendment of [ADR-007](../../../adr/ADR-007-protected-dir-write-targets.md)
> (D3 residual re-scoped) — **pending human approval**; ADR-006 D4 boundary note if the
> fail direction changes. Checkboxes below are the only progress record.~~

## 1. Goal

Close the ADR-007 D3 residual "same-named deeper directory in target position still
denies" by making the guard-shell protected-dir rule **repo-root-aware**: a write target
resolves against the project root (the hook contract guarantees hooks are spawned in the
project root) and is compared against `$PWD/<protected-dir>`, so `.vibe/references/` and
`skills/*/references/` ALLOW while every spelling of the root `references/` keeps DENYing
— without reopening the absolute-path bypass ADR-007 rejected, and without regressing the
126 ms median hook-run budget (simplification Task 3.1).

Non-goals: lexer-grade command parsing (ADR-006 D4 boundary stands); changing the
fail-open hook contract; touching Guard-Git-Commit (its rules are branch/file-pattern
based, not dir-resolution based).

## 2. Precondition: record state at HEAD `b0cddc8`

- ADR-006 D4 (defense-in-depth boundary, documented residuals) and ADR-007 (write-target
  matching per verb class; D3 same-named-deeper-dir residual **accepted**) are Accepted.
- Audit slice 8 delivered the write-target semantics; its rollout note applies to this
  plan too: rendered hooks are project-owned, so initialized projects keep the old rule
  until re-rendered (docs/analyses/bash-project-surface-audit.md, slice-8 rollout note).
- Simplification (0.6.0) delivered: jq-only JSON, hooks 7→5, 126 ms median hook run,
  hot-path spawns eliminated. This plan edits the same guard templates as the proposed
  L-20..L-25 rm-hardening slice — **sequencing locked (D6): this plan lands before
  L-20..L-25**, whose audit findings still need review and decision.
- Dogfood `.vibe/` is current at 0.6.0 (commit `b0cddc8`), so the live hook exhibits the
  residual today (measured 2026-12-24, analysis section 2).

## 3. Measured baseline

See analysis section 2 (probe matrix, 2026-12-24): root writes DENY 10/10 across
spellings; deeper same-named writes DENY 6/6 (the residual); `~/references/y` DENY;
reads ALLOW. Perf baseline: 126 ms median per hook run (simplification Task 5.1 record,
Windows + Git Bash, medians of 5 per the benchmark checklist). Re-measure both at
implementation start; the probe scripts are reproducible from analysis section 2.

## 4. Decisions — locked by the human 2026-12-24 (answers in section 6)

- **D1 — Fail direction on un-normalizable targets:** **deny** (fail-closed, ADR-007
  preference). *Locked: proposal accepted.*
- **D2 — Symlink-intermediate residual (F7):** **accept as ALLOW with a recorded human
  decision** (cp -D… precedent); filesystem resolution not funded. *Locked: accept and
  record.*
- **D3 — Perf budget:** **no regression beyond measurement noise** vs the 126 ms median
  baseline; any spawn increase needs benchmark-checklist evidence. *Locked: proposal
  accepted.*
- **D4 — Helper placement:** normalization helper in generic `stack/hooks/lib.sh`
  (reaches initialized projects via `vibe-stack-update`; old rendered hooks guard with
  `declare -F` and keep the pre-fix shape, M-1 `normalize_cmd` precedent).
  *Locked: proposal accepted.* Note: a lib.sh edit is a `stack/` edit → `pwsh
  -NoProfile -File test/regenerate-manifest.ps1` + full suite required (AGENTS.md
  conventions).
- **D5 — Hardening option:** **measure** the batched `realpath -m` pass (analysis option
  E) in Phase 0, adopt only if inside the D3 budget. *Locked: measure, then decide.*
- **D6 — Sequencing:** **this plan lands before the L-20..L-25 rm-hardening slice**
  (human: those audit findings still need to be reviewed and decided upon). *Locked.*
- **D7 — Rollout:** **authorized** — re-render this repo's dogfood `.vibe/` after the
  template lands (project-owned files), as a separate committed step. *Locked: human
  authorization given 2026-12-24.*

## 5. Tasks

### Phase 0 — Prototype and measure (go/no-go gate)

- [ ] 0.1 Build the prototype matrix script (slice-8 process: proto scripts + vector
  file). Vector set = analysis section 2 baseline (21 vectors) **plus** every ADR-007 D3
  documented-residual pin (bare-dir, attached `-tDIR`, `cpi`, multi-line, quoted-`>`
  text, input redirects, echoed-`cp` text, broken single-operand cp) **plus** new ALLOW
  vectors (deeper same-named writes in every verb class: cp target, cp -t, rm, echo
  redirect, tee operand) **plus** bypass attempts (dot segments, `~`, absolute forms,
  backslash, case variants, quoted targets).
- [ ] 0.2 Implement candidate C (bash-builtin dot-segment collapse + prefix compare
  against `$PWD`, case-folded on Windows) in the proto script; run the matrix; record
  DENY/ALLOW per vector for old vs candidate.
- [ ] 0.3 Measure candidate E (batched `realpath -m`) per D5 (measure, then decide);
  record spawn count and hook-run median vs the 126 ms baseline (medians of 5,
  benchmark-checklist).
- [ ] 0.4 **Go/no-go:** zero NEW=ALLOW on root-protected writes across all spellings;
  deeper same-named writes ALLOW in every verb class; every remaining ALLOW on a
  protected write is listed as a proposed residual for human acceptance (D1/D2). No-go →
  record why, stop, report to the human.

### Phase 1 — Red tests

- [ ] 1.1 New Test-Case pins in `test/templates.tests.ps1`: deeper same-named write
  ALLOWs (all verb classes), root write DENYs via every spelling (relative, `./`,
  absolute MSYS, absolute Windows, dot segments, backslash, case, quoted), reads ALLOW.
  Run on unmodified HEAD → must FAIL (red).
- [ ] 1.2 Extend the rendered guard suite Part 2b
  (`templates/tests/vibe-config.tests.sh.template`) with the deeper-dir ALLOW pins and
  the spelling-matrix DENY pins, keeping the existing skip contract (empty/absent list →
  note; degenerate zero-usable-dir values → loud canary).

### Phase 2 — Implement

- [ ] 2.1 Implement the normalization helper (D4 placement) and rewire the
  protected-dirs loop in `templates/hooks/Guard-Shell-Command.sh.template` to
  resolve-then-compare; keep every existing verb-class rule shape (ADR-007) intact —
  only the target-identity test changes.
- [ ] 2.2 Keep the fail-open contract: normalization failure → documented behavior per
  D1, never a crash; older lib.sh without the helper → `declare -F` guard keeps the
  pre-fix any-position shape (fail-open contract, M-1 precedent).
- [ ] 2.3 If `stack/hooks/lib.sh` changed: regenerate the stack manifest
  (`pwsh -NoProfile -File test/regenerate-manifest.ps1`).

### Phase 3 — Green

- [ ] 3.1 Repo suite green: `pwsh -NoProfile -File test/run-tests.ps1` (from Git Bash).
- [ ] 3.2 Fresh-render guard suite green (default render + `PROTECTED_DIR_LIST='references/'`
  protected-values render), including the extended Part 2b pins.
- [ ] 3.3 Live probe matrix (analysis section 2 script) re-run against a fresh render:
  root writes DENY 10/10, deeper writes ALLOW, reads ALLOW.

### Phase 4 — Performance

- [ ] 4.1 Measure hook-run median (medians of 5, same timing primitives as the
  simplification Task 5.1 record) against the 126 ms baseline; record in the plan.
  Regression beyond D3 → back to Phase 0 (batch or builtin-ize).

### Phase 5 — Review rounds

- [ ] 5.1 security-auditor pass (report-only persona): bypass hunt on the new
  resolution logic (dot segments, symlinks, Windows forms, case, quoting, compounds).
- [ ] 5.2 code-reviewer pass: correctness of the normalization helper, fail-open
  contract, regex safety (ReDoS probe on any new/widened anchor — MSYS now, glibc gate in
  Phase 7).
- [ ] 5.3 Every proposed NEW=ALLOW residual from Phase 0/5 gets an explicit recorded
  human acceptance **before merge** (cp -D… precedent, 2026-12-22); pins added for each
  accepted residual.

### Phase 6 — Docs

- [ ] 6.1 Amend ADR-007: D3 residual re-scoped (removed or narrowed), status note,
  alternatives section updated with the measured prototype results.
- [ ] 6.2 ADR-006 D4 boundary note if the fail direction or residual set changed.
- [ ] 6.3 `docs/runtime-environments.md` hook-writing rules + template header comments
  updated (ADR-006 D4 convention: residual documentation stays in template headers).
- [ ] 6.4 `docs/README.md` index entry; `CHANGELOG.md` entry; this plan's status block
  updated with commits and measured results.

### Phase 7 — Release mechanics and rollout

- [ ] 7.1 Stack version bump + `migrations` note in `stack/manifest.json` telling
  initialized projects to re-render their hooks (0.6.0 note pattern: template files are
  project-owned, `vibe-stack-update` never overwrites them).
- [ ] 7.2 Debian/glibc ReDoS probe on any new/widened anchor (standing gate carried from
  ADR-007 consequences).
- [ ] 7.3 Dogfood rollout (D7): re-render this repo's `.vibe/` with the proven values
  (`/tmp/values.json` process from commit `b0cddc8`), verify guard tests, commit
  separately.
- [ ] 7.4 Human review via PR (never push to main).

## 6. Questions for the human — answered 2026-12-24, locked before Phase 1

1. D1 fail direction on un-normalizable targets?
2. D2 symlink residual: accept-and-record or fund resolution?
3. D3 perf budget number?
4. D4 helper placement (lib.sh vs template-inline)?
5. D5 fund the batched-realpath hardening measurement?
6. D6 sequencing vs the L-20..L-25 slice?
7. D7 dogfood re-render authorization?

**Answers**

1. Let's go with the proposal
2. Accept and record
3. Let's go with the proposal
4. Add the helper to the lib.sh and so on, in line with your proposal.
5. Measure and then decide
6. Before L-20..L-25, as these audit findings still need to be reviewed and decided upon.
7. I authorize the re-render, as a seperate commited step.

## 7. Verification commands

```bash
# repo suite (from Git Bash on Windows)
pwsh -NoProfile -File test/run-tests.ps1
# guard tests on the live dogfood .vibe/
bash test/vibe-config.tests.sh
# stack manifest regen, only if stack/ changed
pwsh -NoProfile -File test/regenerate-manifest.ps1
# probe matrix (analysis section 2; script reproducible from the analysis record)
```

Quality floor: CONSTRAINTS.md applies unchanged — no skipped or deleted tests without a
recorded reason, no weakened pins; every accepted residual is a recorded human decision
with a pin, not a silent one.
