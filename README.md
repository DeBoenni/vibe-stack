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
  both as a distributable stack. Since 0.3.0, pstack's portable skills (24 `principle-*`,
  the orchestrator mode → `vibe-mode` + 19 playbooks, fan-out, forensics, verification and
  hygiene skills, 3 personas) are adopted into `stack/` / `templates/` in Vibe mechanics — see
  [docs/adoption-map.md](docs/adoption-map.md) (pstack is MIT) and
  [docs/tasks/pstack-adoption.md](docs/tasks/pstack-adoption.md) for the plan and decisions.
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
  `test/vibe-config.tests.sh`, pattern from the prior private project Vibe-Config guard tests), so a broken `.vibe/` fails loudly in the normal
  test suite.

## How vibe-stack works as an AI assistant system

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

- **Parts and goals:** `stack/` is the generic part copied 1:1 into every project (sha256-tracked
  in `stack/manifest.json`); `templates/` holds the `{{PLACEHOLDER}}` templates rendered per project
  at init (never overwritten afterwards); `skills/` contains the meta skills `vibe-stack-init` and
  `vibe-stack-update` that operate the stack; `test/` guards the stack repo itself; `docs/` holds
  the conventions (the why); `references/` is gitignored source material only.
- **Init:** interview + repo analysis → `values.json` → `render-templates.sh` writes `AGENTS.md`,
  `.vibe/`, guard tests and `.vibe/manifest.json` (aborts without writing if any placeholder stays
  unresolved), then self-checks via the rendered guard tests.
- **Update:** manifest diff — generic files are refreshed unless locally modified; template-rendered
  files are never overwritten; migration notes are printed; guard tests re-run.
- **Runtime in the project:** every Vibe session auto-loads `AGENTS.md` (+ `git status` via the
  session-context hook), works through the five knowledge layers, spawns personas, and is guarded by
  hooks (fail-open, but tool-boundary violations are denied) plus guard tests. PR + human approval
  is the only path to the default branch.

Full documentation: [docs/how-vibe-stack-works.md](docs/how-vibe-stack-works.md).
Interactive visualization (self-contained HTML, EN/DE + dark mode, zoomable diagrams — open the
file in a browser): [docs/ai-system-visualization-i18n.html](docs/ai-system-visualization-i18n.html).

## Usage examples and scenarios

Scenario 1 is a plain `pwsh` command (repo surface — developing vibe-stack itself needs PowerShell
7; it is preinstalled on all GitHub-hosted runners). Scenarios 2–3 are plain `sh` commands
(project surface — POSIX sh, verified against this repo on Windows via Git Bash and on Linux).
Scenarios 4–8 run inside Vibe; the files they load are the ones produced by the renderer in
scenario 2 and guarded by the test suite in scenario 1. The Vibe-side mechanics themselves
(skill search order and `/name` invocation, `agents_spawn` by config name, the hook wire
protocol, trusted-folder loading of project `.vibe/`) are Vibe harness behavior.

**Runtime environments and prerequisites** — where vibe-stack runs and what it needs is decided
in [docs/runtime-environments.md](docs/runtime-environments.md): project-facing scripts/hooks
are POSIX sh and run wherever Vibe runs hook commands (Git Bash on native Windows — Git for
Windows is a documented prerequisite there — and `/bin/sh` on Linux/macOS); repo-internal
tooling (`test/`) stays ps1. End user of an initialized project: Vibe + git + a POSIX shell,
nothing else. Maintainer of this repo: + `pwsh` 7.

### 1. Verify the stack repo itself (repo surface: ps1, no Pester needed)

```powershell
pwsh -NoProfile -File test/run-tests.ps1
# exit 0, "passed: 21  failed: 0" — skill format, manifest sha256, template rendering,
# no project-specific content shipped from stack/, sh hooks parse (sh -n), hook smoke test

# after editing anything under stack/, refresh the manifest (idempotent — no diff when unchanged):
pwsh -NoProfile -File test/regenerate-manifest.ps1
# "regenerated ...\stack\manifest.json with 110 files"
```

### 2. Preview exactly what init would write — render into a throwaway directory

```sh
proj=$(mktemp -d)/vibe-stack-demo && mkdir -p "$proj"

# validate only, write nothing:
sh skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot "$proj" -Map skills/vibe-stack-init/references/install-map.json -DryRun
# exit 0, JSON {"dryRun":true,"written":0,"ok":true,...}

# real render with defaults only:
sh skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot "$proj" -Map skills/vibe-stack-init/references/install-map.json
# exit 0, JSON {"ok":true,"written":137,...} → AGENTS.md, CONSTRAINTS.md,
#   .vibe/{skills,agents,references,hooks.toml,hooks,manifest.json}, test/vibe-config.tests.sh

grep -rE '\{\{[A-Z0-9_]+\}\}' "$proj"   # no matches: nothing unresolved
```

