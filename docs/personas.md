# Personas — the subagent catalog

Personas live in `templates/personas/` as `<name>.md.template` + `<name>.toml.template` pairs and
are rendered into `.vibe/agents/` at init. The `.md` is the single source of truth (persona
frame, review framework, report template); the `.toml` only makes the persona spawnable by config
name (`agent_type = "subagent"`, `instructions` points at the `.md`).

All six are rendered by default; `vibe-stack-init` offers a per-project opt-out (the
`PERSONA_NAMES` placeholder), recorded in the project manifest so `vibe-stack-update` never
re-adds an opted-out persona.

| Persona | Spawned for | May write files? | Model |
|---|---|---|---|
| `code-reviewer` | Pre-merge review of a change across correctness, readability, architecture, security, performance; returns a categorized APPROVE / REQUEST CHANGES report | **No** (report-only: `write_file`/`edit` disabled) | session model |
| `security-auditor` | Audit of changes touching untrusted input, output containment, dependency supply chain; severity-classified report | **No** (report-only) | session model |
| `test-engineer` | Designs and writes tests, runs the project's pinned test runner, analyzes coverage gaps | **Yes** — under `{{ALLOWED_WRITE_PATHS}}` (test dirs), running `{{TEST_COMMAND}}` | session model |
| `delegate-worker` | One self-contained task inside a `vibe-mode` run; must read `vibe-mode/SKILL.md` + `worker.md` first, returns a report with evidence | **Yes** — session approval policy governs every call | session model, optional `active_model` pin (`{{ACTIVE_MODEL_LINE}}`) |
| `comment-hunter` | Scoped diff comment hunt spawned by the `no-comments` skill; flags deletable comments and MUST KILL refactor targets | **No** (report-only) | session model |
| `interrogator` | Adversary seat for `interrogate`-style review: tries to break the change, reports only findings proven by a run against the real code | **No** (report-only) | pinned: `active_model = {{INTERROGATOR_MODEL}}`, `thinking = {{INTERROGATOR_THINKING}}` |

## Spawn contract

- Spawn by config name (`agents_spawn({ config_name: "code-reviewer" })`); the built-in
  read-only `explore` child covers pure searches.
- The `validate-subagent-spawn` hook (`pre_tool` on `agents_spawn`) allows only `explore` plus the
  persona config names, and requires every spawn message to state **task + expected report**.
- Every persona carries the "load first" knowledge-map preamble and the "never spawn other
  personas" rule.
- Report-only personas disable `write_file`/`edit` and pin shell tools to `permission = "ask"`;
  the repo's test suite asserts this for the reviewer personas.
- The decision table for subagent vs. separate session vs. main session lives in
  `.vibe/references/delegation-workflow.md`.

Personas are one of the four building blocks of `.vibe/` — see
[ai-assistant-system.md](ai-assistant-system.md).
