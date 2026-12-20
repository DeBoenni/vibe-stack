# pstack vs. vibe-stack — comparison findings

> **Historical record** — point-in-time research: the vibe-stack side describes v0.2.0, before
> the pstack adoption (v0.3.0). Kept for the decision trail; current state:
> [docs/README.md](../../README.md).

Research basis: `references/pstack/` (Cursor plugin pack `pstack` v0.15.51, MIT, by Lauren Tan /
"poteto") compared against the current vibe-stack repo state (v0.2.0: `stack/` 20 generic process
skills + 4 references + 1 hook, `templates/` personas/references/hooks/tests, meta-skills
`vibe-stack-init` / `vibe-stack-update`, guard tests in `test/`, conventions in `docs/`).

No code was changed for this document. Plan and open questions live in
`plan.md`.

## 1. What pstack is

- A Cursor plugin (Agent Plugins 1.0 format: `plugin.json` + `.cursor-plugin/plugin.json`) that
  turns Cursor into "a real engineering team": anti-slop, "go fast → go deep first", verifiable
  units, parallelism with confidence.
- **60 skills** in `skills/<name>/SKILL.md` (agent-skills format — the same `SKILL.md` + YAML
  frontmatter spec vibe-stack already follows):
  - 1 orchestrator **mode skill**: `poteto-mode` (with `worker.md`, `playbooks/` — **22
    playbooks**: investigation, bug-fix, perf-issue, hillclimb, runtime/trace-forensics, feature,
    refactoring, prototype, visual-parity, authoring-a-skill, eval, babysit, shipping,
    autonomous-run, autopilot-full/stack, session-pickup, pause-safely, multi-phase-plan,
    worktree-cleanup, opening-a-pr — plus `references/`, `scripts/`) and a router `poteto-help`.
  - **24 `principle-*` skills** (standalone redirect skills: laziness-protocol,
    foundational-thinking, prove-it-works, fix-root-causes, sequence-verifiable-units,
    test-behavior-not-implementation, explain-the-number, guard-the-context-window,
    never-block-on-the-human, encode-lessons-in-structure, subtract-before-you-add,
    minimize-reader-load, attack-the-premise, exhaust-the-design-space, model-the-domain,
    boundary-discipline, type-system-discipline, make-operations-idempotent,
    migrate-callers-then-delete-legacy-apis, separate-before-serializing-shared-state,
    outcome-oriented-execution, experience-first, redesign-from-first-principles, build-the-lever).
  - 14 situational skills: `how`, `why`, `teach`, `recall`, `ketchup`, `ketchup-video`, `sharpen`,
    `reframe`, `in-your-own-words`, `architect`, `blast-radius`, `arena`, `swarm`, `interrogate`,
    `automate-me`, `correct`, `no-prose`, `no-comments`, `tdd`, `unslop`, `bro`,
    `benchmark-checklist`, `show-me-your-work`, `figure-it-out`, `technical-writing`,
    `typescript-best-practices` (+ `references/patterns.md`), `create-verification-skill`,
    `maintain-verification-skill`, `create-formal-verification-skill`,
    `maintain-formal-verification-skill`, `statechart` (ships TS scripts + TLA+/Lean test
    corpus), `make-bot-ui`, `setup-pstack`.
- **2 agents** in `agents/`: `poteto-agent` (background delegate subagent that must read
  `poteto-mode/SKILL.md` first; frontmatter `is_background: true`, pinned model) and
  `comment-sicko` (report-only deranged comment-hater spawned by `no-comments`).
- **Automations**: `automations/benny/` — a dormant Cursor-automations pack (Slack issue triage +
  reproduce-and-fix with UI evidence, feature map, control adapter, draft-PR-only). Cursor-only.
- **Docs**: `docs/guide/01–10` (setup → poteto-mode → understand → design → build → verify/ship →
  overnight → principles → make-it-yours → recipes/pitfalls) + `docs/harness/claude-code.md`
  adapter.
- Config: `setup-pstack` writes per-role model/reasoning-budget rules to
  `~/.cursor/rules/pstack-models.mdc`; every skill falls back to defaults when absent.
- Deliberate non-goals (README): **no planning skills** ("the best spec is code"), no `/build`,
  `/test`, `/loop` bundling — planning is routed through `poteto-mode` playbooks.

## 2. What vibe-stack is (current state)