With the init interview, `-Values values.json` makes the placeholders project-specific. If any
`{{PLACEHOLDER}}` stays unresolved, the engine exits 1, prints `"unresolved":[...]` and writes
**nothing** (verified with an empty defaults file: exit 1, 14 unresolved names, 0 files written).

### 3. Smoke-test a rendered guard hook by hand

```sh
echo '{"tool_input":{"command":"git push --force origin main"}}' | sh "$proj/.vibe/hooks/Guard-Shell-Command.sh"
# -> {"decision":"deny","reason":"force push is not allowed in this project"}

echo '{"tool_input":{"command":"git status"}}' | sh "$proj/.vibe/hooks/Guard-Shell-Command.sh"
# -> no deny output: allowed

sh "$proj/test/vibe-config.tests.sh"   # rendered guard tests: passed: 15  failed: 0
```

### 4. Initialize a real project (in Vibe): run the `vibe-stack-init` skill

Install the meta skill at user level first (user-level skills in `~/.vibe/skills/` are available in
every project): copy `skills/vibe-stack-init/` there, then run `/vibe-stack-init` in the new project.
Short interview + repo analysis → `values.json` → renders the stack into the project via the engine
from scenario 2 (layout and abort behavior as shown there) and records every written file with
sha256 + class in `.vibe/manifest.json`. Aborts without writing if `AGENTS.md`/`.vibe/` already exist
(unless you confirm) or if any placeholder is unresolved; if `.vibe/manifest.json` exists, the project
is already initialized → use scenario 5. See `skills/vibe-stack-init/SKILL.md`.

### 5. Keep an initialized project updated (in Vibe): run the `vibe-stack-update` skill

Diffs `.vibe/manifest.json` against `stack/manifest.json`: class `generic` files are refreshed from
`stack/` unless locally modified (then skipped and reported); class `template` files are
project-owned and never overwritten; files new in the stack are copied only when their target does
not exist yet, otherwise listed for manual review; migration notes newer than the recorded
`stack.version` are printed; `stack.version` is bumped afterwards. See `skills/vibe-stack-update/SKILL.md`.

### 6. Use the skills in a Vibe session (in an initialized project)

Prerequisite: the project folder must be **trusted** in Vibe — only then are the project-local
`.vibe/skills/`, `.vibe/agents/` and `.vibe/hooks.toml` loaded. `AGENTS.md` at the project root is
auto-loaded at every session start. None of the 71 skills sets `user-invocable: false`, so all of
them are user-invocable:

- **Slash command:** `/test-driven-development fix the login bug` — user-invocable skills show in
  the `/` menu with their scope prefix (`project ·` for `.vibe/skills/`).
- **Natural language:** "write the tests first for X" — the model loads the matching skill itself
  via the `skill` tool, matching your request against each skill's frontmatter `description`
  ("Use when …"). The `using-vibe-stack-skills` meta-skill carries the phase → skill routing map.

