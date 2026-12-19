# Template specification

Which templates must be written so that `vibe-stack-init` can initialize a new project.
Placeholder convention: `{{NAME}}` in templates; filled from the init interview (meta-skill
`interview-me`) or from repo analysis (git, file tree, detected test runner). Default values per
placeholder are documented as a comment in the template.

## 1. `templates/agents-md.template` — the AGENTS.md blueprint

Sections (structure from a prior private project `AGENTS.md`, content project-agnostic):

- What this project is — `{{PROJECT_NAME}}`, `{{PROJECT_PURPOSE}}`, `{{RUN_COMMAND}}`
- Layout — file tree of the new project (scanned by the init skill)
- Knowledge map — `{{KNOWLEDGE_MAP}}` (which docs exist: ADRs/specs/plans/analyses/graphs)
- Conventions — `{{CONVENTIONS}}` (language, path rules, error handling)
- Security — reference to `{{SECURITY_CHECKLIST}}`
- Git — `{{DEFAULT_BRANCH}}`, `{{COMMIT_STYLE}}`, `{{MERGE_POLICY}}`
- Testing — `{{TEST_COMMAND}}`, `{{TEST_RUNNER}}`
- AI assistant system (`.vibe/`) — generic description text from `stack/`
- Definition of Done — reference to `definition-of-done.md`

## 2. Persona templates — `templates/personas/`

- `<name>.md.template`: persona frame (review framework / audit checklist / test design),
  "load first" preamble with `{{PROJECT_KNOWLEDGE_MAP}}`, report template, rule "never spawn
  other personas".
- `<name>.toml.template`: `agent_type = "subagent"`, `instructions` → pointer to the `.md`,
  `disabled_tools` / `permission = "ask"` as documented options (report-only vs. working).

## 3. Reference templates — `templates/references/`

- `ai-workflow.md.template`: load order 1–6 (AGENTS.md + git status → graph/analyses →
  ADRs/specs → source + tests → analyses on failure → compacting); `{{GRAPH_POLICY}}`,
  `{{ANALYSES_DIR}}`, `{{TEST_COMMAND}}`.
- `delegation-workflow.md.template`: decision table session vs. subagent vs. persona; hook
  references `{{HOOK_NAMES}}`.
- `definition-of-done.md.template`: quality bar; `{{MERGE_POLICY}}`, `{{HUMAN_APPROVAL}}`.
- `security-checklist.md.template`: threat-model frame (untrusted inputs, path containment,
  secrets/PII, supply chain); project-specific inputs `{{UNTRUSTED_INPUTS}}`.
- `testing-patterns.md.template`: runner, version pinning, fixture rules, synthetic data;
  `{{TEST_RUNNER}}`, `{{TEST_COMMAND}}`, `{{FIXTURE_DIRS}}`.

## 4. Hook templates — `templates/hooks/`

- `hooks.toml.template`: the six hook skeletons (session-context, guard-shell,
  guard-git-commit-push, validate-subagent-spawn, post_agent for tests/review verdicts);
  `{{HOOK_TIMEOUTS}}`, persona names from the chosen personas.
- Hook scripts: generic logic verbatim from `stack/hooks/` (Session-Context); deny matrices as
  templates with `{{FORBIDDEN_COMMANDS}}`, `{{FORBIDDEN_PATTERNS}}`, `{{DEFAULT_BRANCH}}`,
  `{{PROTECTED_DIRS}}`.

## 5. Guard test template — `templates/tests/`

- `vibe-config.tests.template`: part 1 generic (persona↔TOML, hook↔script, paths in AGENTS.md
  exist, `.vibe/` optional → zero tests); part 2 payload tests for the project's own hooks,
  generated from the placeholders.

## 6. Manifest template — `templates/manifest.json.template`

- `version` of the stack, `files`: list of `{path, sha256, class: "generic"|"template"}` —
  the basis for `vibe-stack-update` (only `generic` files get updated; `template` derivatives
  stay untouched).

## Quality criteria for templates

1. Rendered output is syntactically valid (TOML parses, PowerShell parses, Markdown lints).
2. No unresolved `{{PLACEHOLDER}}` in the output (the init skill checks, aborts otherwise).
3. The initialized project's guard tests pass (self-check at the end of init).
4. Nothing shipped into a project — templates **or** the generic `stack/skills/` copies —
   contains project-specific (a prior private project) content. Enforced by the no-prior-project-content test in
   `test/templates.tests.ps1`, which scans both rendered output and `stack/skills/`.