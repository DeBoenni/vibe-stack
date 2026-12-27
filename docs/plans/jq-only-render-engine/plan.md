# Plan: jq-only render engine — eliminate awk from render-templates.sh

> **Historical record — IMPLEMENTED on `feat/jq-only-render-engine-v2`, merged via PR #1, released in 0.7.0.** awk is eliminated from the entire project surface (render engine + analyzer); all phases complete.
> Promotes [docs/ideas/jq-only-render-engine.md](../../ideas/jq-only-render-engine.md) from idea to plan.
> Supersedes [ADR-003](../../adr/ADR-003-keep-awk-batch-dont-rewrite.md) D1 (keep awk) and [ADR-010](../../adr/ADR-010-engine-awk-files-and-batched-parse.md) (ship awk files);
> ADR-003 D4 (golden-diff gate) carries over as the acceptance method, as ADR-008's consequences prescribe.

## 1. Overview

Rewrite `skills/vibe-stack-init/scripts/render-templates.sh` (905 lines before the rewrite) so that **awk disappears
from the engine entirely**. Every JSON parse, validation, and join moves to **jq** (required
prerequisite since ADR-008 D1); template text substitution moves to **bash** (bash >= 5.2 floor
per ADR-008 D3). The engine's dependency list shrinks from `bash, awk, sed, grep, coreutils` to
`bash, jq, coreutils` (+ sed/grep only where still used).

The goal is **standardization and simplification**: one JSON implementation across the whole
stack (hooks went jq-only in ADR-008; the engine follows), fewer prerequisites, one less
portability axis (the mawk/gawk variance matrix disappears), and a more compact, readable engine
(~6 embedded awk programs deleted).

## 2. Why now — what changed since ADR-003

ADR-003 (2026-12-21) rejected a rewrite with two arguments:

1. **Dependency argument** (jq would add a runtime dependency): **void.** ADR-008 D1
   (2026-12-22) made jq a required, init-gated prerequisite with a functional probe.
2. **Semantic-drift argument** (~6 categories of subtle, security-relevant logic; a miss
   produces silent output corruption): **still stands** — this is the main risk (section 6).

ADR-008's consequences anticipated this follow-up: the render engine's rewrite was named as a
separate follow-up plan with ADR-003's D4 golden-diff gate as the acceptance method.

## 3. Current state (pre-rewrite) — how awk was used in the engine

The line numbers in this table are those of the 905-line engine **before** the rewrite
(`git show 0d2fc4a:skills/vibe-stack-init/scripts/render-templates.sh` — the last revision that
still carries the embedded awk programs at these offsets), not of the rendered engine on the
branch. Six embedded awk programs plus ~20 inline awk call sites in `render-templates.sh`:

| Program | Lines | Role | Proposed replacement |
|---|---|---|---|
| `jsonlib.awk` | 137–182 | JSON string unescaping (`\n`, `\uXXXX`, strict escape rejection, non-ASCII literal passthrough) | jq's native parser (decodes escapes); bash for the non-ASCII passthrough decision (see 6.1) |
| `json.awk` | 184–290 | Minimal JSON parser: JSON on stdin → `path<TAB>raw-token` per scalar; L-9 hardening (control-char rejection in keys/strings, strict escapes) | `jq paths(scalars)` + `getpath` + `@tsv` |
| `plan.awk` | 292–302 | `map.tsv` → plan lines `mode<TAB>srcRel<TAB>tgtRel<TAB>class` | jq `-Rn` TSV processing or bash `while IFS=$'\t' read` |
| `render.awk` | 304–481 | Batch renderer: `{{NAME}}` substitution, `ref:defaults.json#key.path` lookup, comment-default extraction, fixpoint (10 passes), SEEN/UNRESOLVED, CRLF→LF for `*.sh`, default-directive stripping, `:sq`/`:toml` markers | bash (associative arrays, `[[ =~ ]]`, `BASH_REMATCH`) for text; jq for `ref:` lookups |
| `validate.awk` | 483–554 | Render-time validation of `values.json` (ADR-005 D1: placeholder classes, chaining ban, heredoc-delimiter rules, L-17 TAB rejection, L-3 rule-line format) | jq (one program over the whole values file) or bash |
| `hashjoin.awk` | 556–614 | Join `sha256sum` output with `write.tsv` → `files.jsonl`; L-13 GNU escaped-filename handling | `jq -Rn` over the two inputs |
| ~20 inline one-liners | scattered | Stage-dir dedup, SEEN/UNRESOLVED split, hash extraction, filesArray join, sname/sver extraction, unresolved JSON build, written count, seenJson build | bash builtins (`mapfile`, string manipulation, `printf -v`) |

