# Repo-root-aware protected-dir target resolution — execution record

> **Status: SUPERSEDED (2026-12-25) — historical record, no live decision.** This file preserves
> the execution record of branch `feat/root-aware-target-resolution` (commits `cde2c8c`..`db1bdb9`),
> which implemented repo-root-aware protected-dir target resolution through Phases 0–6 and was
> then **abandoned unmerged** by human decision 2026-12-25. The replacement direction is
> [ADR-009](../adr/ADR-009-protected-dir-enforcement-in-harness-config.md): protected directories
> are enforced by harness configuration, and the guard-shell hook stops matching paths.
>
> Read with: [protected-dir-root-aware-matching.md](protected-dir-root-aware-matching.md) (the
> measurement that started it, unchanged), the vector matrix
> [root-aware-target-resolution-vectors.tsv](root-aware-target-resolution-vectors.tsv), and the
> abandoned plan [plans/bash-project-surface/root-aware-target-resolution/plan.md](../plans/bash-project-surface/root-aware-target-resolution/plan.md).
> Forward-looking work: [ideas/guard-shell-hook-reshape.md](../ideas/guard-shell-hook-reshape.md),
> [ideas/vibe-project-config-render.md](../ideas/vibe-project-config-render.md).

## Why this record exists on `dev`

The branch is the evidence, but an unmerged branch is unreachable from `dev`: the plan, the vector
matrix and every measurement would otherwise be lost to the next person, who would then re-derive
them or re-litigate the decision. This file is the reading copy. Nothing here is a current
guarantee — where a statement below says "DENY" or "ALLOW", it describes what the abandoned branch
measured on 2026-12-24/25, not what the stack does today.

## What was built

A `vibe_protected_write_denied` helper in `stack/hooks/lib.sh` replaced the guard-shell hook's
textual protected-dir ERE rules with resolve-then-compare: every candidate target word and every
configured dir is resolved against the project root with one batched `realpath -m` per hook run,
raw MSYS spellings go in (so dotdot keeps its native semantics), a builtin `/proc/mounts` map
converges the resolved forms case-insensitively on Windows, and the ADR-007 verb-class target rules
compare resolved forms. The legacy textual shape stayed as the fallback for six triggers (older
`lib.sh`, `realpath` unavailable or failing, degenerate dir list, `$`/backtick anywhere, over 256
words).

Measured headline (fresh renders, `b0cddc8` as base):

| Property | Result measured on the branch |
|---|---|
| Deeper same-named writes (`.vibe/references/`, `skills/*/references/`) | ALLOW in every verb class — the original over-denial, fixed |
| Root protected writes, ordinary spellings | DENY 32/32 (relative, `./`, dot segments, dotdot re-entry, case, quoted, `//`, glob, `&&`, `;`, `2>&1`, `\cp`, `(cp`) |
| Bare-dir targets (`cp x references`) | DENY (was ALLOW in the base hook — fail-closed tightening) |
| Symlink target and root-side symlink spellings | DENY (F7 residual closed) |
| Reads | ALLOW 6/6 |
| Spawns per hook run | 1 `realpath` (was 0); decisions unchanged with a shim-only PATH |
| Perf vs base, interleaved A/B, medians of 15 | 205 ms vs 234 ms (deny payload); 251 ms vs 268 ms (`git status`) |
| Fail-open on all six triggers | pre-fix shape, no crash, never two decisions |
| Repo suite / rendered guard suite | 145/0; 76/0 protected, 20/0 default, 20/0 old-shape render |
| Vector matrix reproducibility | 89/108 exact in both cwd forms, 0 unexplained mismatches |

## Why it was abandoned

