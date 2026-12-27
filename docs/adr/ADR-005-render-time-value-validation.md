# ADR-005: Render-time validation of init values and context markers for substitution escaping

**Status:** Accepted (2026-12-21)

**Remediates:** audit finding H-1 in
[docs/analyses/bash-project-surface-audit.md](../analyses/bash-project-surface-audit.md)
(arbitrary code injection via rendered placeholder values; fix slice 3).

## Context

The audit measured H-1: placeholder values from the init `values.json` are substituted raw
into single-quoted shell assignments, herestrings, `[[ ]]` contexts, TOML strings and markdown
— no escaping or validation. Reproduced at fix time on HEAD `dc95f9f`: a values file with
`DEFAULT_BRANCH = "main'; touch /tmp/h1-repro-pwned; #"` rendered exit 0, produced the injected
line `defaultBranch='main'; touch /tmp/h1-repro-pwned; #'` in the rendered
`Guard-Git-Commit.sh`, passed `bash -n`, and executing the hook with a benign payload created
the marker file. `DEFAULT_BRANCH` is auto-detected from `git branch --show-current`, and git
refnames may contain `' $ ( ) ;` (verified with `git check-ref-format`), so repo-derived content
is a real attack vector, not a theoretical one.

A further vector was measured: the fixpoint substitution re-substitutes placeholders that
appear *inside* values — `DEFAULT_BRANCH = "{{COMMIT_POLICY}}"` rendered
`defaultBranch='human-commits-only'`, exit 0. Any fix must reject that in values.json.

**Product decision (human, 2026-12-21):** free-text values may contain shell metacharacters in
markdown-only contexts (e.g. `PROJECT_PURPOSE`); values that land in shell, TOML or JSON
contexts are restricted; free-form command values get lossless escaping instead of rejection.

## Decision

