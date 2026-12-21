---
name: vibe-stack-update
description: Update an initialized project from the current vibe-stack — refreshes only the generic (stack/) files via the manifests and never overwrites template-rendered, project-owned files. Use when vibe-stack itself was updated.
---

# vibe-stack-update

Bring an already-initialized project up to date with the current vibe-stack. Run with the
session's working directory at the **project root**.

## 0. Locate both sides

- Project manifest: `.vibe/manifest.json` in the project root (written by `vibe-stack-init`).
  If it is missing, stop — the project was not initialized with vibe-stack (or is too old);
  re-run `vibe-stack-init` only after the user confirms.
- Stack root: as in `vibe-stack-init` (the directory containing `stack/`, `templates/`,
  `skills/`); read `stack/manifest.json` for the stack name/version and the current sha256
  of every generic stack file (hashes are of LF-normalized bytes — CRLF→LF — per
  docs/adr/ADR-004-lf-eol-pin-and-manifest-hashing.md D2).

## 1. Diff the manifests

For every entry in the project manifest:

- **class `generic`** (byte-identical copies from `stack/`): let `source` be the stack file.
  Hash the stack file as LF-normalized bytes (CRLF→LF, ADR-004 D2) — or run the ADR-004 D4
  refresh first on a stale-CRLF stack checkout, so raw and normalized hashes agree.
  - `sha256(stack file)` (from `stack/manifest.json`, verified against the file on disk)
    equals the entry's recorded `sha256` → up to date, nothing to do.
  - differs → the stack file changed since init. Before copying, compare
    `sha256(project file at entry.path)` with the recorded `sha256`: if they differ, the
    project file was **locally modified** — skip it and report it as "locally modified,
    left untouched". Otherwise copy the stack file over the project file.
- **class `template`** (rendered per project: `AGENTS.md`, `.vibe/agents/`,
  `.vibe/references/`, `.vibe/hooks.toml`, `.vibe/hooks/*.sh` except `Session-Context.sh` and
  `lib.sh`, `test/vibe-config.tests.sh`, `.vibe/manifest.json`): **never overwrite** — these are
  project-owned. Report them as "yours, not updated".

  Note: projects initialized before stack 0.4.0 have `.vibe/hooks/*.ps1` + `pwsh` commands and
  `test/vibe-config.Tests.ps1` — those are template-class too and stay untouched; the 0.4.0
  migration note in `stack/manifest.json` explains the move to sh hooks. Projects initialized
  on 0.4.x have POSIX sh hooks (`sh .vibe/hooks/...`); the 0.5.0 migration note explains the
  move to bash — no deployed projects exist, so no migration path is needed.

Also report stack files that are new (present in `stack/manifest.json` but not in the project
manifest): copy them if their map entry exists in
`skills/vibe-stack-init/references/install-map.json` and the target does not exist yet;
otherwise list them as "new in the stack, review manually".

## 2. Apply

Copy the changed generic files (byte-identical), then refresh the affected entries in
`.vibe/manifest.json`: set `sha256` to the new file's hash and bump `stack.version` to the
current `stack/manifest.json` version.

## 3. Verify

1. Re-run the project's guard tests (`bash test/vibe-config.tests.sh`) — must pass (exit 0).
2. `grep -rE '\{\{[A-Z0-9_]+\}\}' AGENTS.md .vibe` finds nothing.

## 4. Report

Table of what was updated / skipped (locally modified) / project-owned / new-in-stack, plus the
new stack version. Suggest committing the result.

**Migration notes:** `stack/manifest.json` carries a `migrations` array
(`[{ version, note }]`). Print every note whose `version` is newer than the project manifest's
recorded `stack.version` (before this update) — these describe behavior-changing updates of
generic files (e.g. changed skill semantics). Read them to the user before suggesting a
commit.
