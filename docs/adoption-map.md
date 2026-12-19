# Adoption map — a prior private project → vibe-stack

Which files from `DeBoenni/<prior-project>` must be adopted into the new project, where they go, and in
which mode. Modes: **verbatim** (1:1, generic), **template** (with `{{...}}` placeholders, see
`docs/template-spec.md`), **adapt** (keep the structure, make the content project-agnostic),
**new** (invented in vibe-stack, not present in a prior private project), **stays** (prior-project-specific, only
documented as a convention).

Source paths in the tables below are relative to `references/prior-project-vibe/` (the exported
`AGENTS.md` + `.vibe/` of a prior private project). The whole `references/` directory is gitignored local source
material — nothing in it is shipped into an initialized project.

## Status

**Adoption complete** — each step below was committed separately, and `test/run-tests.ps1`
(16 tests) guards the result. The skills audit (`docs/TODO/vibe-stack_skills-audit.md`) has since
been applied to `stack/skills/` directly: harness drift removed, artifact locations aligned to
the knowledge-layers convention, dangling references fixed, a prior private project residue removed. Further
development of the agent personas — grounded in the prior private project workflows, pstack and agent-skills —
is the next phase and starts from the templates and skills adopted here.

| Step | Status |
|---|---|
| Reference material in `references/` | in place (gitignored, local only — not committed) |
| Skills → `stack/skills/` | **done** — 20 skills copied verbatim, then adapted per the skills audit (`docs/TODO/vibe-stack_skills-audit.md`) |
| Agent personas → `templates/personas/` | **done** — 3 personas × `.md.template` + `.toml.template` |
| Workflow references → `templates/references/` + `stack/references/` | **done** — 5 templates + `session-handoff-template.md` verbatim |
| Hooks → `templates/hooks/` + `stack/hooks/` | **done** — `hooks.toml.template` + 5 script templates + `Session-Context.ps1` verbatim |
| Guard tests → `templates/tests/` | **done** — `vibe-config.tests.template` |
| AGENTS.md → `templates/agents-md.template` | **done** |
| Knowledge-layer convention → `docs/knowledge-layers-convention.md` | **done** |
| Init/update skills, manifest, placeholder engine, `test/` | **done** — `skills/vibe-stack-init/` + `skills/vibe-stack-update/`, `stack/manifest.json`, `templates/manifest.json.template`, `test/` |

## Reference material (`references/`)

