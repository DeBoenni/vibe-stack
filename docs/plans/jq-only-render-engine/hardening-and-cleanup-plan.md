# Plan: jq-only render engine — hardening, cleanup and modernization follow-ups

> **Historical record — IMPLEMENTED on `feat/jq-only-render-engine-v2`, merged via PR #1, released in 0.7.0 — Phases 1-3 complete.** Review rounds 1-5 (code-reviewer + security-auditor + interrogator, every
> phase boundary and a closing adversarial round) each found something the previous round
> missed; see the review-round table near the end.
> Companion to [plan.md](plan.md) (the implemented v2 rewrite on `feat/jq-only-render-engine-v2`).
> This plan collects the findings of the post-implementation review (golden-diff 9/9,
> suite 164/0, vibe-config guard 32/0, code-reviewer + interrogator + security-auditor
> personas, mutation probes) into ordered, individually verifiable tasks.
>
> **Standing gate after every task:** `bash test/golden-diff.sh` 9/9 ·
> `pwsh -NoProfile -File test/run-tests.ps1` all green (one suite per worktree, from Git
> Bash) · `bash test/vibe-config.tests.sh` 32/0. One conventional commit per task;
> PR + human approval to merge.

## 1. Overview

The v2 rewrite eliminated awk from the project surface at a measured, human-accepted cost of
+23% full-render time on Windows/MSYS (old 1847 ms vs new 2266 ms median, 7 interleaved
pairs, non-overlapping ranges). The review found the port faithful — every accepted drift in
plan.md §6.12 reproduced exactly under adversarial probing — with a short list of leftovers:
test-coverage gaps, one unguarded contract corner, two pre-existing hardening warts, and a
set of simplification opportunities now safe to attempt because the golden-diff gate
proved non-vacuous under mutation.

## 2. Decisions (settled with the human, 2026-12, review session)

| # | Question | Decision |
|---|---|---|
| D1 | Deep-chain contract: the 10-pass cap leaves `{{L11}}`/`{{CA}}` in the output with exit 0, contradicting the header's "no `{{NAME}}` may remain … exits 1, writes NOTHING" | **Strict:** any `{{...}}` remaining after the cap is logged UNRESOLVED → exit 1, nothing written. Matches the header; fail-closed. The two pinned tests flip to expect the abort. No shipped template hits the cap, so no real render changes. |
| D2 | H-4 stray-CR: `gamma\r\r\n` in a non-`.sh` template renders `\r\r\n` (old MSYS awk stripped one CR); the rewritten H-4 test only feeds pure CRLF | **Fix the renderer:** collapse `\r\r\n` → `\r\n` in the EOL handling, and add a double-CR fixture so the "no `\r\r` out" half is actually pinned. No conflict with accepted drift F2. |
| D3 | Retry the declined perf fast paths (directive-line fast path, `$(<file)` slurp) | **Skip.** Measurement-only: re-measure on Linux and record per-platform numbers. The +23% on MSYS stays the accepted cost of awk elimination. |
| D4 | Test-suite concurrency: all temp paths are GUID-unique; concurrent full-suite runs fail only from load (timing-sensitive tests) | **Document only:** "one full suite per machine/worktree at a time" in `testing-patterns.md` + `troubleshooting.md`. No code change. |
| D5 | Optional strictness tightenings (UTF-8 BOM, NaN/Infinity, duplicate keys, JSON input size cap) | **Documented, not enforced.** They remain accepted drifts in plan.md §6.12; no enforcement code. |

## 3. Task list

### Phase 1 — Close the review findings (all small, independent)

