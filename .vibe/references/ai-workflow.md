# AI workflow — per-task load order in this project

What knowledge to load, and in which order, for any task in this project. This file answers *what
knowledge each agent loads*; `delegation-workflow.md` (same directory) answers *who does the
work* — child agent / persona subagent vs. separate session. Keep the two cross-linked, do not
merge them. Step 1 below is automated by the `session-context` hook (`.vibe/hooks.toml`):
branch + `git status` are injected into every new session.

## Load order

1. **Rules + working state (automatic).** `AGENTS.md` is auto-loaded at session start; the
   `session-context` hook adds the current branch and `git status`. If you resumed mid-task
   without it, run `git status` yourself first.
2. **Locate the touched area in the curated graph** (if this project keeps one):
Read the community overview of the curated graph first, then query it for the touched files:

```
graphify query "<question about the touched files>" --graph docs/graphs/graph.json
```

If the project keeps no curated graph yet, skip to step 3 and use the ephemeral graph below for whole-repo questions.
   For whole-repo questions ("who calls X?", "what does this diff touch?") build the ephemeral
   graph once per session with the `graphify` skill (`graphify-out/`, gitignored) and use the
   `understand-*` skills on it — never commit `graphify-out/`.
3. **Read only the decision docs that constrain the touched area** — incoming `decides` /
   `affects` edges of the touched graph nodes lead to the relevant `docs/adr/`, `docs/specs/`
   and `docs/plans/` files; read those, not all of them (without a graph: the decision docs for
   the touched area, per the AGENTS.md knowledge map).
4. **Read the source and its tests** (see `.vibe/references/testing-patterns.md` for the runner,
   the pinned version and the commands).
5. **On failure, check the analyses directory first**, then debug:
   `docs/analyses/` — known incident analyses with probe scripts; read the analysis for the
   failure mode before touching the code.
6. **Compact per the `context-engineering` skill** before the window fills; keep task-critical
   content (the current error, the active constraint) last in context, not buried in the middle.

## The two graph lifetimes (keep them distinct)

| | Committed curated graph | Ephemeral full-repo graph |
|---|---|---|
| Path | `docs/graphs/` | `graphify-out/` |
| Built | deterministic, 0 tokens, no LLM, no network | per session, may use LLM extraction |
| Committed? | yes — source of truth | no — gitignored, rebuilt per session |
| Drift | hash file next to the graph, enforced by the test suite | none (ephemeral) |


## Verification commands (run as written)

- Test suite: `pwsh -NoProfile -File test/run-tests.ps1`
