# Troubleshooting

Known failure modes of vibe-stack and what to do. Scripts and expected behavior are documented in
[runtime-environments.md](runtime-environments.md); usage walkthroughs in
[usage-examples.md](usage-examples.md).

## Hooks seem to do nothing (Windows)

Hooks are bash and run in the same shell as Vibe's `bash` tool — Git Bash on Windows,
bash on Linux/macOS. Without Git for Windows installed, Vibe falls back to PowerShell, the bash
hooks cannot run, and they **fail open with a UI warning**. Fix: install Git for Windows (Git Bash)
and verify `command -v bash` in the same shell Vibe uses. `vibe-stack-init` checks this before
rendering.

## Init aborts with an `"unresolved":[...]` list and writes nothing

Expected behavior: if any `{{PLACEHOLDER}}` cannot be resolved from the `-Values` file, a
template comment default, or `defaults.json`, the engine exits 1 and writes **nothing** (use
`-DryRun` to validate without writing). Fix: answer the interview questions the placeholders
come from, or supply a `values.json` via `-Values`.

## Guard tests report 0 tests in a plain export

Expected: the rendered `test/vibe-config.tests.sh` registers zero tests when `.vibe/` is absent,
so repos exported without the AI config stay green. Not a failure — initialize the project (or
keep the export as-is).

## `vibe-stack-update` skipped files as "locally modified"

By design: class `generic` files are refreshed only when the project copy still matches the hash
recorded in `.vibe/manifest.json`; a locally modified file is skipped and reported, never
overwritten. Class `template` files (AGENTS.md, personas, hooks, …) are project-owned and never
touched. Review the report table, then decide per file.

## Migration notes printed on update

`stack/manifest.json` carries a `migrations` array; every note newer than the project's recorded
`stack.version` is printed by `vibe-stack-update` because the update changes behavior of generic
files. Read the note before continuing; `stack.version` is bumped afterwards.

## A rendered project still contains `{{PLACEHOLDER}}`

Should not happen — the engine aborts otherwise and init self-checks with
`grep -rP '\{\{[A-Z0-9_]+\}\}'`. If you see one, the file was edited after rendering; re-render or
fix the value by hand and re-run the project's guard tests (`bash test/vibe-config.tests.sh`).

## Repo-side: suite fails with `dirname: command not found` (Windows)

Symptom: `pwsh -NoProfile -File test/run-tests.ps1` run from a plain Windows shell (Terminal pwsh
tab, cmd, Start menu) fails ~100 tests, all with `dirname: command not found` (or `mktemp`,
`seq`, …) inside `render-templates.sh` / `analyze-agents-md.sh`. Cause: the suite executes
the bash render engine via Git's `bash.exe` (located by `Find-Bash` in `test/helpers.ps1`),
and the child bash inherits the **caller's** PATH. Git Bash sessions have the MSYS coreutils on
PATH; a plain Windows pwsh typically has only `C:\Program Files\Git\cmd` (git.exe), not
`Git\usr\bin`. Fix: run the suite from Git Bash — `pwsh -NoProfile -File test/run-tests.ps1` — or
prepend Git's bin dirs first:
`$env:PATH = 'C:\Program Files\Git\usr\bin;C:\Program Files\Git\ucrt64\bin;' + $env:PATH`.
Vibe sessions are unaffected: Vibe's shell tool runs in Git Bash, so agent-run suites inherit the
MSYS PATH.

## Repo-side: tests fail after editing `stack/`

Run `pwsh -NoProfile -File test/regenerate-manifest.ps1` to refresh `stack/manifest.json` (idempotent —
no diff when nothing changed), then `pwsh -NoProfile -File test/run-tests.ps1` — on Windows, both
from Git Bash (see the entry above). The suite covers
skill frontmatter, cross-reference integrity, manifest sha256, template rendering (including
"no project-specific content ships from `stack/`") and the no-Cursor-residue rule.

## Repo-side: timing-sensitive tests fail while another suite runs

Run one full suite per machine or worktree at a time. Fixtures use GUID-unique temp paths, so
runs never collide on files, but the signal-handling, process-tree and truncation tests have
timing margins that two concurrent runs exceed under load: they fail with symptoms unrelated
to the change (`exit 143` not observed, a truncated file still complete, a hook timing out).
Re-run on a quiet machine before investigating; the failure is the load, not the diff.
