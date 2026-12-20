# vibe-stack skills audit — findings, next tasks, open questions

> **Historical record** — audit executed in v0.2.0 (all tasks done). The canonical artifact map
> it decided on (answer 1) is now stated authoritatively in
> [knowledge-layers-convention.md](../knowledge-layers-convention.md); indexed in
> [docs/README.md](../README.md).

Audit of the 20 process skills in `stack/skills/` (+ support files), cross-checked against
`docs/`, `templates/`, `skills/` (meta-skills), `test/`, and `stack/manifest.json`.
Baseline: `pwsh -NoProfile -File test/run-tests.ps1` → 16 passed, 0 failed.

Root cause of most findings: the skills were adopted verbatim from a prior private project (commit afcbcf4,
"further work on the skills is deferred"), so upstream agent-skills / Claude Code conventions
collide with vibe-stack's own conventions (Vibe harness, five knowledge layers, manifest /
init / update machinery).

## Findings

### F1. Dangling cross-references (route to things not in the pack)

- `using-vibe-stack-skills` discovery tree + quick-reference table list 5 upstream skills that were
  deliberately not adopted (per `../plans/pstack-adoption/adoption-map.md`): `frontend-ui-engineering`,
  `api-and-interface-design`, `browser-testing-with-devtools`, `performance-optimization`,
  `ci-cd-and-automation`. Also referenced from `spec-driven-development`,
  `git-workflow-and-versioning`, `test-driven-development`, `code-review-and-quality`,
  `observability-and-instrumentation`, `constraint-driven-development`.
- The meta-skill does not mention the pack's own meta-skills `vibe-stack-init` /
  `vibe-stack-update`, although the adoption map says it "must be extended with the
  vibe-stack-specific skills".
- Referenced but missing reference files:
  - `../../references/performance-checklist.md` — `code-review-and-quality` See Also,
    `shipping-and-launch` See Also
  - `../../references/accessibility-checklist.md` — `shipping-and-launch` See Also
  - `../../references/observability-checklist.md` — `observability-and-instrumentation`
  - `../../references/orchestration-patterns.md` (×2) — `doubt-driven-development`; the actual
    artifact is `delegation-workflow.md`
- Slash commands `/build`, `/build auto`, `/test`, `/review`, `/ship`, `/loop`, `/ideate` are
  referenced by skills (constraint-driven Step 5, planning-and-task-breakdown,
  spec-driven Phase 2, doubt-driven, idea-refine/examples.md) but the harness `commands/`
  were not adopted. `/loop` should be Vibe's `cron` tool.

### F2. Harness drift (skills written for Claude Code / agent-skills, stack targets Vibe)

- `idea-refine`: `AskUserQuestion`, `Glob`, `Grep`, `Read` tool names; script usage comment
  names `.agents/skills/` / `.cursor/skills/` — not `.vibe/skills/`.
- `doubt-driven-development`: "In Claude Code, the role-based reviewers in `agents/`…",
  persona `skills:` frontmatter (Claude Code concept; Vibe personas are `.vibe/agents/*.toml`
  with `instructions`), cross-model via `gemini`/`codex` CLIs.
- `constraint-driven-development`: Step 1 harness detection looks for `.claude/`, `.codex/`,
  `AGENTS.md` — never `.vibe/`; Step 3 says add a line to `AGENTS.md` **and `CLAUDE.md`**.
- `documentation-and-adrs`, `planning-and-task-breakdown` reference `CLAUDE.md` as a rules file.

### F3. a prior private project residue inside "generic" skills

`stack/skills/` is declared "process-only, project-agnostic" (adoption-map) and template-spec
criterion 4 bans project-specific content — but `test/templates.tests.ps1:88-100` explicitly
excludes `.vibe/skills` from the no-prior-project-content check, so nothing guards this:

- `context-engineering/SKILL.md` Level-1 example: "iText 9.8.1.1 vendored in `lib/`",
  `pwsh -File test/test_PriorProject.ps1`, `Invoke-Pester`, "outputs go to `out/`".
- `test-driven-development/SKILL.md` See Also: "this repo's stack — PowerShell 7 with Pester 5 …
  `test/test_PriorProject.ps1` smoke harness"; verification hardcodes `Invoke-Pester -Path ./test`.
- `security-and-hardening/references/hardening-patterns.md`: "threat model for a local PDF
  tool … vendored-NuGet supply chain in `lib/`".

### F4. Artifact locations contradict the knowledge-layers convention

The convention (`../knowledge-layers-convention.md`, `ai-workflow.md.template`,
`definition-of-done.md.template`, `session-handoff-template.md`, init KNOWLEDGE_MAP
detection) mandates `docs/adr/` (DRAFT→Accepted), `docs/specs/`, `docs/plans/<slug>/plan.md`
(plan and task tracker in one file, checkboxes the only progress record), `docs/analyses/`,
`docs/graphs/`. The skills prescribe instead:

