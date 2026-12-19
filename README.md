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

## Repository layout (planned)

```
vibe-stack/
├── README.md                  # this document
├── docs/
│   ├── ai-assistant-system.md # system overview: layers and components
│   ├── adoption-map.md        # adoption matrix: which a prior private project files go where, and how
│   └── template-spec.md       # which templates must be written + placeholders
├── stack/                      # the generic, 1:1 transferable part (from a prior private project)
│   ├── skills/                # 20 process skills (SKILL.md + frontmatter)
│   ├── agents/                # persona pattern (.md + .toml)
│   └── references/            # generic workflow references
├── templates/                 # placeholder templates for the project-specific part
├── skills/                    # the meta/init/update skills for Vibe (vibe-stack-init, ...)
└── test/                      # tests for the skills and the template mechanism
```

## Origin

The system originated in `DeBoenni/<prior-project>` as the reference implementation (used productively
there and guarded by `test/Vibe-Config.Tests.ps1`). a prior private project remains the living proof of concept;
vibe-stack abstracts from it. Details in `docs/adoption-map.md`.