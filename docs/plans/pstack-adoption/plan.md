# pstack adoption — plan, open questions, task breakdown

> **Historical record** — executed in v0.3.0 (all §2 questions answered, phases 0–10 and 12
> done; see the status note below). Kept for the decision trail; the current state is indexed in
> [docs/README.md](../../README.md).

Companion to `comparison.md` (the findings: inventories, overlap matrix, gaps,
persona recommendations, harness mapping). This file is the plan + open questions. All questions
in §2 are answered (decisions recorded inline below).

**Status: executed (v0.3.0).** Phases 0–10 and 12 are done: porting checklist at
`porting-checklist.md`, adoption map entry at `adoption-map.md`,
`stack/manifest.json` bumped to 0.3.0 with a migration note, `test/run-tests.ps1` green (19/19).
Phase 11 (benny-as-cron, `automate-me`) stays out of scope for v1 per Q7.

Source material: `references/pstack/` (gitignored, provenance only — nothing ships from there
into `stack/` verbatim without the de-Cursoring pass).

## 1. Goal

Extend vibe-stack with the pstack capabilities that fit its philosophy (rigor, verifiability,
less-but-better code), in the vibe-stack mechanics: new ported skills land as class `generic` in
`stack/skills/` (sha256-tracked in `stack/manifest.json`, installable via `install-map.json`),
new personas land as `templates/personas/<name>.md.template` + `.toml.template`, workflow knowledge
lands as `stack/references/` or `templates/references/`, and every addition is guarded by
`test/*.ps1`.

## 2. Open questions (blocking decisions)

1. **Scope of the principle pack**: port all 24 `principle-*` skills as standalone generic
   skills, or a curated subset (e.g. the 10 "core + verification" ones) with the rest kept as
   sections inside the mode skill? Recommendation: all 24 — they are tiny and act as mid-task
   redirects; the manifest handles the volume.

   **Decision: all 24.** Port every `principle-*` as a standalone class-`generic` skill under
   `stack/skills/principle-*/SKILL.md` and index them in `using-vibe-stack-skills` (discovery tree,
   quick reference, principles section). A curated subset would push the remaining principles into the
   mode skill as embedded sections — duplicating content that the mode skill, personas, and other
   skills cite by name mid-task.
2. **Orchestrator mode**: add a new `poteto-mode`-equivalent mode skill (name? e.g.
   `vibe-mode`), or extend `using-vibe-stack-skills` with playbook routing? Recommendation: new mode
   skill + playbooks as reference files under it; keep `using-vibe-stack-skills` as the discovery
   meta-skill and cross-link both.

   **Decision: new mode skill named `vibe-mode`, playbooks skill-local, `using-vibe-stack-skills`
   stays as the discovery meta-skill.**

   - *Name:* keep `vibe-mode`. Alternatives considered: `vibe-orchestrator` (accurate but longer,
     and emphasizes routing over operating style) and bare `orchestrate` (rejected — `poteto-help`
     notes another plugin may ship `/orchestrate`, so the name can collide). `vibe-mode` parallels
     `poteto-mode`, keeping the adoption map 1:1, and reads as "operating mode" even though Vibe has
     no custom modes; the SKILL.md will state the Vibe invocation pattern explicitly (invoke by name
     at the start of each non-trivial task, or point at it from `AGENTS.md`) so the name cannot be
     read as a Cursor custom mode.
   - *Playbooks:* skill-local at `stack/skills/vibe-mode/playbooks/<title>.md` (plus `worker.md`),
     matching pstack's layout and vibe-stack's existing skill support dirs (`idea-refine/examples.md`,
     `constraint-driven-development/references/`). The manifest tracks them like any `stack/` file.
   - *Why keep `using-vibe-stack-skills`:* it is the session-scoped discovery layer; the mode skill
     is the task-scoped orchestrator. Different lifecycles, and pstack itself draws this line
     (`poteto-help`: a "which skill?" question does not start work; a work request runs under the
     mode). Concretely it stays useful as (a) the single catalog index every ported skill must be
     added to as phases land — the skills-audit F1 was exactly a missing-index bug — (b) the home
     of session-level policy the mode skill must not duplicate (trigger precedence, persona spawn
     points, COMMIT_POLICY pointer, not-installed list, no-slash-commands note; two copies would
     drift), and (c) the landing spot for `poteto-help`'s "pick a skill" routing table and close-call
     disambiguation (how/why/teach, arena/swarm, interrogate/blast-radius). Both skills cross-link:
     the mode skill routes to it for discovery, it routes non-trivial work to the mode skill.
