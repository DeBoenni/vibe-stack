# Usage examples and scenarios

Scenarios 1–3 are plain shell commands you can run from a checkout, verified against this repo
(Windows with Git Bash, pwsh 7.7 / bash; observed output in the comments). Scenario 1 is
**repo surface** (PowerShell), scenarios 2–3 are **project surface** (bash) — see
[runtime-environments.md](runtime-environments.md) for the surface rule. Scenarios 4–8 run inside
Vibe; the files they load are the ones produced by the renderer in scenario 2 and guarded by the
test suite in scenario 1. The Vibe-side mechanics themselves (skill search order and `/name`
invocation, `agents_spawn` by config name, the hook wire protocol, trusted-folder loading of
project `.vibe/`) are Vibe harness behavior.

### 1. Verify the stack repo itself (dependency-free, no Pester needed)

```powershell
pwsh -NoProfile -File test/run-tests.ps1
# exit 0, "passed: 21  failed: 0" — skill format, manifest sha256, template rendering,
# no project-specific content shipped from stack/

# after editing anything under stack/, refresh the manifest (idempotent — no diff when unchanged):
pwsh -NoProfile -File test/regenerate-manifest.ps1
# "regenerated .../stack/manifest.json with 111 files"
```

### 2. Preview exactly what init would write — render into a throwaway directory

```sh
proj=/tmp/vibe-stack-demo && rm -rf "$proj" && mkdir -p "$proj"

# validate only, write nothing:
bash skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot "$proj" \
    -Map skills/vibe-stack-init/references/install-map.json -DryRun
# exit 0, JSON {"ok":true,"dryRun":true,"written":0,...} with all 48 placeholders listed

# real render with defaults only:
bash skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot "$proj" \
    -Map skills/vibe-stack-init/references/install-map.json
# exit 0, JSON {"ok":true,"written":136,...} → AGENTS.md, CONSTRAINTS.md,
#   .vibe/{skills,agents,references,hooks.toml,hooks,manifest.json}, test/vibe-config.tests.sh

grep -rP '\{\{[A-Z0-9_]+\}\}' "$proj"   # no matches: nothing unresolved
```

