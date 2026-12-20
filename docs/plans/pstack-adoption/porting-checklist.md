# pstack → vibe-stack porting checklist

> **Historical record** — phase-0 artifact of the executed pstack adoption (v0.3.0). Kept for
> the decision trail; current state: [docs/README.md](../../README.md).

Phase 0 artifact of `plan.md`. The harness mapping table from
`comparison.md` §7, turned into a per-file checklist every ported file must pass
before it lands in `stack/` (or `templates/`). The repo-side guard test
(`test/skills.tests.ps1`, "no Cursor/agent-skills residue in stack/skills" — plan Q8) enforces the
mechanical parts; the judgment parts are reviewed by hand.

Source material: `references/pstack/` (gitignored, provenance only, MIT — attribute in
`docs/` adoption map). **Never copy verbatim** (a prior private project lesson, audit F2/F3): every file gets
the de-Cursoring pass below.

## 1. Harness mapping (apply to every ported file)

| pstack / Cursor | Vibe equivalent |
|---|---|
| `/poteto-mode` slash command, custom mode (option+enter) | skill invocation by name; no custom modes — point at it from `AGENTS.md` or invoke at the start of each non-trivial task |
| `Task` subagent / `poteto-agent`, `run_in_background: true` | child agent via `tools.agents` spawn (`agents.spawn`); detached = background; working delegate = `delegate-worker` persona |
| `subagent_type: generalPurpose`, `environment: cloud/local`, `cloud_base_branch` | `explore` child / named persona / `start_session` with `placement: "new_worktree"` vs `"current_checkout"` |
| `~/.cursor/rules/pstack-models.mdc` per-role models | Vibe model/provider config (`~/.vibe/config.toml` `[[providers]]`/`[[models]]`); per-role pin = `active_model` + `thinking` in a subagent TOML, rendered by `vibe-stack-init` from `values.json` |
| `/loop` (watcher) | `cron` tool |
| Cursor automations (`automations/benny`) | `cron` schedules + available connectors (out of scope for v1, plan Q7) |
| `plugin.json` / `.cursor-plugin` | `stack/manifest.json` + `skills/vibe-stack-init/references/install-map.json` |
| slash commands (`/deslop`, `/review`, `/ship`, `/build`, `/test`, `/ideate`) | none in Vibe — invoke skills by name; state this explicitly where the source said it |
| frontmatter `disable-model-invocation`, `icon`, `color` | not in Vibe's skill schema (only `name`, `description`, `user-invocable`, `allowed-tools`, `license`, `compatibility`, `metadata`) — drop the key, do not invent replacements |
| `AGENTS.md` auto-load | same in Vibe — shared, no change |
| `agent-transcripts/`, `~/.cursor/projects/*/` log paths | Vibe session logs / `.vibe/` paths |
| model slugs (`claude-opus-4-5`, `gpt-...`, etc.) | Vibe model aliases from `[[models]]` (`mistral-large-4-0`, `zai-glm-5-3-flash`, `deepseek-v4-1-flash-1017`, `mistral-5-0-nano`, `devstral-small`, …) |
| `control-ui` / browser control skill | the Vibe `browser` plugin tool |
| `create-skill` (Cursor) | the `vibe:skill-creator` skill |
| Bugbot / Origin / watch-pr script | drop (Cursor-only); merge-driving is human-or-`cron` |
| xcrun simulators / `.cursor/worktrees` | `vibe:worktree` skill |

## 2. Per-file checklist (run on every file before it lands)

- [ ] **Frontmatter**: only `name` + `description` (Vibe schema). Drop `disable-model-invocation`, `icon`, `color`. `name` == directory name, kebab-case.
- [ ] **No Cursor/agent-skills residue**: no `Task` tool, `subagent_type`, `run_in_background`, `~/.cursor`, `.cursor/`, `generalPurpose`, `cloud_base_branch`, model slugs, slash commands (`/loop`, `/deslop`, …), `run_in_background`, `/orchestrate`. (Guard test scans `stack/skills/` for these.)
- [ ] **Harness mapped** per §1: Task→child agents, `~/.cursor`→`.vibe`/`~/.vibe`, `/loop`→`cron`, slash→skill invocation, model slugs→Vibe aliases, browser control→browser tool.
- [ ] **Generic stays generic**: no project names, no a prior private project/pstack residue (guard test scans for a prior private project terms; add pstack-residue terms to the same rule).
- [ ] **Cross-references resolve**: every backticked `skill-name` must exist as a skill dir or be in the test's known-non-skills list; every `references/x.md` must exist skill-locally or in `stack/references/` / `templates/references/` (guard test enforces).
- [ ] **Templates keep placeholders**: project-specific content → `templates/` with `{{PLACEHOLDER}}` + `default:` comment, never hard-coded.
- [ ] **Persona rules** (for `templates/personas/`): `.md` is the single source of truth, `.toml` only makes it spawnable; report-only personas disable `write_file`/`edit`; every persona gets the "load first" knowledge-map preamble and the "never spawn other personas" rule; `validate-subagent-spawn` hook + guard tests updated for new names.
- [ ] **Manifest discipline**: after any `stack/` change run `pwsh -NoProfile -File test/regenerate-manifest.ps1`, then `pwsh -NoProfile -File test/run-tests.ps1`; behavior-changing generic updates get a `migrations` entry in `stack/manifest.json`.
- [ ] **Index updated**: new skills added to `using-vibe-stack-skills` (discovery tree, quick reference, and the principles section where applicable) — audit F1 was exactly a missing-index bug.
- [ ] **Attribution**: pstack is MIT; the adoption-map entry in `docs/` notes the origin.

## 3. Phase order

Follow `plan.md` §3 phases 1–12 (phase 11 optional/out of scope for v1).
Each phase ends with: regenerate manifest → run `test/run-tests.ps1` → fix failures before the
next phase.
