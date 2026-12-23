# vibe-stack

A reusable **AI assistant stack for Mistral Vibe** (Vibe App + Vibe CLI). vibe-stack asks:
how does *this project* run its agents in a governed, testable, team-shared way? It is a
system, instantiated into each project and enforced by hooks and guard tests: an init skill
renders `AGENTS.md` + `.vibe/` (skills, personas, hooks, references) + guard tests into any
project, and an update skill keeps them current.

Prior art for the shape of the pack:

- [pstack](https://github.com/cursor/plugins/tree/main/pstack) — a plugin pack for Cursor
  (per-plugin manifest, `skills/` with `SKILL.md`, README/CHANGELOG per pack). The Vibe equivalent
  is the project-local `.vibe/` directory plus the auto-loaded `AGENTS.md` — vibe-stack packages
  both as a distributable stack. Since 0.3.0, pstack's portable skills (24 `principle-*`, the
  orchestrator mode → `vibe-mode` + 19 playbooks, fan-out, forensics, verification and hygiene
  skills, 3 personas) are adopted into `stack/` / `templates/` in Vibe mechanics — see the
  historical [adoption map](docs/plans/pstack-adoption/adoption-map.md) (pstack is MIT) and
  [plan + decisions](docs/plans/pstack-adoption/plan.md).