**Batched shape must be preserved** (ADR-003 D2/D3): one pass over all jobs, not per-file or
per-placeholder spawns. The 41 s → 1.6 s improvement on Windows/MSYS must not regress.

## 4. Blast radius

Research method: exhaustive case-insensitive grep over all 331 repo files (cross-checked against
both manifest file lists), plus two explore subagents (blast-radius and test-coverage).

### 4.1 Executable awk outside the engine

Exactly **one** site: `skills/vibe-stack-init/scripts/analyze-agents-md.sh:115` — a JSONL
comma-join (`awk 'NR > 1 { printf "," } ...'`). Trivially rewritable in bash. **Decision needed:
in scope or not?** (Recommendation: in scope — one-line rewrite, then awk leaves the project
surface entirely. See Open Questions.)

### 4.2 Hard-coupled tests (break immediately, not silently)

The suite lives in group files (`test/templates-01-*.tests.ps1` through
`test/templates-11-*.tests.ps1`). The hard-coupled tests found by the research:

| Test | File | Coupling |
|---|---|---|
| H-4 CRLF test | `test/templates-10-pins.tests.ps1` | Builds an `awk` wrapper (`BINMODE=1`) on PATH to simulate binary-reading awk |
| L-13 hashjoin tests | `test/templates-10-pins.tests.ps1` | Originally regex-extracted the `hashjoin.awk` heredoc; rewritten in Task 2.2 to invoke the shipped `scripts/jq/hashjoin.jq` directly |
| M-3 ps-parse | `test/templates-10-pins.tests.ps1` | Uses `awk` to parse `ps` output in test helpers (engine-independent) |

Task 3.2 tracks the remaining rewrites against the jq-only implementation.

### 4.3 Behavior-pinned tests (the safety net — ~87 of 120 Test-Case blocks)

The `test/templates-*.tests.ps1` group files pin the engine's observable behavior across: re-init protection,
adopt mode, dry run, unresolved-placeholder abort-before-write, `bash -n` guard, LF-only `.sh`,
manifest sha256/class substrate, byte-identical copies, H-1 validation-class matrix,
L-3/L-9/L-17 parser hardening, M-8 `\uXXXX` decode, CRLF/LF forcing, signal handling, rendered-hook
deny matrices. These tests are the behavioral specification the rewrite must keep passing.

### 4.4 Docs and comments to update

| File | Lines | Change |
|---|---|---|
| `docs/adr/ADR-003-keep-awk-batch-dont-rewrite.md` | entire | Mark superseded; D4 gate carries over |
| `docs/adr/ADR-008-jq-required-bash-floor.md` | consequences | Update "engine keeps awk" note |
| `AGENTS.md` | 83, 119 | Dependency conventions; troubleshooting PATH note |
| `docs/README.md` | 39, 44 | ADR index rows |
| `.vibe/references/security-checklist.md` | 76 | Stale dogfood copy (template source already clean) |
| `skills/vibe-stack-init/scripts/render-templates.sh` | 11 | Header dependency list |
| `CHANGELOG.md` | — | New entry |
| `docs/troubleshooting.md` | 51 | PATH symptom (shared with analyze-agents-md.sh) |
| `templates/hooks/Guard-Shell-Command.sh.template` | 119 | Comment mentioning `validate.awk` |

### 4.5 Verified clean (zero awk, no impact)

`stack/hooks/lib.sh` (jq-only since ADR-008), `check-prerequisites.sh`, all hook templates
(except the one comment above), `Session-Context.sh`, all 142 skill files, `test/run-tests.ps1`,
`test/vibe-config.tests.sh`, `test/manifest.tests.ps1`, `test/regenerate-manifest.ps1`,
`test/skills.tests.ps1`, `README.md`, `docs/runtime-environments.md`, `CONSTRAINTS.md`,
`plugin.json`. **No `.github/` directory exists** — no CI matrix to update. **No manifest
regeneration needed** — the engine lives in `skills/`, not `stack/` (but keep the file LF:
`manifest.tests.ps1` EOL-pin covers `skills/**`).

## 5. Pros and cons

### Pros

- **One JSON implementation across the whole stack.** Hooks went jq-only in ADR-008; the engine
  would follow, deleting the second JSON parser (`json.awk`/`jsonlib.awk`) and its
  escape-handling edge cases. This is the primary goal: standardize and simplify.
- **Fewer prerequisites.** awk leaves the documented dependency list. (Note: `runtime-environments.md`
  already omits awk from its prerequisite list — a pre-existing doc gap that this change closes.)
- **One less portability axis.** The standing mawk/gawk test matrix (Debian mawk 1.3.4 vs gawk
  5.x, NUL-byte handling differences) disappears. jq version variance (1.6 vs 1.7+) replaces it,
  but the init functional probe already gates jq.