Examples (triggers abridged from the skills' own frontmatter in `stack/skills/`):

| Situation / you say | Skill that applies | Frontmatter trigger |
|---|---|---|
| Non-trivial multi-step task | `vibe-mode` (orchestrator + playbooks) | "Use … when a task spans investigation, design, implementation, verification, or shipping" |
| Vague ask — "build me X" | `interview-me`, then `idea-refine` | "Use when an ask is underspecified…" |
| New feature, no spec yet | `spec-driven-development` | "Use when starting a new project, feature, or significant change and no specification exists yet" |
| Spec exists, need tasks | `planning-and-task-breakdown` | "Use when you have a spec or clear requirements and need to break work into implementable tasks" |
| Implementing or fixing a bug | `test-driven-development` | "Use when implementing any logic, fixing any bug, or changing any behavior" |
| Something broke | `debugging-and-error-recovery` | "Use when tests fail, builds break, … or you encounter any unexpected error" |
| Before merging | `code-review-and-quality` | "Use before merging any change" |
| Untrusted input, auth, sessions | `security-and-hardening` | "Use when building any feature that accepts untrusted data…" |
| Committing, branching, PR | `git-workflow-and-versioning` | "Use when committing, branching, … opening or reviewing a pull request" |
| New session / output quality degrades | `context-engineering` | "Use when starting a new session, when agent output quality degrades…" |

### 7. Delegate to personas (subagents) and watch the hooks (in Vibe)

- `.vibe/agents/` holds the personas `code-reviewer`, `security-auditor`, `test-engineer` — each a
  `.toml` with `agent_type = "subagent"` whose `instructions` point at its `.md` (single source of
  truth). The model spawns them by config name: "review this diff before I merge" → `code-reviewer`
  returns an APPROVE / REQUEST CHANGES report. `code-reviewer` and `security-auditor` are report-only
  (`write_file`/`edit` disabled in their TOML — asserted by the stack's test suite); `test-engineer`
  may write tests. The built-in read-only `explore` subagent covers searches ("find all callers of X").
  The decision table for subagent vs. separate session vs. main session lives in
  `.vibe/references/delegation-workflow.md`.
- The `validate-subagent-spawn` hook (`pre_tool` on `agents_spawn`) allows only `explore`/persona
  config names and requires every spawn message to state task + expected report.
- Hooks in `.vibe/hooks.toml` speak JSON-on-stdin → answer via exit code + stdout
  (`{"decision":"deny","reason":…}`) and fail open unless `strict = true`. What you see per session:
  - `session-context` (`session_start`): injects branch + `git status` into every new session.
  - `guard-shell` / `guard-git-commit-push` (`pre_tool` on the shell tools): deny forbidden commands,
    forbidden staged files and pushes to the default branch — the agent sees
    `Tool '…' was denied by hook '…': <reason>` (deny smoke-tested in scenario 3).
  - `run-fast-checks` (`post_tool` on `write_file`/`edit`): runs the project's fast checks after every edit.
  - `run-tests-after-test-engineer` / `review-verdict-notice` (`post_agent`, matched on the persona):
    run the test suite / surface the verdict after a persona turn.

### 8. Knowledge flow and shipping in an initialized project

- Knowledge artifacts land in `docs/` per the canonical artifact map in
  [docs/knowledge-layers-convention.md](docs/knowledge-layers-convention.md)
  (`adr/`, `specs/`, `plans/`, `analyses/`, `ideas/`, `intent/`, `runbooks/`, `graphs/`); the per-task
  load order over them is `.vibe/references/ai-workflow.md`.
- Changes leave the project as PRs; a human approves per `.vibe/references/definition-of-done.md`.

## Repository layout

```
vibe-stack/
├── README.md                  # this document
├── docs/
│   ├── ai-assistant-system.md       # system overview: layers and components
│   ├── how-vibe-stack-works.md      # how vibe-stack itself works: parts, goals, connections
│   ├── ai-system-visualization-i18n.html # interactive visualization of the same (open in a browser)
│   ├── template-spec.md             # template + placeholder specification
│   └── knowledge-layers-convention.md # the five knowledge layers + two graph lifetimes
├── stack/                      # the generic, 1:1 transferable part (manifest class "generic")
│   ├── manifest.json          # version + sha256 of every stack file (basis for vibe-stack-update)
│   ├── skills/                # 20 process skills (SKILL.md + frontmatter)
│   ├── references/            # session-handoff-template + the generic checklists (performance/accessibility/observability)
│   └── hooks/                 # Session-Context.sh (verbatim generic)
├── templates/                 # placeholder templates, rendered per project by vibe-stack-init (class "template")
│   ├── agents-md.template     # AGENTS.md blueprint
│   ├── constraints-md.template # -> CONSTRAINTS.md at the project root (quality floor)
│   ├── manifest.json.template # -> .vibe/manifest.json in the project
│   ├── personas/              # <name>.md.template + <name>.toml.template (code-reviewer, security-auditor, test-engineer)
│   ├── references/            # ai-workflow, delegation-workflow, definition-of-done, security-checklist, testing-patterns
│   ├── hooks/                 # hooks.toml + guard/notice/fast-check hook scripts
│   └── tests/                 # vibe-config.tests.sh.template (guard tests for the initialized project)
├── skills/                    # the meta skills for Vibe: vibe-stack-init (interview + render), vibe-stack-update (manifest diff)
│   └── vibe-stack-init/
│       ├── scripts/render-templates.sh  # the {{PLACEHOLDER}} engine
│       └── references/                   # install-map.json + defaults.json
└── test/                      # tests for the skills, manifest and template mechanism: pwsh -NoProfile -File test/run-tests.ps1
                               # (regenerate-manifest.ps1 refreshes stack/manifest.json after stack/ edits)
```