- **D1 — Render-time validation of values.json (reject).** The engine validates every
  `values.json` entry after parsing, on the **decoded** value (same `unescape()` as `lookup()`,
  so `\u`-encoded wire forms cannot bypass the rules), and aborts with a JSON `ok:false` error
  before anything is written. `validate.awk` and the renderer's `loadinto()` split `values.tsv`
  on the **first tab only** — the transport can carry extra tabs (decoded `\t` in keys, raw
  control bytes in strings that `json.awk` accepts leniently), and validation must inspect the
  same token the renderer substitutes. Per-placeholder classes:
  - `refname` (`DEFAULT_BRANCH`): `^[A-Za-z0-9._/-]+$` — a practical refname subset that
    excludes all shell metacharacters (git refname format alone would allow them).
  - `integer` (`SPAWN_MIN_MESSAGE_LENGTH`), `number` (`HOOK_TIMEOUTS`),
    `enum` (`COMMIT_POLICY`: `pr-human-approval|agent-commits-per-slice|human-commits-only`).
  - `sqsafe` (no single quote, newline, CR, TAB): `FIXTURE_DIR_LIST`, `PROTECTED_DIR_LIST`,
    `PERSONA_NAME_LIST`, `EPHEMERAL_DIRS`, `FORBIDDEN_STAGED_FILE`,
    `FORBIDDEN_STAGED_FILE_NONASCII` — the single-quoted
    assignment/herestring contexts; the newline/CR rejection also covers the bash **comment**
    render sites (`FIXTURE_DIR_LIST` and `PROTECTED_DIR_LIST` appear in hook header comments,
    where a newline would terminate the comment into live shell).
  - `dqsafe` (no `"`, `\`, `$`, backtick, newline, CR): `MERGE_POLICY`, `TEST_PERSONA`,
    `REVIEW_PERSONA_MATCH`, `DISPLAY_NAME`, `INTERROGATOR_MODEL`, `INTERROGATOR_THINKING`,
    `ALLOWED_WRITE_PATHS` — the shell double-quote and TOML basic-string contexts (a raw
    newline is legal in a shell double-quoted string but invalid in a TOML basic string).
  - `raw` (no content rule): everything else, including markdown free text.
- **D2 — Global chaining rejection.** Every `values.json` value must not contain `{{` or `}}`.
  Comment defaults and `defaults.json` refs are stack-authored and keep the fixpoint behavior
  (e.g. the persona knowledge maps embed `{{ANALYSES_DIR}}`).
- **D3 — Substitution markers for free-form values.** `render.awk` `pass()` accepts an optional
  marker suffix: `{{NAME:sq}}` escapes single quotes losslessly (`'` → `'\''`) for single-quoted
  shell contexts; `{{NAME:toml}}` escapes backslash, double quote and the C0 escapes `\b \t \n
  \f \r` for TOML basic strings (basic and multi-line). Any other marker — including an empty
  one — and any malformed `{{...}}` token is unresolved, so the render aborts instead of
  leaking the value raw or passing it through unmarked. Markers are applied at
  `templates/hooks/Run-Tests-After-Test-Engineer.sh.template:17` and
  `templates/hooks/Run-Fast-Checks.sh.template:17` (`:sq`), in the `test-engineer.toml`
  description (`:toml`), and inside `defaults.json` `persona_scope.working`
  (`{{TEST_COMMAND:toml}}`) — that text flows through `{{PERSONA_SCOPE}}` into the
  `instructions = """…"""` multi-line strings of the persona TOMLs, so the embedded
  `TEST_COMMAND` occurrence must be escaped for that context too. `TEST_COMMAND`/`FAST_CHECK_COMMAND`
  carry no content rule — they are commands by design and are escaped per context instead.
- **D4 — Raw config lines.** `FORBIDDEN_COMMAND_RULES`, `FORBIDDEN_PATTERN_LIST` and the sample
  lists (`DENY_*`/`ALLOW_*`) render inside quoted heredocs (delimiter `EOF`) in `.sh` targets:
  values.json entries for these names may not contain a line equal to `EOF` (which would break
  out into live shell) and may not contain `\r` — `.sh` targets are `\r`-stripped after
  substitution (`render_one`), so a value line `EOF\r` would become a bare `EOF` line after
  validation; rejecting `\r` for these names is harmless (a raw rule line with CR is anomalous;
  these names also render into markdown prose, where `\r` is preserved but meaningless). `TOOL_PERMISSIONS`, `PERSONA_SCOPE` and `ACTIVE_MODEL_LINE` are
  stack-authored TOML config lines (comment defaults / `defaults.json` refs) and **must not be
  set via values.json** — the render aborts on such an entry. Other raw values (markdown free
  text) carry no content rule beyond D2.

## Alternatives Considered

- **Validation only (reject everything).** Smallest diff, but rejects legitimate free text
  containing quotes (e.g. `Ben's project`, quoted test commands). Rejected by the product
  decision for markdown-only contexts; kept for structured contexts (D1).
- **Global escaping at substitution.** Measured collateral: escape garbage in markdown output,
  attack text still rendered into auto-loaded `AGENTS.md`, no coverage of bare-numeric/TOML-bare
  contexts, no answer to the chaining vector. Rejected.
- **Context-aware escaping everywhere (template markers on every site).** Complete and lossless
  but a much larger diff (engine + ~30 template sites + tests) for contexts that the product
  decision restricts anyway. Deferred; D3 adds markers only where free-form values need them.

## Consequences

- Values that land in shell/TOML/JSON contexts must now be metacharacter-free or enum/integer
  shaped; the init skill documents this (`skills/vibe-stack-init/SKILL.md`).
- The live rendered `.vibe/references/security-checklist.md` entry still says `TEST_COMMAND` and
  `FAST_CHECK_COMMAND` "must never contain single quotes" — that is now outdated; the edit is
  proposed to the human (rendered project file, not edited by the agent). The `.vibe/` refresh
  itself remains a human follow-up.
- Residual risks: `json.awk` still accepts raw control bytes inside strings (RFC 8259
  strictness is a follow-up in the L-9 class, slice 6 — the first-tab split in D1 closes the
  injection it enabled); `escape_toml` (D3) escapes the C0 controls with short TOML escapes but
  not other C0 bytes (e.g. `\u0001` lands raw in TOML output — invalid TOML, no string breakout
  possible since `"` and newlines are escaped); a value like `{\\r{` can form a literal `{{`
  after the `.sh` `\r`-strip, but the fixpoint loop has already run so nothing is re-substituted
  (cosmetic; the rendered guard suite's leftover-placeholder check catches it in tests); a
  `ref:defaults.json#…` entry in values.json resolves against caller-supplied `-Defaults` only
  (engine-invocation trust, out of threat model); validation regexes are measured on gawk 5.4.2
  only (mawk class tracked in slice 7 / M-4); the live `.vibe/` copy still carries the pre-fix
  engine behavior until the human refreshes it.
- **Addendum (slice 11, 2026-12-22; audit finding L-17, security-auditor recommendation):**
  D1's `sqsafe` class now also rejects **TAB** (render-templates.sh:525) and covers **six**
  names — `FORBIDDEN_STAGED_FILE_NONASCII` joined the class before slice 11. The D1 bullet
  above was amended in place on 2026-12-22 per human direction (it previously listed five
  names and no TAB). Rationale: a decoded TAB lands in the rendered hook's
  TAB-separated rule lines and the runtime rules loop splits pattern/reason early, truncating
  patterns (measured false deny); the rejection is class-wide as defense-in-depth (only
  `PROTECTED_DIR_LIST` actually flows into rule lines). Remaining C0 controls (`\u0000`–`\u001f`
  beyond the rejected four) still pass `sqsafe` via `\u00XX` escapes — recorded as proposed
  finding L-26 in the audit doc for a future slice.
- **Addendum (Phase 4 of the bash-surface-simplification plan, 2026-12-23; security-auditor
  LOW-2 recommendation):** the D6/D8 hook deletions removed three validated names and one
  class from D1/D4 — `SPAWN_MIN_MESSAGE_LENGTH` (the only `integer`-class name; the class
  itself is deleted), `PERSONA_NAME_LIST` (was `sqsafe`), `REVIEW_PERSONA_MATCH` (was
  `dqsafe`), and `DENY_SPAWN_SAMPLES` / `ALLOW_SPAWN_SAMPLES` (were in the D4 heredoc
  CR/EOF list). The D1/D4 bullets above still describe the pre-Phase-4 class list; this
  addendum is the current truth. No bypass opens: no template references the removed names
  (placeholders or comment defaults), so a stale values.json carrying them is inert —
  `lookup()` only runs for names appearing in template text, and the removed names now
  classify as `raw`, which is never substituted. Every remaining placeholder keeps its
  class unchanged (verified site-by-site in the Phase-4 security review).
