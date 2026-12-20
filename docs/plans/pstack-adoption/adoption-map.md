# Adoption map — upstream packs → vibe-stack

> **Historical record** — provenance of what was adopted from the upstream packs (a prior private project 0.2.0,
> pstack 0.3.0) and in which mode. Current state: [docs/README.md](../../README.md).

Which files from the upstream packs in `references/` (gitignored, provenance only) were adopted
into vibe-stack, where they went, and in which mode. Modes: **verbatim** (1:1), **adapt**
(structure kept, harness/content de-Cursored), **new** (invented in vibe-stack).

the prior private project → vibe-stack map was completed in 0.2.0 (see git history of this file for the full
a prior private project table); its result is the 20 process skills in `stack/skills/`, the 3 original personas in
`templates/personas/`, and the init/update machinery.

## pstack → vibe-stack (0.3.0, MIT — Lauren Tan / "poteto")

Source: `references/pstack/` (Cursor plugin `pstack` v0.15.51). Porting rules and the harness
mapping checklist: `porting-checklist.md`; findings: `comparison.md`;
plan + decisions: `plan.md`. Nothing was copied verbatim — every ported file
went through the de-Cursoring pass (Task tool → child agents, `~/.cursor` → `.vibe`/`~/.vibe`,
`/loop` → `cron`, slash commands → skill invocation, model slugs → Vibe `[[models]]` aliases,
unsupported frontmatter keys dropped), guarded by the "no Cursor/agent-skills residue" test in
`test/skills.tests.ps1` / `test/templates.tests.ps1`.

| pstack source | vibe-stack target | Mode | Note |
|---|---|---|---|
| `skills/principle-*` (24) | `stack/skills/principle-*/SKILL.md` | adapt | dropped unsupported `disable-model-invocation`; indexed in `using-vibe-stack-skills` |
| `skills/poteto-mode/SKILL.md` + `worker.md` | `stack/skills/vibe-mode/SKILL.md` + `worker.md` | adapt | renamed per plan Q2; Vibe invocation pattern stated explicitly; model-slug matrix → per-role `active_model` pins |
| `skills/poteto-mode/playbooks/` (19 of 22) | `stack/skills/vibe-mode/playbooks/*.md` | adapt | dropped `autopilot-full`, `autopilot-stack`, `worktree-cleanup` (Cursor-only, plan Q3); verifiers → child agents/sessions; watchers → `cron` |
| `skills/poteto-help` | merged into `stack/skills/using-vibe-stack-skills/SKILL.md` | adapt | routing table + close-call disambiguation + help-vs-work rule (plan Q2/Q10) |
| `skills/swarm`, `arena`, `interrogate` | `stack/skills/<name>/SKILL.md` | adapt | Task/cloud mechanics → child agents + `start_session` worktrees; per-seat model pins per plan Q4 |
| fan-out patterns | `templates/references/delegation-workflow.md.template` (new section) | adapt | partition vs race vs adversary panels |
| `skills/how`, `why`, `teach`, `recall` | `stack/skills/<name>/SKILL.md` | adapt | wired to knowledge layers (ADRs, git log, layer-5 handoff, session records) |
| `skills/architect`, `blast-radius` | `stack/skills/<name>/SKILL.md` | adapt | — |
| `skills/benchmark-checklist`, `show-me-your-work` (+ `references/`, `scripts/log.sh`) | `stack/skills/<name>/…` | adapt | session-record audit instead of Cursor transcripts |
| `skills/create-/maintain-verification-skill`, `create-/maintain-formal-verification-skill` | `stack/skills/<name>/SKILL.md` (+ feature-map example) | adapt | `.cursor/skills/verify-*/` → `.vibe/skills/verify-*/`; browser tool / process tools as drive harness |
| `skills/statechart` | not ported (doc-only mention in the formal skills) | — | 4.1 MB TS toolchain doesn't fit the generic contract (plan Q5); TLC/Lean output read as plain text |
| `skills/sharpen`, `reframe`, `in-your-own-words` | `stack/skills/<name>/SKILL.md` | adapt | `interview-me` / `idea-refine` extended with pointers |
| `skills/unslop`, `no-comments`, `no-prose`, `correct`, `reflect`, `figure-it-out`, `technical-writing`, `typescript-best-practices` (+ `references/patterns.md`) | `stack/skills/<name>/…` | adapt | `comment-sicko` → `comment-hunter` persona; `tdd` trigger conditions merged into `test-driven-development` |
| `skills/tdd` | merged into `stack/skills/test-driven-development/SKILL.md` | adapt | skip conditions + `principle-test-behavior-not-implementation` |
| existing 20 skills | extended in place | adapt | cross-reference sections per `comparison.md` §4.1 (12 skills + `code-reviewer` persona proven-findings rule) |
| `agents/poteto-agent.md` | `templates/personas/delegate-worker.{md,toml}.template` | adapt | `is_background`/model frontmatter → detached spawn / `active_model` pin; must read `vibe-mode` + `worker.md` first |
| `agents/comment-sicko.md` | `templates/personas/comment-hunter.{md,toml}.template` | adapt | report-only (write tools disabled) |
| `interrogate` adversary seats | `templates/personas/interrogator.{md,toml}.template` | adapt | report-only + per-seat `active_model`/`thinking` pin (defaults: `zai-glm-5-3-flash`, `high`) |
| `skills/setup-pstack` | not ported | — | per-role models live in Vibe config + persona TOMLs (plan Q9) |
| `automations/benny` | out of scope for v1 | — | Vibe equivalent (cron + connectors) is a possible later phase (plan Q7, phase 11) |
| `skills/ketchup-video`, `make-bot-ui`, `bro`, `automate-me`, `ketchup` | not ported | — | explicitly out of scope (plan §5) |

Personas default to all six at init with per-project opt-out via `PERSONA_NAMES` (plan Q6); the
spawn validator (`Validate-Subagent-Spawn.sh.template`) and `AGENTS.md` render from it.