- A **distributable stack for Mistral Vibe**: rendered into any project by the meta-skill
  `vibe-stack-init` (interview + repo analysis → `values.json` → `render-templates.sh` →
  `AGENTS.md` + `.vibe/` + guard tests + `.vibe/manifest.json`), kept current by
  `vibe-stack-update` (manifest sha256 diff; `generic` files refresh, `template` files never
  overwritten).
- `stack/` (class **generic**, byte-identical into projects, sha256-tracked in
  `stack/manifest.json`): 20 process skills (`code-review-and-quality`, `code-simplification`,
  `constraint-driven-development`, `context-engineering`, `debugging-and-error-recovery`,
  `deprecation-and-migration`, `documentation-and-adrs`, `doubt-driven-development`,
  `git-workflow-and-versioning`, `idea-refine`, `incremental-implementation`, `interview-me`,
  `observability-and-instrumentation`, `planning-and-task-breakdown`, `security-and-hardening`,
  `shipping-and-launch`, `source-driven-development`, `spec-driven-development`,
  `test-driven-development`, `using-vibe-stack-skills`), 4 references (session-handoff-template,
  performance/accessibility/observability checklists), 1 hook (`Session-Context.sh`).
- `templates/` (class **template**, `{{PLACEHOLDER}}`-rendered at init): `agents-md.template`,
  `constraints-md.template`, 3 personas (`code-reviewer`, `security-auditor`, `test-engineer` —
  each a `.md` persona + `.toml` spawnable subagent profile, report-only ones disable
  `write_file`/`edit`), 5 workflow references (`ai-workflow`, `delegation-workflow`,
  `definition-of-done`, `security-checklist`, `testing-patterns`), `hooks.toml` + 6 hook scripts,
  guard tests, project manifest.
- Five knowledge layers (`../../knowledge-layers-convention.md`): AGENTS.md/CONSTRAINTS.md →
  docs/adr|specs|plans|analyses|ideas|intent|runbooks|graphs → src+test → `.vibe/` → session
  scratchpad handoff. Guard principle: hooks fail open, so project-local guard tests
  (`vibe-config.tests.sh`) enforce consistency.
- Harness: Vibe — `.vibe/` + auto-loaded `AGENTS.md`, child agents via spawn, `cron` tool instead
  of `/loop`, `ask_user_question`, worktrees. Known debt: the 20 skills were adopted verbatim from
  a prior private project and still carry Claude Code/agent-skills harness drift (see
  `../../analyses/vibe-stack-skills-audit.md` findings F1–F3).

## 3. Where the two projects overlap structurally

| Concept | pstack | vibe-stack |
|---|---|---|
| Skill format | `skills/<name>/SKILL.md`, agent-skills YAML frontmatter | identical (`stack/skills/`) — **directly portable** |
| Pack manifest | `plugin.json` / `.cursor-plugin/plugin.json` (declares `skills/`, `agents/`) | `stack/manifest.json` (version + sha256 per file) + `skills/vibe-stack-init/references/install-map.json` |
| Personas/agents | `agents/*.md` with frontmatter (`is_background`, `model`) | `templates/personas/*.md` + `*.toml` (`agent_type = "subagent"`, report-only via disabled tools) — same .md+.config pair idea |
| Setup/config skill | `setup-pstack` (per-role models → `~/.cursor/rules/`) | `vibe-stack-init` interview (project-adapted values); no per-role model config exists yet |
| Orchestrator / routing | `poteto-mode` + 22 playbooks + `poteto-help` | `using-vibe-stack-skills` meta-skill only; no mode, no playbooks |
| Principles/rules | 24 standalone `principle-*` redirect skills | embedded as sections inside skills (DoD, CONSTRAINTS.md); no standalone principle skills |
| Parallel work | `swarm`, `arena`, `interrogate` (fan-out via Task subagents, cloud/local envs) | delegation model in `delegation-workflow.md` (explore / persona / start_session) but **no fan-out skill** |
| Verification ethos | prove-it-works, sequence-verifiable-units, benchmark-checklist, verification-skill generators, `statechart` | DoD reference + guard tests + test-driven-development + incremental-implementation; no benchmark vetting, no decision log, no verification-skill generator |
| Session continuity | `recall`, `ketchup`, session-pickup / pause-safely playbooks | layer-5 session handoff (scratchpad only) + `context-engineering` |
| Automation | `automations/benny` (Cursor automations, Slack) | not present; Vibe equivalent would be `cron` schedules + connectors |
| Docs | `docs/guide/01–10` tutorial | `docs/` conventions (system overview, layers, template spec) |
| License | MIT | MIT — compatible |

## 4. Skill-level overlap and gaps

