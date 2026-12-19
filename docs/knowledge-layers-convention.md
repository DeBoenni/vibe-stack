# Knowledge layers — the convention

How knowledge is layered in a project initialized with vibe-stack (adapted from the
a prior private project spec `docs/specs/ai-knowledge-layers-and-graphs.md`, E1–E9 — that spec and the curated
a prior private project graph itself **stay in a prior private project**; only the generic layer model is adopted here).

## The five layers

| Layer | Artifact (in a project) | Lifetime | Purpose |
|---|---|---|---|
| 1. Rules | `AGENTS.md` (auto-loaded by Vibe) | committed, always current | project rules, layout, knowledge map, conventions, DoD pointer |
| 2. Knowledge docs | `docs/adr/`, `docs/specs/`, `docs/plans/`, `docs/analyses/`, curated graph `docs/graphs/`, ephemeral graph `graphify-out/` | committed (except `graphify-out/`) | the "why" and "how" — decision and analysis trail |
| 3. Source + tests | `src/` (or equivalent), `test/` | committed | the actual work |
| 4. Agent config | `.vibe/`: `skills/`, `agents/`, `references/`, `hooks.toml` + `hooks/` | committed | skills, personas, workflow references, hooks — the vibe-stack core |
| 5. Session | handoff note in the session scratchpad (`session-handoff-template.md`) | **scratchpad only — never committed** | restartable session boundaries between sessions |

Rules of the convention:

- **Layer 1 is the entry point.** Every session starts from `AGENTS.md` + `git status` (injected
  by the `session-context` hook). The knowledge map in `AGENTS.md` names every layer-2
  artifact; the vibe-config guard tests enforce that the named paths exist.
- **Layer 2 is the decision trail.** ADRs are numbered and status-marked (DRAFT → Accepted
  after human approval); specs are DRAFT until human-approved; a plan (`docs/plans/<slug>/plan.md`)
  is plan and task tracker at once — checkboxes are the only progress record; analyses
  (`docs/analyses/`, e.g. `ERROR_*/` with probe scripts) are read first when debugging a known
  failure mode. Docs describe the current state in timeless language, not change history.
- **Layer 4 is generic or template.** `generic` files come 1:1 from `stack/` and are updated by
  `vibe-stack-update`; `template` files are rendered per project by `vibe-stack-init` and are
  never overwritten afterwards (see `docs/adoption-map.md` and the manifests).
- **Layer 5 never leaves the scratchpad.** No PII, no row data, no `docs/sessions/`; the next
  session re-runs `git status` and the verification commands — the repo state, not the note,
  is the source of truth.

## The two graph lifetimes

| | Committed curated graph | Ephemeral full-repo graph |
|---|---|---|
| Path | `docs/graphs/<name>/` | `graphify-out/` |
| Built | deterministic, 0 tokens, no LLM, no network | per session, may use LLM extraction |
| Committed? | yes — source of truth | no — gitignored, rebuilt per session |
| Drift | hash file next to the graph (`sources.sha256`), enforced by the test suite | none (ephemeral) |

Keep the two distinct: query the curated graph for decisions about the pipeline it covers;
build the ephemeral graph for whole-repo questions ("who calls X?", "what does this diff touch?")
via the `graphify` / `understand-*` skills. Never commit `graphify-out/`.

## Load order per task

The per-task order over these layers is defined in `.vibe/references/ai-workflow.md`:
AGENTS.md + `git status` → curated graph query → the ADRs/specs/plans the graph edges point
to → source + tests → `docs/analyses/` first on failure → compact per `context-engineering`.