| Skill | Prescribed location | Conflicts with |
|---|---|---|
| `planning-and-task-breakdown`, `spec-driven-development` Phase 2 | `tasks/plan.md` + `tasks/todo.md` at repo root | `docs/plans/<slug>/plan.md` single-file convention |
| `spec-driven-development` Phase 0 | capability map + `SPEC-<module>.md` at project root | `docs/specs/` convention |
| `documentation-and-adrs` | `docs/decisions/`, status "Proposed" | `docs/adr/`, DRAFT→Accepted |
| `idea-refine` | `docs/ideas/` | not a layer-2 dir |
| `interview-me` | `docs/intent/` | not a layer-2 dir |
| `observability-and-instrumentation` | `docs/runbooks/` | not a layer-2 dir |
| `constraint-driven-development` | `CONSTRAINTS.md` at repo root | not in the five layers; overlaps DoD (F5-d) |
| `spec-driven-development` Phase 4 | skill paths `skills/<name>/SKILL.md` | `.vibe/skills/<name>/SKILL.md` in initialized projects |

The vibe-config guard tests only verify paths named in the AGENTS.md knowledge map, so these
locations are invisible to the guard.

### F5. Workflow / role contradictions between skills

- a. **Commit authority:** `incremental-implementation` (commit every slice),
  `git-workflow-and-versioning` ("commit early, commit often"), `code-simplification` Step 3
  ("tests pass → commit") vs `context-engineering` ("commit only when the user or repository
  workflow authorizes it") and the shipped `guard-git-commit-push` pre_tool hook plus
  `{{MERGE_POLICY}}` = PR + human approval — the skills never mention the guard hooks.
- b. **Meta-skill lifecycle:** observability is numbered step 8 while the text says it "runs
  parallel with 7-9, not after"; `constraint-driven-development` is in the discovery tree but
  missing from the 16-step lifecycle.
- c. **Trigger overlap, no precedence:** "stress-test my plan" → both `idea-refine` and
  `doubt-driven-development`; "stress-test my thinking" → `interview-me`.
- d. **Two quality bars:** `CONSTRAINTS.md` (constraint-driven) vs `definition-of-done.md` —
  relationship and location not specified.
- e. "SDD" abbreviates both spec-driven- and source-driven-development.
- f. The reviewer personas (code-reviewer, security-auditor, test-engineer) are never wired
  into the skill lifecycle; `using-vibe-stack-skills` step 11 is the skill, never the persona.

### F6. Init/update machinery gaps

- `test/skills.tests.ps1` only checks frontmatter + name==dir — all dangling links in F1 pass
  green. No cross-reference integrity test exists.
- Placeholder-name drift: `../template-spec.md` documents `{{FORBIDDEN_COMMANDS}}`,
  `{{FORBIDDEN_PATTERNS}}`, `{{PROTECTED_DIRS}}`, `{{FIXTURE_DIRS}}`; templates + the init
  interview use `{{FORBIDDEN_COMMAND_RULES}}`, `{{FORBIDDEN_PATTERN_LIST}}`,
  `{{PROTECTED_DIR_LIST}}`, `{{FIXTURE_DIR_LIST}}` — and both schemes coexist
  (`delegation-workflow.md.template` vs `Guard-Git-Commit.ps1.template`). The interview asks only
  for the `_LIST`/`_RULES` names, so the others silently keep generic defaults.
- Engine mechanics: placeholders are UPPER_SNAKE but `defaults.json` keys are lowercase, so
  resolution works only via per-template `default: NAME = ref:defaults.json#key` comment
  lines; nested defaults (`persona_scope`, `tool_permissions`) are only reachable via `ref:`
  dotted paths. Undocumented in template-spec.md.
- `floor-guard.md` defaults `--base origin/main` (hardcodes `main` + remote `origin`) vs the
  `{{DEFAULT_BRANCH}}` placeholder; the skill never says to align them.
- constraint-driven "escalation level 2" wants fast checks wired into a post-edit hook, but no
  hook template provides one (only `run-tests-after-test-engineer` post_agent).
- `vibe-stack-update` propagates every `class: generic` file (i.e. all 20 skills) into all
  initialized projects, with no migration-note mechanism for behavior-changing skill edits.

### Consistent already (no action needed)

- Non-interactive-context handling is consistent across interview-me / constraint-driven /
  doubt-driven.
- "Don't re-run unchanged verification commands" is consistent across
  incremental-implementation / test-driven-development.
- `session-handoff-template.md` correctly implements context-engineering's restartable
  session-boundary contract (scratchpad-only, repo state as source of truth).
- Hook contract (JSON stdin, exit code + stdout, fail-open) is consistent across
  `ai-assistant-system.md`, `hooks.toml.template`, `Session-Context.ps1`.
- All 16 repo tests pass; the placeholder engine resolves all 49 template placeholders
  (46 comment defaults + 3 engine-supplied).

## Next tasks

**Status: all tasks below are done** (skills audit applied to `stack/skills/` directly, per
answer 6; stack version bumped to 0.2.0 with a migration note; 17/17 tests green).

- [x] Decide and document the canonical artifact map (one table: skill → artifact → path)
  resolving F4; update the conflicting skills or the convention, whichever is chosen as
  authoritative.
- [x] Fix the meta-skill: add `vibe-stack-init`/`vibe-stack-update`, resolve the 5 un-adopted
  upstream skills (remove or mark "optional, not installed"), fix the lifecycle sequence
  (constraint-driven missing; observability parallel-note contradiction), add trigger
  precedence for interview-me / idea-refine / doubt-driven.
- [x] Add or repoint the missing reference docs (F1): performance-checklist,
  accessibility-checklist, observability-checklist, orchestration-patterns (or repoint
  doubt-driven to `delegation-workflow.md`).
- [x] Decide slash-command policy: ship Vibe slash commands for `/build` `/test` `/review`
  `/ship`, or strip the references from the skills; map `/loop` → `cron`.
- [x] Add a harness-mapping pass over the skills (F2): Vibe tool names, `.vibe/skills/` paths,
  `.vibe/agents/` spawn model, drop `CLAUDE.md` writes.
- [x] remove prior-project residue from `context-engineering`, `test-driven-development`,
  `hardening-patterns.md` (F3) and extend the no-prior-project-content test in
  `test/templates.tests.ps1` to cover `stack/skills/`.
- [x] Add cross-reference guard tests to `test/skills.tests.ps1`: every backticked skill name
  referenced under `stack/skills/` exists as a sibling dir; every `../../references/*.md` /
  `.vibe/references/*.md` reference resolves against `templates/references/` +
  `stack/references/`.
- [x] Specify the commit/push policy (F5-a): who commits, how guard hooks interact, alignment
  of incremental-implementation / git-workflow / context-engineering / `{{MERGE_POLICY}}`.
- [x] Specify the relationship between `CONSTRAINTS.md` and `definition-of-done.md` (F5-d) and
  where CONSTRAINTS.md lives in the layer model.
- [x] Wire personas into the lifecycle (F5-f): when to spawn code-reviewer /
  security-auditor / test-engineer vs apply the in-session skills.
- [x] Unify placeholder names between `../template-spec.md`, templates, init interview and
  `defaults.json`; document the UPPER_SNAKE-placeholder / lowercase-defaults resolution (F6).
- [x] Align `floor-guard.md --base` default with `{{DEFAULT_BRANCH}}`; add a post-edit
  fast-check hook template so constraint-driven level 2 is realizable (F6).
- [x] Add a migration-note mechanism to `vibe-stack-update` for behavior-changing generic
  skill updates (F6).

## Open questions

1. Which artifact-location scheme wins: the stack convention (`docs/plans/<slug>/plan.md`,
   `docs/specs/`, `docs/adr/`) or the upstream skills' (`tasks/`, root `SPEC-*.md`,
   `docs/decisions/`)? The handoff template and DoD template already encode the convention —
   change the skills or amend the convention?
