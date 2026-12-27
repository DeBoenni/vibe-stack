---
name: vibe-stack-init
description: Initialize the vibe-stack AI assistant system in a project — AGENTS.md, .vibe/ (skills, personas, references, hooks), guard tests and manifest — via a short interview plus repo analysis. Use when a new or existing project should adopt the stack.
---

# vibe-stack-init

Initialize the vibe-stack in the current project. Run this skill with the session's working
directory at the **project root**.

## 0. Locate the stack root + check prerequisites

The stack root is the vibe-stack checkout/plugin root containing `stack/`, `templates/`,
`skills/`. The engine `skills/vibe-stack-init/scripts/render-templates.sh` finds it by itself:
explicit `-StackRoot`, else the `VIBE_STACK_ROOT` environment variable, else the nearest
ancestor directory of the script that contains `stack/manifest.json` — so it works unchanged
from a plain clone and from a user-level plugin install (`~/.vibe/plugins/vibe-stack`, see the
repo README). Resolve the root the same way here and verify `stack/manifest.json` exists; if
not, stop and tell the user the stack is broken (the vibe-stack test suite regenerates the
manifest). Do not copy this skill alone into `~/.vibe/skills/`: without its sibling `stack/`
+ `templates/` it cannot render.

Prerequisites (the project surface is bash >= 5.2 — see `docs/runtime-environments.md` and
`docs/adr/ADR-008-jq-required-bash-floor.md`): run the prerequisite gate and stop with its
message when it exits non-zero:

```bash
bash <stack root>/skills/vibe-stack-init/scripts/check-prerequisites.sh
```

It checks the bash version (aborts below 5.2), that git is on PATH, and that jq is on PATH
(aborts with the per-OS install commands — hook JSON parsing is jq-only). On Windows that
means Git for Windows (Git Bash) — Vibe runs hook commands in the same shell as its bash
tool, so Git Bash is a documented prerequisite there; on Linux/macOS bash is built in.

## 1. Safety check + adopt mode

- If `.vibe/manifest.json` exists, the project is already initialized — point to
  `vibe-stack-update` instead and stop.
- The project should be a git repo (`git rev-parse --is-inside-work-tree`); if not, `git init`
  first (ask the user).
- If neither `AGENTS.md` nor `.vibe/` exists: fresh init — go to step 2.
- **Adopt case** (an `AGENTS.md` and/or `.vibe/` exist, but no `.vibe/manifest.json`):
  1. **Analyze the existing `AGENTS.md`** (if present):
     `bash <stack root>/skills/vibe-stack-init/scripts/analyze-agents-md.sh AGENTS.md <project root>`
     Show the user the report as a table: for every stack-required item — present (with line
     evidence) / missing (the interview will ask) / auto-derived (git, directory name).
     For `FAST_CHECK_COMMAND` the analyzer prefers lint/typecheck/floor-guard candidates and
     reports the item missing with a rejection note when every candidate looks like the full
     test suite (the hook contract requires seconds) — the interview then asks.
  2. Ask ONE batched decision (nothing is written before it):
     - **Preview, then decide (recommended):** run the interview now with values pre-filled from
       the AGENTS.md analysis, then `-DryRun` — its JSON lists every target file with sha256
       plus a `kept` count — and only then choose rewrite or extend.
     - **Extend (adopt):** render with `-Adopt`. The existing `AGENTS.md` stays byte-identical
       and is recorded in `.vibe/manifest.json` (class `template`, so `vibe-stack-update` never
       overwrites it); the rendered template is additionally written to
       `.vibe/references/agents-md.stack-rendered.md` as a merge reference — copy the stack
       sections from there into your `AGENTS.md`. `.vibe/` itself is still replaced (with
       `-Force`, after the user confirms).
     - **Rewrite:** plain render with `-Force` — `AGENTS.md` is replaced by the rendered template
       (recoverable via `git show HEAD:AGENTS.md`; merge leftover hand-written sections back
       afterwards). The render engine enforces this too: without `-Force` it exits 1 when
       `AGENTS.md` or `.vibe/` exist — pass `-Force` only on explicit user confirmation.
     - **Abort:** nothing is written.
  3. Continue with the interview (step 2) pre-filled from the analysis, render (step 5) with
     `-Adopt` for extend or plain for rewrite, self-check (step 6), report (step 7) including
     the analysis table and whether `AGENTS.md` was kept or rewritten.