- [x] **Task 1: Pin the full stack-authored-name ban.** Extend the `TOOL_PERMISSIONS`
  matrix test in `test/templates-05-validation-h1.tests.ps1:258` to `PERSONA_SCOPE` and
  `ACTIVE_MODEL_LINE` (banned at `render-templates.sh:332` but currently unpinned — a
  mutation removing `PERSONA_SCOPE` from the `case` pattern produced 0 failures).
  **Acceptance:** values.json with either name exits 1 with the `ok:false` contract and
  writes nothing; removing a name from the pattern fails the suite. **Files:** 1 test
  file. **Scope:** XS. **Depends:** none.
  *(Done: one matrix test over all three names, asserting the exact ok:false line and
  "nothing written" per name; mutation-verified — dropping `PERSONA_SCOPE` from the case
  pattern now fails the group.)*

- [x] **Task 2: Fix the stray-CR (`\r\r`) regression and make H-4 non-vacuous** (D2).
  Collapse `\r\r\n` → `\r\n` in `render_job`'s EOL handling; add a double-CR / stray-CR
  fixture to the H-4 test in `test/templates-10-pins.tests.ps1:569`.
  **Acceptance:** no `\r\r` in any rendered non-`.sh` output; golden-diff stays 9/9 (no
  shipped template contains CR); the new fixture fails if the collapse is removed.
  **Files:** engine + 1 test group. **Scope:** S. **Depends:** none.
  *(Done: CR runs collapse before the EOL decision; the H-4 test now also renders
  `gamma\r\r\ndelta\r\n` and asserts `gamma\r\ndelta\r\n`. RED observed first —
  `<CR><CR><LF>` — then green; golden-diff 9/9.)*