2. Should `docs/ideas/`, `docs/intent/`, `docs/runbooks/`, and root `CONSTRAINTS.md` become
   official layer-2 (or layer-1) artifacts with guard-test coverage, or be folded into
   existing dirs?
3. Are the 5 un-adopted upstream skills (frontend-ui, api-design, browser-testing,
   performance, ci-cd) permanently out of scope, or planned for later adoption? This decides
   whether the meta-skill keeps pointing at them.
4. Who is allowed to commit and push in an initialized project — the agent per slice, or the
   human (with the agent only preparing)? This must be one rule across all skills and hooks.
5. One quality bar or two: does `CONSTRAINTS.md` replace, extend, or sit under
   `definition-of-done.md`?
6. Should the audit findings be fixed in `stack/skills/` directly (they then propagate to all
   initialized projects via `vibe-stack-update`), or held until the "next phase" the adoption
   map mentions?


**Answers**

1. The stack convention should win, the docs directory should be the single directory of truth.
2. We can add docs/ideas, docs/intent, but we should discuss docs/runbooks before adding. The same goes for CONSTRAINTS.md, we should discuss and develop a template like AGENTS.md, but this overlaps with the open question number 5.
3. The 5 un-adopted upstream skills are out of scope for now. They could be added as some type of web development extentions to vibe-stack. For now the goal is to create a coherent ai coding tool that can be adopted in different coding projects.
4. Can we make it like chooseable for the user? For example the user could allow it in a vibe-stack configuration or in a prompt.
5. That's something we should discuss. How does definition-of-done.md and CONSTRAINTS.md work, who calls them, what are their goals and context?
6. The audit findings should be fixed in stack/skills directly.