### 4.1 Direct overlap (same job, both packs)

| pstack skill | vibe-stack skill | Assessment |
|---|---|---|
| `tdd` | `test-driven-development` | Same red-green-refactor; pstack's trigger is narrower (explicit ask, or cheap local test target for a bug). Merge: keep vibe-stack's always-on loop, adopt pstack's skip conditions + `principle-test-behavior-not-implementation`. |
| `poteto-help` | `using-vibe-stack-skills` | Same meta/routing job. Merge into `using-vibe-stack-skills` (also fixes audit finding F1: add `vibe-stack-init`/`update` to the index). |
| `technical-writing`, `unslop`, `no-prose` | `documentation-and-adrs` | vibe-stack covers ADRs; pstack adds a layered writing standard (Diátaxis + Google style + STE), AI-tell removal, and prose ablation. Extend. |
| `no-comments` + `comment-sicko` | `code-simplification` | Partial. pstack splits comment-stripping (persona hunt + encodings) from simplification. Extend `code-simplification` with the keep-list exceptions; add persona (see §6). |
| `principle-fix-root-causes` + bug-fix playbook | `debugging-and-error-recovery` | vibe-stack has systematic debugging; pstack adds repro-first-with-runtime-evidence playbook, forensics playbooks (runtime/trace), attack-the-premise after repeated failed fixes. Extend. |
| `principle-sequence-verifiable-units` | `incremental-implementation` | Same idea; principle is the redirect form. Extend skill, port principle. |
| `principle-migrate-callers-then-delete-legacy-apis`, `principle-outcome-oriented-execution` | `deprecation-and-migration` | Direct overlap. Extend. |
| `principle-guard-the-context-window`, `recall`, `ketchup`, session-pickup/pause-safely | `context-engineering` + session handoff | Partial: vibe-stack has handoff + compaction; pstack adds context-budget discipline, resume playbooks. Extend. |
| `principle-laziness-protocol`, `subtract-before-you-add`, `minimize-reader-load` | `code-simplification` | Direct overlap. Extend. |
| `encode-lessons-in-structure`, `correct`, `no-prose` | `constraint-driven-development` | Same philosophy (rules enforced by structure, not prose); vibe-stack stops at CONSTRAINTS.md, pstack pushes to lints/types/tests + blinded ablation. Extend. |
| `in-your-own-words` | `interview-me` | Complementary: playback before starting vs. one-question interview. Extend `interview-me` or port as small skill. |
| `sharpen`, `reframe` | `idea-refine` | pstack adds prompt-deepening and vocabulary/term-borrowing; `idea-refine` already has frameworks/examples. Extend. |
| `how`, `why`, `teach` | `source-driven-development` (+ layer-2 ADRs as the "why" store) | Partial: vibe-stack grounds in official docs; pstack walks the codebase (`how`) and the record (`why` from commits/PRs). Port as new skills wired to the knowledge layers. |
| `benchmark-checklist`, `principle-explain-the-number` | `constraint-driven-development` (measured numbers), `performance-checklist` ref | Gap: no skill vets a measured number before reporting. Port `benchmark-checklist`. |
| shipping / babysit / opening-a-pr playbooks | `git-workflow-and-versioning`, `shipping-and-launch` | Partial: vibe-stack has PR/commit policy + hooks; pstack adds concrete playbooks (verify green stack, land bottom-up, conventional-commit PR body, drive PR to merge). Extend. |
| `interrogate` | `doubt-driven-development`, `code-review-and-quality`, `code-reviewer` persona | Same adversarial-review job; pstack's version is multi-adversary with "only run-proven findings survive" + re-verification. Extend doubt-driven (which also needs its harness drift fixed anyway) and the reviewer persona output. |
| `setup-pstack` | `vibe-stack-init` (interview) | Analogous meta-config; pstack's per-role model mapping has no vibe-stack equivalent — map to Vibe model config at init. |
| `automate-me` | (none) | Generates a personal `-mode` skill from transcripts. Possible future meta-skill; low priority. |

### 4.2 Clear gaps in vibe-stack (pstack has, vibe-stack lacks)