- [x] **Task 3: Output-path containment on install-map fields.** At ops-build time
  (after `render-templates.sh:766`), resolve `$stage/$tgtRel` and `$ProjectRoot/$tgtRel`
  and refuse `..` segments or rooted paths — makes the tar-path containment deliberate
  and closes the no-tar-fallback `cp` escape (security-auditor LOW; pre-existing, at
  parity with the old engine).
  **Acceptance:** pin test with `target: "../escaped.txt"` and an absolute target exits
  non-zero naming the entry on both write paths; a `../`-free map renders unchanged.
  **Files:** engine + 1 test group. **Scope:** S. **Depends:** none.
  *(Done: `path_contained` runs once per plan entry, before anything is staged, so it is
  upstream of both write paths. **Review round 1 widened it**: the security-auditor and the
  code-reviewer each *proved* two bypasses of the first version — `..\..\win.txt` (MSYS
  resolves `\` as a separator; the check split on `/` only) wrote outside the root even under
  `-DryRun` and on the abort path, and a decoded TAB/LF in a target forged extra unchecked
  `plan.tsv` ops. It now also refuses backslashes, TAB/CR/LF, empty and `.` segments, and is
  applied to `source` as well (the audit's read-side finding). Pinned with `../`,
  `a/../../`, `/tmp/…`, `..\..\…`, `a\..\…`, `./…`, the TAB/forged-row vector, an empty
  target and an escaping source — each run twice (plain and `-DryRun`) with the project one
  level below a fresh outer dir, asserting the outer dir stays empty and nothing appears
  beside the temp root. Mutation-verified: deleting the backslash rule fails the pin.
  **Rounds 2-3 widened it twice more**: `mode` and `class` were still decoded into the same
  TAB-delimited transport without a check (a TAB in `mode` or an LF in `class` re-split the
  row into an op whose paths were never checked - proven with a real overwrite outside the
  root, under `-DryRun` and on the abort path), so every decoded field now refuses TAB/CR/LF
  and `mode` must be one of the four known modes; and the no-tar `cp` fallback followed a
  symlinked directory (and, at the final path component, a symlinked or hard-linked file), so
  it now refuses symlinked components and unlinks the destination before copying. Pins for all
  of it are in `templates-04`, each failing with its guard removed.)*

- [x] **Task 4: JSON-escape the stdout arrays.** Pipe unresolved names
  (`render-templates.sh:989`) and seen names (`:1038`) through the existing
  `json_err_escape` so `ok:false`/`ok:true` stdout is always valid JSON (a template token
  containing `"` currently emits invalid JSON — pre-existing parity, now a deliberate
  hardening recorded in §6.12).
  **Acceptance:** template with `{{A"B}}` emits parseable JSON (`jq empty` passes); pin
  test added. **Files:** engine + 1 test group. **Scope:** XS–S. **Depends:** none.
  *(Done: both arrays escaped. **Review round 1 changed the encoder**: escaping through
  `$(json_err_escape …)` costs one fork per name, so the escaping moved into a nameref
  out-param (`json_err_escape_to`) with `json_err_escape` kept as the stdout wrapper for the
  one-shot error paths. `test/templates-04…` pins the `{{A"B}}` case with System.Text.Json
  (strict RFC 8259 — stricter than `jq empty`); the pin fails with the escaping removed. The
  `bash -n` failure line was the one remaining unescaped `ok:false` interpolation and now
  escapes `$tgtRel` too. Microbenchmark after the change (Git Bash, same harness and host
  state, 3 interleaved pairs): out-var 169–173 ms vs fork 172–175 ms — no fork cost there;
  the reviewer's +28% did not reproduce on this host, and the same harness later measured
  1.6–2.1 s for a full render, so these numbers are load-dependent and are presented as
  "no measurable difference", not as a speedup. The encoder is fork-free by construction,
  which is the property that was wanted.)*

- [x] **Task 5: Strict deep-chain contract** (D1). After the 10-pass loop in
  `render_job`, run one detection-only pass: any remaining `{{...}}` is logged
  UNRESOLVED → the existing abort fires (exit 1, nothing written). Flip the two pinned
  tests in `test/templates-04-engine-control.tests.ps1` (chain-12 at :403, cyclic at :420)
  to expect exit 1 + no write; the header text then becomes true as written.
  **Acceptance:** 12-link chain and cyclic defaults both exit 1 with `ok:false` and write
  nothing; golden-diff 9/9 (its fixtures never reach the cap); suite green.
  **Files:** engine + 1 test group. **Scope:** S. **Depends:** none.
  *(Done: `render_mark_leftovers` reuses render_pass's token classification; both pins
  flipped (RED first: both wrote a file and exited 0) and now assert the abort naming
  `L11` / `CA`. golden-diff 9/9, suite 158/0.)*

- [x] **Task 6: Doc/nit batch.** Quote `"${Values:+"$Values"}"` at `render-templates.sh:116`;
  record in plan.md §6.12 the raw-NUL error-message drift and the Task-4 stdout-escaping
  hardening; fix the stale "905 lines / lines 137–481" numbers in plan.md §3; record D5
  (strictness tightenings stay documented-only).
  **Files:** engine (1 line) + plan.md. **Scope:** XS. **Depends:** none.
  *(Done: quote applied; plan.md §1/§3 label the pre-rewrite numbers with the pinned ref;
  §6.12 gains the raw-NUL stderr drift plus an amendment block covering Tasks 2–5 and D5.)*

### Checkpoint: after Phase 1
- [x] `bash test/golden-diff.sh` 9/9
- [x] Full suite green from Git Bash (one suite per worktree); `bash test/vibe-config.tests.sh` 32/0
- [x] Mutation spot-checks still caught: boundary inversion in the directive matcher → golden-diff fails (5 scenarios); fixpoint cap change (10→2) → templates-04 fails
- [x] Human review of the Phase 1 diff before Phase 2 — persona reviews run (code-reviewer +
      security-auditor on `83cae50^..eecdd86`); the human gate is the PR approval — done: PR #1 approved and merged, released in 0.7.0

### Phase 2 — Simplification (each refactor behind the golden-diff gate)

- [x] **Task 7: One directive grammar instead of three.** Merge `render_find_default`
  (13 ln), `render_extract_defaults` (26 ln), `render_is_directive` (18 ln) into a single
  matcher returning offset/name/value, so the `# default:` / `<!-- default:` grammar
  lives in one place.
  **Acceptance:** golden-diff 9/9, suite green, boundary-inversion mutation still caught.
  **Files:** engine only. **Scope:** M. **Depends:** Task 2 (do not commit both together).
  *(Done: `render_parse_directive` parses the line once and reports the anchored flag plus
  name/value; the other two are thin wrappers. The gate caught the merge mid-flight (an
  off-by-one on the keyword offset failed 5 golden-diff scenarios); the nameref out-vars
  needed locals that cannot shadow them (`pname`/`pval`), which the reviewer confirmed
  independently by renaming them back. Boundary-inversion mutation still fails golden-diff;
  suite 158/0.)*

- [x] **Task 8: Build plan.tsv in one jq program.** Replace the two bash read loops that
  turn map.tsv into the `planMode/planSrc/...` arrays and back into plan.tsv with one
  `jq -Rn` emitting plan.tsv directly (document order preserved).
  **Acceptance:** emitted plan.tsv byte-identical to today's; golden-diff 9/9; install-map
  integrity tests green. **Files:** engine only. **Scope:** S. **Depends:** none.
  *(Done: one `jq -Rnr --rawfile` program selects and orders the four fields per entry;
  the four collections and the `sort -n` fork are gone. It deliberately does NOT decode —
  tokens stay @json-encoded and are decoded and validated in the loop afterwards, so the
  validate-before-transport property both reviewers kept testing is preserved. Suite 159/0.)*

- [x] **Task 9: Single EOL normalizer.** Fold the LF-strip / `\r\n`→`\n` collapse /
  sep-rejoin in `render_job` into one `normalize_eol` function (the home of the Task-2
  fix, making the H-4 contract auditable in one place).
  **Acceptance:** golden-diff 9/9; H-4 tests incl. the Task-2 fixture green.
  **Files:** engine only. **Scope:** S. **Depends:** Task 2.
  *(Done: `normalize_eol` owns collapse → CRLF decision → LF strip → rejoin → directive-line
  drop; `render_job` calls it between the fixpoint and the leftover scan. H-4 pin and
  golden-diff 9/9 unchanged; suite 160/0.)*

- [x] **Task 10: `hashjoin.jq` unescape via gsub.** Replace the char-recursion in
  `unescape_name` with the two-step string-form `gsub` pattern already used for `esc`
  (string-form regexes are required for the winget jq build).
  **Acceptance:** L-13 tests byte-identical (GNU escaped-filename join + join-miss abort).
  **Files:** `scripts/jq/hashjoin.jq` only. **Scope:** XS. **Depends:** none.
  *(Done: one `gsub` with a named capture; it needs no "two-step" because the alternation
  keeps the left-to-right semantics — verified equal to the recursion on the shapes that
  matter (empty, plain, doubled backslash, `\n`, an unknown escape, a trailing lone
  backslash, doubled-backslash-then-n) and by the L-13 pins. `hashjoin.jq` 48 → 42 lines at
  this point, 44 after the round-6 `tojson` change.)*

### Checkpoint: after Phase 2
- [x] golden-diff 9/9, suite green, vibe-config 32/0
- [ ] Engine line count did not grow; `render-templates.sh` stays a single shipped script
  (repo convention — do not split into lib + driver)
  **Not met, recorded honestly:** measured per commit (`git show <c>:… | wc -l`), 1167 lines
  before Phase 2 → **1248** at HEAD (+81) = refactors **+22** (Task 7 +8, Task 8 +6, Task 9 +8,
  Task 10 0 in `render-templates.sh`) + reviews **+59** (rounds 1-3 +30, round 4 +4, round 5
  +25, and the comment-trim pass −0/+4). `hashjoin.jq` went 48 → 44. So the four refactors are
  roughly line-neutral and the hardening is what grew the file. Against the pre-Phase-1 engine
  it is 1043 → 1248 (+20%). No line was added for its own sake: each round's additions
  correspond to a finding with a pin that fails when the code is removed, and the final
  comment-trim pass took ~23 comment lines back out of that delta. The single-script convention
  holds: `scripts/render-templates.sh` plus `scripts/jq/hashjoin.jq`, no lib/driver split.

### Phase 3 — Documentation and measurement (no engine changes)

- [x] **Task 11: Per-platform performance numbers** (D3). Run the interleaved A/B harness
  (old engine @ `43162d4` vs v2; ≥5 pairs + warmup, medians and ranges) on Linux as well
  as Git Bash/MSYS; record both in plan.md and `docs/runtime-environments.md`, stating the
  +23% MSYS figure is the accepted cost of awk elimination.
  **Acceptance:** numbers recorded with run count, range, and limiter (bash line-processing
  floor on MSYS). **Files:** docs only. **Scope:** XS. **Depends:** none.
  *(Done for MSYS, **Linux not run**: WSL Debian is present but has no jq, and installing
  one changes the user's distro — recorded as a gap in `docs/runtime-environments.md`
  rather than quoting MSYS numbers as Linux ones. MSYS, warmup + 5 interleaved pairs, full
  136-file map: old 1549–1770 ms, new 2076–2155 ms (medians 1.6 s vs 2.1 s; a second run of
  the same harness measured 2.6–2.8 s for the new engine, so treat ±25% as host load). The
  refactors themselves are neutral: pre-refactor engine 2059–2108 ms vs current 2048–2086 ms
  on the same harness. Limiter is bash line processing on MSYS, not jq.)*

- [x] **Task 12: Concurrency note** (D4). Add "run one full suite per machine/worktree at a
  time — concurrent runs fail timing-sensitive tests under load (temp paths are already
  GUID-unique)" to `.vibe/references/testing-patterns.md` and `docs/troubleshooting.md`.
  **Files:** 2 docs. **Scope:** XS. **Depends:** none.
  *(Done in three places: the `testing-patterns` template (so every initialized project gets
  it), the repo's dogfood copy, and a troubleshooting entry naming the timing-sensitive test
  classes so a load-induced failure is recognisable.)*

- [x] **Task 13: jq-variance housekeeping.** Keep the manual jq 1.6 vs 1.7+ number-literal
  run documented in `docs/runtime-environments.md`; optionally extend the init probe message
  in `check-prerequisites.sh` to mention the exponent-form nuance (OQ-3 in plan.md).
  **Files:** docs, optionally 1 script line. **Scope:** XS. **Depends:** none.
  *(Done: the section already existed and was kept as written. The optional probe clause is
  deliberately skipped — an availability abort message is the wrong place for a
  render-semantics nuance, and the docs already carry it.)*

### Review rounds (personas ran on every phase boundary)

| Round | Personas | Outcome |
|---|---|---|
| 1 | code-reviewer + security-auditor on `83cae50^..eecdd86` | REQUEST CHANGES. Both **proved** containment bypasses (backslash separators on MSYS; TAB/LF forging of `plan.tsv` rows) — the writer of the check had only tested `/`-separated escapes. Also: the seen-array escaping cost a fork per name, Task 5's test flips were uncommitted (committed range was red), the plan.md §3 citation pointed at the wrong tree. All fixed in `671dfbe`. |
| 2 | both, re-verifying `671dfbe` | Both found the **same** remaining hole independently: `mode`/`class` were unvalidated and re-split `plan.tsv` into unchecked ops (proven with a real overwrite outside the root, under `-DryRun` and on the abort path). The reviewer additionally proved the symlinked-directory + no-tar-`cp` bypass. Fixed in `b63e3eb` (per-field hygiene + mode enum + symlink guard). |
| 3 | both, re-verifying `b63e3eb` | Round-2 findings CLOSED for directory components; the auditor's **new** finding: the guard skipped the final path component and `cp` follows a hard link too → unlink-before-copy fix (`dfe8978`) with a hard-link and symlink pin. Reviewer reviewed Task 7 separately and approved it (30 directive shapes + full map byte-identical, three mutations confirming the delicate rules are load-bearing). |
| 4 | code-reviewer on `2a1f19d..c8305e4` (closing round) | REQUEST CHANGES on documentation only: two line-count components in the checkpoint note were wrong (`hashjoin.jq` 48 → 42, Task 9 +8, Task 10 −6), two engine comments asserted the reviewer's unreproduced "+28%" as measured fact, and `render_parse_directive`'s reserved-name list still named the deleted functions' locals. Also recommended escaping `class` in the hash join (it was the one field interpolated raw) and cross-referencing the duplicated `records` split. All fixed in the commit that follows this one. |
| 5 | interrogator on `2a1f19d..c8305e4` (closing round, adversarial) | Five findings, each reproduced against the real engine and then re-run against the pre-rewrite engine at `43162d4` (`git archive` into `/tmp/bench`) to separate regressions from parity. **F5 (defect, fixed):** a template whose last line ended with a bare CR and no LF looked like a CRLF file to the line-join and was written back CRLF. Parity here turned out to be *host-dependent*, not settled: the old engine set no `BINMODE` and tested `index(text,"\r\n")>0` over the same LF-joined slurp, so Git Bash's text-mode awk dropped the CR before awk saw it (measured) and wrote LF, while a byte-exact awk would have written CRLF. LF is therefore a contract choice, recorded as accepted drift F3 in plan.md §6.12, not a restored old behaviour. **F1 (contract violation, fixed):** a value that introduces a placeholder on the *last* substitution pass puts it on a line that is then dropped as a directive, so nothing scanned it and the render reported `ok:true` while its header promises no `{{NAME}}` survives. **F2, F3, F4 (parity, recorded not fixed):** see the follow-ups below. All three new pins were mutation-checked: disabling each fix fails the matching pin with the exact reported symptom. |
| 6 | interrogator + comment-hunter on `9c45a9b..HEAD` (final review of the delta) | **No behavioural defect found.** The interrogator pushed 13 EOF/CR shapes through both engines (bare CR at EOF, CR CR, LF CR, a lone CR, empty, CRLF-only, CRLF with a trailing bare CR, NUL) and confirmed F3 by run in *both* awk modes; it could not make a `{{NAME}}` disappear through the dropped-line sink (ref value, `-Values`, defaults, markdown form, a placeholder split across the drop boundary, two dropped lines, malformed names) and could not make the sink abort a legitimate render; and it proved the `tojson` switch strictly better than awk's escape (backslash, quote, 0x01 and CR each produced an unparseable line before). Its two documentation findings are fixed: F3 now scopes "stays LF" to templates with no genuine CRLF, and the "more than one trailing CR" scope lives in plan.md §6.12 rather than only in a code comment. The comment hunter deleted ~23 of the ~30 comment lines this delta added — reviewer attributions and decision history now live only in this plan — and rewrote two comments whose stated reason was wrong (the re-read was claimed to fire "only for CRLF-bearing templates", which is false for the very case it handles; the out-var invariant's real hazard is a nameref append creating a global that leaks into the next job, not the fast path). One unrelated regression surfaced and is reverted: `.gitignore` had been emptied, silently un-ignoring `graphify-out/` and `.audit/`, which AGENTS.md and the guard tests treat as ephemeral. |