## 2. Interview (use the `interview-me` skill)

Ask the user (batch the questions, propose defaults from repo analysis where possible):

1. What is the project, in one paragraph? (`PROJECT_PURPOSE`)
2. Main run/build command? (`RUN_COMMAND`)
3. Test runner and test-suite command? (`TEST_RUNNER`, `TEST_COMMAND`) — propose the detected one.
   `TEST_COMMAND` is rendered into a single-quoted bash assignment in the hooks, so it must not
   contain single quotes.
4. Default branch? (`DEFAULT_BRANCH` — detect via `git symbolic-ref refs/heads/HEAD` or `git branch --show-current`)
5. Commit style, merge policy, and commit policy? (`COMMIT_STYLE`, `MERGE_POLICY`, `COMMIT_POLICY` — pr-human-approval / agent-commits-per-slice / human-commits-only; the guard hook enforces it)
6. Which knowledge docs exist / should exist? (`KNOWLEDGE_MAP` — detect `docs/adr/`, `docs/specs/`, `docs/plans/`, `docs/analyses/`, `docs/ideas/`, `docs/intent/`, `docs/runbooks/`, `docs/graphs/`)
7. What enters the project as untrusted input? (`UNTRUSTED_INPUTS`)
8. Protected read-only dirs? (`READONLY_DIR_LIST`, e.g. `lib/, vendor/` — comma-separated;
   trailing slashes are stripped by the rendered hook. The list feeds the `Guard-File-Write`
   pre_tool hook, which denies write_file/edit calls into these dirs by path identity)
9. Extra forbidden commands and forbidden staged-file patterns? (`FORBIDDEN_COMMAND_RULES` —
   one rule per line as `<ERE pattern><TAB><reason>`; `FORBIDDEN_PATTERN_LIST` — a single line:
   one ERE, or comma-separated patterns (the rendered hook splits commas into one ERE per line);
   must not contain newlines)
10. Fixture dirs exempt from data-file commit rules? (`FIXTURE_DIR_LIST` — comma-separated paths,
    e.g. `test/`)
10b. Fast-check command for the once-per-turn hook? (`FAST_CHECK_COMMAND` — default stub until
    set; e.g. lint + typecheck + floor-guard against the default branch; must not contain
    single quotes — it is rendered into a single-quoted bash assignment). **Seconds budget:**
    the `run-fast-checks` hook fires once per main-agent turn (`post_agent` match `main`) and
    its header contract requires the command to complete in **seconds** — never the full test
    suite (a full suite takes minutes and would lengthen every session; the watchdog kills the
    command at `FAST_CHECK_TIMEOUT_SECONDS`, default 120). A hard failure returns as a deny,
    which post_agent injects as a retry message so the agent fixes its own output;
    infrastructure problems warn only. Prefer the per-edit trigger instead? Comment out the
    post_agent entry in the rendered `hooks.toml` and uncomment the `post_tool` alternative
    block there — the same script then applies a payload path filter and a 60s debounce)
11. Which personas to install? (`PERSONA_NAMES` — default all six: code-reviewer, security-auditor, test-engineer, delegate-worker, comment-hunter, interrogator. The choice is recorded in the rendered files and project manifest, so `vibe-stack-update` never re-adds an opted-out persona)
12. Language/conventions notes for `CONVENTIONS` (path rules, error handling, doc languages)

## 3. Repo analysis (fill the rest automatically)

- `PROJECT_NAME`: directory name of the project root.
- `LAYOUT`: file tree of the project root (exclude `.git/`, `node_modules/`, build output,
  gitignored paths — use `git ls-files` when in a repo).
- `TEST_RUNNER` / `TEST_COMMAND`: detect from the repo — `package.json` scripts (`npm test`),
  `*.csproj` (`dotnet test`), `pyproject.toml`/`requirements.txt` (`pytest`),
  `go.mod` (`go test ./...`), `Makefile` (`make test`), PowerShell `*.Tests.ps1` (Pester —
  detect the pinned version from existing files, run in a fresh `pwsh -NoProfile -Command`).