1. **Orchestrator mode + playbooks** — the single biggest structural gap. vibe-stack has 20 skills but no entry point that matches a task to a playbook and routes the other skills. pstack's `poteto-mode` (22 playbooks, todo-list of steps, principle citations in replies) is the model.
2. **Principles as standalone redirect skills** (24) — cheap (each ~10–20 lines), usable mid-task by name, and cited inline by the mode skill and personas.
3. **Fan-out patterns**: `swarm` (N workers, one report; partition/race/mixed), `arena` (N candidates, graft best parts), `interrogate` (adversaries, proven findings only). vibe-stack's delegation-workflow names only explore/persona/session.
4. **Design-before-code**: `architect` (types/signatures/module shape first), `blast-radius` (what else breaks, proven by a run), `exhaust-the-design-space` + prototype playbook.
5. **Understanding/communication**: `how`, `why`, `teach`, `recall`, `ketchup` (+ `bro`, `in-your-own-words`, `sharpen`, `reframe`).
6. **Verification depth**: `benchmark-checklist`, `show-me-your-work` (committable TSV decision log), `create-/maintain-verification-skill` (project-local "drive the app like a user" skill + feature map), `create-/maintain-formal-verification-skill` + `statechart` (TLA+/Lean, ships scripts).
7. **Meta/learning**: `reflect` (mine transcript → skill edits), `correct` (recurring mistakes → make impossible via lint/types/tests), `figure-it-out` (design an auditable playbook when none fits), `no-prose`.
8. **Agents**: `poteto-agent` (working delegate that must read the mode skill) and `comment-sicko` (report-only hunter) — see §6.
9. **Automations**: `benny` pack (triage + reproduce-and-fix) — Cursor-only; Vibe equivalent = cron + connectors.

### 4.3 Deliberate divergences (not gaps)

- pstack has **no planning skills** by author's choice; vibe-stack's `spec-driven-development` /
  `planning-and-task-breakdown` are intentional. Keep both; pstack's `multi-phase-plan` playbook
  can still inform stacked-PR handling in `git-workflow-and-versioning`.
- pstack `ketchup-video`, `make-bot-ui`, `bro` are media/bot/jargon utilities tied to Cursor
  features — likely out of scope for vibe-stack.
- pstack's per-role model matrix (`setup-pstack`) is Cursor-model-specific; in Vibe the
  equivalent is Vibe's own model/provider config — adopt the *mechanism* (a config file skills
  read with defaults) only if Vibe exposes per-role models.

## 5. Recommended skill additions for vibe-stack (all class `generic` → `stack/skills/`)

Priority order (P1 = highest value/effort ratio):

| # | New skill (source) | Why / Vibe mapping |
|---|---|---|
| P1-1 | `principle-*` × 24 (port verbatim) | Harness-agnostic one-pagers; referenced by name from mode skill, personas, and other skills. Add `principle-` index to `using-vibe-stack-skills`. |
| P1-2 | orchestrator mode skill (from `poteto-mode`, e.g. `vibe-mode`) + playbooks as `references/playbooks/*.md` under the skill | The missing entry point. Map: Task subagents → Vibe child agents (`tools.agents`), `run_in_background` → detached child, custom mode → repeated invocation / AGENTS.md pointer. Start with core playbooks: investigation, bug-fix, feature, refactoring, perf-issue, shipping, babysit, opening-a-pr, session-pickup, pause-safely, multi-phase-plan, autonomous-run. |
| P1-3 | `swarm`, `arena`, `interrogate` | Fan-out. Map `environment: cloud/local`, `cloud_base_branch` → `start_session` worktree vs current checkout; "proven findings only" rule keeps output trustworthy in Vibe too. |
| P1-4 | `how`, `why`, `teach`, `recall` | Codebase walkthrough + record-based rationale; wire `why` to layer-2 (ADRs, git log) and `recall` to layer-5 handoff + `cron`. |
| P1-5 | `architect`, `blast-radius` | Design-before-code and change-impact proven by running code. |
| P1-6 | `benchmark-checklist`, `show-me-your-work` | Vet measured numbers; committable decision log (fits layer-2 docs convention). |
| P2-1 | `sharpen`, `reframe`, `in-your-own-words` | Prompt/idea sharpening; complement `interview-me` + `idea-refine`. |
| P2-2 | `create-verification-skill`, `maintain-verification-skill` (+ `create-/maintain-formal-verification-skill`, `statechart` optional — ships TS scripts) | Project-local verification skills; philosophically aligned with vibe-stack's guard tests. |
| P2-3 | `unslop`, `no-comments`, `no-prose`, `correct`, `reflect`, `figure-it-out`, `technical-writing`, `typescript-best-practices`, `tdd`-merge | Hygiene/meta; mostly small text skills, portable after de-Cursoring. |
| P3 | `poteto-help` merge, `automate-me`, `ketchup`, benny-as-cron | Low/optional. |

