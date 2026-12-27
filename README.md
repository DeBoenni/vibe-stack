# vibe-stack

A reusable AI assistant stack for Mistral Vibe (Vibe App + Vibe CLI). It renders a governed,
testable, team-shared agent setup into any project: an `AGENTS.md`, a `.vibe/` directory with
71 process skills, six personas, hooks and references, and guard tests that fail loudly when
the setup breaks.

## What you get

- **Init.** The `vibe-stack-init` skill interviews you and analyzes the repo, then renders
  `AGENTS.md`, `.vibe/` (skills, personas, hooks, references), guard tests and a manifest.
  Placeholders adapt the stack to the project, and the render aborts if any placeholder stays
  unresolved.
- **Update.** The `vibe-stack-update` skill diffs the manifest. Generic files are refreshed
  unless locally modified, project-adapted files are never overwritten, and migration notes
  are printed.
- **Guard.** Every initialization ships guard tests into the project
  (`test/vibe-config.tests.sh`), so a broken `.vibe/` fails in the normal test suite.

## Installation

vibe-stack installs as a user-level Vibe plugin. The whole folder structure travels together,
so the skills resolve `stack/` and `templates/` relative to themselves. Two ways to get the
plugin folder in place:

**Recommended: the release zip.** Every GitHub release carries a minimal package,
`vibe-stack-<version>.zip`, built by the release workflow. It contains only the runtime files
(`skills/`, `stack/`, `templates/`, `plugin.json`, README, CHANGELOG, LICENSE). Download it
from the [releases page](https://github.com/DeBoenni/vibe-stack/releases) and unzip it into
`~/.vibe/plugins/`, so the plugin folder is `~/.vibe/plugins/vibe-stack/`.

**Alternative: clone the repository.** This gets the full source tree, including docs and
tests, and tracks the latest state between releases:

```sh
git clone https://github.com/DeBoenni/vibe-stack ~/.vibe/plugins/vibe-stack
```

Then, either way:

1. Reload plugins in Vibe with `/reload-plugins`. The skills appear as
   `/vibe-stack:vibe-stack-init` and `/vibe-stack:vibe-stack-update`, available in every
   project.
2. Run `/vibe-stack:vibe-stack-init` in a project to set it up, and
   `/vibe-stack:vibe-stack-update` to refresh it later.

To update the stack itself, `git pull` inside `~/.vibe/plugins/vibe-stack` (clone install) or
unzip a newer release zip over the plugin folder (zip install), then run
`/vibe-stack:vibe-stack-update` in your projects. Do not copy the meta skills alone into
`~/.vibe/skills/`; they need their sibling directories. Background:
[docs/release-package.md](docs/release-package.md).

Requirements: bash >= 5.2 and jq where Vibe runs sessions (Git Bash on Windows, bash on
Linux/macOS). The repo's own tooling needs PowerShell 7. Details:
[docs/runtime-environments.md](docs/runtime-environments.md).

## Try it without installing

A plain clone anywhere can run the test suite and render a demo project:

```sh
pwsh -NoProfile -File test/run-tests.ps1
# exit 0, "passed: 180  failed: 0"

proj=/tmp/vibe-stack-demo && rm -rf "$proj" && mkdir -p "$proj"
bash skills/vibe-stack-init/scripts/render-templates.sh -StackRoot . -ProjectRoot "$proj" \
    -Map skills/vibe-stack-init/references/install-map.json -DryRun    # validate only
bash skills/vibe-stack-init/scripts/render-templates.sh -StackRoot . -ProjectRoot "$proj" \
    -Map skills/vibe-stack-init/references/install-map.json          # writes 138 files
```

The rendered hooks guard the project from the first session:

```sh
echo '{"tool_input":{"command":"git push --force origin main"}}' | bash "$proj/.vibe/hooks/Guard-Shell-Command.sh"
# {"decision":"deny","reason":"force push is not allowed in this project"}
```

Full walkthrough (8 scenarios, including skills, personas and hooks in a Vibe session):
[docs/usage-examples.md](docs/usage-examples.md).

## How it works

vibe-stack does not run by itself. It is rendered into a project, and that project's Vibe
sessions then work inside the setup:

```
Human ──task──▶ Vibe session ──runs──▶ vibe-stack-init / vibe-stack-update
                      │                        │
                      ▼                        ▼
            initialized project ◀── stack/ + templates/ + manifest
                      │
                      ▼
            AGENTS.md + .vibe/ + guard tests
                      │
                      ▼
            PR ──▶ human reviews + approves ──▶ default branch
```

The parts:

- `stack/` is the generic part, copied 1:1 into every project and sha256-tracked in
  `stack/manifest.json`.
- `templates/` holds the `{{PLACEHOLDER}}` templates rendered per project at init. Rendered
  files are never overwritten afterwards.
- `skills/` contains the two meta skills that operate the stack.
- `test/` guards this repository. `docs/` holds the documentation. `references/` is gitignored
  source material.

At runtime, every Vibe session auto-loads `AGENTS.md` (plus `git status` via the
session-context hook), works through five knowledge layers, and spawns personas on demand.
Hooks fail open on error but deny tool-boundary violations, and a pull request with human
approval is the only path to the default branch.

## Repository layout

```
vibe-stack/
├── plugin.json          # Agent Plugins 1.0 manifest (install by cloning into ~/.vibe/plugins/vibe-stack)
├── stack/               # the generic part, copied 1:1 into every project
│   ├── manifest.json    # version + sha256 of every stack file (basis for vibe-stack-update)
│   ├── skills/          # 71 process skills (SKILL.md + frontmatter)
│   ├── references/      # session-handoff template + generic checklists
│   └── hooks/           # Session-Context.sh + lib.sh (bash)
├── templates/           # placeholder templates, rendered per project by vibe-stack-init
│   ├── agents-md.template
│   ├── constraints-md.template
│   ├── manifest.json.template
│   ├── personas/        # 6 personas (.md + .toml templates)
│   ├── references/      # ai-workflow, delegation-workflow, definition-of-done, security, testing
│   ├── hooks/           # hooks.toml + 6 hook scripts (bash)
│   └── tests/           # guard tests for the initialized project
├── skills/              # the meta skills: vibe-stack-init (interview + render), vibe-stack-update (manifest diff)
│   └── vibe-stack-init/
│       └── scripts/render-templates.sh   # the {{PLACEHOLDER}} engine
├── test/                # repo test suite: pwsh -NoProfile -File test/run-tests.ps1
├── docs/                # documentation, start at docs/README.md
├── CHANGELOG.md
├── LICENSE
└── references/          # gitignored source material only
```

## Documentation

Start at [docs/README.md](docs/README.md). The main entries:

- [How vibe-stack works](docs/how-vibe-stack-works.md): parts, goals, connections
- [Usage examples](docs/usage-examples.md): the 8 scenarios
- [Interactive visualization](docs/visualization/ai-system-visualization-i18n.html): open in a browser (EN/DE, dark mode)
- [Init workflow diagram](docs/visualization/vibe-stack-init-workflow.html) and [update workflow diagram](docs/visualization/vibe-stack-update-workflow.html): the two meta-skill flows as interactive diagrams
- [The installed system](docs/ai-assistant-system.md): layers and components
- [Personas](docs/personas.md) and [skills overview](docs/skills-overview.md)
- [Template spec](docs/template-spec.md), [runtime environments](docs/runtime-environments.md),
  [troubleshooting](docs/troubleshooting.md)
- [Decision records](docs/adr/) (ADR-001 ff.)

## Prior art

- [pstack](https://github.com/cursor/plugins/tree/main/pstack), a plugin pack for Cursor. Since
  0.3.0 its portable skills (24 `principle-*`, the orchestrator mode, fan-out, forensics,
  verification and hygiene skills, 3 personas) are adopted into `stack/` and `templates/` in
  Vibe mechanics. pstack is MIT. See the [adoption map](docs/plans/pstack-adoption/adoption-map.md)
  and the [plan](docs/plans/pstack-adoption/plan.md).
- [agent-skills](https://github.com/addyosmani/agent-skills), the open specification for the
  `SKILL.md` + YAML frontmatter skill format. All skills in `stack/skills/` follow it, so they
  stay portable across agent harnesses that support it.

## License

MIT. See [LICENSE](LICENSE).
