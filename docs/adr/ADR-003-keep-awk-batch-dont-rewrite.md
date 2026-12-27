# ADR-003: Keep awk for template rendering — batch, don't rewrite

**Status:** Superseded by the [jq-only render engine plan](../plans/jq-only-render-engine/plan.md)
(implemented on branch `feat/jq-only-render-engine-v2`): the render engine is now jq-only
(JSON parsing, validation, and the hash join in jq; template text substitution in in-process
bash) and awk is eliminated from the engine. **D4 (golden-diff gate) carries over** as the
acceptance method for changes to the rendering pipeline, now automated in `test/golden-diff.sh`.
D2/D3 (batched shape) also carry over as engine architecture. The record below is kept for the
decision trail.

**Related:** [ADR-002](ADR-002-bash-project-surface.md) (bash project surface, D5 invariant:
jq-optional JSON parsing via awk), [docs/plans/test-suite-performance/plan.md](../plans/test-suite-performance/plan.md)
(the performance plan that triggered this decision).

## Context

The test-suite performance plan (326 s → target under 60 s) diagnosed the render engine
(`skills/vibe-stack-init/scripts/render-templates.sh`) as process-spawn-bound: ~750 external
process launches per full render on Windows/MSYS (~30–50 ms each). The plan's Phase 1
originally proposed rewriting the per-file `awk` template renderer as a pure bash function
(associative arrays, `[[ =~ ]]` + `BASH_REMATCH`, fixpoint loop), justified by ADR-002
making bash 4+ features available on every target platform.

The renderer's `awk` code carries subtle, security-relevant logic accumulated over
multiple iterations:

- **JSON string unescaping** (`unescape()` in `jsonlib.awk`): handles `\n`, `\t`, `\r`,
  `\b`, `\f`, `\/`, `\\`, `\"`, and `\uXXXX` Unicode escapes, with strict parse-error
  rejection for invalid escapes (e.g. `\<`). Bash's `printf '%b'` handles a different
  escape subset (octal, not `\uXXXX`); a manual hex parser would be needed.
- **`ref:defaults.json#key.path` resolution** (`lookup()`): dotted-path traversal over
  nested JSON defaults, with raw-token vs unescaped-value disambiguation.
- **Comment-default extraction** (`find_default()` + `extract_comment_defaults()`):
  boundary checking so `mydefault:` does not match `default:`, HTML comment (`<!--`)
  handling, trailing `-->` stripping, whitespace trimming rules.
- **Fixpoint substitution** (`pass()`): up to 10 passes until no `{{NAME}}` remains,
  with SEEN/UNRESOLVED tracking that accumulates correctly across passes.
- **CRLF detection and LF forcing** for `*.sh` targets: `awk`'s `gsub(/\r/, "")` vs
  bash string manipulation have different edge-case behavior.
- **Default-directive line stripping**: post-render removal of `# default:` /
  `<!-- default:` lines with exact regex matching.

Each of these is individually reimplementable in bash. The risk is aggregate: a rewrite
means re-deriving every edge case correctly, and a miss produces **silent** output
corruption (wrong values that look plausible), not a crash.

## Decision

**D1 — Keep the rendering logic in awk.** The `render.awk` program's substitution,
unescaping, ref-lookup, comment-default, and fixpoint logic stays in awk. No rewrite
to pure bash.

**D2 — Batch, don't rewrite.** The performance problem is process spawning, not the
language. `render.awk` accepts a jobs file (`-v J=jobs.tsv`, one
`template<TAB>output<TAB>LF-flag` per line) and loops over all jobs in a single
process. Per-job state (`map`, `seen`, `unresolved`) is reset between jobs via
`split("", arr)`; shared state (`dmap`, `vmap`, `emap`) is loaded once. One awk
launch replaces ~28 per-file launches plus ~56 SEEN/UNRESOLVED extraction launches.

**D3 — Batch the other spawn hot spots the same way.** Manifest hashing uses one
`sha256sum` over all files plus one `awk` join (`hashjoin.awk`) instead of per-file
`sha256sum` + 2× `sed`. The write phase stages all outputs at final relative paths
and uses one `tar` pipe instead of per-file `mkdir` + `cp`. `copy-tree` entries
stay as single ops (one `cp -r`) instead of per-file expansion. All staging
directories are pre-created in one `mkdir -p`.

**D4 — Correctness is proven by golden diff, not by code inspection.** The batched
engine's output is verified byte-identical to the pre-change engine via
`diff -r` on full render, adopt mode, and dry run, plus identical JSON summaries,
exit codes, and error messages. This is the acceptance gate for any future change
to the rendering pipeline.

## Alternatives considered

- **Pure bash rewrite of the renderer (original plan):** rejected — same spawn
  elimination is achievable by batching the existing awk; a rewrite adds semantic-
  drift risk across ~6 categories of subtle logic for zero performance benefit.
  The plan's justification (bash 4+ availability per ADR-002) addresses capability,
  not necessity.
- **Rewrite in another language (Python, jq, etc.):** rejected — adds a runtime
  dependency beyond bash+awk+coreutils, which are guaranteed on every target
  platform. ADR-002 D5 keeps jq optional; Python is not guaranteed on Git Bash.
- **Keep per-file spawning and optimize constants:** rejected — the spawn cost is
  inherent to MSYS fork emulation (~30–50 ms per launch); reducing per-spawn cost
  is not controllable from the script.

## Accepted trades

- awk remains a dependency for rendering (it was already a dependency for JSON
  parsing per ADR-002 D5; this changes nothing about the dependency footprint).
- The batched `render.awk` is slightly more complex than the per-file version
  (jobs-file parsing, per-job state reset) — a small readability cost for a large
  performance gain.
- A future contributor who wants to eliminate awk entirely must reproduce all
  edge cases listed in Context and pass the golden diff gate (D4).

## Consequences

- Full engine render: **41 s → 1.6 s** (26x) on Windows/MSYS. Test suite:
  **326 s → 33 s** (10x).
- The golden diff check (`diff -r` old-vs-new engine output) is the standing
  verification method for any change to `render-templates.sh` or `render.awk`.
- The performance plan's risk table entry about "pure-bash substitution differs
  from awk render" is resolved by not attempting the substitution.
