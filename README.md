# vibe-stack

A reusable **AI assistant stack for Mistral Vibe** (Vibe App + Vibe CLI): the AI system built in
`DeBoenni/<prior-project>` (skills, agent personas, references, hooks, knowledge layers, guard tests) is
generalized, documented and improved here — with the goal of being initializable in **any future
project** via an init skill and maintainable via an update skill.

Prior art for the shape of the pack:

- [pstack](https://github.com/cursor/plugins/tree/main/pstack) — a plugin pack for Cursor
  (per-plugin manifest, `skills/` with `SKILL.md`, README/CHANGELOG per pack). The Vibe equivalent
  is the project-local `.vibe/` directory plus the auto-loaded `AGENTS.md` — vibe-stack packages
  both as a distributable stack.
- [agent-skills](https://github.com/addyosmani/agent-skills) — the open specification for the
  `SKILL.md` + YAML frontmatter (`name`/`description`) skill format. All skills in `stack/skills/`
  follow this format, so they stay portable across agent harnesses that support it.

## Goal state

- **Init:** a user-level skill (`vibe-stack-init` in `~/.vibe/skills/`) that, in a new project,
  sets up `AGENTS.md` + the `.vibe/` stack + guard tests + hooks via a short interview, adapting them
  to the project (placeholders instead of hard-coded values).
- **Update:** a skill (`vibe-stack-update`) that uses a manifest to tell which files are generic
  (safe to update) and which were adapted per project (never overwritten).
- **Guard:** every initialization ships guard tests into the project (pattern:
  `test/Vibe-Config.Tests.ps1` from a prior private project), so a broken `.vibe/` fails loudly in the normal
  test suite.

## Repository layout

```
vibe-stack/
├── README.md                  # this document
├── docs/
│   ├── ai-assistant-system.md       # system overview: layers and components
│   ├── adoption-map.md              # adoption matrix: which a prior private project files go where, and how (status: complete)
│   ├── template-spec.md             # template + placeholder specification
│   └── knowledge-layers-convention.md # the five knowledge layers + two graph lifetimes
├── stack/                      # the generic, 1:1 transferable part (manifest class "generic")
│   ├── manifest.json          # version + sha256 of every stack file (basis for vibe-stack-update)
│   ├── skills/                # 20 process skills (SKILL.md + frontmatter)
│   ├── references/            # session-handoff-template + the generic checklists (performance/accessibility/observability)
│   └── hooks/                 # Session-Context.ps1 (verbatim generic)
├── templates/                 # placeholder templates, rendered per project by vibe-stack-init (class "template")
│   ├── agents-md.template     # AGENTS.md blueprint
│   ├── constraints-md.template # -> CONSTRAINTS.md at the project root (quality floor)
│   ├── manifest.json.template # -> .vibe/manifest.json in the project
│   ├── personas/              # <name>.md.template + <name>.toml.template (code-reviewer, security-auditor, test-engineer)
│   ├── references/            # ai-workflow, delegation-workflow, definition-of-done, security-checklist, testing-patterns
│   ├── hooks/                 # hooks.toml + guard/notice/fast-check hook scripts
│   └── tests/                 # vibe-config.tests.template (guard tests for the initialized project)
├── skills/                    # the meta skills for Vibe: vibe-stack-init (interview + render), vibe-stack-update (manifest diff)
│   └── vibe-stack-init/
│       ├── scripts/render-templates.ps1  # the {{PLACEHOLDER}} engine
│       └── references/                   # install-map.json + defaults.json
└── test/                      # tests for the skills, manifest and template mechanism: pwsh -NoProfile -File test/run-tests.ps1
                               # (regenerate-manifest.ps1 refreshes stack/manifest.json after stack/ edits)
```

## Origin

The system originated in `DeBoenni/<prior-project>` as the reference implementation (used productively
there and guarded by `test/Vibe-Config.Tests.ps1`). a prior private project remains the living proof of concept;
vibe-stack abstracts from it. Details in `docs/adoption-map.md`.