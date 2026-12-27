# Template specification

Which templates must be written so that `vibe-stack-init` can initialize a new project.

## The placeholder engine

`skills/vibe-stack-init/scripts/render-templates.sh` substitutes `{{NAME}}` placeholders over
the templates listed in `skills/vibe-stack-init/references/install-map.json`:

- Placeholders are UPPER_SNAKE: `{{NAME}}`. `defaults.json` keys are lowercase — the two never
  match directly; the bridge is the per-template comment default (below).
- **Resolution order (highest wins):**
  1. the `-Values` file (init interview + repo analysis),
  2. comment defaults in the template itself — `# default: NAME = value` (sh/TOML) or
     `<!-- default: NAME = value -->` (Markdown). These lines are template metadata and are
     stripped from the rendered output,
  3. flat scalar keys of `skills/vibe-stack-init/references/defaults.json`.
- A default value of the form `ref:defaults.json#key.path` pulls a (possibly nested, multi-line)
  value from `defaults.json` by dotted path, e.g. `ref:defaults.json#persona_scope.report_only`.
- Substitution runs to a fixpoint, so default values may themselves contain `{{OTHER}}`
  placeholders (e.g. the persona knowledge maps embed `{{ANALYSES_DIR}}`). values.json
  entries may not contain `{{` or `}}` — the engine rejects them (ADR-005).
- A placeholder may carry an escaping marker: `{{NAME:sq}}` escapes single quotes losslessly
  (`'` → `'\''`) for single-quoted shell contexts, `{{NAME:toml}}` escapes backslash, double
  quote and the C0 controls `\b \t \n \f \r` for TOML basic strings. Any other marker —
  including an empty one — and any malformed `{{...}}` token (non-UPPER_SNAKE name, unterminated
  `{{`) is unresolved and aborts the render.
- The engine validates values.json entries at render time (ADR-005): per-placeholder classes
  reject shell metacharacters in shell/TOML/JSON contexts (refname, number, enum,
  sqsafe, dqsafe); markdown-only free text is unrestricted apart from the `{{ }}` rule.
- The project manifest template is rendered last with three engine-supplied placeholders:
  `{{STACK_NAME}}`, `{{STACK_VERSION}}`, `{{GENERATED_FILES}}`.
- After rendering, no `{{NAME}}` may remain: if any placeholder is unresolved the engine prints
  them, exits 1 and writes **nothing** (use `-DryRun` to validate without writing).
- Regenerate `stack/manifest.json` after changing anything under `stack/`:
  `pwsh -NoProfile -File test/regenerate-manifest.ps1`.

## 1. `templates/agents-md.template` — the AGENTS.md blueprint

Sections (structure from a prior private project `AGENTS.md`, content project-agnostic):

- What this project is — `{{PROJECT_NAME}}`, `{{PROJECT_PURPOSE}}`, `{{RUN_COMMAND}}`
- Layout — file tree of the new project (scanned by the init skill)
- Knowledge map — `{{KNOWLEDGE_MAP}}` (which docs exist: adr/specs/plans/analyses/ideas/intent/runbooks/graphs) + `CONSTRAINTS.md`
- Conventions — `{{CONVENTIONS}}` (language, path rules, error handling)
- Security — reference to `{{SECURITY_CHECKLIST}}`
- Git — `{{DEFAULT_BRANCH}}`, `{{COMMIT_STYLE}}`, `{{MERGE_POLICY}}`, `{{COMMIT_POLICY}}`
  (who may commit: `pr-human-approval` / `agent-commits-per-slice` / `human-commits-only`;
  enforced by the `guard-git-commit-push` hook)
- Testing — `{{TEST_COMMAND}}`, `{{TEST_RUNNER}}`
- AI assistant system (`.vibe/`) — generic description text from `stack/`
- Definition of Done — reference to `definition-of-done.md`

## 2. `templates/constraints-md.template` — CONSTRAINTS.md at the repo root

