# pstack adoption — plan, open questions, task breakdown

Companion to `docs/pstack-comparison.md` (the findings: inventories, overlap matrix, gaps,
persona recommendations, harness mapping). This file is the plan + open questions. **No code has
been changed**; nothing below is started until the questions in §2 are answered.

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
2. **Orchestrator mode**: add a new `poteto-mode`-equivalent mode skill (name? e.g.
   `vibe-mode`), or extend `using-vibe-stack-skills` with playbook routing? Recommendation: new mode
   skill + playbooks as reference files under it; keep `using-vibe-stack-skills` as the discovery
   meta-skill and cross-link both.
3. **Playbook set**: all 22 pstack playbooks, or start with the core 12 (investigation, bug-fix,
   perf-issue, hillclimb, runtime-forensics, trace-forensics, feature, refactoring, prototype,
   shipping, babysit, opening-a-pr, session-pickup, pause-safely, multi-phase-plan,
   autonomous-run)? UI-specific ones (visual-parity) and Cursor-specific ones
   (autopilot-full/stack, worktree-cleanup iOS simulators) may be adapted or dropped — which?
4. **Multi-model review**: keep `interrogate`'s multi-model adversary panels (Vibe supports
   multiple providers) or single-model adversaries on the session model? pstack treats
   model diversity as a feature.
5. **Formal verification**: port `statechart` (ships TS scripts + TLA+/Lean corpus) and the
   `create-/maintain-(formal-)verification-skill` quartet, or only the lightweight
   `create-/maintain-verification-skill` pair (feature map + live session)?
6. **Personas**: add all three proposed personas (`delegate-worker`, `comment-hunter`,
   `interrogator`) or start with `delegate-worker` + `comment-hunter` and keep interrogation as a
   skill that spawns workers? Also: make personas default-on in `vibe-stack-init`'s interview, or
   opt-in per project?
7. **benny automations**: in scope as a cron-based automation pack template (triage +
   reproduce-and-fix, Slack → available connectors), or out of scope for vibe-stack v1?
8. **Guard tests**: extend `test/skills.tests.ps1` / `templates.tests.ps1` with a "no
   Cursor/agent-skills residue in `stack/skills/`" rule (Task tool, `~/.cursor`, model slugs,
   slash commands) so future ports fail loudly — same pattern as the existing no-prior-project check?
9. **Model config mechanism**: does Vibe expose per-role model selection (like pstack's
   `pstack-models.mdc`)? If not, drop `setup-pstack` and fold model choice into `vibe-stack-init`
   / `~/.vibe/` config. If yes, port the mechanism.
10. **Naming/branding**: keep pstack skill names (`swarm`, `arena`, `interrogate`, `principle-*`)
    for recognizability, or rename to vibe-stack style? Recommendation: keep names — they are
    good, and the comparison doc maps them 1:1.

## 3. Proposed phases (each phase: port → de-Cursor per the mapping table → classify
(generic/template) → update `install-map.json` + regenerate `stack/manifest.json` → extend
guard tests → run `pwsh -NoProfile -File test/run-tests.ps1`)

| Phase | Content | Touches |
|---|---|---|
| 0 | Answer §2; write the porting checklist (harness mapping table from `docs/pstack-comparison.md` §7 becomes the checklist) | docs only |
| 1 | 24 `principle-*` skills (generic) + index in `using-vibe-stack-skills` | `stack/skills/`, `stack/manifest.json`, `test/` |
| 2 | Mode skill (`vibe-mode`) + `worker.md` + core playbooks (references under the skill) + `poteto-help` behavior merged into `using-vibe-stack-skills` | `stack/skills/`, `stack/references/` (or skill-local `playbooks/`), manifest, tests |
| 3 | Fan-out: `swarm`, `arena`, `interrogate` + fan-out section in `templates/references/delegation-workflow.md.template` | `stack/skills/`, `templates/references/`, tests |
| 4 | Understanding/communication: `how`, `why`, `teach`, `recall`, (`ketchup` optional) wired to knowledge layers (ADRs, git log, layer-5 handoff) | `stack/skills/`, manifest, tests |
| 5 | Design: `architect`, `blast-radius`, prototype playbook | `stack/skills/` + playbooks, manifest, tests |
| 6 | Verification: `benchmark-checklist`, `show-me-your-work`, `create-/maintain-verification-skill` (+ formal quartet/`statechart` per Q5) | `stack/skills/` (+ `scripts/` if statechart), manifest, tests |
| 7 | Prompt/idea: `sharpen`, `reframe`, `in-your-own-words`; extend `interview-me` + `idea-refine` | `stack/skills/`, manifest, tests |
| 8 | Hygiene/meta: `unslop`, `no-comments`, `no-prose`, `correct`, `reflect`, `figure-it-out`, `technical-writing`, `typescript-best-practices`; merge pstack `tdd` trigger conditions into `test-driven-development` | `stack/skills/`, manifest, tests |
| 9 | Extensions to the existing 20 skills per `docs/pstack-comparison.md` §4.1 (debugging ← bug-fix/forensics/attack-the-premise; code-review + reviewer persona ← interrogate proven-findings; git-workflow ← shipping/babysit/opening-a-pr; context-engineering ← guard-the-context-window/recall/session-pickup; documentation-and-adrs ← technical-writing/unslop/no-prose; constraint-driven ← correct/encode-lessons; code-simplification ← laziness/subtract/minimize-reader-load; deprecation ← migrate-callers/outcome-oriented; incremental-implementation ← sequence-verifiable-units; shipping-and-launch ← shipping playbook + benchmark-checklist; observability ← runtime-forensics + explain-the-number; doubt-driven ← interrogate + fix its harness drift) | `stack/skills/`, `templates/personas/code-reviewer.md.template`, manifest, tests |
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
- pstack's "no planning skills" stance — vibe-stack keeps `spec-driven-development` /
  `planning-and-task-breakdown`; only the stacked-PR mechanics (`multi-phase-plan`) are borrowed.
- Changing vibe-stack's init/update machinery itself; pstack only adds content to it.
- Anything in `references/` is provenance only and stays gitignored.