| Reference | What it is | Used for | Not adopted |
|---|---|---|---|
| `references/prior-project-vibe/` | Export of a prior private project's AI config: `AGENTS.md` (342 lines) + `.vibe/` with 20 skills, 3 personas (`.md` + `.toml` each), 6 workflow references, `hooks.toml` + 6 hook scripts | Source for every "Source" row in the tables below | `test/Vibe-Config.Tests.ps1` and `docs/` were not exported; they stay in the prior private project repo and are only referenced as patterns |
| `references/agent-skills/` | Upstream [agent-skills](https://github.com/addyosmani/agent-skills): the `SKILL.md` + YAML-frontmatter skill format, 26 lifecycle skills, 10 slash commands (`commands/`), hooks, evals, per-harness setup docs | Format specification for all skills; upstream of the 20 skills a prior private project adopted (its own `references/` holds related definition-of-done / security / testing docs) | 6 upstream skills a prior private project never adopted (`accessibility-engineering`, `api-and-interface-design`, `browser-testing-with-devtools`, `ci-cd-and-automation`, `frontend-ui-engineering`, `performance-optimization`); harness-specific `commands/`, `hooks/`, `evals/`, `docs/*-setup.md` |
| `references/pstack/` | [pstack](https://github.com/cursor/plugins/tree/main/pstack) Cursor plugin pack: 60 skills, 2 agents, automations, `plugin.json` manifest (agent-plugins 1.0.0 schema) | Prior art for the distributable pack shape: per-pack manifest with version, one `SKILL.md` per skill — adopted as `stack/manifest.json` (see "New in vibe-stack") | Cursor-specific plumbing: `.cursor-plugin/`, `automations/`, `docs/harness/` adapters |

the prior private project skill copies were adopted byte-identical from `references/prior-project-vibe/.vibe/skills/`
and have since been adapted in place (skills audit, see above). the prior private project copies are
themselves adapted from `references/agent-skills/skills/` (e.g. `using-agent-skills` points to the
project-local `definition-of-done.md` and omits the accessibility row), so the prior private project export —
not the upstream repo — was the verbatim source.

## Skills (`.vibe/skills/`)

| Source (a prior private project) | Target (vibe-stack) | Mode | Note |
|---|---|---|---|
| `.vibe/skills/<name>/SKILL.md` (all 20, + subfolders like `references/`, `scripts/`, `examples.md`); upstream: `references/agent-skills/skills/<name>/` | `stack/skills/<name>/` | **verbatim**, then **adapt**ed by the skills audit (`docs/TODO/vibe-stack_skills-audit.md`): harness mapping to Vibe, artifact locations aligned to the knowledge-layers convention, a prior private project residue removed | process-only, project-agnostic; `using-agent-skills` is the meta-skill and is extended with the vibe-stack-specific skills (`vibe-stack-init` / `vibe-stack-update`) |

## Agent personas (`.vibe/agents/`)

Design (settled): keep a prior private project's two-file split — the `.md` is the single source of truth
(persona, review framework / audit checklist, report template, rules); the `.toml` only makes
the persona spawnable (`agent_type = "subagent"`, `instructions` → pointer to the `.md`, tool
permissions). A template renders to a valid, working persona via the documented defaults in the
placeholder comments; `vibe-stack-init` then refines it per project (interview + repo analysis).
Rendered `.vibe/agents/*` files are manifest class `template`, so `vibe-stack-update` never
overwrites them — only `stack/` generics are updated.

| Source | Target | Mode | Note |
|---|---|---|---|
| `.vibe/agents/code-reviewer.md`, `.vibe/agents/security-auditor.md`, `.vibe/agents/test-engineer.md` | `templates/personas/<name>.md.template` | **template** | persona frame verbatim-generic; prior-project-specific parts become placeholders: "load first" preamble → `{{PROJECT_KNOWLEDGE_MAP}}` (default: `AGENTS.md` + `docs/adr/`/`docs/specs/` if present + `.vibe/references/definition-of-done.md`), PDF-flavored performance bullets → generic input-size frame, composition note → `{{HARNESS_SPAWN_NOTE}}` |
| `.vibe/agents/*.toml` | `templates/personas/<name>.toml.template` | **template** | `instructions` path to the `.md` is generic; placeholders `{{DISPLAY_NAME}}`, `{{PERSONA_SCOPE}}` (report-only vs. `{{ALLOWED_WRITE_PATHS}}` + `{{TEST_COMMAND}}`), `{{TOOL_PERMISSIONS}}` (`disabled_tools` + `[tools.*] permission = "ask"`) as documented options |

Not adopted from the other references: `references/agent-skills/agents/*.md` are harness-agnostic
single-file personas (no spawn config, no tool permissions) — their review framework is the
upstream of the prior private project frame; `references/pstack/agents/*.md` are Cursor-bound (plugin paths,
`model`, Task tool). Optional extras, documented but not shipped by default: agent-skills'
`accessibility-auditor` and `web-performance-auditor`.

## References (`.vibe/references/`)

| Source | Target | Mode | Note |
|---|---|---|---|
| `.vibe/references/ai-workflow.md` | `templates/references/ai-workflow.md.template` | **template** | load order is generic; graph paths / test commands → placeholders |
| `.vibe/references/delegation-workflow.md` | `templates/references/delegation-workflow.md.template` | **template** | decision table is generic; hook names → placeholders |
| `.vibe/references/definition-of-done.md` | `templates/references/definition-of-done.md.template` | **template** | quality bar is generic; "human approval before merge" → `{{MERGE_POLICY}}` |
| `.vibe/references/session-handoff-template.md` | `stack/references/session-handoff-template.md` | **verbatim** | fully generic |
| `.vibe/references/security-checklist.md` | `templates/references/security-checklist.md.template` | **template** | threat-model frame is generic; concrete inputs/paths/secrets → interview placeholders |
| `.vibe/references/testing-patterns.md` | `templates/references/testing-patterns.md.template` | **template** | the Pester patterns are prior-project-specific; the generic frame is test runner, pinning, fixture rules → `{{TEST_RUNNER}}`, `{{TEST_COMMAND}}` |

## Hooks (`.vibe/hooks.toml`, `.vibe/hooks/`)

| Source | Target | Mode | Note |
|---|---|---|---|
| `.vibe/hooks.toml` | `templates/hooks/hooks.toml.template` | **template** | hook skeleton is generic; `match` values and commands → placeholders |
| `.vibe/hooks/Session-Context.ps1` | `stack/hooks/Session-Context.ps1` | **verbatim** | "branch + git status into new sessions" is universal |
| `.vibe/hooks/Guard-Shell-Command.ps1` | `templates/hooks/Guard-Shell-Command.ps1.template` | **template** | deny matrix (force push, `Invoke-Expression`, `rm -rf`, …) as a configurable list `{{FORBIDDEN_COMMANDS}}`; project-specific additions (e.g. `lib/` write protection) via placeholder |
| `.vibe/hooks/Guard-Git-Commit.ps1` | `templates/hooks/Guard-Git-Commit.ps1.template` | **template** | forbidden path patterns (`out/`, `*.nupkg`, real data) + protected branch → `{{FORBIDDEN_PATTERNS}}`, `{{DEFAULT_BRANCH}}` |
| `.vibe/hooks/Validate-Subagent-Spawn.ps1` | `templates/hooks/Validate-Subagent-Spawn.ps1.template` | **template** | spawn contract is generic; allowed config names derived from the chosen personas |
| `.vibe/hooks/Pester-After-Test-Engineer.ps1`, `.vibe/hooks/Review-Verdict-Notice.ps1` | `templates/hooks/*.template` | **adapt** | mechanics (test run after a persona turn, verdict notice) are generic; test command and persona names → placeholders |

## Guard tests

| Source | Target | Mode | Note |
|---|---|---|---|
| `test/Vibe-Config.Tests.ps1` (a prior private project repo; not part of the `references/` export) | `templates/tests/vibe-config.tests.template` (deliverable per language) | **adapt** | part 1 (persona↔TOML, hook↔script, AGENTS.md paths exist, `.vibe/` optional) is **verbatim generic**; part 2 (concrete deny/allow payloads of the project hooks) is generated from `{{FORBIDDEN_*}}` |

## AGENTS.md

| Source | Target | Mode | Note |
|---|---|---|---|
| `AGENTS.md` (342 lines) | `templates/agents-md.template` | **adapt** | the **section structure** is the blueprint (What/Layout/Knowledge map/Conventions/Security/Git/Testing/AI assistant system/DoD); the content is generated by the init skill via interview + repo analysis, never copied |

## Knowledge layers (`docs/`)

| Source | Target | Mode | Note |
|---|---|---|---|
| `docs/specs/ai-knowledge-layers-and-graphs.md` (E1–E9) (a prior private project repo; not part of the `references/` export) | `docs/knowledge-layers-convention.md` (convention in vibe-stack) | **adapt** | the layer model (rules/specs/source/analyses/session + two graph lifetimes) is generic; the curated a prior private project graph itself **stays** in a prior private project |
| `docs/adr/`, `docs/specs/`, `docs/plans/`, `docs/analyses/` | — | **stays** | project-individual; vibe-stack only documents the convention (ADR for design decisions, DRAFT→Accepted, plan as checkbox tracker) |

## New in vibe-stack (not in a prior private project)

| Artifact | Target | Mode |
|---|---|---|
| Manifest for init/update (`manifest.json`: template version + hashes of the generically copied files; shape follows `references/pstack/plugin.json`) | `stack/manifest.json` + logic in the update skill | **new** |
| Init skill `vibe-stack-init` (interview → create AGENTS.md + `.vibe/` + tests + hooks) | `skills/vibe-stack-init/` | **new** |
| Update skill `vibe-stack-update` (manifest diff, only update generic files) | `skills/vibe-stack-update/` | **new** |
| Placeholder engine (simple `{{NAME}}` substitution over templates) | `skills/vibe-stack-init/scripts/` | **new** |
| Tests for skills/templates (template renders valid files, placeholders fully replaced) | `test/` | **new** |