- **Less embedded code.** ~6 heredoc'd awk programs deleted from a 905-line script. The engine
  becomes more compact and readable — bash for text, jq for structured data, each doing what it
  is best at.
- **jq is a real, maintained JSON parser.** The hand-rolled `json.awk` parser carries accumulated
  hardening (L-9, M-8, NUL backstop) that jq provides natively and correctly.

### Cons

- **Semantic drift (the ADR-003 risk, unchanged).** Every edge case in section 6 must be
  reproduced exactly. A miss is silent corruption, not a crash. This is the dominant cost.
- **jq is not a text-substitution tool.** The `render.awk` fixpoint loop is the hardest piece to
  move. The likely shape is bash for template text + jq only for structured data lookups — but
  bash string manipulation has its own edge-case behavior (different from awk's `gsub`, `substr`,
  `index` semantics).
- **Performance must not regress.** A bash-substitution rewrite risks reintroducing per-file or
  per-placeholder spawns. The batched shape (one pass over all jobs) must be kept and re-measured
  on Windows/MSYS.
- **Non-ASCII `\uXXXX` behavior change.** jq decodes `\u0080`+ to UTF-8; the awk engine passes
  them through literally (M-8, pinned by test :698). This is a deliberate behavior change that
  needs a product decision (see 6.1 and Open Questions).
- **Test rewrites required.** Three hard-coupled tests must be rewritten against the new
  implementation before awk is deleted (section 4.2).
- **jq version floor.** If the rewrite uses jq features newer than 1.6, the ADR-008 init probe
  must be extended accordingly.

## 6. Semantic drift risk catalog — edge cases the rewrite must reproduce

From ADR-003 Context, ADR-005, the audit doc (`docs/analyses/bash-project-surface-audit.md`), and
empirical verification (2026-12-23, jq 1.8.2 on Git Bash):

### 6.1 Non-ASCII `\uXXXX` passthrough — CRITICAL, needs product decision

- **Current (awk) behavior:** `\uXXXX` with code point ≥ 0x80 passes through **literally** as
  `\u0080` text (awk cannot emit UTF-8 locale-independently — M-8 finding). Pinned by test :698.
- **jq behavior:** decodes to UTF-8 bytes (`\u0080` → `c2 80`). Verified empirically.
- **Decision required:** (a) accept jq's UTF-8 decoding and update the pinned test + any affected
  templates, or (b) re-implement literal passthrough in bash/jq to match current behavior.
  Option (a) is simpler and more correct (UTF-8 is the right output); option (b) preserves
  byte-identity. **This is the single biggest semantic difference between old and new engine.**

### 6.2 Two-stage decode (wire-form `\\u002d` → literal `\u002d` text)

- `defaults.json` `deny_shell_raw_samples` uses wire-form `\\u002d` (double backslash) which must
  survive as literal `\u002d` text in the rendered hook (so the deny matrix can be tested against
  wire-escape obfuscation). Both jq and awk's `unescape()` produce the same result for the ASCII
  range — verified empirically. The risk is in the **transport format**: jq `@tsv` escapes
  `\n`→`\\n`, `\t`→`\\t` differently from json.awk's raw-token TSV. The rewrite must ensure the
  two-stage decode survives the new transport.

### 6.3 Strict JSON parsing (L-9)

- Invalid escapes (e.g. `\<`): jq rejects natively. **Parity confirmed.**
- Raw control chars <0x20 in strings: jq rejects natively. **Parity confirmed.**
- Control chars in decoded object keys (phantom-entry injection): jq decodes keys natively; the
  rewrite must add an explicit check for control chars in decoded keys (jq does not reject these
  at parse time — they are valid JSON). **Gap: needs explicit bash/jq check.**
- Raw NUL in input: bash-side `tr`/`cmp` pre-check stays (awk-agnostic). **Unchanged.**
- Unreferenced entries of all four JSON inputs (`-Map`/`-Values`/`-Defaults`/stack manifest) must
  also be validated. jq parses the whole file, so this is automatic. **Parity.**

### 6.4 `ref:defaults.json#key.path` resolution

- Dotted-path traversal over nested JSON defaults, with raw-token vs unescaped-value
  disambiguation. 37 usages across `templates/`. jq `getpath` handles the traversal; the
  raw-token disambiguation (whether to apply a second decode) must be reproduced.

### 6.5 Comment-default extraction

- Boundary checking so `mydefault:` does not match `default:` (the `find_default()` pre-char
  check). HTML comment (`<!--`) handling, trailing `-->` stripping, whitespace trimming rules.
  100 directive lines across `templates/`. **Coverage gap: zero tests pin the `mydefault:`
  boundary** — must add a test before rewriting.

### 6.6 Fixpoint substitution