- `TEST_DIR`, `FIXTURE_DIR_LIST`: detect from the detected runner's conventions (`test/`, `tests/`, `__tests__/`).
- `DEFAULT_BRANCH`: git as above (default `main`).
- `EPHEMERAL_DIRS`: ephemeral gitignored dirs that may be named in AGENTS.md (default `graphify-out/`).
- `CURATED_GRAPH_DIR`, `ANALYSES_DIR`: `docs/graphs/` and `docs/analyses/` if present.
- `KNOWLEDGE_MAP` also covers `docs/ideas/`, `docs/intent/`, `docs/runbooks/` when present.

## 4. Build values.json

Write the interview + analysis answers to a temp `values.json` (flat `{{NAME}}: value` map).
Every `{{PLACEHOLDER}}` used in `templates/` must be covered by values.json, the template
comment defaults, or `references/defaults.json` — the engine aborts otherwise and lists the
missing names; fix and re-run.

The engine validates values.json entries at render time (ADR-005): values that land in shell,
TOML or JSON contexts must be metacharacter-free or enum/number shaped (e.g. `DEFAULT_BRANCH`
is a refname charset, `COMMIT_POLICY` an enum), no value may contain `{{` or `}}`, and
free-form commands (`TEST_COMMAND`, `FAST_CHECK_COMMAND`) may contain quotes — they are
escaped losslessly at substitution. Stack-authored TOML config lines (`PERSONA_SCOPE`,
`TOOL_PERMISSIONS`, `ACTIVE_MODEL_LINE`) must not be set via values.json. If the render aborts
with `invalid value for <NAME>`, adjust that value and re-run.

## 5. Render

```
bash <stack root>/skills/vibe-stack-init/scripts/render-templates.sh `
    -ProjectRoot <project root> -Values <temp values.json>
```

(`-StackRoot` and `-Map` auto-resolve from the script's own location; pass them only to
override. Add `-Adopt` when extending an existing `AGENTS.md`; add `-Force` when `.vibe/`
already exists and the user confirmed the overwrite.)

(The engine is bash and runs in the session's shell — Git Bash on Windows, bash on
Linux/macOS.) This writes `AGENTS.md`, `.vibe/` (skills copied byte-identical from
`stack/skills/`, personas/references/hooks rendered from `templates/`, `Session-Context.sh`,
`lib.sh` and `session-handoff-template.md` copied from `stack/`), `test/vibe-config.tests.sh`,
and `.vibe/manifest.json`. On exit 1 (unresolved placeholders, broken rendered shell, or an
already-initialized project without `-Force`) nothing was written — fix the values/flags and
re-run. Use `-DryRun` first if unsure.

## 6. Self-check

1. No unresolved placeholders: `grep -rE '{{[A-Z0-9_]+}}' AGENTS.md .vibe` must find nothing.
2. Run the project's guard tests: `bash test/vibe-config.tests.sh` — must pass (exit 0). This
   validates persona↔TOML, hooks.toml↔scripts, AGENTS.md knowledge-map paths, and the hook
   deny/allow payloads. Wire it into the project's own test suite (`TEST_COMMAND`) too.
3. Smoke one hook by hand: pipe `{"tool_input":{"command":"git push --force origin main"}}`
   into `bash .vibe/hooks/Guard-Shell-Command.sh` and confirm `{"decision":"deny",...}`.
4. Gitignore the runtime audit log: the `guard-shell-audit` hook appends one line per
   protected-dir mention to `.vibe/guard-audit.log`, and the stack ships no `.gitignore`
   template — add `.vibe/guard-audit.log` (or `*.log`) to the project's `.gitignore` so the
   log never reaches a commit.

## 7. Report

Summarize what was created (counts from the engine's JSON summary, incl. `kept`), the chosen
personas, the detected test command, and next steps: review the rendered `AGENTS.md`, commit,
and trust the project folder in Vibe so `.vibe/` loads. In an adopt run, also show the
step-1 analysis table and state whether `AGENTS.md` was kept (adopt) or rewritten — and, if
kept, point at `.vibe/references/agents-md.stack-rendered.md` as the merge reference. Remind:
template-rendered files are project-owned — `vibe-stack-update` will never overwrite them. On
an overwrite (`-Force`), the renderer does not delete stale files: afterwards remove files that
were in the old `.vibe/`/`AGENTS.md` but are not in the new `.vibe/manifest.json` (they show up
in `git status`).
