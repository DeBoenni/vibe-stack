# ADR-010: Ship engine awk programs as files; batch parse and manifest spawns

**Status:** Superseded by the [jq-only render engine plan](../plans/jq-only-render-engine/plan.md)
(implemented on branch `feat/jq-only-render-engine-v2`): the shipped awk files are gone —
`skills/vibe-stack-init/scripts/awk/` is deleted, the hash join lives on as the shipped jq
program `skills/vibe-stack-init/scripts/jq/hashjoin.jq` (same shipped-file pattern, JQDIR
check), and all other awk logic moved to jq and in-process bash. ADR-003's D4 golden-diff gate
carried over as the acceptance method. The record below is kept for the decision trail.

**Related:** [ADR-003](ADR-003-keep-awk-batch-dont-rewrite.md) (batch-don't-rewrite
paradigm, D4 golden-diff gate), [ADR-005](ADR-005-render-time-value-validation.md)
(H-1 validation contract), [plan](../plans/test-suite-performance/suite-parallelism/plan.md)
section 5 (phase 3 levers) and section 10 (execution record).

## Context

The round-2 performance plan (section 5, paradigm 4) attributed ~0.85 s of fixed
cost to every engine render: six awk programs re-written from heredocs to the work
dir on every invocation (~171 ms), six separate awk spawns for JSON parsing +
values validation + map-to-plan transform (~340 ms), and several manifest-phase
meta spawns (~333 ms measured on a reduced render). The engine is the H-1 security
hardening path, so every lever had to preserve semantics byte-identically
(ADR-003 D4 golden-diff gate).

## Decision

- **D1 — Ship the six awk programs as real files.** `jsonlib.awk`, `json.awk`,
  `plan.awk`, `render.awk`, `validate.awk`, `hashjoin.awk` live in
  `skills/vibe-stack-init/scripts/awk/`, extracted verbatim from the heredocs.
  The engine loads them via `AWKDIR=$ScriptDir/awk`; a missing file exits 2
  naming the path (new, pinned failure mode). Small one-line awks stay inline in
  the engine, as before.
- **D2 — Batch all JSON-input processing into one awk process.** New
  `parse-inputs.awk` driver over `-f jsonlib.awk -f json.awk -f validate.awk
  -f plan.awk -f parse-inputs.awk` with `-v DRIVER=1`. `json.awk` gained library
  mode: `emit()` writes to `OUT` (default `/dev/stdout`; standalone behavior
  unchanged), parse errors route through `perr()` which additionally records
  `FAILED_FILE` for the bash wrapper, and the record pattern/END are guarded by
  `!DRIVER` (standalone mode — used by the rendered-manifest validation — is
  unchanged). `validate.awk`'s body became `validate_line(rec)`; `plan.awk`
  became `plan_line`/`plan_emit`. The driver creates each output TSV up front so
  the M-3 SIGTERM anchor still sees `defaults.tsv` appear when its parse starts;
  first-failure-wins order (Map, Defaults, StackManifest, Values) is preserved.
- **D3 — Marker protocol keeps the ok:false stdout contract.** Parse failure:
  `perr()` writes `FAILED_FILE<TAB>path` to ERRFILE; the wrapper maps the path to
  the same per-file prefix as the old per-file guards. Values validation failure:
  `fail()` prints the ok:false JSON itself and marks ERRFILE `ANSWERED`; the
  wrapper exits 1 silently. Driver failure with no marker (awk missing, fatal):
  the wrapper emits a generic ok:false line — the contract the old per-file
  guards always emitted.
- **D4 — Boundary hardening (review fixes).** Input paths containing
  TAB/newline/CR are rejected at the boundary (exit 2, message names the path)
  because the driver transports them through a TAB-delimited SPEC file.
  `run_validate`/`run_plan` perr() on getline read errors instead of treating
  them as EOF.
- **D5 — Batch manifest-phase meta spawns.** filesArray + STACK_NAME +
  STACK_VERSION in one awk writing value files read via the `$(<file)` builtin;
  the post-manifest SEEN/UNRESOLVED log split in one awk with `>>` append
  semantics. sha256sum, hashjoin (L-13), the manifest render and the
  rendered-manifest JSON validation are unchanged.

## Verification

- Golden diff old-vs-new engine per lever (ADR-003 D4): full render, dry run,
  adopt, values render, H-1 validation failure, values/defaults/map parse
  errors, bad escape, NUL input — trees, stdout JSON, stderr, exit codes
  byte-identical (records in commit messages and the plan section 10 entry).
- Suite 140/140 at head, including the M-3 SIGTERM anchor, the L-9 message
  matrix, the H-1 validation matrix and the L-13 hashjoin pins; red-first pins
  for the new failure modes (missing awk file, control-char path).
- WSL Debian (mawk 1.3.4, bash 5.2.37) smoke at phase-3 head: old-vs-new full
  renders byte-identical and deterministic across runs; H-1, parse-error and
  boundary probes correct. The full suite cannot run there (no pwsh) —
  smoke-level verification only.
- Measured (medians of 5, machine under concurrent load): full render 2053 ms ->
  1725 ms median (−328 ms, ~16%); suite wall A/B (branch-switched, base = phase-2
  head at 138 tests) 101.1 s -> 94.0 s median (−7.1 s, ~7%). Raw record:
  `../plans/test-suite-performance/suite-parallelism/phase3-engine-timing.txt`.

## Accepted trades and open questions

- New failure mode: missing shipped awk file -> exit 2 (pinned by test).
- awk-missing edge: the old per-file guards printed a (misleading) per-file
  ok:false JSON; the batched wrapper prints a generic ok:false line. Contract
  shape preserved, text differs in that untestable edge.
- Driver state (DRIVER/OUT/CURFILE/ERRFILE/buf/pos) is shared across
  `-f`-concatenated files via globals; comment-hunter's MUST KILL (thread state
  as explicit parameters) and the `!DRIVER` wrapper-split MUST KILL were rejected
  as redesigns of the security-sensitive parse path outside the locked phase-3
  scope — open questions for review.
- Pre-existing, verified identical on base and head (security-auditor Info
  items, not fixed in this phase): `fail()` interpolates decoded keys unescaped
  into ok:false JSON; decoded map field values may carry control chars via `\u`
  escapes into the TSV transport; no containment check that `tgtRel` stays under
  ProjectRoot.
- Pre-existing cross-awk difference (verified on the old engine too): the
  rendered manifest's file ORDER differs between mawk and gawk (`for (i in)`
  iteration order is implementation-defined). Phase 3 preserved each awk's
  behavior exactly; the cross-awk byte difference predates this work — open
  question whether to make plan emission order explicit.
- Measured suite saving (−7.1 s) is far below the plan's 60–65 s estimate; the
  remaining full-render costs (sha256sum over all files, tar write, per-target
  bash -n) are the next lever if the suite floor still dominates after review.