- Up to 10 passes until no `{{NAME}}` remains, with SEEN/UNRESOLVED tracking accumulating across
  passes. values.json entries may not contain `{{`/`}}` (ADR-005 D2); comment defaults and
  defaults.json refs may (and do — e.g. `{{ANALYSES_DIR}}` embedded in persona knowledge maps).
  **Coverage gap: the 10-pass cap and cyclic placeholder (A→B→A) behavior are untested.**

### 6.7 CRLF detection and LF forcing for `*.sh`

- `render_one` builds output from `\r`-stripped lines (ADR-004 D3), detects CRLF, forces LF for
  `*.sh` targets. The H-4 test uses an awk `BINMODE=1` wrapper — meaningless without awk; the
  contract (CRLF in → no `\r\r` out; `.sh` → LF) needs a new harness.

### 6.8 Default-directive line stripping

- Post-render removal of `# default:` / `<!-- default:` lines with exact regex matching.

### 6.9 Escape markers (ADR-005 D3)

- `{{NAME:sq}}` escapes `'` → `'\''`; `{{NAME:toml}}` escapes backslash, double quote, and C0
  `\b \t \n \f \r`. Any other/empty marker or malformed token is unresolved → abort.

### 6.10 Value validation classes (ADR-005 D1 + addenda)