3. **Playbook set**: all 22 pstack playbooks, or start with the core 12 (investigation, bug-fix,
   perf-issue, hillclimb, runtime-forensics, trace-forensics, feature, refactoring, prototype,
   shipping, babysit, opening-a-pr, session-pickup, pause-safely, multi-phase-plan,
   autonomous-run)? UI-specific ones (visual-parity) and Cursor-specific ones
   (autopilot-full/stack, worktree-cleanup iOS simulators) may be adapted or dropped — which?

   **Decision: adopt 19 of 22; drop the 3 Cursor-specific ones.**

   - *Drop:* `autopilot-full`, `autopilot-stack`, `worktree-cleanup`. Their mechanics are Cursor-only
     (cloud agents/automations, `.cursor/worktrees` + pinned sidebar chats + xcrun simulators, `/loop`
     watcher scripts, Bugbot). The queue-autopilot intent is covered by composing `autonomous-run` +
     `babysit` + `shipping`; Vibe worktree hygiene belongs to the `vibe:worktree` skill.
   - *Adopt, light de-Cursor pass (11):* `investigation`, `bug-fix`, `perf-issue`, `hillclimb`,
     `runtime-forensics`, `trace-forensics`, `feature`, `refactoring`, `prototype`, `multi-phase-plan`,
     `pause-safely` — harness-agnostic step lists; only model slugs, "control skill" mentions, and
     `/loop` references get mapped (Vibe child agents / browser tool / `cron`).
   - *Adopt, adapted (8):* `opening-a-pr` (keep `gh pr create` + the PR-body `##` headings; drop
     `/deslop` from cursor-team-kit), `babysit` (keep the drive/threads-only/check modes and the
     never-merge-without-human rule; drop Bugbot / Origin / watch-pr script), `shipping` (keep the
     landing algorithm — independent verdicts, contiguous verified run, land bottom-up, patch-id rule,
     stop at the ceiling — with cloud-agent verifiers mapped to Vibe child agents/sessions and the
     watcher to `cron`), `session-pickup` (Vibe sessions + layer-5 handoff instead of
     `agent-transcripts/`), `autonomous-run` (`/loop` → `cron`), `eval` (blinding methodology kept;
     Vibe log paths instead of `~/.cursor/projects/*/`), `authoring-a-skill` (Cursor `create-skill`
     → the `vibe:skill-creator` skill), `visual-parity` (image-diff parity kept; `control-ui` → the
     Vibe browser tool, `/loop` → `cron`).
4. **Multi-model review**: keep `interrogate`'s multi-model adversary panels (Vibe supports
   multiple providers) or single-model adversaries on the session model? pstack treats
   model diversity as a feature.

   **Decision: keep the multi-model panels — Vibe supports this natively, three ways.**

   - *Per-seat model pin on subagents:* a custom subagent TOML (`.vibe/agents/<name>.toml`,
     `agent_type = "subagent"`) may set `active_model = "<alias>"` plus `thinking = "<level>"`;
     `agents.spawn({ config_name })` then runs that child on the pinned model (children inherit
     it; a spawn without `config_name` runs on the session model). Aliases come from `[[models]]`
     in `~/.vibe/config.toml` / project `.vibe/config.toml` and must sit on a `[[providers]]` the
     session defines — the whole current catalog (large-4-0, 5-0-flash/nano, medium 3.5,
     glm-5-3(-flash), deepseek-v4-1-flash-1017, devstral-small, codestral-latest, local) is on the
     `mistral` provider, so one provider suffices. `thinking` requires `active_model` and must be
     one of that model's `thinking_levels`. This is the Vibe equivalent of pstack's per-role
     `pstack-models.mdc`, and it is exactly vibe-stack's existing persona `.toml` mechanism — the
     `interrogator` seats become persona TOMLs with a model pin and report-only tools.
   - *Whole sessions on other models:* `start_session({ model: "<alias>", reasoning_effort })`
     for arena/swarm runners that need full sessions (own worktree via
     `placement: "new_worktree"`); at most 32 sessions, one nesting level.
   - *Role→model matrix:* rendered by `vibe-stack-init` into `.vibe/agents/*.toml` via
     `values.json`, falling back to the session model where `active_model` is unset. This also
     settles the mechanism part of Q9: port pstack's per-role model matrix in this agent-TOML
     form, not as a Cursor-style rules file.
   - *Default panel:* session model + `zai-glm-5-3-flash` + `deepseek-v4-1-flash-1017` (three
     model families reachable through the mistral provider) at high thinking; mechanical seats
     (swarm workers, verification runs) on `mistral-5-0-nano` / `devstral-small`. Keep pstack's
     "only run-proven findings survive" rule and the re-verification pass.