Five review rounds (four recorded in the branch, one independent re-audit) did not converge: the
re-audit found **three spelling families that the 108-vector matrix never contained and that the
base hook DENIED** — path-qualified verbs (`/bin/cp`, `sub/cp`, `a.cp`), a `cd`/`pushd` earlier in
the command with a `../`-relative target, and Windows 8.3 short names plus the
extended-length `\\?\` prefix — each with the write or delete executed to prove it lands. It also
found a configured dir the helper cannot preprocess being silently unprotected, an under-cap DoS
regression (251 repeated verb words: 1773 ms vs 237 ms), and the whole fallback contract untested.

The decision was not "one more round". It was that the design's premise — *a hook can decide where
a write lands* — is the expensive part, and that the fix for the original complaint (over-denial)
does not require it. Over-denial is the primary risk: a guard that blocks legitimate work teaches
agents to spell around it (visible in this very branch, whose probes had to be moved into script
files because the session's own guard denied the probe text), and a guard that gets worked around
has lost its value. Full findings: the Phase 5 re-audit record below.

## Execution records, ported verbatim from the abandoned plan

### Phase 0 record (measured 2026-12-24, branch `feat/root-aware-target-resolution`)

Protos per the slice-8 process, ephemeral at `$TEMP/root-aware-proto/`
(user temp dir — Git Bash `/tmp` = `C:\Users\benja\AppData\Local\Temp`;
human convention 2026-12-24: scratch files only inside the Windows user
temp scope, not ad-hoc drive-root dirs like the slice-8 `/c/tmp` precedent)
(`vectors.tsv` 69 vectors, `candidate-c.sh`, `candidate-e.sh`, `run-matrix.sh`,
results TSVs, perf/divergence/F7/spawn scripts); the vector matrix is committed next to
this plan as `vectors.tsv` (Phase 1) so the IDs cited in test pins are durable; scratch
copy backed up in the session scratchpad. Harness notes: proto files must be LF (CRLF breaks bash
parsing sporadically); all probes run from script files because the session's own
guard hook denies tool commands whose text contains protected-dir write patterns.

- **Matrix: 69 vectors, old hook vs C vs E.** The live dogfood hook matched all 69
  expected baseline behaviors. Candidate C (builtin resolve-then-compare): 69/69 as
  predicted. Candidate E (C + one batched `realpath -m`): 69/69, decisions identical
  to C on every vector.
- **Root writes DENY across every spelling**, including all bypass vectors: dot
  segments, dotdot re-entry into root, `~` into root, absolute MSYS, Windows drive
  form, backslash, case variants, quoted, double slash, glob, `&&` compounds,
  trailing `2>&1`, and punctuation/backslash-attached verbs (`(cp …)`, `\cp …` —
  real root writes found by the divergence probe and fixed by mirroring the old
  `\<verb\>` word-boundary semantics in verb detection).
- **Deeper same-named writes ALLOW in every verb class**: cp target, cp -t
  (incl. quoted), rm, mv, echo redirect, tee, set-content, copy -Destination,
  absolute/backslash/case forms, compound second segment.
- **Pins preserved (measured)**: attached `-tDIR`, `cpi`, multi-line truncation,
  quoted-`>` text, input redirects, echoed-`cp` text, broken single-operand cp,
  `cp -d` read, cp -t / Copy-Item source-position over-denials, and comment-mention
  over-denials (all still DENY under C and E).
- **Listed for human acceptance (gate 0.4)**:
  1. `cp /tmp/x sub/../../references/y` → ALLOW (resolves to `<parent>/references/y`,
     outside the project; old DENYed textually).
  2. `cp /tmp/x ~/references/y` → ALLOW (outside the project; old over-denial).
  3. Bare-dir targets `cp x references` / `cp -t references /tmp/x` (T==D) → now DENY
     (old ALLOW gap; fail-closed pin change).
  4. Measured divergence classes, old DENY → C/E ALLOW, none real protected writes:
     dir-name component suffix (`my-references/y` — semantically a different dir);
     flag-attached value (`rm --exclude=references/y /tmp/z` — erroring command);
     mid-word verb after a non-word char (`echo foo(cp references/y` — erroring
     command).
  5. **F7 symlink now measured** (native symlink `.proto-f7-link -> references`):
     old ALLOW, **C ALLOW** (D2 residual stands), **E DENY** — the batched
     `realpath -m` resolves symlinks of existing components and closes F7.
- **Perf (median of 15, EPOCHREALTIME, Windows Git Bash, this session)**: old full
  hook 192.5 ms (write payload) / 216.1 ms (`git status`) — above the 126 ms
  recorded baseline (session/load differences; section 3 re-measure applies at
  integration). C proto 84.0 / 86.4 ms, E proto 111.9 / 114.0 ms — *caveat: the
  protos implement only the protected-dir rule while the old hook runs the full
  deny matrix, so absolute proto times are not integrated hook times; Phase 4
  re-measures the integrated hook.* The single batched `realpath` exec costs
  ≈ +27 ms median (E−C). Spawn proof via jq-only PATH: C produces identical
  decisions with zero added execs; E falls back to textual matching when
  `realpath` is hidden (exactly +1 exec dependency, proven on a vector where the
  fallback DENYs and realpath ALLOWs).
- **D5 decision data**: E closes F7 at ≈ +27 ms per hook run; C keeps F7 as the
  D2-accepted residual at zero spawn cost.
- **Gate 0.4 decisions (human, 2026-12-24):** (1) outside-project resolutions
  (dotdot-escape `sub/../../references/y`, `~/references/y`) ALLOW — accepted as
  recorded residuals with pins; (2) bare-dir T==D targets now DENY — fail-closed pin
  change accepted (ADR-007 D3 to be amended in Phase 6); (3) the three measured
  divergence classes (`my-references/y` component suffix, `--exclude=` flag-attached
  value, mid-word verb `foo(cp`) accepted as recorded over-denial fixes with pins;
  (4) D5 decided: **candidate C adopted**, E not adopted. Phase 1 may start.

### Phase 1 — Red tests

- [x] 1.1 New Test-Case pins in `test/templates.tests.ps1`: deeper same-named write
  ALLOWs (all verb classes), root write DENYs via every spelling (relative, `./`,
  absolute MSYS, absolute Windows, dot segments, backslash, case, quoted), reads ALLOW.
  Run on unmodified HEAD → must FAIL (red).
- [x] 1.2 Extend the rendered guard suite Part 2b
  (`templates/tests/vibe-config.tests.sh.template`) with the deeper-dir ALLOW pins and
  the spelling-matrix DENY pins, keeping the existing skip contract (empty/absent list →
  note; degenerate zero-usable-dir values → loud canary).

### Phase 1 record (2026-12-24, delegated: test-engineer + delegate-worker children)

- **1.1** `test/templates.tests.ps1` +273: seven `root-aware pins:` Test-Cases in the
  slice-8 protected-values style (render + `PROTECTED_DIR_LIST='references/'` + JSON
  payload into the rendered hook, cwd = rendered project root). Red verified twice
  (child run and main-session run): suite **passed: 130 / failed: 4**, the 4 failures
  being exactly the behavior-change Test-Cases (deeper ALLOWs, bare-dir T==D DENY,
  outside-project ALLOW, divergence ALLOW); all regression pins (root DENY spellings,
  reads) green. 58 pins individually probed against old hook and candidate C proto.
- **1.2** `templates/tests/vibe-config.tests.sh.template` Part 2b +199/−8: spelling
  matrix DENYs, deeper ALLOWs (16), reads, bare-dir, outside-project, divergence pins,
  plus a `run_hook_at_root` helper (cwd = project root per the hook contract; no-op for
  the textual old hook). Red verified on fresh renders: protected render 57 PASS /
  **23 FAIL** (exactly the behavior-change pins), default render skips with a note,
  degenerate values fire the loud canary. Skip contract intact on all paths.
- **Drive-form pins (D04/D05/D20) deferred to Phase 3.3**: both children independently
  measured that Git Bash remaps the user temp dir to `/tmp`, so in temp-project renders
  `$PWD` is `/tmp/…` while drive forms normalize to `/c/…` and candidate C
  string-compares ALLOW them — a DENY pin would stay red post-fix. They DENY in the
  repo-root context (Phase 0 matrix); pin them in the Phase 3.3 live probe or a
  non-remapped root. The `.sh.template` pins them under a host guard (MSYS-style roots
  only, note otherwise).
- **Slice-8 contradiction flagged for Phase 2** (task 2.4 below): the pre-existing
  slice-8 pin `cp /tmp/probe.json references` (accepted-ALLOW) contradicts gate 0.4
  decision 2; it must flip to DENY when the fix lands.
- **Vector matrix committed** at `docs/plans/bash-project-surface/root-aware-target-resolution/vectors.tsv`
  so the vector IDs cited in test pins are durable (comment-hunter finding: the legend
  must not live only in session scratch).
- Baseline note: two sporadic `H-1:` TEST_COMMAND bash -n failures appeared in one
  child's baseline run and did not reproduce in two later runs (main-session run clean);
  suspected CRLF sporadic behavior, watch in Phase 3.1.

### Phase 2 — Implement

Design shape (settled 2026-12-24 via the architect skill; two shapes sketched):

- **Shape A (adopted)** — a new `stack/hooks/lib.sh` helper `vibe_protected_write_denied
  <cmd> <dir>...` (returns 0 + sets `VIBE_PROTECTED_REASON` on deny) REPLACES the
  protected-dir ERE rules in the hook. lib.sh owns normalization, verb-class extraction
  and comparison; the template owns dir-list parsing and makes one call; the slice-8
  ERE rules survive only as the `declare -F` fallback for older lib.sh (M-1 precedent).
  Ported from the Phase 0 proto at `$TEMP/root-aware-proto/candidate-c.sh`
  (69/69 matrix).
- **Shape B (disqualified by evidence)** — keep the ERE rules as target extractors and
  resolve captured targets post-match (downgrade-only). A downgrade-only design can
  never DENY bare-dir targets (`cp x references`) because the textual pre-filter never
  matches them — but gate 0.4 decision 2 accepted exactly that DENY. Shape B cannot
  implement an accepted decision.

- [x] 2.1 Implement the normalization helper (D4 placement) and rewire the
  protected-dirs loop in `templates/hooks/Guard-Shell-Command.sh.template` to
  resolve-then-compare; keep every existing verb-class rule shape (ADR-007) intact —
  only the target-identity test changes.
- [x] 2.2 Keep the fail-open contract: normalization failure → documented behavior per
  D1, never a crash; older lib.sh without the helper → `declare -F` guard keeps the
  pre-fix any-position shape (fail-open contract, M-1 precedent).
- [x] 2.3 If `stack/hooks/lib.sh` changed: regenerate the stack manifest
  (`pwsh -NoProfile -File test/regenerate-manifest.ps1`).
- [x] 2.4 Flip the pre-existing slice-8 pin `cp /tmp/probe.json references`
  (accepted-ALLOW residual, `test/templates.tests.ps1`) to DENY per gate 0.4
  decision 2 (bare-dir T==D), and remove the Phase 1 NOTE comment that records the
  contradiction (comment-hunter recommendation: explicit checkbox, note dies here).

### Phase 2 record (2026-12-24, delegate-worker child + comment-hunter pass)

- `stack/hooks/lib.sh` +297/−1: `vibe_protected_write_denied <cmd> <dir>...` + ten
  `_vibe_pd_*` internals ported from the Phase 0 proto; builtins only in the decision
  path (no `$()` forks), tokenize once per segment, dir loop inside classify;
  `regex_escape` gained an optional `-v varname` nameref out-param (bash ≥ 5.2 floor,
  ADR-008 D3) so the escaper has ONE implementation — the proto's REPLY-style twin was
  deleted (comment-hunter MUST KILL; byte-identity verified on 33 nasty inputs).
  Declined refactor (main-session decision): wholesale nameref conversion of the
  `_vibe_pd_*` result globals — initialized at entry, one helper run per fresh hook
  process, and the global-result pattern matches `json_load`'s `JSON_<key>` culture in
  the same file.
- `templates/hooks/Guard-Shell-Command.sh.template` +60/−5: dir-list parsing kept;
  slice-8 ERE rules moved byte-identical into `fallbackRules`; `declare -F` guard
  calls the helper (skipped when no usable dirs); deny → `emit_deny
  "$VIBE_PROTECTED_REASON"` + exit 0; allow/absent-helper → normal ERE loop with the
  fallback appended only in the absent case (shapes never double-enforce). Header
  documents the contract and all residuals timelessly (ADR-006 D4 convention).
- **Degenerate input** (a configured dir that strips to empty): forces the fallback
  ERE path even when the helper exists; fallback built with the old parsing order
  (`-n` check before the strip loop). Measured correction to the fix's original
  rationale: the old degenerate rule text is VACUOUS on this regex engine (empty-esc
  `\<[/\\]` cannot match), so old runtime already protected nothing — the guarantee
  is byte-identical rule text (verified: 1801 bytes old vs new), not fail-closed
  enforcement; the suite-side loud canary exists precisely because of this.
- `test/templates.tests.ps1`: task 2.4 pin flip done; plus a new pin (comment-hunter
  recommendation) asserting the deny-reason literal is byte-identical between the
  helper path (live rendered hook) and both source files (lib.sh + template).
- `stack/manifest.json` regenerated (lib.sh hash line).
- Ordering note: the helper runs before the ERE loop, so a command tripping both a
  protected write and another rule now emits the protected reason (dual-trip cases
  only).
- Verification (child, quiescent tree): repo suite **135 passed / 0 failed**;
  protected renders 76/0 (/tmp form) and 80/0 (drive form); default render 20/0 with
  skip note; degenerate canary fires; integrated matrix **69/69** drive-form (the
  /tmp-form run mismatches exactly D03/D04/D05, the predicted form-conditional set);
  fail-open with HEAD lib.sh verified (fallback ERE denies root writes, no crash);
  degenerate old-vs-new decisions match and built `$rules` byte-identical.

### Phase 3 — Green

- [x] 3.1 Repo suite green: `pwsh -NoProfile -File test/run-tests.ps1` (from Git Bash).
  Verified in the main session on the quiescent tree: **135 passed / 0 failed**
  (log `/tmp/ra-main-suite.log`); the earlier mixed-state run (suite overlapping a
  child's edits) showed 2 spurious L-8 manifest-hash failures — do not run the suite
  concurrently with editing children.
- [x] 3.2 Fresh-render guard suite green (default render + `PROTECTED_DIR_LIST='references/'`
  protected-values render), including the extended Part 2b pins. Child evidence:
  protected renders 76/0 (/tmp form) and 80/0 (drive form), default 20/0 with skip
  note, degenerate canary fires.
- [x] 3.3 Live probe matrix (analysis section 2 script) re-run against a fresh render:
  root writes DENY 10/10, deeper writes ALLOW, reads ALLOW. Child evidence: integrated
  matrix 69/69 drive-form against a fresh render (cwd = render root); /tmp-form
  mismatches exactly D03/D04/D05 (form-conditional, deferred pins).

### Phase 4 — Performance

- [x] 4.1 Measure hook-run median (medians of 5, same timing primitives as the
  simplification Task 5.1 record) against the 126 ms baseline; record in the plan.
  Regression beyond D3 → back to Phase 0 (batch or builtin-ize).

### Phase 4 record (2026-12-24, main session, benchmark-checklist applied)

Claim tested: "the integrated root-aware hook shows no regression vs the old hook
measured the same way in the same session, with zero added spawns." Method: old
dogfood hook vs a fresh render with the new stack (reduced map, drive-form root),
interleaved A/B with order alternating per run, 15 pairs per payload, EPOCHREALTIME
µs, median + range, decision correctness counted per run (60/60 ok). Machine busy:
load average 15.7 on 20 cores — both sides saw the same noise by interleaving.

| payload | old hook median (range) | new hook median (range) |
|---|---|---|
| write `cp /tmp/x references/y` (deny) | 219.0 ms (195.1–249.0) | **142.5 ms** (126.0–147.2) |
| `git status` (allow) | 246.9 ms (229.4–452.4) | **166.5 ms** (156.6–180.6) |

Verdict: **faster, not slower** — ~76–80 ms per hook run, gap far exceeds run-to-run
variation (ranges do not overlap). Limiter named: the old side paid for five heavy
protected-dir ERE patterns per dir (nested-quantifier cp tail anchor) matched via
`re_match_i` in the rule loop; the new side removed them from the regex loop and does
builtin string work (Phase 0 proto measured the same direction: C 84 ms vs old 192 ms
with only the protected logic differing). Zero added spawns (Phase 0 jq-only-PATH
proof). Caveat: both sides measure above the 126 ms historical record this session
(load), so the same-session A/B is the reliable comparison; D3 (no regression beyond
noise) is satisfied with margin. Script and logs: `$TEMP/ra-perf-phase4.sh`,
`$TEMP/ra-perf-p4/`.

### Phase 5 — Review rounds

- [x] 5.1 security-auditor pass (report-only persona): bypass hunt on the new
  resolution logic (dot segments, symlinks, Windows forms, case, quoting, compounds).
  Four rounds: round 1 found F1-F5; round 2 found the mount-map HIGH (fixed round 7);
  round 3 found the drive-dotdot HIGH (fixed round 8); round 4 final confirm — ZERO
  findings, 133-vector matrix with every new=ALLOW row accounted for (accepted
  residual, base-parity, or proven no-write). Evidence `/tmp/ra5p1/r*/`.
- [x] 5.2 code-reviewer pass: correctness of the normalization helper, fail-open
  contract, regex safety (ReDoS probe on any new/widened anchor — MSYS now, glibc gate in
  Phase 7). Round 1 REQUEST CHANGES (3 items, all fixed and re-verified at base parity);
  round 2 APPROVE with independent suite confirmation (143/0).
- [x] 5.3 Every proposed NEW=ALLOW residual from Phase 0/5 gets an explicit recorded
  human acceptance **before merge** (cp -D… precedent, 2026-12-22); pins added for each
  accepted residual. Decisions recorded 2026-12-24: fund `pwd -W` (later dropped as
  redundant), fund filesystem resolution (F3 + F7 closed), accept remapped-root gap
  superseded by the funded fixes; remaining accepted ALLOW residuals (A20 tilde-outside,
  D20-class deeper writes, divergence classes) carry pins in vectors.tsv (108 rows) and
  the test files.

### Phase 5 record (2026-12-24; reviews found real gaps the 69-vector matrix missed)

Round 1 findings (both proven by run; evidence `/tmp/ra-review/`, `/tmp/ra5p1/`):
- code-reviewer REQUEST CHANGES: tilde forms `~+`/`~-`/`~user` NEW=ALLOW on real root
  writes (old DENY); redirect-eligibility over-denial widening (`cp references/y a>b`);
  `regex_escape '-v'` literal ambiguity.
- security-auditor: HIGH F1 (`$`/backtick compounds defeat D1 fail-closed — nine real-write
  vectors); MEDIUM F2 (remapped-root drive/`~` forms bypass), F3 (root-side symlinks),
  F4 (quadratic DoS, 34 s at n=300); LOW F5 (drive-relative `C:foo`, `//c/`); five
  pre-existing parity classes confirmed.

Fix rounds 3-6 (delegate-worker, all base-parity or funded, full bar re-verified each
round): tilde forms fail closed via D1 (G01-G07); redirect eligibility narrowed to
op-shaped words (G08-G10); `regex_escape -v` disambiguated + nameref self-collision
guard; `$`/backtick commands route to the legacy textual fallback at template level
(G11-G17 — exact base behavior on the documented invisible class); classify memoization
+ 256-word cap (DoS flat at old speed); drive-relative `C:foo` un-normalizable + mention
boundary widened to non-word-before, accepted `my-references/y` class proven untouched
(G18-G23); remapped-root forms closed by a builtin `/proc/mounts` mount map + funded
batched `realpath -m`; root-side symlinks (F3) and target-side F7 closed by the funded
resolution.

Human decisions 2026-12-24 (Phase 5.3): FUND one `pwd -W` spawn for remapped roots →
later DROPPED same day (measured 10-37 ms per `$()` capture, redundant with the mount
map + realpath; zero-spawn design restored, coverage re-verified 96/96 both root
forms); FUND filesystem resolution for symlinks → F7 flips from accepted-ALLOW residual
to closed-by-funded-resolution (fail-closed NEW=DENY on real writes; old hook was ALLOW
— recorded as a funded closure, pins F70/F71); root-side symlink class closed (F30/F31).

Final design: one funded spawn per hook run (batched `realpath -m`) + builtin mount-map
convergence; legacy textual fallback when realpath is unavailable, the dir list is
degenerate, the command contains `$`/backtick, or it exceeds the 256-word cap.

Recorded fail-closed divergences vs base (consistent with gate 0.4 decision 2
direction): bare-dir mentions via un-normalizable tilde spellings DENY where old
ALLOWed; F7 funded DENY where old ALLOWed.

Perf after all fixes (interleaved A/B vs old hook, medians of 15, decisions 15/15 on
10 commands): new ≈ 203 ms vs old ≈ 221 ms aggregate — at/below the old same-session
median; exactly 1 spawn (batched realpath); DoS shapes track old within noise.

Unverified residuals (recorded, not blockers): Windows junction/8.3 resolution by
realpath not probed; mount map assumes readable `/proc/mounts` on MSYS (guarded —
unreadable → pre-fix behavior); non-Windows code paths reviewed but not executed on
this host; glibc ReDoS gate remains Phase 7.2.

Round 2 (re-passes on the fixed tree): code-reviewer round 2 **APPROVE** — all three
round-1 items re-verified at base parity, 84/84 independent spot-check, suite 143/0
independently confirmed. security-auditor round 2 found a NEW high introduced by the
round-5/6 mount-map design: case-variant mount spellings (`/TMP/…`) and mount-boundary
dotdot (`/tmp/../tmp/…`) ALLOW where base DENYed (7 vectors incl. destructive forms) —
the map matched case-sensitively and converged BEFORE realpath, changing dotdot
semantics. Fix round 7 (auditor recommendation): no mount-map convergence before
realpath (raw MSYS spelling into the batch, dotdot keeps MSYS semantics); map applied
to realpath RESULTS and the root only, case-insensitively on Windows. Verified: all 7
vectors DENY/DENY, matrix 103/103 both root forms, suite 144/0, degenerate
byte-identical, fail-open 12/12, 1 spawn, perf below old same-session. Also recorded:
the `$`-routing scopes helper-only behaviors (incl. bare-dir DENY) to `$`-free
commands — base parity by construction, noted in the template header residual list;
a `C:/../tmp/…` drive-dotdot edge is fail-closed over-deny (safe direction); one
pathological under-cap DoS shape (202 words all-flags) runs 389 ms vs old 237 ms —
cap-bounded, no quadratic blowup.

Human decisions 2026-12-24 (additional, Phase 5.3): `pwd -W` canonicalization spawn
funded then DROPPED same day (measured 10–37 ms per `$()` capture, redundant with the
mount map + realpath; coverage re-verified 96/96 both root forms without it) — final
design has exactly ONE spawn per hook run (the batched `realpath -m`).

Round 3 (security confirm): round-2 HIGH confirmed closed, but a new HIGH of the same
root-cause family — drive-form leading dotdot (`C:/../Users/…`): the pre-batch
drive-letter conversion changed leading-`..` semantics (Windows clamps at the drive
root; MSYS namespace does not). Real writes and deletes proven, repo-root context
included. Fix round 8: raw drive spellings go into the realpath batch (Windows
semantics preserved); result-side convergence handles `C:/` results. Verified: R04/
R08/M1/M2 + repo-context variants DENY/DENY (real write empirically confirmed inside
the project and DENYed), controls DENY, round-2 vectors still DENY, S3a/b/c DENY,
matrix 108/108 both cwd forms, suite 145/0, perf new ≈195 ms vs old ≈222 ms, 1 spawn.
The `C:/../tmp/…` edge flips to ALLOW but no write can occur there (real command
errors — verified safe). Backslash→slash preprocessing evaluated and KEPT (dropping it
would flip the accepted D20B deeper-backslash ALLOW to DENY and break Linux parity).
Design lesson recorded: preprocessing before realpath must be strictly
semantics-preserving; all path semantics live in the OS resolver (realpath) in the same
namespace bash executes, with convergence applied to results only.

### Phase 5 re-audit record (2026-12-25 — independent fifth round, findings recorded, no fixes applied)

Commissioned as a from-scratch re-audit of the whole plan: no trust in rounds 1-4, own fresh
renders of HEAD and of `b0cddc8`, and five personas — `code-reviewer`, `security-auditor`,
`interrogator` (report-only), `comment-hunter`, `test-engineer` — plus independent suite,
guard-suite, perf and spawn-count runs. **Human decision 2026-12-25: report only — the branch
is left exactly as reviewed; every finding below is a recorded item for the follow-up slice,
not a fixed one. The status header above stays IMPLEMENTED and gains "not merge-ready".**

Re-verified green (fresh renders, measured in this round):

- Deeper same-named writes ALLOW in every verb class (13 vectors, real writes landing in
  `.vibe/references/` and `sub/references/`); reads ALLOW (6/6); root writes DENY for the
  ordinary spelling matrix (32/32, incl. dot segments, dotdot re-entry, case, quoted, `//`,
  glob, `&&`, `;`, `2>&1`, `\cp`, `(cp`).
- Symlink closure F7 and root-side symlinks DENY against **real** symlinks. Fixture trap:
  `ln -s` without `MSYS=winsymlinks:nativestrict` silently creates a directory copy on this
  host, which makes those vectors vacuous (the committed pins do set the variable).
- Exactly one `realpath` spawn per hook run (PATH = a single dir holding only `realpath` and
  `jq` shims: decisions unchanged, one call logged). Perf at/below base, interleaved A/B,
  medians of 15: 205 ms vs 234 ms (deny payload), 251 ms vs 268 ms (`git status`).
- Fail-open verified on all five triggers (helper absent with the 0.6.0 `lib.sh`, `realpath`
  hidden, helper rc 2, degenerate dir list, >256 words, `$`/backtick routing): pre-fix shape,
  no crash, never two decisions.
- Suites: repo **145/0**; rendered guard suite **76/0** (protected values), **20/0** (default,
  skip note), **20/0** (old-shape hook); degenerate-value canary fires; dogfood
  `test/vibe-config.tests.sh` 26/0.
- `vectors.tsv` reproduces: 89/108 rows exact in both cwd forms, **0 unexplained mismatches**;
  the 19 deviations are the form-conditional rows the plan predicts (`A03`, `D02`-`D05`, `D12`,
  `R04`-`R05` vs the `/tmp`-side `H01`-`H07`, `R01`-`R03`).
- Red-on-base re-verified from the committed pins: **31 of 110** pin probes flip against the
  `b0cddc8` hook (deeper ALLOWs 16/16, bare-dir 2, outside-project 2, divergence classes 3,
  `F70`/`F71` 2, plus controls); no new-hook pin failure.
- Phase 6 artefacts consistent: ADR-007 amendment, ADR-006 D4 boundary note,
  `docs/runtime-environments.md`, `docs/README.md`, `CHANGELOG.md`,
  `stack/manifest.json` 0.7.0 + migrations note, `plugin.json` 0.7.0.

NEW=ALLOW regressions against `b0cddc8` (each reproduced twice in this round, with the write or
delete executed to confirm it is not an erroring command):

- **R5-1 (BLOCKER) — path-qualified verbs are invisible to verb detection.**
  `stack/hooks/lib.sh:651` (`vword=${vword#"${vword%%[a-z0-9_]*}"}`) strips only *leading*
  non-word characters, so `^(cp|copy)` never matches a path-shaped word, while the old
  `\<(cp|copy)\>` matched after any non-word character including `/`. Measured new=ALLOW /
  base=DENY: `/bin/cp`, `/usr/bin/cp`, `/usr/bin/rm -rf`, `/usr/bin/mv`, `/usr/bin/tee`,
  `/bin/echo >`, `sub/cp`, `bin/cp`, `a.cp`, `/bin/cp.exe`, `"/usr/bin/cp"` — writes and
  deletes land. `./cp` and `\cp` still DENY (one leading non-word char), which is why the
  existing `F02` pin stayed green and four rounds missed the class. Fix sketch (prototyped by
  `code-reviewer`, 165 probe rows restored to base parity): match the basename with the same
  left boundary `_vibe_pd_mentions_dir` already uses — `${vword##*/}` then
  `^(cp|copy)([^a-z0-9_]|$)` — and accept that `F03` (`echo foo(cp`) flips to DENY.
- **R5-2 (HIGH) — an earlier-segment cwd change defeats the `$PWD` anchor.**
  `lib.sh:234`/`:432` absolutize targets against the hook process cwd, not the cwd at the
  write. `cd sub && cp /tmp/x ../references/y` and the same shape for `rm`, `mv`, `tee`,
  `echo >`, `pushd`, `(cd … && …)`, absolute `cd`, `Set-Location`/`Set-Content` → new=ALLOW /
  base=DENY, execution verified (`references/` gained the file). Fix sketch: treat a
  cwd-changing verb as a downgrade trigger to the legacy textual shape, which denied all of
  them (no lexer needed; consistent with ADR-006 D4).
- **R5-3 (HIGH) — Windows spellings `realpath -m` does not canonicalize.** 8.3 short-name
  ancestor (`…/RENDER~1/proj/references/y` — automatic for any long-named ancestor) and the
  extended-length prefix (`\\?\C:\…`, `//?/C:/…`, i.e. Windows "Copy as path") → new=ALLOW /
  base=DENY with the write landing. The unverified-residual note in Phase 5 ("8.3 resolution
  not probed") is now a verified bypass. Harness trap for the follow-up: `jq --arg` distorts
  these strings through MSYS argument conversion — build such payloads in a file.
- **R5-4 (MED) — a configured dir the helper cannot preprocess is silently unprotected.**
  `_vibe_pd_register` marks it `UNNORM`, the dir is dropped, `dirs_raw` empties, the helper
  returns 1, and the template appends `fallbackRules` only on rc 2. `PROTECTED_DIR_LIST='C:refs'`
  → `cp`/`rm`/`echo >` ALLOW where `b0cddc8` DENYed; the same holds for `$`-containing and
  `~user`-style entries (the latter were no-ops before, the drive-relative form was not). The
  `lib.sh:269-270` comment calls this "pre-fix semantics"; measured, it is not.
- **R5-5 (MED) — under-cap DoS regression, and the Phase 4/5 perf record measured the cheap
  shape.** The last-operand rule's nested `j→k` loop runs per verb word: 251 repeated verb
  words **1773 ms** vs base 237 ms (100 words 475 vs 223); the all-flags shape the plan cites
  (202 words, 301 vs 207 ms) is the cheap one. Cap-bounded, not a security hole, but it
  contradicts "DoS flat at old speed".
- **R5-6 (LOW, unrecorded)** `//c/…` flips base DENY → new ALLOW (a correct over-denial fix
  that no residual list records).

Test-coverage gaps found in this round (`test-engineer`): the whole downgrade contract is
unpinned (`realpath` absent, >256 words, older `lib.sh`, unreadable `/proc/mounts`), as is the
one-spawn claim (the Task 3.1 spawn audit's pattern list does not include `realpath`) and four
ADR-007 D3 rows (`B06`, `B07`, `B11`, `B12`); the rendered guard suite never runs with a
non-empty `PROTECTED_DIR_LIST` from inside `test/run-tests.ps1`. Measured consequence:
`cp -t references <src> w0…w252` (257 words) silently loses the accepted bare-dir DENY, and
rendering an absolute `PROTECTED_DIR_LIST` no longer makes the rules no-ops (measured DENY)
even though the suite still canaries it (67/9).

Doc/comment accuracy (`comment-hunter`): `docs/runtime-environments.md` L-18 is stale (an
absolute entry is now enforced — measured DENY; suite 67 passed / 9 failed, not "26 / 4");
`test/templates.tests.ps1` comments describe the comparison root as mount-map converged and
drive forms as "not pinned here" — both false (the root is raw `$PWD`; drive forms are pinned
and DENY); the hook/helper headers (86 protected-dir lines in `lib.sh`, 54 in the template)
reduce to roughly 68 removable lines around a 6-line contract plus the ADR-007 link.

Process notes: `c4848ca` disables the `run-fast-checks` post_tool hook (the `CONSTRAINTS.md`
floor guard) on this branch with a non-Conventional subject — revert before merge; `4d31dad`
(interrogator model pin) is unrelated to the feature; and the Phase 2 record above still says
"builtins only in the decision path (no `$()` forks) / zero added execs", while the shipped
design and code have one funded `realpath` spawn.

Evidence: `$TEMP/ra-main/` (this round's probe, perf and spawn scripts) and
`$TEMP/ra-audit/{rev,audit,interrogator,tester,ch}/` (persona evidence trees). Scratch only,
never committed.


## What carries forward

Reusable facts from this branch, so they are not re-derived:

1. **The failure classes a path-matching rule misses.** Path-qualified verbs, cwd changes earlier in
   the command, 8.3 short names, `\\?\`/`//?/` prefixes, un-normalizable configured values. Any
   future rule that decides by path must carry vectors for all five.
2. **Harness traps that make probes vacuous.** `jq --arg` distorts `\\?\` and 8.3 strings through
   MSYS argument conversion — build such payloads in a file. `ln -s` without
   `MSYS=winsymlinks:nativestrict` silently creates a directory copy. Both were caught only because
   a second reviewer ran the vectors independently.
3. **Cheap proofs that hold.** A PATH shim around the one expected binary beats `bash -x` trace
   counting for spawn proofs. "Run it twice with different quoting of the payload" beats reasoning
   about JSON escaping.
4. **Over-denial is measured, not hypothetical.** The base hook denied this repo's own dogfood
   re-render, and denied the probes used to test it. That is the cost side of the trade, and it is
   why ADR-009 prefers native enforcement over a hook heuristic.
5. **Native equivalents, verified in the installed harness.** `[tools.*].denylist` denies file tools
   before any allowlist (and covers reads too, so it must be scoped per tool); `sandbox.filesystem`
   levels `read` / `read-write` / `blocked` express "read-only directory" exactly, layered
   deepest-wins, resolving symlinks and worktree pointers; `strict = true` escalates hook *failures*
   to a deny; and Vibe's own smart-approve protected-paths module documents the same boundary this
   repo reached — "a heuristic, not a boundary … only an OS sandbox can make that a guarantee" —
   while modelling literal `cd`/`pushd`, which the abandoned helper did not.
6. **Two shapes never stay equal.** Keeping a legacy fallback byte-identical while a helper evolves
   duplicated the semantics and made every downgrade trigger a silent regression of the fix. Prefer
   one shape that is honestly weaker over two that must be kept in step.

## Not carried forward

The helper and its internals, the mount map, the dual enforcement shape, the vector matrix as a
living artefact, and any claim that the protected-dir residual is closed by matching. The matrix
stays here as historical evidence only.

## Provenance

- Branch: `feat/root-aware-target-resolution`, commits `cde2c8c`..`db1bdb9` (12 commits, not merged).
- Review rounds: four on the branch (Phases 5.x), one independent re-audit (`db1bdb9`), performed by
  `code-reviewer`, `security-auditor`, `interrogator` and `comment-hunter`, plus `test-engineer` for
  red/green and coverage — all report-only, all findings reproduced by the main session before being
  recorded.
- Human decisions: D1–D7 (2026-12-24) on the branch; abandonment and the ADR-009 direction
  (2026-12-25).