- refname, number, enum, sqsafe (no `'`, newline, CR, **TAB** — L-17), dqsafe (no `"`, `\`, `$`,
  backtick, newline, CR), raw. Heredoc-EOF line rejection + CR rejection for raw config lines
  (D4). L-3 FORBIDDEN_COMMAND_RULES line format (`<ERE><TAB><reason>`). Stack-authored names
  (`PERSONA_SCOPE`, `TOOL_PERMISSIONS`, `ACTIVE_MODEL_LINE`) banned from values.json. Validation
  runs on the **decoded** value (so `\u0027`-encoded wire forms cannot bypass).

### 6.11 GNU sha256sum escaped-filename handling (L-13)

- Leading-backslash escaped-filename form must be unescaped and joined; join miss aborts non-zero
  naming the path. The L-13 tests regex-extract the `hashjoin.awk` heredoc — must be rewritten
  against the new implementation.

### 6.12 Output contract (ADR-003 D4)

- Byte-identical output vs current engine via `diff -r` on full render, adopt mode, and dry run.
- Identical JSON summaries (`{"ok":true,"dryRun":...,"written":...,"kept":...,"placeholders":[...],"files":[...]}`),
  exit codes (0/1/2), and error messages (`ok:false` JSON shapes).

**Amendment (human decision, section 10 answer 5):** the ORDER of the `files` array in
`.vibe/manifest.json` and in the ok:true summary is exempt from byte-identity. The old engine's
order is gawk's unspecified hash-iteration order (verified empirically during Phase 1 design:
the manifest's first entry is not the install map's first entry) and cannot be reproduced
outside awk; it is also platform-dependent today (mawk vs gawk). The new engine emits
install-map document order (deterministic); `test/golden-diff.sh` compares both sides with the
files array sorted by path. Every other byte stays byte-exact.

**Accepted drifts (recorded during Phase 1-2 code review; do not "fix"):**

- **Duplicate keys: jq last-wins.** jq parses semantically, so `{"a":1,"a":2}` collapses
  to `{"a":2}` before validation sees it — the old awk parser emitted both occurrences
  and validate.awk checked both (first-failure-wins). The render path is unaffected
  (render.awk's loadinto is last-wins on both sides). An invalid *first* occurrence is
  now silently dropped instead of rejected — a defense-in-depth strictness reduction,
  not an exploitable bypass (the value actually substituted is always the validated
  one). Accepted: spec-undefined input, last-wins everywhere downstream.
- **Number normalization.** jq re-encodes numbers via `@json`: `1e2`→`1E+2` on jq 1.7+
  (decNumber literal preservation, exponent case changed); `1e2`→`100` on jq 1.6
  (IEEE-double normalization). Raw-class numeric values render differently from the old
  engine's raw-token passthrough. See OQ-3 answer for the version-floor implications.
- **Root-shape path differences.** Scalar root emits nothing (old: one empty-path line);
  root-array element paths are `0`/`1` (old: `.0`/`.1`). No consumer-visible effect —
  all four JSON inputs are objects at root. (Note: `0` matches the placeholder name
  regex `^[A-Z0-9_]+$`; a future stack template containing `{{0}}` would read
  root-array values.json entries, which the old engine could not. Inert today.)
- **NUL in template truncates the line (F1).** Bash cannot carry NUL bytes in variables, so a
  template containing a raw NUL silently truncates the affected line at the NUL. Low
  reachability: no shipped template contains NUL and values.json cannot inject one (values
  are validated). Accepted.
- **CRLF preservation for non-.sh targets on Git Bash (F2).** CRLF templates now keep CRLF in
  non-`.sh` output where the old engine normalized to LF (`.sh` targets still get LF).
  Matches the pinned H-4 binary-read contract; no shipped template contains CR, so no
  current output changes. Accepted.
- **A template whose last line ends in a bare CR and no LF renders LF (F3).** The slurp joins
  lines with LF, so such a file looks like a CRLF file and would flip every line; the engine
  re-reads it and drops the content CR, so a template with no other CRLF stays LF. The old
  engine's bytes for this input were *host-dependent*: it set no `BINMODE`, and its `crlf` test
  (`index(text,"\r\n")>0`) ran over the same `"\n"`-joined slurp, so a text-mode awk — Git
  Bash's gawk drops a trailing CR before awk sees it, measured — wrote LF, while a byte-exact
  awk would have written CRLF (both modes run: the byte-exact shim reproduces the CRLF output,
  and the old engine on a template of one bare CR writes nothing at all). The rewrite exists to
  remove host-dependent bytes, so LF is the chosen contract on every host. Scope, verified by
  run: a template that also contains a genuine CRLF stays CRLF (F2 above wins — `a<CR><LF>b<CR>`
  renders `a<CR><LF>b<CR><LF>`), and a template ending in *two* CRs with no LF still reads as a
  CRLF file (`abc<CR><CR>` renders CRLF), because the D2 collapse of `\r\r\n` → `\r\n` leaves a
  real CRLF in the text. No shipped template contains CR. Accepted (final adversarial review,
  hardening plan round 5).
- **Undecodable quoted tokens render UNRESOLVED (fail-closed)** instead of aborting with a
  PARSE_ERROR, and **empty TSV keys are skipped**. Declared drifts from the Phase 2 renderer
  review. Accepted.
- **Empty/whitespace/multi-document inputs.** Rejected fail-closed via the slurp-mode
  length check (code-review Critical fix, Phase 1) — this restores the old parser's
  strictness, it is not a drift.
- **UTF-8 BOM skipped by jq.** jq silently skips a leading UTF-8 BOM (EF BB BF) where the
  old parser rejected it with PARSE_ERROR. Realistic via a Notepad-saved values.json.
  Recorded as an accepted drift (final-review Optional, Phase 3): the BOM is not part of
  the JSON text and jq's leniency is reasonable, but the old engine was stricter.
- **NaN/Infinity accepted by jq.** jq accepts `NaN`, `Infinity`, `-Infinity` (not
  RFC-8259 JSON) and mangles them via `@json` (NaN → `null` token, Infinity →
  `1.7976931348623157e+308`). Class-validated names still fail closed via the class
  regexes; raw-class names render the mangled literal silently (no injection — the token
  is always a safe JSON scalar). The old engine aborted loudly on both. Recorded as an
  accepted drift (final-review Optional, Phase 3).
- **Raw-NUL input error text comes from jq.** A raw NUL byte in a JSON input still aborts
  fail-closed, but the stderr detail is jq's parser message under the `PARSE_ERROR:` prefix
  instead of the old awk parser's wording. `test/golden-diff.sh` treats parser stderr as
  advisory for exactly this reason; stdout, exit code and the written tree stay byte-exact.

**Amendment (hardening plan, `hardening-and-cleanup-plan.md`):** four deliberate changes to
this contract were decided and shipped after the rewrite, all pinned by the suite:
strict deep-chain abort (a placeholder still present after the 10-pass cap is UNRESOLVED →
exit 1, nothing written — Task 5/D1); `\r\r\n` collapse so no non-`.sh` output carries `\r\r`
(Task 2/D2); install-map validation (Task 3 — every field of an entry must survive the
transport: `source` and `target` must be normalised paths inside their roots, `mode` must be
one of the four declared modes, and no field may carry TAB/CR/LF, which would forge extra ops
in the engine's own `plan.tsv`; the no-tar write fallback also refuses symlinked directory
components and replaces a link at the destination); and both stdout arrays are JSON-escaped,
so a token containing a quote no longer emits invalid JSON (Task 4).
The BOM/NaN/Infinity/duplicate-key/size-cap strictness tightenings stay **documented only**
(no enforcement code) — hardening plan decision D5.

## 7. Architecture decisions for the rewrite

### D1 — bash for template text substitution, jq for structured data

The `render.awk` fixpoint loop moves to bash (associative arrays, `[[ =~ ]]` + `BASH_REMATCH`,
string slicing). jq is used only for structured data: JSON parsing, `ref:` lookups, validation,
and the hash join. Rationale: jq is not a text-substitution tool; forcing `gsub`/`reduce` for
template rendering would harm readability (the idea doc flags this as an open question — this
plan resolves it: **bash for text, jq for data**).

### D2 — Keep the batched shape

One pass over all jobs (the ADR-003 D2 batching). All render jobs collected into a jobs file,
rendered in a single bash loop iteration (no per-file spawns). The bash loop reads templates with
`mapfile` or `while read`, substitutes via bash string operations, writes with `printf`. No
external process spawns inside the render loop.

### D3 — jq for all JSON parsing, with explicit key-control-char check

Replace `json.awk` with `jq paths(scalars)` + `getpath`. Add an explicit bash-side check for
control chars in decoded object keys (jq does not reject these natively — gap identified in 6.3).
Keep the bash-side NUL pre-check (`tr`/`cmp`).

### D4 — Golden diff as a script, created BEFORE the rewrite

No automated golden diff exists today (the ADR-003 D4 gate was executed manually). **Task 1 of
this plan creates `test/golden-diff.sh`** — a script that renders the full install map with the
old engine (via `git show HEAD:...`) and the new engine into two temp dirs, runs `diff -r`, and
compares JSON summaries, exit codes, and error messages. This script is the standing acceptance
gate for every subsequent task.

### D5 — Non-ASCII `\uXXXX` decision deferred to human

See 6.1 and Open Questions. The plan is written to accommodate either decision.

## 8. Task list

### Phase 0: Preparation (no engine changes)

- [x] **Task 0.1: Create the golden-diff script** (`test/golden-diff.sh`).
  Renders full install map + adopt + dry-run with old engine (pinned pre-rewrite ref) and new engine
  into two temp dirs; `diff -r` must be empty; JSON summaries, exit codes, error messages compared.
  **Acceptance:** script exists, runs, passes against the unmodified engine.
- [x] **Task 0.2: Add coverage-gap tests** for untested behaviors the rewrite depends on:
  `mydefault:` boundary (6.5), `ref:` lookups in isolation (6.4), HTML comment-default extraction,
  fixpoint 10-pass cap + cyclic placeholders (6.6), complete summary JSON schema.
  **Acceptance:** new tests pass against the unmodified engine.
- [x] **Task 0.3: Human decision on non-ASCII `\uXXXX`** (6.1) and `analyze-agents-md.sh` scope (4.1).
  **Acceptance:** decisions recorded in this plan's Open Questions section.

### Checkpoint: Phase 0
- [x] Golden-diff script passes against current engine (9/9, non-vacuous proven by mutation)
- [x] All coverage-gap tests pass against current engine (suite 151/0)
- [x] Human decisions recorded
- [x] Performance baseline re-measured on the new dev engine: **~1.5 s full render** (Windows/MSYS,
  3 runs: 1635/1498/1508 ms) — this is the number Phase 1/2 checkpoints must not regress from

### Phase 1: JSON parsing → jq (json.awk + plan.awk + validate.awk + parse-inputs.awk)

- [x] **Task 1.1: Replace json.awk/jsonlib.awk with jq.**
  `jq paths(scalars)` + `getpath` + `@tsv` for all four JSON inputs. Add explicit control-char-in-key
  check. Keep NUL pre-check. Keep `ok:false` error contract.
  **Acceptance:** golden diff passes; L-9 test suite passes; M-8 tests pass (or are updated per
  the 6.1 decision).
- [x] **Task 1.2: Replace plan.awk with jq `-Rn` or bash `while read`.**
  Emits entries in install-map document order (section 10 answer 5; the old gawk hash order is
  unreproducible and the gate normalizes files-array order).
  **Acceptance:** golden diff passes; install-map integrity test passes.
- [x] **Task 1.3: Replace validate.awk with jq (or bash).**
  All ADR-005 D1/D4 classes, L-17, L-3, heredoc-EOF rules reproduced.
  **Acceptance:** golden diff passes; H-1 validation matrix tests pass; L-3/L-17 tests pass.

### Checkpoint: Phase 1
- [x] Golden diff passes (9/9; err-badjson stderr differs in parser detail text only — advisory)
- [x] Full test suite passes (152/0 from Git Bash)
- [x] No awk in JSON parsing path (remaining awk: render.awk, hashjoin.awk, jsonlib.awk-for-render, inline one-liners — all Phase 2 targets)
- [x] Performance re-measured (interleaved A/B, 15 pairs, warmup, medians — code-review
  Required protocol): **old 1600 ms vs new 1575 ms — at parity (-1%, within noise)**.
  Mitigations applied after the first review measured +15~27%: eliminated 4 `tr -d '\r'`
  spawns (CRLF stripped in bash consumer read loops; gawk text-mode getline handles it
  for awk consumers) and 8 `json_no_nul` spawns (jq natively rejects raw NUL). The
  batched shape is preserved (4 fixed jq spawns, not per-file/per-entry); the +74%
  per-entry $(...) regression class is structurally avoided by in-process nameref decode.

### Phase 2: Template rendering → bash (render.awk)

- [x] **Task 2.1: Replace render.awk with a batched bash renderer.**
  In-process bash renderer replicating render.awk rule-for-rule; zero spawns in the render
  loop; render.awk + jsonlib.awk deleted. Findings and declared drifts are recorded in
  section 6.12 (F1, F2, undecodable-token and empty-key drifts).
- [x] **Task 2.2: Replace hashjoin.awk with jq `-Rn`.**
  Shipped as `scripts/jq/hashjoin.jq` (real file, JQDIR check — consistent with ADR-010's
  shipped-file pattern and the pinned missing-file test); the L-13 tests invoke it directly.
  String-form regexes are used for portability (winget jq 1.8.2 rejects `/regex/` literals).
- [x] **Task 2.3: Replace all ~20 inline awk one-liners with bash builtins.**
  Zero awk invocations remain in render-templates.sh; the `scripts/awk/` directory is deleted.

### Checkpoint: Phase 2
- [x] Golden diff passes (9/9)
- [x] Full test suite passes (156/0)
- [x] Zero awk in render-templates.sh (zero invocations; scripts/awk/ deleted)
- [x] Performance re-measured (interleaved A/B, 15 pairs, warmup, medians): **dev baseline
  1579 ms vs jq-only 1949 ms — +370 ms (+23%)**. The regression is isolated to the bash
  renderer's line-processing floor on MSYS (awk is C-speed; bash read/mapfile is ~5x slower
  per byte). The batched shape is preserved (zero spawns in the render loop). Task 2.3
  recovered -2.2% by eliminating ~10 awk spawns. **Decision:** +23% accepted by the human as
  the cost of awk elimination; riskier optimizations (known-directive-line fast paths,
  `$(<file)` slurp with its documented trailing-blank-line drift) declined to avoid
  rendered-output drift — the plan's #1 risk is semantic drift (silent corruption), so
  correctness was prioritized over speed.

### Phase 3: Cleanup and docs

- [x] **Task 3.1: Decide and execute `analyze-agents-md.sh:115`** (per Task 0.3 decision).
  *(Done: commit 6628450 — awk JSONL comma-join replaced with a bash while-read loop;
  output byte-identical to the old script.)*
- [x] **Task 3.2: Rewrite hard-coupled tests** (H-4 CRLF harness, L-13 heredoc extraction,
  M-3 ps-parse) against the new implementation.
  *(Done: commit 6628450 — H-4 test invokes the engine directly (awk BINMODE wrapper
  removed); L-13 tests invoke hashjoin.jq with the engine's exact argv; M-3 ps-parse
  helpers rewritten from ps|awk to bash while-read. All non-vacuous.)*
- [x] **Task 3.3: Update all docs** (section 4.4 table): supersede ADR-003, update ADR-008
  consequences, AGENTS.md, docs/README.md, security-checklist.md dogfood copy, engine header,
  CHANGELOG, troubleshooting.md, Guard-Shell-Command.sh.template comment.
  *(Done: commit bd0d454.)*
- [x] **Task 3.4: Update the idea doc status** from "Idea" to "Implemented" and archive.
  *(Done: commit bd0d454 — status set to Implemented with pointer to plan and branch.)*
- [x] **Task 3.5: jq-variance note** — the standing "Debian mawk run" gate is replaced by a
  documented jq-variance run (jq 1.6 vs 1.7+ number-literal preservation; see the OQ-3 answer
  and section 6.12). With no CI (`.github/` absent) it is recorded as a manual-run note in
  `docs/runtime-environments.md`.
  *(Done: commit bd0d454.)*

### Checkpoint: Complete
- [x] All acceptance criteria met
- [x] Golden diff passes on all three modes (full render, adopt, dry run) — 9/9 scenarios
- [x] Full test suite passes from Git Bash — 156/0
- [x] Zero awk in the project surface (engine + analyzer) — verified by grep
- [x] Docs current — ADR-003/ADR-010 superseded, ADR-008 consequences updated, AGENTS.md,
  CHANGELOG, troubleshooting, idea doc all updated (commits bd0d454, 73817ce)
- [x] Ready for human review and PR — done: reviewed (rounds 1–5, see hardening-and-cleanup-plan.md), merged via PR #1, released in 0.7.0

## 9. Risks and mitigations

| Risk | Impact | Likelihood | Mitigation |
|---|---|---|---|
| Semantic drift in rewritten logic (silent corruption) | Very high | Medium | Golden-diff script (Task 0.1) as standing gate; coverage-gap tests (Task 0.2); phased approach with checkpoint gates |
| Non-ASCII `\uXXXX` behavior change breaks pinned test | High | Certain (if option (a) chosen) | Product decision upfront (Task 0.3); update test + audit templates for impact |
| Performance regression from bash substitution | High | Medium | Keep batched shape (D2); re-measure at each checkpoint; no spawns inside render loop |
| Two-stage decode broken by jq `@tsv` transport | High | Medium | Explicit transport-format tests in Task 0.2; verify `deny_shell_raw_samples` rendering |
| Control chars in decoded keys not rejected by jq | Medium | Certain (gap) | Explicit bash-side check in Task 1.1 (D3) |
| Hard-coupled tests break immediately | Medium | Certain | Rewrite tests in Phase 3 before deleting awk; they fail loud, not silent |
| jq version floor > 1.6 | Medium | Low | Stick to jq 1.6-compatible features; extend init probe if needed |
| `analyze-agents-md.sh` left with awk | Low | Certain (if out of scope) | One-line bash rewrite; decide in Task 0.3 |

## 10. Open questions (for human decision)

1. **Non-ASCII `\uXXXX` handling (6.1):** Accept jq's native UTF-8 decoding (simpler, more
   correct, but changes pinned behavior at test :698 and potentially affects rendered output
   containing non-ASCII), or re-implement literal passthrough (preserves byte-identity, but
   keeps a workaround for a limitation that no longer applies)?
   **Recommendation:** accept jq's UTF-8 decoding. The literal passthrough was an awk limitation
   workaround (M-8), not a deliberate design choice. UTF-8 output is more correct.

2. **`analyze-agents-md.sh:115` scope (4.1):** Include the one-line awk→bash rewrite in this
   plan (awk leaves the project surface entirely), or leave it for a separate change?
   **Recommendation:** include it. It is a one-line change and completes the "awk-free project
   surface" goal.

3. **jq version floor:** Does the rewrite need any jq > 1.6 features? If so, the ADR-008 init
   probe must be extended. (To be answered during Phase 1 implementation.)

4. **Plan approval:** This plan requires human approval before implementation begins (PR +
   human approval per repo Git policy).

**Answers**

1. Accept jq's UTF-8 decoding as it is more correct.
2. Include the one-liner in `analyze-agents.md.sh`.
3. We will work on that while implementation.
   **Answered during Phase 1:** the jq program uses only jq >= 1.5 features
   (`paths`, `getpath`, `any/2`, `explode`, `error`, `@json`, `//`, slurp mode `-s`) —
   no probe extension needed for features. **However**, number-literal preservation
   differs between jq 1.6 (IEEE-double normalization: `1e3`→`1000`) and jq 1.7+
   (decNumber literal preservation: `1e3`→`1E+3`). On jq 1.6 an exponent-form
   number-class value (e.g. `{"HOOK_TIMEOUTS": 1e3}`) normalizes to `1000` and
   passes the number regex where the old engine's raw token `1e3` was rejected;
   on jq 1.7+ it renders `1E+3` and is rejected (matching the old engine's
   strictness). **Accepted drift** (code-review Required, Phase 1): the floor
   stays at jq >= 1.6 (Debian 12 ships 1.6; raising it would break that
   platform); the drift is narrow (only exponent-form numbers in number-class
   values — unusual in practice) and recorded here. The init probe continues
   to target jq >= 1.6.
4. Plan approved; implemented on branch `feat/jq-only-render-engine-v2`
5. **File order in manifest/summary (raised during Phase 1 design):** the old engine's plan /
   manifest / summary file order is gawk hash-iteration order (verified: manifest files[0] is
   not the map's first entry) and is unreproducible outside awk. **Decision:** the new engine
   emits install-map document order; the golden-diff gate normalizes the files array (sort by
   path) on both sides when comparing `.vibe/manifest.json` and ok:true summary stdout; all
   other bytes stay byte-exact. Recorded as a 6.12 amendment.

## 11. References

- [Idea: jq-only render engine](../../ideas/jq-only-render-engine.md)
- [ADR-003: Keep awk, batch don't rewrite](../../adr/ADR-003-keep-awk-batch-dont-rewrite.md) (superseded by this plan; D4 carries over)
- [ADR-004: LF EOL pin and manifest hashing](../../adr/ADR-004-lf-eol-pin-and-manifest-hashing.md)
- [ADR-005: Render-time value validation](../../adr/ADR-005-render-time-value-validation.md)
- [ADR-008: jq required, bash >= 5.2 floor](../../adr/ADR-008-jq-required-bash-floor.md)
- [template-spec.md](../../template-spec.md) (the `{{PLACEHOLDER}}` engine contract)
- [runtime-environments.md](../../runtime-environments.md)
- [bash-project-surface-audit.md](../../analyses/bash-project-surface-audit.md) (edge-case catalog)
- [test-suite-performance plan](../test-suite-performance/plan.md) (the batching that created the current engine shape)
- Research notes: session scratchpad `jq-only-render-engine-research.md`