5. **Formal verification**: port `statechart` (ships TS scripts + TLA+/Lean corpus) and the
   `create-/maintain-(formal-)verification-skill` quartet, or only the lightweight
   `create-/maintain-verification-skill` pair (feature map + live session)?

   **Decision: port all four generator/maintenance skills (lightweight pair + formal pair) as
   generic skills; keep `statechart` doc-only, its 4.1 MB TS toolchain is not ported.**

   - The four skill files are small, tool-agnostic instruction skills; only paths/harness
     change (`.cursor/skills/verify-*/` → project-local `.vibe/skills/verify-*/`; drive harness →
     Vibe browser plugin / `process` tools instead of Cursor control skills). Their philosophy —
     prove the check can fail, drift-vs-bug triage, evidence survives cleanup — matches
     vibe-stack's guard-test ethos, so they belong in `stack/skills/`.
   - `statechart` is a renderer over TLA+/Lean, not a verification method. Its scripts pin
     Node/Bun/Deno + mise-installed TLC/Java (network on first run) + Lean v4.34.1 and carry a
     test corpus — that does not fit the class-`generic` contract (byte-identical into every
     project, guard-tested). Keep it as a doc-only mention in the formal skills: read TLC/Lean
     output as plain text (counterexample paths print directly); a project that wants charts
     installs its own renderer, which is the create-formal skill's own tool-choice rule anyway.
6. **Personas**: add all three proposed personas (`delegate-worker`, `comment-hunter`,
   `interrogator`) or start with `delegate-worker` + `comment-hunter` and keep interrogation as a
   skill that spawns workers? Also: make personas default-on in `vibe-stack-init`'s interview, or
   opt-in per project?

   **Decision: all three personas, default-on with per-project opt-out.** `delegate-worker`,
   `comment-hunter`, and `interrogator` land as `templates/personas/<name>.md.template` +
   `.toml.template` pairs (comparison doc §6); the `interrogator` seats take per-seat model pins
   (`active_model` + `thinking` in the TOML) per the Q4 decision. `vibe-stack-init`'s interview
   defaults to rendering all three into `.vibe/agents/` and offers an explicit per-project opt-out
   (a `values.json` choice such as `personas: all | subset | none`), recorded in the project
   manifest so `vibe-stack-update` never re-adds an opted-out persona.
7. **benny automations**: in scope as a cron-based automation pack template (triage +
   reproduce-and-fix, Slack → available connectors), or out of scope for vibe-stack v1?

   **Decision: out of scope for vibe-stack v1.** The benny pack is Cursor-automations + Slack
   specific; the Vibe equivalent (cron schedules + available connectors) stays a possible later
   phase (§3 phase 11), not part of v1.
