# ADR-001: Runtime environments and script language

**Status:** Accepted (2026-12-20)

**Living document:** [docs/runtime-environments.md](../runtime-environments.md) — this ADR records
the decision; that file holds the operational detail (tables, examples, hook-writing rules).

## Context

Original questions (recorded in the resolved TODO `vibe-stack_runtime-env.md`):

- Currently the stack uses ps1 files for tests and as a safeguard — which language should what use?
- What is expected of the user, to use vibe-stack?
- How should hooks be written, depending on the runtime environment?
- Does it only have to be Windows, or is Linux supported?

## Decision

vibe-stack is **not Windows-only**. A script belongs to the **project surface** if it is executed
inside a Vibe session in an initialized project, or rendered/copied into one — those scripts are
**POSIX sh** (`sh`, dash-safe, no bashisms), because Vibe runs hook commands in the same shell as
its `bash` tool: Git Bash on native Windows (when installed), `/bin/sh` on Linux/macOS. Everything
else — the tooling that develops vibe-stack itself (`test/*.ps1`) — belongs to the **repo surface**
and stays **PowerShell 7** (`pwsh`, preinstalled on all GitHub-hosted runners).

Consequences (full list in the living document):

- One hook implementation, no per-OS variants; `hooks.toml` command strings are byte-identical on
  Windows, Linux and macOS (`sh .vibe/hooks/<Name>.sh`).
- Deny matrices live in exactly one place (the sh hooks) — no per-regex-dialect duplication.
- On Windows, **Git for Windows (Git Bash)** is a documented prerequisite; without it, sh hooks
  cannot run and fail open with a UI warning. On Linux/macOS, `/bin/sh` is part of the OS.
- `*.sh` files are written with LF line endings (pinned via `.gitattributes`), regexes are ERE only.
- `jq` is optional for hook JSON parsing (POSIX-awk fallback built in).

## Alternatives considered

- Keeping PowerShell everywhere: rejected — the project surface must run wherever Vibe runs, and
  `/bin/sh` is the only shell guaranteed on all of them; PowerShell would be an extra install on
  Linux/macOS.
- Per-OS hook variants or a `{{HOOK_RUNTIME}}` placeholder: rejected — doubles the deny-matrix
  maintenance and the regex dialects (.NET vs ERE) for no benefit.
