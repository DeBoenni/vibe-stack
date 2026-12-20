# Runtime environments: where vibe-stack runs, and the script-language rule

Decided in the runtime-env discussion (resolves `docs/TODO/vibe-stack_runtime-env.md` and
`docs/tasks/vibe-stack_runtime-env.md`). Summary: **vibe-stack is not Windows-only, and the
script language follows the surface a script runs on, not the OS it was written on.**

## The two surfaces and the classification rule

vibe-stack has two kinds of scripts, and the rule for picking a language is:

> **A script belongs to the project surface if it is executed inside a Vibe session in an
> initialized project, or rendered/copied into one. Everything else (the tooling that develops
> vibe-stack itself) belongs to the repo surface.**

| | Project surface (runs on the end user's machine, in a project) | Repo surface (runs on the maintainer's machine / CI) |
|---|---|---|
| What | hook scripts rendered into `.vibe/hooks/*.sh`, `hooks.toml`, the guard tests `test/vibe-config.tests.sh`, the generic `stack/hooks/*.sh`, the render engine `skills/vibe-stack-init/scripts/render-templates.sh` | `test/*.ps1` (`run-tests.ps1`, `*.tests.ps1`), `test/regenerate-manifest.ps1` |
| Language | **POSIX sh** (`sh`, dash-safe; no bashisms) | **PowerShell 7** (`pwsh`) |
| Why | Vibe runs hook commands in the same shell as its `bash` tool: **Git Bash on native Windows (when installed), `/bin/sh` on Linux/macOS**. POSIX sh is therefore present wherever Vibe can run hooks — zero extra installs. | The repo suite is maintainer tooling; `pwsh` is preinstalled on all GitHub-hosted runners (ubuntu/windows/macos), so CI needs no installs either. The ps1 suite also acts as the cross-platform harness that executes the sh artifacts in tests. |
| Hook command form | `command = "sh .vibe/hooks/<Name>.sh"` — identical string on every OS | n/a |

Consequences of the rule:

- One hook implementation, no per-OS variants, no runtime detection, no `{{HOOK_RUNTIME}}`
  placeholder: the `hooks.toml` command strings are byte-identical on Windows, Linux and macOS.
- The deny matrices live in exactly one place (the sh hooks), so no per-regex-dialect rule
  duplication (.NET regex vs ERE).
- `vibe-stack-update` mechanics are unchanged: `stack/hooks/*.sh` are class `generic`
  (sha256-tracked, refreshed on update), hook templates are class `template` (project-owned).
- Precedent already in the repo: `stack/skills/idea-refine/scripts/idea-refine.sh` is a
  project-facing bash script shipped to projects today.

## Prerequisites (what is expected of the user)

- **End user of an initialized project:** Mistral Vibe (Desktop or CLI) + git. On Windows,
  **Git for Windows (Git Bash)** is a documented prerequisite — Vibe itself prefers Git Bash
  for its shell tools and only falls back to PowerShell when Git Bash is absent, in which case
  sh hooks cannot run (they fail open with a UI warning). On Linux/macOS, `/bin/sh` is part of
  the OS. `vibe-stack-init` checks `command -v sh` before rendering.
- **Maintainer of the vibe-stack repo:** + `pwsh` 7 (winget/apt/brew; preinstalled on
  GitHub-hosted runners) to run `test/run-tests.ps1`.
- Optional fast path for hook JSON parsing: `jq` (used when present; a POSIX-awk fallback
  is built in, so jq is not required).

## Environments and usage examples

The usage model is identical everywhere: install the meta skill at user level
(`~/.vibe/skills/vibe-stack-init`), open any project in Vibe, run `/vibe-stack-init`.
Afterwards every session auto-loads `AGENTS.md` and runs the hooks; the human commits and
approves PRs.

| Environment | Setup | Init | Hooks fire as | Guard tests |
|---|---|---|---|---|
| Windows (Vibe Desktop or CLI) | Git for Windows installed (default for dev machines) | `vibe` in the project → `/vibe-stack-init`; engine: `sh skills/vibe-stack-init/scripts/render-templates.sh …` via the bash tool (Git Bash) | `sh .vibe/hooks/Guard-Shell-Command.sh` in Git Bash | `sh test/vibe-config.tests.sh` |
| Linux / macOS (Vibe CLI) | none beyond Vibe + git | identical commands | same, in `/bin/sh` (dash-safe) | same |
| WSL2 / dev container / Codespaces / remote SSH | Vibe CLI in the Linux userland; image needs git (+ nothing else) | identical | same, `/bin/sh` | same; also wireable into the project's CI |
| CI for an initialized project | any runner | — | — | `sh test/vibe-config.tests.sh` on ubuntu/windows/macos runners, zero setup |
| CI for the vibe-stack repo itself | hosted runners (pwsh preinstalled; Git Bash on windows) | — | — | `pwsh -NoProfile -File test/run-tests.ps1` (suite internally executes the sh engine/hooks via sh) |

Rendering a throwaway preview of what init would write (works on every OS, from a checkout):

```sh
sh skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot /tmp/vibe-stack-demo \
    -Map skills/vibe-stack-init/references/install-map.json -DryRun   # validate only
sh skills/vibe-stack-init/scripts/render-templates.sh \
    -StackRoot . -ProjectRoot /tmp/vibe-stack-demo \
    -Map skills/vibe-stack-init/references/install-map.json            # real render
```

Smoke-testing a rendered guard hook by hand:

```sh
echo '{"tool_input":{"command":"git push --force origin main"}}' | sh .vibe/hooks/Guard-Shell-Command.sh
# → {"decision":"deny","reason":"force push is not allowed in this project"}
```

## How hooks should be written (per runtime environment)

- **Project hooks: POSIX sh, one variant.** Shebang `#!/bin/sh`; no bashisms (`/bin/sh` is
  dash on Debian/Ubuntu). Invoke as `sh .vibe/hooks/<Name>.sh` in `hooks.toml` — do not rely
  on the exec bit (`core.fileMode=false` on Windows). Scripts are standalone fresh processes
  per event; shared helpers live in `.vibe/hooks/lib.sh` (generic, sourced via
  `. "$(dirname "$0")/lib.sh"`), which provides JSON payload extraction (jq when present,
  POSIX awk otherwise), JSON escaping for output, and ERE matching via `grep -Ei`.
- **Line endings:** the render engine writes `*.sh` targets with LF (a CRLF shebang/interpreter
  line breaks under `/bin/sh`); the repo pins this with `.gitattributes` (`*.sh text eol=lf`).
- **Regexes:** ERE only, case-insensitivity via `grep -i`, word boundaries via
  `[[:<:]]`/`[[:>:]]` (GNU and BSD grep both support these; `\b` does not work on macOS).
- **Repo tooling (this repo): ps1** under `test/`, run with
  `pwsh -NoProfile -File test/run-tests.ps1` after changes under `stack/` (plus
  `pwsh -NoProfile -File test/regenerate-manifest.ps1`).
- **Fail-open contract** is unchanged: hooks answer via exit code + stdout JSON, any failure
  passes through with a UI warning; `strict = true` escalates.
