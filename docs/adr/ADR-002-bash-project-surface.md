# ADR-002: Bash as the project-surface script language

**Status:** Accepted (2026-12-21)

**Supersedes:** the language choice of [ADR-001](ADR-001-runtime-environments-and-script-language.md)
(POSIX sh for the project surface). The two-surface classification rule and the repo-surface
PowerShell 7 choice are unchanged.

**Living document:** [docs/runtime-environments.md](../runtime-environments.md) — this ADR records
the decision; that file holds the operational detail (tables, examples, hook-writing rules).

## Context

ADR-001 chose POSIX sh (`sh`, dash-safe, no bashisms) for the project surface as an insurance
premium for minimal environments: slim containers, bash-less images, macOS bash 3.2. The target
platforms for vibe-stack — Windows with Git for Windows, Debian, Ubuntu, Fedora, Vibe CLI or
Desktop — all ship bash at zero extra install cost (Git Bash includes it; all three distros
include it). The minimal environments the POSIX rule insured against are out of scope.

Maintainability also favors bash: arrays, `[[ ]]`, and cleaner string handling remove the
awkward POSIX-awk constructions (notably in `stack/hooks/lib.sh`).

## Decision

The project surface switches from POSIX sh to **bash**:

- **D1 — Shebang:** `#!/usr/bin/env bash` on every project-surface script. Normalizes the
  existing `#!/bin/bash` precedent in `stack/skills/idea-refine/scripts/idea-refine.sh`.
- **D2 — Invocation:** `command = "bash .vibe/hooks/<Name>.sh"` in `hooks.toml`; every prose
  and instruction reference changes `sh <script>` → `bash <script>`.
- **D3 — Scope:** switch *and* modernize in the same pass — bash-idiomatic internals
  (arrays, `[[ ]]`, `printf -v`) in `lib.sh`, hook templates, and the guard tests, not just
  re-shebang'd POSIX code.
- **D4 — Migration:** none. No project with a running vibe-stack exists, so there is no
  installed base whose project-owned `hooks.toml` could strand on `sh .vibe/...`.
  Consequently **no major version bump**: ship as **minor 0.4.0 → 0.5.0**.
- **D5 — Unchanged invariants:** LF line endings for `*.sh` (pinned via `.gitattributes`),
  ERE-only regexes, the fail-open hook contract (exit code + stdout JSON), jq-optional JSON
  parsing **(superseded by [ADR-008](ADR-008-jq-required-bash-floor.md): jq is now a required
  prerequisite, 2026-12-22)**, and PowerShell 7 (`pwsh`) for all repo-surface tooling
  (`test/*.ps1`).

## Alternatives considered

- **Keeping POSIX sh (ADR-001 status quo):** rejected — the insurance premium buys coverage for
  environments (slim containers, bash-less images, macOS bash 3.2) that are out of scope, at the
  cost of awkward awk constructions and no arrays.
- **PowerShell for the project surface:** rejected — extra install on every Linux machine and
  the Windows PowerShell 5.1 / pwsh 7 dialect split. PowerShell stays for repo-surface tooling,
  where `pwsh` is preinstalled on GitHub-hosted runners.
- **Per-OS script variants or a `{{HOOK_RUNTIME}}` placeholder:** rejected — doubles the
  deny-matrix maintenance and the regex dialects (.NET vs ERE) for no benefit. Bash is present
  on every target platform.

## Accepted trades

- macOS ships bash 3.2 (out of scope per targets).
- Slim containers may lack bash (documented as a prerequisite; `vibe-stack-init` checks
  `command -v bash` before rendering).
- Anyone hand-running a new script with `sh script.sh` on Ubuntu gets dash — the docs say
  `bash` everywhere (grep-audited).
- Hook JSON parsing requires **jq** and **bash >= 5.2** ([ADR-008](ADR-008-jq-required-bash-floor.md),
  2026-12-22) — stricter on hook dependencies than every surveyed agent; accepted, carried by
  the H-2 evidence (the awk fallback silently bypassed every deny rule on jq-absent machines).

## Consequences

- One hook implementation, no per-OS variants; `hooks.toml` command strings are byte-identical
  on Windows, Linux and macOS (`bash .vibe/hooks/<Name>.sh`).
- Deny matrices live in exactly one place (the bash hooks) — no per-regex-dialect duplication.
- On Windows, **Git for Windows (Git Bash)** remains a documented prerequisite; without it,
  bash hooks cannot run and fail open with a UI warning. On Linux/macOS, bash is part of the OS
  (macOS ships bash 3.2, which is out of scope).
- `*.sh` files are written with LF line endings (pinned via `.gitattributes`), regexes are ERE only.
- `jq` is optional for hook JSON parsing (bash-builtin/awk fallback built in) — **superseded by
  [ADR-008](ADR-008-jq-required-bash-floor.md) (2026-12-22): jq is required; the awk fallback is
  deleted; a runtime without jq warns once and fails open.**
- `lib.sh` is modernized with bash arrays, `[[ ]]`, and `printf -v` (D3).