With the init interview, `-Values values.json` makes the placeholders project-specific. If any
`{{PLACEHOLDER}}` stays unresolved, the engine exits 1, prints `"unresolved":[...]` and writes
**nothing** (guard-tested: "engine aborts (exit 1, writes nothing) when a placeholder is
unresolvable").

### 3. Smoke-test a rendered guard hook by hand

```sh
echo '{"tool_input":{"command":"git push --force origin main"}}' | bash "$proj/.vibe/hooks/Guard-Shell-Command.sh"
# → {"decision":"deny","reason":"force push is not allowed in this project"}

echo '{"tool_input":{"command":"git status"}}' | bash "$proj/.vibe/hooks/Guard-Shell-Command.sh"
# → no deny output: allowed
```

### 4. Initialize a real project (in Vibe): run the `vibe-stack-init` skill

Install vibe-stack as a user-level **plugin** first: `git clone <repo> ~/.vibe/plugins/vibe-stack`,
then `/reload-plugins`. Plugin skills are available in every project and — unlike a bare copy into
`~/.vibe/skills/` — keep their folder structure, so the skill resolves `stack/` + `templates/`
relative to itself (the engine auto-detects the stack root: `-StackRoot`, else
`$VIBE_STACK_ROOT`, else the nearest ancestor of the script containing `stack/manifest.json`).
Then run `/vibe-stack:vibe-stack-init` in the new
project. Short interview + repo analysis → `values.json` → renders the stack into the project via
the engine from scenario 2 (layout and abort behavior as shown there) and records every written file
with sha256 + class in `.vibe/manifest.json`. Aborts without writing if `AGENTS.md`/`.vibe/` already
exist (unless you confirm) or if any placeholder is unresolved; if `.vibe/manifest.json` exists,
the project is already initialized → use scenario 5. See `skills/vibe-stack-init/SKILL.md`.

**Adopt case — the project already has a hand-written `AGENTS.md`:** the skill first runs
`skills/vibe-stack-init/scripts/analyze-agents-md.sh AGENTS.md <project root>` and reports, per
stack-required item, whether it is already documented in your `AGENTS.md` (with line evidence),
missing (the interview will ask), or auto-derived (git, directory name). Then you choose in one
batched question: **preview** (`-DryRun` lists every target file + `kept` count, then decide),
**extend** (render with `-Adopt`: your `AGENTS.md` stays byte-identical and is recorded in
`.vibe/manifest.json` as class `template`, so `vibe-stack-update` never overwrites it; the
rendered template is written to `.vibe/references/agents-md.stack-rendered.md` as a merge
reference), **rewrite** (`-Force`: `AGENTS.md` replaced by the rendered template, recoverable via
`git show HEAD:AGENTS.md`), or **abort**.

### 5. Keep an initialized project updated (in Vibe): run `/vibe-stack:vibe-stack-update`

Diffs `.vibe/manifest.json` against `stack/manifest.json`: class `generic` files are refreshed from
`stack/` unless locally modified (then skipped and reported); class `template` files are
project-owned and never overwritten; files new in the stack are copied only when their target does
not exist yet, otherwise listed for manual review; migration notes newer than the recorded
`stack.version` are printed; `stack.version` is bumped afterwards. See
`skills/vibe-stack-update/SKILL.md`.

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
  See [skills-overview.md](skills-overview.md) for the full catalog.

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

- `.vibe/agents/` holds the six personas `code-reviewer`, `security-auditor`, `test-engineer`,
  `delegate-worker`, `comment-hunter`, `interrogator` — each a `.toml` with
  `agent_type = "subagent"` whose `instructions` point at its `.md` (single source of truth). The
  model spawns them by config name: "review this diff before I merge" → `code-reviewer` returns
  an APPROVE / REQUEST CHANGES report. `code-reviewer`, `security-auditor`, `comment-hunter` and
  `interrogator` are report-only (`write_file`/`edit` disabled in their TOML — asserted by the
  stack's test suite); `test-engineer` and `delegate-worker` may write. The built-in read-only
  `explore` subagent covers searches ("find all callers of X"). The decision table for subagent
  vs. separate session vs. main session lives in `.vibe/references/delegation-workflow.md`. See
  [personas.md](personas.md) for the full catalog.
- Every spawn message states task + expected report (minimum 40 characters) — a prose rule in
  AGENTS.md (rationale: `.vibe/references/delegation-workflow.md`).
- Hooks in `.vibe/hooks.toml` speak JSON-on-stdin → answer via exit code + stdout
  (`{"decision":"deny","reason":…}`) and fail open unless `strict = true`. What you see per session:
  - `session-context` (`session_start`): injects branch + `git status` into every new session.
  - `guard-shell` / `guard-git-commit-push` (`pre_tool` on the shell tools): deny forbidden
    commands, forbidden staged files and pushes to the default branch — the agent sees
    `Tool '…' was denied by hook '…': <reason>` (deny smoke-tested in scenario 3).
    Shell writes into protected dirs are a documented residual (ADR-014) — logged by
    `guard-shell-audit`, not denied by `guard-shell`.
  - `guard-file-write` (`pre_tool` on `write_file`/`edit`): denies writes into protected
    read-only dirs by path identity — the primary protected-dir enforcement.
  - `guard-shell-audit` (`post_tool` on the shell tools): logs shell commands mentioning a
    protected dir to `.vibe/guard-audit.log` — log-only, never denies.
  - `run-fast-checks` (`post_agent` match `main`): runs the project's fast checks once per
    main-agent turn — a hard failure returns as a deny, which post_agent injects as a retry
    message; a commented-out `post_tool` per-edit alternative sits in `hooks.toml` (ADR-013).
  - `run-tests-after-test-engineer` (`post_agent`, matched on the persona): runs the test
    suite after a test-engineer turn.

### 8. Knowledge flow and shipping in an initialized project

- Knowledge artifacts land in `docs/` per the canonical artifact map in
  [knowledge-layers-convention.md](knowledge-layers-convention.md)
  (`adr/`, `specs/`, `plans/`, `analyses/`, `ideas/`, `intent/`, `runbooks/`, `graphs/`); the
  per-task load order over them is `.vibe/references/ai-workflow.md`.
- Changes leave the project as PRs; a human approves per `.vibe/references/definition-of-done.md`.
