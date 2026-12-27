# Knowledge layers — the convention

How knowledge is layered in a project initialized with vibe-stack (adapted from the
a prior private project spec `docs/specs/ai-knowledge-layers-and-graphs.md`, E1–E9 — that spec and the curated
a prior private project graph itself **stay in a prior private project**; only the generic layer model is adopted here).

## The five layers

| Layer | Artifact (in a project) | Lifetime | Purpose |
|---|---|---|---|
| 1. Rules | `AGENTS.md` (auto-loaded by Vibe), plus `CONSTRAINTS.md` at the repo root when the project uses constraint-driven development | committed, always current | project rules, layout, knowledge map, conventions, DoD pointer, quality floor |
| 2. Knowledge docs | `docs/adr/`, `docs/specs/`, `docs/plans/`, `docs/analyses/`, `docs/ideas/`, `docs/intent/`, `docs/runbooks/`, curated graph `docs/graphs/` (optional — not every project has one), ephemeral graph `graphify-out/` | committed (except `graphify-out/`) | the "why" and "how" — decision and analysis trail |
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
  failure mode; idea one-pagers live in `docs/ideas/`, confirmed statements of intent in
  `docs/intent/`, and alert runbooks in `docs/runbooks/`. Docs describe the current state in
  timeless language, not change history.
- **Layer 1 can hold a second rules file.** `CONSTRAINTS.md` at the repo root (written by
  `constraint-driven-development`, rendered by `vibe-stack-init`) is the project's measurable
  quality floor — numbers plus the commands that enforce them. It is a rules file like
  `AGENTS.md`, not a layer-2 doc: it is referenced from `AGENTS.md` and must not be weakened to
  make a change pass. Its relationship to the Definition of Done
  (`.vibe/references/definition-of-done.md`): the DoD is the per-change bar every change clears
  ("is this finished to our standard?"); `CONSTRAINTS.md` is the standing, measurable floor
  ("what is good enough to ship, with numbers"), which the DoD points at.
- **Layer 4 is generic or template.** `generic` files come 1:1 from `stack/` and are updated by
  `vibe-stack-update`; `template` files are rendered per project by `vibe-stack-init` and are
  never overwritten afterwards (see `plans/pstack-adoption/adoption-map.md` and the manifests).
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

## Canonical artifact map

One table: which skill produces which artifact, and where it lives. This is the single
authoritative map (decided in `analyses/vibe-stack-skills-audit.md`, answer 1: the stack
convention wins, `docs/` is the single directory of truth). Skills that prescribe a different
location are wrong; the vibe-config guard tests only see paths named in the AGENTS.md
knowledge map, so every layer-2 path a skill writes should be named there.

| Skill | Artifact | Canonical path |
|---|---|---|
| `interview-me` | confirmed statement of intent | `docs/intent/<topic>.md` (only if the user asks to persist it) |
| `idea-refine` | idea one-pager | `docs/ideas/<idea-name>.md` (only after user confirmation) |
| `spec-driven-development` | capability map, module specs | `docs/specs/<initiative>-capability-map.md`, `docs/specs/<module-id>.md` |
| `planning-and-task-breakdown` | plan + task tracker in one file | `docs/plans/<slug>/plan.md` (checkboxes are the only progress record; an external tracker may be designated in AGENTS.md and noted in the plan header) |
| `documentation-and-adrs` | architecture decision record | `docs/adr/ADR-<NNN>-<title>.md`, status DRAFT → Accepted |
| `constraint-driven-development` | measurable quality floor | `CONSTRAINTS.md` at the repo root (layer-1 rules file, named in AGENTS.md) |
| `observability-and-instrumentation` | alert runbook | `docs/runbooks/<alert-name>.md` |
| `debugging-and-error-recovery` | failure analysis | `docs/analyses/ERROR_*/` (probe scripts included) |
| `context-engineering` | session handoff note | session scratchpad only, via `.vibe/references/session-handoff-template.md` — never committed |
| all skills | process skills themselves | `.vibe/skills/<name>/SKILL.md` |
| `using-vibe-stack-skills` | the skill pack / the stack itself | `.vibe/skills/` (copied from `stack/`); init/update via `vibe-stack-init` / `vibe-stack-update` |