8. **Guard tests**: extend `test/skills.tests.ps1` / `templates.tests.ps1` with a "no
   Cursor/agent-skills residue in `stack/skills/`" rule (Task tool, `~/.cursor`, model slugs,
   slash commands) so future ports fail loudly — same pattern as the existing no-prior-project check?

   **Decision: yes — the residue rule goes into the repo-side tests.** Verified two layers: repo
   `test/*.ps1` (run via `test/run-tests.ps1`) guards vibe-stack development itself; projects get
   their own guard test rendered from `templates/tests/vibe-config.tests.template` →
   `test/vibe-config.Tests.ps1` at init (install-map). Since `stack/` exists only in this repo,
   the "no Cursor/agent-skills residue in `stack/skills/`" rule (Task tool, `~/.cursor`,
   `subagent_type`, `run_in_background`, model slugs, slash commands, `/loop`) goes into
   `test/skills.tests.ps1`, with the analogous template check in `test/templates.tests.ps1` —
   same pattern as the existing no-prior-project check, not into the rendered project test.
9. **Model config mechanism**: does Vibe expose per-role model selection (like pstack's
   `pstack-models.mdc`)? If not, drop `setup-pstack` and fold model choice into `vibe-stack-init`
   / `~/.vibe/` config. If yes, port the mechanism.

   **Decision: yes — Vibe exposes per-role model selection, so port the mechanism in agent-TOML
   form and drop `setup-pstack`.** Mechanism (per `vibe:vibe`): `[[providers]]`/`[[models]]` in
   the config layers define aliases; `active_model` pins the session (first user message pins
   it, resume keeps it); a subagent TOML (`agent_type = "subagent"`) may set `active_model` +
   `thinking`, and `agents.spawn({ config_name })` runs the child on that model — unset means
   inherit the session model, which is exactly pstack's `inherit-parent`/`auto`. Constraints:
   alias must exist in `[[models]]` on a session-defined provider; `thinking` requires
   `active_model` and a level from the model's `thinking_levels`. Port: `vibe-stack-init` renders
   persona TOMLs with a per-role `active_model` from `values.json` (aliases live in the user's
   `~/.vibe/config.toml`); `allowed_models`, `utility_models`, and per-model prices cover the
   catalog-restriction / utility / budget roles. `setup-pstack` itself is not ported.
10. **Naming/branding**: keep pstack skill names (`swarm`, `arena`, `interrogate`, `principle-*`)
    for recognizability, or rename to vibe-stack style? Recommendation: keep names — they are
    good, and the comparison doc maps them 1:1.
    **Decision: keep the pstack skill names.** Ported skills keep their upstream names
    (`principle-*`, `swarm`, `arena`, `interrogate`, `how`, `why`, …); only the orchestrator
    mode is renamed (`poteto-mode` → `vibe-mode`, per Q2) and `poteto-help` merges into
    `using-vibe-stack-skills` rather than shipping as its own skill.

## 3. Proposed phases (each phase: port → de-Cursor per the mapping table → classify
(generic/template) → update `install-map.json` + regenerate `stack/manifest.json` → extend
guard tests → run `pwsh -NoProfile -File test/run-tests.ps1`)