Lesson worth keeping: containment written from one platform's mental model of "path
separator" failed three times in a row — the fix that finally held validates *every* field of
the transport and replaces the destination rather than following it.

### Follow-ups recorded but not fixed (round 5, verified as pre-rewrite parity)

These behave identically in the pre-rewrite engine at `43162d4`, so they are not regressions
introduced by this branch. They are written down as candidates for a later change, with the
measurement that established parity. (The two round-5 findings that did *not* survive the
parity check were fixed above; F5 turned out to be host-dependent rather than parity, which is
why it is recorded as accepted drift F3 in plan.md §6.12 instead of a restored behaviour.)

- **The tar write path replaces a user file with a directory** when a map target's parent
  chain collides with an existing regular file. `cp` on the no-tar fallback fails instead.
  Parity: reproduced on `43162d4` and on this branch.
- **A failed write in the no-tar fallback can leave earlier files written and print no
  `{"ok":false}` summary** — the abort after the first successful `cp` is not a transactional
  write. Parity: same on `43162d4`; the containment checks themselves run before any write.
- **`-->` is trimmed from a `#`-form comment default too**, not only from the markdown form.
  Parity, and now documented as the grammar in the header rather than left implicit.
- Unverified and therefore not claimed either way: a `tar` failure mid-extraction, real
  (non-junction) symlinks on Linux for the containment pins, and a `sha256sum` line ending in
  a bare newline. Each needs a host-specific probe before it can become a finding.