Porting rule (learned from the prior private project adoption, audit F2/F3): **never copy verbatim** — replace
Cursor harness references (`Task`, `subagent_type`, `~/.cursor/...`, slash commands, model slugs,
`/loop`, `generalPurpose`) with Vibe equivalents per §7, keep content generic (no project names),
and extend `test/skills.tests.ps1` / `templates.tests.ps1` with a "no Cursor/agent-skills
residue" check so drift fails loudly.

## 6. Recommended persona additions (`templates/personas/`)

vibe-stack personas are `.md` + `.toml` pairs, spawnable by config name, report-only via disabled
tools. pstack contributes three persona patterns:

| Proposed persona | Source | Shape in vibe-stack |
|---|---|---|
| `delegate-worker` | `agents/poteto-agent.md` | Working (not report-only) child agent whose first action is reading the mode skill (`vibe-mode/SKILL.md`) + `worker.md`; `is_background: true` → spawn detached; model pin → omit (Vibe subagents run the session model; permissions narrow only). Needed by playbooks that delegate code work. |
| `comment-hunter` | `agents/comment-sicko.md` + `no-comments` skill | Report-only persona (disable `write_file`/`edit`, shell `ask`) with the keep-list exceptions (legal headers, foreign-constraint comments, public-API doc comments, issue/RFC links) and `MUST KILL` flagging; spawned by the `no-comments` skill on a scoped diff. |
| `interrogator` | `interrogate` skill adversaries | Optional persona per adversary seat: "break this change, prove each finding with a run, report only proven findings". Complements the existing `code-reviewer` (5-dimension) — reviewer assesses, interrogator attacks. Alternatively keep interrogate as a skill that spawns `delegate-worker` children with the adversary brief; persona only if per-seat isolation is wanted. |
| fan-out workers | `swarm` / `arena` | Not personas — a **fan-out section in `templates/references/delegation-workflow.md`**: partition vs race vs best-of, N children in one turn, each with writable output / own worktree, aggregate into one report; at most 32 sessions, nesting one level (Vibe constraints already documented there). |
| automation runner | `automations/benny` | Not a persona — a cron-scheduled prompt (Vibe `cron` tool) running triage / reproduce-and-fix playbooks with a feature map + control adapter, draft-PR-only. Big addition; decide scope in the plan. |

Existing personas stay; extend `code-reviewer` with interrogate's proven-findings rule and the
Critical/Required/Optional/Nit labels already shared with `code-review-and-quality`.

## 7. Harness mapping pstack/Cursor → Vibe (for any port)

| pstack / Cursor | Vibe equivalent |
|---|---|
| `/poteto-mode` slash command, custom mode (option+enter) | skill invocation; no custom modes — pin via AGENTS.md reference or invoke per task |
| `Task` subagent `poteto-agent`, `run_in_background: true` | child agent via `tools.agents` spawn (detached = background) |
| `subagent_type: generalPurpose`, `environment: cloud/local`, `cloud_base_branch` | `explore` child / named persona / `start_session` with `new_worktree` vs `current_checkout` |
| `~/.cursor/rules/pstack-models.mdc` per-role models | Vibe model/provider config (`~/.vibe/`, `VIBE_*`); no per-role matrix — read at init |
| `/loop` | `cron` tool (already the convention per skills-audit) |
| Cursor automations (`automations/benny`) | `cron` schedules + available connectors |
| `plugin.json` / `.cursor-plugin` | `stack/manifest.json` + `install-map.json` (+ optional plugin.json for Vibe plugin format — see `vibe:create-plugin`) |
| frontmatter `disable-model-invocation`, `icon`, `color` | check which keys Vibe skill frontmatter supports (open question) |
| `AGENTS.md` auto-load | same in Vibe (auto-loaded) — shared |

## 8. Risks and notes

- Ported skills must not reintroduce the harness drift the skills-audit just cleaned up (F2/F3);
  add a guard test for Cursor-isms in `stack/skills/`.
- `statechart` ships a TS toolchain + Lean corpus (`scripts/`) — port as generic scripts only if
  the project wants formal verification; otherwise doc-only.
- Volume: 24 principles + ~15 situational skills is a lot of surface; the manifest/update
  machinery handles it, but `using-vibe-stack-skills` discovery table and guard tests must index them.
- pstack README explicitly rejects planning skills; vibe-stack keeps its planning skills — do not
  "fix" this either way, it's a philosophy difference, and the playbooks cover stacked-PR planning.
- Both MIT — no licensing issue with porting content (still: attribute in docs).
