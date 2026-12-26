# Idea: Rewrite the render engine to eliminate awk — jq-only JSON, bash substitution

**Status:** Implemented. Promoted to the [jq-only render engine plan](../plans/jq-only-render-engine/plan.md)
and implemented on branch `feat/jq-only-render-engine-v2` — the render engine is jq-only
(awk eliminated; ADR-003 and ADR-010 superseded, ADR-003's D4 golden-diff gate carried over).
The record below is the original idea, kept for the decision trail.
**Related:** [ADR-003](../adr/ADR-003-keep-awk-batch-dont-rewrite.md) (keep awk, batch don't
rewrite — superseded by the plan above; its D4 gate carries over), [ADR-008](../adr/ADR-008-jq-required-bash-floor.md)
(jq required, bash >= 5.2 floor; named this rewrite as its follow-up),
[ADR-004](../adr/ADR-004-lf-eol-pin-and-manifest-hashing.md) (LF pinning, manifest hashing),
[ADR-005](../adr/ADR-005-render-time-value-validation.md) (render-time value validation),
[template-spec.md](../template-spec.md) (the `{{PLACEHOLDER}}` engine contract).

## The idea

Rewrite `skills/vibe-stack-init/scripts/render-templates.sh` so that **awk disappears
from the engine entirely**: every JSON parse, validation, and join moves to **jq**
(now a required prerequisite per ADR-008 D1), and the template text substitution moves
to **bash** (bash >= 5.2 is the enforced floor per ADR-008 D3). The engine's dependency
list shrinks from `bash, awk, sed, grep, coreutils` to `bash, jq, coreutils` (+ sed/grep
only where still used).

## Why now — what changed since ADR-003

ADR-003 (2026-12-21) rejected "rewrite in another language (Python, jq, etc.)" with two
arguments:

1. **Dependency argument:** a jq renderer "adds a runtime dependency beyond
   bash+awk+coreutils, which are guaranteed on every target platform. ADR-002 D5 keeps
   jq optional." — **This argument is void.** ADR-008 D1 (2026-12-22) made jq a required,
   init-gated prerequisite with a functional probe; every initialized project already
   requires jq for its hooks.
2. **Semantic-drift argument:** a rewrite must reproduce ~6 categories of subtle,
   security-relevant logic, and a miss produces silent output corruption. — **This
   argument still stands** and is the main risk of this idea (see Risks).

ADR-008's Consequences anticipated this follow-up: the render engine's rewrite was named as a
separate follow-up plan with ADR-003's D4 golden-diff gate as the acceptance method.

## What awk does in the engine today

Six embedded awk programs in `render-templates.sh` (905 lines total):

| Program | Role | Proposed replacement |
|---|---|---|
| `jsonlib.awk` | JSON string unescaping (`\n`, `\uXXXX`, strict escape rejection) | jq's built-in parser (decodes escapes natively) |
| `json.awk` | Minimal JSON parser: JSON on stdin → `path<TAB>raw-token` per scalar | `jq` path expressions (`paths(scalars)`, `getpath`) |
| `plan.awk` | `map.tsv` → plan lines `mode<TAB>srcRel<TAB>tgtRel<TAB>class` | jq `-Rn` TSV processing or bash `while IFS=$'\t' read` |
| `render.awk` | Batch renderer: `{{NAME}}` substitution, `ref:defaults.json#key.path` lookup, comment-default extraction, fixpoint passes (up to 10), SEEN/UNRESOLVED tracking, CRLF detection + LF forcing for `*.sh`, default-directive line stripping | bash (associative arrays, `[[ =~ ]]`, `BASH_REMATCH`) for text substitution; jq for `ref:` lookups against `values.json`/`defaults.json` |
| `validate.awk` | Render-time validation of `values.json` entries (ADR-005 D1: placeholder classes, chaining ban, heredoc-delimiter rules) | jq (one program over the whole values file) |
| `hashjoin.awk` | Join `sha256sum` output with `write.tsv` → `files.jsonl` lines | `jq -Rn` over the two inputs |

## Expected benefits

- **One JSON implementation across the whole stack.** Hooks went jq-only in ADR-008;
  the engine would follow, deleting the second JSON parser (`json.awk`/`jsonlib.awk`)
  and its escape-handling edge cases.
- **Fewer prerequisites.** awk leaves the documented dependency list
  (`docs/runtime-environments.md`, AGENTS.md conventions, render script header).
- **One less portability axis.** The standing mawk/gawk test matrix (Debian mawk 1.3.4
  vs gawk 5.x, NUL-byte handling differences) disappears; jq version variance
  (1.6 vs 1.7+) replaces it, but the init functional probe already gates jq.
- **Less embedded code.** ~6 heredoc'd awk programs deleted from a 905-line script.

## Risks and open questions

- **Semantic drift (the ADR-003 risk, unchanged).** Every edge case ADR-003 lists must
  be reproduced exactly: strict `\uXXXX` unescaping with invalid-escape rejection,
  `ref:defaults.json#key.path` dotted-path traversal with raw-token vs unescaped
  disambiguation, comment-default boundary matching (`mydefault:` must not match
  `default:`), HTML comment handling, fixpoint substitution with cross-pass
  SEEN/UNRESOLVED accumulation, CRLF→LF forcing, default-directive stripping. A miss is
  silent corruption, not a crash.
- **jq is not a text-substitution tool.** The `render.awk` fixpoint loop is the hardest
  piece to move; the likely shape is bash for template text + jq only for structured
  data lookups. Whether full substitution in pure jq (`gsub`, `reduce`) is viable or
  actively harmful to readability is an open question for the plan phase.
- **Performance must not regress.** ADR-003 D2/D3 batching eliminated ~750 process
  spawns per render (41 s → 1.6 s). A bash-substitution rewrite risks reintroducing
  per-file or per-placeholder spawns; the plan must keep the batched shape (one pass
  over all jobs) and re-measure on Windows/MSYS.
- **jq version floor.** If the rewrite uses jq features newer than 1.6, the ADR-008
  init probe must be extended accordingly.

## Acceptance gate (if promoted to a plan)

ADR-003 D4 unchanged: **golden diff** — byte-identical output vs the current engine via
`diff -r` on full render, adopt mode, and dry run, plus identical JSON summaries, exit
codes, and error messages. Plus the existing gates: full test suite
(`pwsh -NoProfile -File test/run-tests.ps1`), manifest regeneration, and the Debian
run (which after the rewrite tests jq variance instead of awk variance).

## Non-goals

- Repo surface stays PowerShell 7 (ADR-001/ADR-002); this idea touches only the
  project-surface render engine.
- Hooks stay bash + jq as decided in ADR-008; no hook changes.
- LF pinning and manifest hashing semantics (ADR-004) are unaffected.
- sed/grep removal is out of scope unless it falls out naturally.