| Phase | Content | Touches |
|---|---|---|
| 0 | Answer §2; write the porting checklist (harness mapping table from `comparison.md` §7 becomes the checklist) | docs only |
| 1 | 24 `principle-*` skills (generic) + index in `using-vibe-stack-skills` | `stack/skills/`, `stack/manifest.json`, `test/` |
| 2 | Mode skill (`vibe-mode`) + `worker.md` + core playbooks (references under the skill) + `poteto-help` behavior merged into `using-vibe-stack-skills` | `stack/skills/`, `stack/references/` (or skill-local `playbooks/`), manifest, tests |
| 3 | Fan-out: `swarm`, `arena`, `interrogate` + fan-out section in `templates/references/delegation-workflow.md.template` | `stack/skills/`, `templates/references/`, tests |
| 4 | Understanding/communication: `how`, `why`, `teach`, `recall`, (`ketchup` optional) wired to knowledge layers (ADRs, git log, layer-5 handoff) | `stack/skills/`, manifest, tests |
| 5 | Design: `architect`, `blast-radius`, prototype playbook | `stack/skills/` + playbooks, manifest, tests |
| 6 | Verification: `benchmark-checklist`, `show-me-your-work`, `create-/maintain-verification-skill` (+ formal quartet/`statechart` per Q5) | `stack/skills/` (+ `scripts/` if statechart), manifest, tests |
| 7 | Prompt/idea: `sharpen`, `reframe`, `in-your-own-words`; extend `interview-me` + `idea-refine` | `stack/skills/`, manifest, tests |
| 8 | Hygiene/meta: `unslop`, `no-comments`, `no-prose`, `correct`, `reflect`, `figure-it-out`, `technical-writing`, `typescript-best-practices`; merge pstack `tdd` trigger conditions into `test-driven-development` | `stack/skills/`, manifest, tests |
| 9 | Extensions to the existing 20 skills per `comparison.md` §4.1 (debugging ← bug-fix/forensics/attack-the-premise; code-review + reviewer persona ← interrogate proven-findings; git-workflow ← shipping/babysit/opening-a-pr; context-engineering ← guard-the-context-window/recall/session-pickup; documentation-and-adrs ← technical-writing/unslop/no-prose; constraint-driven ← correct/encode-lessons; code-simplification ← laziness/subtract/minimize-reader-load; deprecation ← migrate-callers/outcome-oriented; incremental-implementation ← sequence-verifiable-units; shipping-and-launch ← shipping playbook + benchmark-checklist; observability ← runtime-forensics + explain-the-number; doubt-driven ← interrogate + fix its harness drift) | `stack/skills/`, `templates/personas/code-reviewer.md.template`, manifest, tests |
| 10 | Personas: `delegate-worker`, `comment-hunter` (+ `interrogator` per Q6) as `.md` + `.toml` template pairs; add persona choice to `vibe-stack-init` interview; guard tests for persona↔TOML consistency | `templates/personas/`, `skills/vibe-stack-init/references/install-map.json` + `defaults.json`, `templates/tests/`, `test/` |
| 11 | Optional: benny-as-cron automation pack template (Q7); `automate-me` personal-mode meta-skill (Q-scope) | `templates/`, meta-skills |
| 12 | Docs: adoption-map entry for pstack → vibe-stack, README layout update, migration note in `stack/manifest.json` for projects updating from 0.2.0, regenerate manifest, full test run | `docs/`, README, `stack/manifest.json`, `test/` |

## 4. Porting rules (hard constraints for every phase)

- **Never copy verbatim from `references/pstack/`**: apply the §7 harness mapping
  (Task→child agents, `~/.cursor`→`.vibe`/`~/.vibe`, `/loop`→cron, slash commands→skill
  invocation, model slugs→Vibe config, Cursor automations→cron). the prior private project adoption showed
  verbatim copies create drift (skills-audit F2/F3).
- **Generic stays generic**: no project names, no a prior private project/pstack residue in `stack/skills/`
  (guard test per Q8).
- **Templates keep placeholders**: anything project-specific goes to `templates/` with
  `{{PLACEHOLDER}}` + a `default:` comment, never hard-coded.
- **Manifest discipline**: after any `stack/` change run
  `pwsh -NoProfile -File test/regenerate-manifest.ps1`, then `pwsh -NoProfile -File test/run-tests.ps1`;
  behavior-changing generic updates get a `migrations` entry in `stack/manifest.json`.
- **Personas**: `.md` is the single source of truth, `.toml` only makes it spawnable; report-only
  personas disable `write_file`/`edit`; every persona gets the "load first" knowledge-map preamble
  and the "never spawn other personas" rule; `validate-subagent-spawn` hook + guard tests updated
  for new persona names.
- **Attribution**: pstack is MIT; note the origin in `docs/` (adoption map) when porting.

## 5. Explicitly out of scope (unless §2 says otherwise)

- `ketchup-video`, `make-bot-ui`, `bro` (media/bot/jargon utilities tied to Cursor features).
- The benny automations pack (Q7: out of scope for v1; the Vibe equivalent would be `cron`
  schedules + connectors, a possible later phase).
- pstack's "no planning skills" stance — vibe-stack keeps `spec-driven-development` /
  `planning-and-task-breakdown`; only the stacked-PR mechanics (`multi-phase-plan`) are borrowed.
- Changing vibe-stack's init/update machinery itself; pstack only adds content to it.
- Anything in `references/` is provenance only and stays gitignored.