- [agent-skills](https://github.com/addyosmani/agent-skills) — the open specification for the
  `SKILL.md` + YAML frontmatter (`name`/`description`) skill format. All skills in `stack/skills/`
  follow this format, so they stay portable across agent harnesses that support it.

## Goal state

- **Init:** a user-level plugin (`vibe-stack` in `~/.vibe/plugins/`, skill `vibe-stack-init`)
  that, in a new project, sets up `AGENTS.md` + the `.vibe/` stack + guard tests + hooks via a
  short interview, adapting them to the project (placeholders instead of hard-coded values).
- **Update:** a plugin skill (`vibe-stack-update`) that uses a manifest to tell which files are
  generic (safe to update) and which were adapted per project (never overwritten).
- **Guard:** every initialization ships guard tests into the project (pattern:
  `test/vibe-config.tests.sh`), so a broken `.vibe/` fails loudly in the normal test suite.

## How it works

vibe-stack is a distributable stack: it does not run by itself — it is rendered into any project.
The loop in one view:

```
Human ──task──▶ Vibe session ──runs──▶ vibe-stack-init / vibe-stack-update   (skills/)
                      │                        │ stack/ + templates/ + manifest
                      ▼                        ▼
            initialized project ◀── AGENTS.md + .vibe/ + guard tests
                      │  agent works with skills, personas, hooks, knowledge layers
                      ▼
                     PR ──▶ human reviews + approves ──▶ default branch
```

- **Parts:** `stack/` is the generic part copied 1:1 into every project (sha256-tracked in
  `stack/manifest.json`); `templates/` holds the `{{PLACEHOLDER}}` templates rendered per project
  at init (never overwritten afterwards); `skills/` contains the meta skills `vibe-stack-init` and
  `vibe-stack-update` that operate the stack; `test/` guards the stack repo itself; `docs/` holds
  the documentation (index: [docs/README.md](docs/README.md)); `references/` is gitignored
  source material only.
- **Init:** interview + repo analysis → `values.json` → `render-templates.sh` writes `AGENTS.md`,
  `.vibe/`, guard tests and `.vibe/manifest.json` (aborts without writing if any placeholder
  stays unresolved), then self-checks via the rendered guard tests.
- **Update:** manifest diff — generic files are refreshed unless locally modified;
  template-rendered files are never overwritten; migration notes are printed; guard tests re-run.
- **Runtime in the project:** every Vibe session auto-loads `AGENTS.md` (+ `git status` via the
  session-context hook), works through the five knowledge layers, spawns personas, and is guarded
  by hooks (fail-open, but tool-boundary violations are denied) plus guard tests. PR + human
  approval is the only path to the default branch.

Full documentation: [docs/README.md](docs/README.md) —
[how-vibe-stack-works.md](docs/how-vibe-stack-works.md),
[usage examples](docs/usage-examples.md), interactive
[visualization](docs/ai-system-visualization-i18n.html).

## Quick start

Verify the stack repo itself (repo surface, PowerShell) and preview what init would write
(project surface, bash >= 5.2 with jq required — identical commands on Windows via Git Bash,
Linux and macOS; see [docs/runtime-environments.md](docs/runtime-environments.md) and
[ADR-008](docs/adr/ADR-008-jq-required-bash-floor.md)):

```sh
pwsh -NoProfile -File test/run-tests.ps1
# exit 0, "passed: 21  failed: 0"

proj=/tmp/vibe-stack-demo && rm -rf "$proj" && mkdir -p "$proj"
bash skills/vibe-stack-init/scripts/render-templates.sh -StackRoot . -ProjectRoot "$proj" \
    -Map skills/vibe-stack-init/references/install-map.json -DryRun    # validate only
bash skills/vibe-stack-init/scripts/render-templates.sh -StackRoot . -ProjectRoot "$proj" \
    -Map skills/vibe-stack-init/references/install-map.json          # writes 136 files

echo '{"tool_input":{"command":"git push --force origin main"}}' | bash "$proj/.vibe/hooks/Guard-Shell-Command.sh"
# → {"decision":"deny","reason":"force push is not allowed in this project"}
```

To initialize a real project, install vibe-stack as a user-level **plugin** — the whole folder
structure travels together, so the init/update skills resolve `stack/` + `templates/` relative
to themselves:

```sh
git clone https://github.com/DeBoenni/vibe-stack ~/.vibe/plugins/vibe-stack
# then /reload-plugins — the skills appear as /vibe-stack:vibe-stack-init and
# /vibe-stack:vibe-stack-update, available in every project
```

Run `/vibe-stack:vibe-stack-init` in the project, `/vibe-stack:vibe-stack-update` to refresh it
later; update the stack itself with `git pull` inside `~/.vibe/plugins/vibe-stack`. (A plain
clone anywhere also works for running the engine directly, as above; do not copy the
meta-skills alone into `~/.vibe/skills/` — they need their sibling directories.) The full
walkthrough (8 scenarios, incl. skills, personas and hooks in a Vibe session):
[docs/usage-examples.md](docs/usage-examples.md).

## Repository layout

```
vibe-stack/
├── README.md                  # this document
├── CHANGELOG.md               # repo releases (per-project changelog: stack/manifest.json migrations)
├── LICENSE
├── plugin.json                # Agent Plugins 1.0 manifest — install by cloning into ~/.vibe/plugins/vibe-stack
├── docs/                      # documentation — start at docs/README.md
│   ├── README.md              # index of this directory
│   ├── how-vibe-stack-works.md       # how vibe-stack itself works: parts, goals, connections
│   ├── ai-assistant-system.md        # the installed system: layers and components
│   ├── ai-system-visualization-i18n.html  # interactive visualization (open in a browser)
│   ├── knowledge-layers-convention.md  # five knowledge layers + canonical artifact map
│   ├── template-spec.md              # template + placeholder specification
│   ├── runtime-environments.md      # where vibe-stack runs; script-language rule
│   ├── usage-examples.md             # the 8 scenarios
│   ├── personas.md                   # the six personas
│   ├── skills-overview.md            # the 71 process skills, grouped
│   ├── troubleshooting.md            # known failure modes
│   ├── adr/                         # decision records (ADR-001)
│   ├── plans/pstack-adoption/       # pstack adoption: plan, comparison, checklist, adoption map (historical)
│   └── analyses/                    # skills audit (historical)
├── stack/                      # the generic, 1:1 transferable part (manifest class "generic")
│   ├── manifest.json          # version + sha256 of every stack file (basis for vibe-stack-update)
│   ├── skills/                # 71 process skills (SKILL.md + frontmatter)
│   ├── references/            # session-handoff-template + the generic checklists (performance/accessibility/observability)
│   └── hooks/                 # Session-Context.sh + lib.sh (verbatim generic, bash)
├── templates/                 # placeholder templates, rendered per project by vibe-stack-init (class "template")
│   ├── agents-md.template     # AGENTS.md blueprint
│   ├── constraints-md.template # -> CONSTRAINTS.md at the project root (quality floor)
│   ├── manifest.json.template # -> .vibe/manifest.json in the project
│   ├── personas/              # <name>.md.template + <name>.toml.template (6 personas)
│   ├── references/            # ai-workflow, delegation-workflow, definition-of-done, security-checklist, testing-patterns
│   ├── hooks/                 # hooks.toml + 4 hook scripts (guard-shell, guard-git, fast-checks, test-run; bash)
│   └── tests/                 # vibe-config.tests.sh.template (guard tests for the initialized project)
├── skills/                    # the meta skills for Vibe: vibe-stack-init (interview + render), vibe-stack-update (manifest diff)
│   ├── vibe-stack-init/
│   │   ├── scripts/render-templates.sh     # the {{PLACEHOLDER}} engine
│   │   └── references/                     # install-map.json + defaults.json
│   └── vibe-stack-update/
├── test/                      # tests for the skills, manifest and template mechanism: pwsh -NoProfile -File test/run-tests.ps1
│                              # (regenerate-manifest.ps1 refreshes stack/manifest.json after stack/ edits)
└── references/                # gitignored source material only (a prior private project export, agent-skills, pstack)
```