The measurable quality floor (see `constraint-driven-development`): floor bullets, enforced
table, measured table, exceptions table. Rendered once at init as class `template`
(never overwritten by `vibe-stack-update`). Placeholders: `{{DEFAULT_BRANCH}}` (the floor
guard's `--base`).

## 3. Persona templates — `templates/personas/`

- `<name>.md.template`: persona frame (review framework / audit checklist / test design),
  "load first" preamble with `{{PROJECT_KNOWLEDGE_MAP}}`, report template, rule "never spawn
  other personas".
- `<name>.toml.template`: `agent_type = "subagent"`, `instructions` → pointer to the `.md`,
  `disabled_tools` / `permission = "ask"` as documented options (report-only vs. working).
  Placeholders: `{{DISPLAY_NAME}}`, `{{PERSONA_SCOPE}}`, `{{TOOL_PERMISSIONS}}`,
  `{{ALLOWED_WRITE_PATHS}}`, `{{TEST_COMMAND}}`, `{{TEST_DIR}}`, `{{TEST_RUNNER}}`,
  `{{FIXTURE_DIR_LIST}}`, `{{UNTRUSTED_INPUTS}}`, `{{ANALYSES_DIR}}`, `{{HARNESS_SPAWN_NOTE}}`.

## 4. Reference templates — `templates/references/`

- `ai-workflow.md.template`: load order 1–6 (AGENTS.md + git status → graph/analyses →
  ADRs/specs → source + tests → analyses on failure → compacting); `{{GRAPH_POLICY}}`,
  `{{ANALYSES_DIR}}`, `{{CURATED_GRAPH_DIR}}`, `{{TEST_COMMAND}}`.
- `delegation-workflow.md.template`: decision table session vs. subagent vs. persona; hook
  references `{{HOOK_NAMES}}`, `{{PERSONA_NAMES}}`, `{{DEFAULT_BRANCH}}`, `{{MERGE_POLICY}}`,
  `{{FORBIDDEN_PATTERN_LIST}}`, `{{FORBIDDEN_COMMAND_RULES}}`.
- `definition-of-done.md.template`: quality bar; `{{TEST_COMMAND}}`, `{{TEST_RUNNER}}`,
  `{{MERGE_POLICY}}`, `{{HUMAN_APPROVAL}}`.
- `security-checklist.md.template`: threat-model frame (untrusted inputs, path containment,
  secrets/PII, supply chain); project-specific inputs `{{UNTRUSTED_INPUTS}}`,
  `{{DEPENDENCY_NOTES}}`.
- `testing-patterns.md.template`: runner, version pinning, fixture rules, synthetic data;
  `{{TEST_RUNNER}}`, `{{TEST_COMMAND}}`, `{{TEST_DIR}}`, `{{FIXTURE_DIR_LIST}}`.

Generic reference docs (no placeholders) live in `stack/references/` and are copied
byte-identical: `session-handoff-template.md`, `performance-checklist.md`,
`accessibility-checklist.md`, `observability-checklist.md`.

## 5. Hook templates — `templates/hooks/`

- `hooks.toml.template`: the hook skeletons (session-context, guard-shell,
  guard-shell-audit, guard-file-write, guard-git-commit-push, run-fast-checks,
  run-tests-after-test-engineer);
  `{{HOOK_TIMEOUTS}}`, `{{TEST_PERSONA}}`, persona names from the chosen personas.
- Hook scripts: generic logic verbatim from `stack/hooks/` (Session-Context); deny matrices as
  templates with `{{FORBIDDEN_COMMAND_RULES}}` (the shell guard's command-shaped rules — its
  option E prove-it-or-allow stage runs on their allow path), `{{READONLY_DIR_LIST}}` (feeds
  three hooks: the Guard-File-Write file-tool hook — the primary protected-dir enforcement —
  the Guard-Shell-Audit log-only hook, and the shell guard's option E stage, which denies
  proven literal write targets into these dirs), `{{FORBIDDEN_PATTERN_LIST}}`,
  `{{FIXTURE_DIR_LIST}}`, `{{DEFAULT_BRANCH}}`, `{{MERGE_POLICY}}`, `{{COMMIT_POLICY}}`
  (the git guard).
- `Run-Fast-Checks.sh.template`: dual-trigger hook running `{{FAST_CHECK_COMMAND}}` (the
  constraint-driven-development level-2 fast checks; default is a visible stub until
  configured). Default trigger `post_agent` match `main` — once per main-agent turn, not
  after every edit; a commented-out `post_tool` per-edit alternative (payload path filter
  via `{{FAST_CHECK_SKIP_PATHS}}` + 60 s debounce coalesce) sits in `hooks.toml.template`.
  Emission: one JSON answer per run, exit 0 always — hard failures (fast-check rc≠0,
  floor-guard exit 1) accumulate into a deny, which post_agent injects as a retry message;
  infrastructure problems warn only; never both. Watchdog cap `{{FAST_CHECK_TIMEOUT_SECONDS}}`
  (default 120, exceed → kill + warn-only); clean-tree skip (fail-open toward running);
  the command must complete in seconds. Floor guard wired with `--base {{DEFAULT_BRANCH}}`,
  silent skip when `floor-guard.mjs` is absent.

## 6. Guard test template — `templates/tests/`

- `vibe-config.tests.sh.template`: part 1 generic (persona↔TOML, hook↔script, paths in AGENTS.md
  exist, `.vibe/` optional → zero tests); part 2 payload tests for the project's own hooks,
  generated from the placeholders (`{{DENY_SHELL_SAMPLES}}`, `{{ALLOW_SHELL_SAMPLES}}`,
  `{{DENY_PUSH_SAMPLES}}`, `{{FORBIDDEN_STAGED_FILE}}`, `{{EPHEMERAL_DIRS}}`); the per-dir
  protected-dir payload samples pin the Guard-File-Write file-tool hook (path-identity
  deny on `write_file`/`edit`) — they moved there from the shell guard in the Phase 3
  reshape).
- `--structural` runs part 1 only and exits (the fast tier a project wires via
  `FAST_CHECK_COMMAND` — once per main-agent turn by default); the default full run keeps
  the exact output contract (PASS/FAIL lines, counts, exit codes) and stays the pre-PR gate.

## 7. Manifest template — `templates/manifest.json.template`

- `version` of the stack, `files`: list of `{path, sha256, class: "generic"|"template"}` —
  the basis for `vibe-stack-update` (only `generic` files get updated; `template` derivatives
  stay untouched). Engine-supplied placeholders `{{STACK_NAME}}`, `{{STACK_VERSION}}`,
  `{{GENERATED_FILES}}`.
- `stack/manifest.json` (the stack's own manifest) additionally carries a `migrations` array:
  `[{ "version": "x.y.z", "note": "..." }]`. `vibe-stack-update` prints every note whose version
  is newer than the project's recorded `stack.version` — use it for behavior-changing updates
  of generic files (e.g. skill semantics changes).

## Quality criteria for templates

1. Rendered output is syntactically valid (TOML parses, sh scripts pass `bash -n`, Markdown lints).
2. No unresolved `{{PLACEHOLDER}}` in the output (the init skill checks, aborts otherwise).
3. The initialized project's guard tests pass (self-check at the end of init).
4. Nothing shipped into a project — templates **or** the generic `stack/skills/` copies —
   contains project-specific (a prior private project) content. Enforced by the no-prior-project-content test in
   `test/templates-11-default-render.tests.ps1`, which scans both rendered output and `stack/skills/`.