Closed from the same review, not left as a follow-up: `hashjoin.jq` built its record by string
interpolation through a hand-rolled `esc`, so a field carrying a C0 byte the engine's field
check does not enumerate (anything other than TAB/CR/LF) produced an invalid `files.jsonl`
line. The record is now an object serialized with `tojson`, which lets jq own the escaping;
the helper is gone and a pin feeds it a `class` containing `0x01`. Non-vacuity check: the
pin fails against the previous `esc` version with "no raw control byte may reach the emitted
line".

### Checkpoint: complete
- [x] All Phase 1–3 checkboxes done; CHANGELOG (Unreleased) entry written; this plan's
  checkboxes are the only progress record
- [x] Golden-diff 9/9, suite green, vibe-config 32/0 on the final tree
- [x] PR opened for human review and approval: [#1](https://github.com/DeBoenni/vibe-stack/pull/1)
  against `dev` (the branch fork point and the ref golden-diff pins; `main` is still the initial
  commit). Merge waits for the human.

## 4. Risks and mitigations

| Risk | Impact | Likelihood | Mitigation |
|---|---|---|---|
| Task 5 (strict cap abort) breaks a real project template that chains >10 deep | High | Low (no shipped template does; golden-diff proves it) | golden-diff 9/9 gate; the abort names the leftover placeholder |
| Task 2/9 EOL changes alter bytes for some CRLF template | Medium | Low (no shipped template contains CR) | golden-diff 9/9 + the new double-CR fixture + H-4 pin |
| Phase 2 refactors reintroduce semantic drift | High | Medium | each refactor is its own commit with golden-diff + mutation spot-check; revert the commit, not a fix-forward |
| Task 3 containment check rejects a legitimate map entry | Medium | Low | check only `..` segments and rooted paths after resolution; pin test covers the allowed shapes |

## 5. Open questions

None — all decisions settled in section 2. New questions raised during implementation go here
with a human decision before the affected task proceeds.

## 6. References

- [plan.md](plan.md) — the implemented v2 rewrite (accepted drifts in §6.12, OQ answers in §10)
- Review evidence: golden-diff 9/9, pwsh suite 164/0, vibe-config 32/0, mutation probes
  (boundary inversion → 4/5 golden-diff failures; cap 10→2 → 2 failures in templates-04;
  PERSONA_SCOPE removal → 0 failures; round 5: disabling the dropped-line scan → the new
  placeholder pin fails with `ok:true`, disabling the EOF-CR re-read → the bare-CR pin fails
  with manufactured CRLF), A/B benchmark (1847 vs 2266 ms median, 7 pairs)
- `.vibe/references/security-checklist.md` — threat model behind Tasks 3 and 4
- `.vibe/references/testing-patterns.md` — suite conventions (Task 12 target)
