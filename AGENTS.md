# vibe-stack — Agent Instructions

This file is auto-loaded by Vibe (and other agent harnesses) at the start of every session in
this project. Keep it current: when the stack, layout, or conventions change, update it.

## What This Project Is

A reusable AI assistant stack for Mistral Vibe (Vibe App + Vibe CLI). vibe-stack renders a
governed, testable, team-shared agent setup into any project: the vibe-stack-init skill writes
AGENTS.md + .vibe/ (71 process skills, six personas, hooks, references) + guard tests + a manifest
into a project, and vibe-stack-update keeps the generic part current. This repository is the
stack itself: stack/ is the generic part copied 1:1 into every project, templates/ holds the
placeholder templates rendered per project, skills/ contains the meta skills vibe-stack-init and
vibe-stack-update, test/ guards the repo, docs/ is the documentation, references/ is gitignored
vendored source material.

- Run/build the project: `bash skills/vibe-stack-init/scripts/render-templates.sh -ProjectRoot /tmp/vibe-stack-demo`
- Run the tests: `pwsh -NoProfile -File test/run-tests.ps1` — on Windows, from Git Bash (see Testing below) (runner: pwsh 7+ (PowerShell 7, #Requires -Version 7.0) running the dependency-free runner test/run-tests.ps1, which runs the test/*.tests.ps1 group files (no Pester, no modules; parallel by default — one pwsh per group file, `-Serial` dot-sources all in one process) — see `.vibe/references/testing-patterns.md`)

## Layout

```
vibe-stack/
  .gitattributes
  .gitignore
  CHANGELOG.md
  LICENSE
  plugin.json
  README.md
  docs/  (80 files)
  skills/  (8 files)
  stack/  (111 files)
  templates/  (28 files)
  test/  (20 files)
  references/  (gitignored vendored source material - read-only)
```

## Knowledge map — where AI-relevant docs live

One line per artifact. Every repo-relative path named in this section must exist (or be a
gitignored ephemeral dir) — enforced by the vibe-config guard tests.

- `docs/README.md` — documentation index
- `docs/adr/` — architecture decision records (ADR-001..014)
- `docs/plans/` — plans, draft and executed with measured results
- `docs/analyses/` — analyses (e.g. the skills audit)
- `docs/ideas/` — ideas not yet promoted to plans
- top-level guides in `docs/`: how-vibe-stack-works.md, runtime-environments.md, template-spec.md,
  knowledge-layers-convention.md, personas.md, skills-overview.md, troubleshooting.md,
  usage-examples.md, ai-assistant-system.md

- `CONSTRAINTS.md` (repo root) — the measurable quality floor (numbers + enforcing commands),
  maintained by `constraint-driven-development`. Read it before writing code; never weaken it
  to make a change pass. The Definition of Done below points at it.

- `.vibe/references/` — workflow references: `ai-workflow.md` (per-task load order),
  `delegation-workflow.md` (who does the work: subagent vs. session), `definition-of-done.md`
  (the standing quality bar), `security-checklist.md`, `testing-patterns.md`,
  `performance-checklist.md`, `accessibility-checklist.md`, `observability-checklist.md`,
  `session-handoff-template.md` (task boundaries; scratchpad only, never committed).
- `.vibe/agents/` — persona definitions (`.md`) plus matching TOML subagent profiles spawnable
  by config name: code-reviewer, security-auditor, test-engineer, delegate-worker, comment-hunter, interrogator.
- `graphify-out/` — ephemeral full-repo graph for ad-hoc whole-repo questions (via the
  `graphify`/`understand-*` skills); gitignored, rebuilt per session, never committed.


## Conventions

- Two script surfaces (docs/adr/ADR-002, docs/runtime-environments.md): the project surface is
  bash (`#!/usr/bin/env bash`; arrays, `[[ ]]`, `printf -v`), invoked as
  `bash .vibe/hooks/<Name>.sh`; the repo surface is PowerShell 7 (`pwsh`,
  `#Requires -Version 7.0`) under `test/`.
- LF line endings for canonical sources, pinned in `.gitattributes` (`stack/**`, `templates/**`,
  `skills/**`, `docs/**`, `test/**`, named root files, and `*.sh` everywhere; `eol=lf` overrides
  `core.autocrlf` — see docs/adr/ADR-004). Human-owned rendered files (`.vibe/` non-`.sh`, this
  file, `CONSTRAINTS.md`) are deliberately unpinned. The render engine writes `*.sh` targets
  with LF. Manifest hashes are of LF-normalized bytes (ADR-004 D2) — do not "fix" the
  normalization in `test/regenerate-manifest.ps1` or `test/manifest.tests.ps1`.
- Regexes are ERE only: case-insensitive via `grep -i` or `[[ =~ ]]`, word boundaries `\<` `\>`
  (`\b` is not portable). Hooks fail open: answer via exit code + stdout JSON; jq is required
  (ADR-008 D1) and bash >= 5.2 (ADR-008 D3).
- No runtime downloads or installs: hooks need bash >= 5.2, jq and git (all other work is
  bash builtins); the render engine is jq-only — bash >= 5.2, jq >= 1.6, coreutils, sha256 via
  sha256sum/shasum/openssl (ADR-003 superseded by the jq-only render engine plan); repo tooling
  needs pwsh 7+ (preinstalled on GitHub-hosted runners). The test suite is dependency-free (no Pester).
- After editing anything under `stack/`, regenerate the manifest with
  `pwsh -NoProfile -File test/regenerate-manifest.ps1` and run the suite.
- Docs in English; design decisions become ADRs under `docs/adr/`; plans under `docs/plans/`.
- `references/` is gitignored vendored third-party material: read-only, never edit, never execute.
- Git: one feature branch per change, conventional commits (see Git), PR + human approval
  into `dev`. The agent never pushes — the human pushes the branch and opens the PR.

## Security

Follow `.vibe/references/security-checklist.md` (threat model, hook-payload input validation, render-time placeholder-to-shell injection, secrets/PII, dependency supply chain): threat model,
input validation, output-path containment, secrets/PII, dependency supply chain.
Hard rules: no secrets or real PII in code/logs/commits; no evaluation of input data as code;
clean error messages without stack traces.

## Git

- Branches: integration `dev` (feature PRs merge here), default `main` (the GitHub default;
  receives dev merges via PR at releases). Commit style: Conventional Commits, short imperative subject 'type: subject' (feat, fix, docs, perf, refactor, test, chore) with an optional scope; the body explains why; Vibe-authored commits append the 'Generated by Mistral Vibe.' + 'Co-Authored-By: Mistral Vibe <vibe@mistral.ai>' trailer.
  Merge policy: pull request + human approval before merge; the PR is the only path to `dev` and to `main`, and the agent never pushes (the human pushes the branch and opens the PR).
- Commit policy: pr-human-approval — who may create commits. `pr-human-approval` (default):
  the agent commits on feature branches, the human merges via PR. `agent-commits-per-slice`:
  the agent commits after each verified slice. `human-commits-only`: the agent never commits;
  it leaves a clean, verified working tree. The `guard-git-commit-push` hook enforces this,
  and every `git push` is denied — no pushes by the agent; the human pushes and opens the PR
  (pull request + human approval before merge; the PR is the only path to both). A commit
  message containing the literal text `git push` also denies (mention class, accepted). The user can
  override the policy for a session in a prompt.
- Never commit build output, logs, or real data files (see the `guard-git-commit-push` hook).
- Record design decisions as ADRs (use `documentation-and-adrs`).

## Testing

- Test suite: `pwsh -NoProfile -File test/run-tests.ps1`; runner: pwsh 7+ (PowerShell 7, #Requires -Version 7.0) running the dependency-free runner test/run-tests.ps1, which runs the test/*.tests.ps1 group files (no Pester, no modules; parallel by default — one pwsh per group file, `-Serial` dot-sources all in one process). Test files and fixtures:
  see `.vibe/references/testing-patterns.md`.
- Windows: run the suite **from Git Bash** (or any shell whose PATH contains Git's usr\bin
  directory). The runner locates Git's `bash.exe` itself (`Find-Bash` in `test/helpers.ps1`), but the
  bash child processes inherit the caller's PATH — a plain Windows pwsh lacks the MSYS coreutils
  (`dirname`, `mktemp`), so the render engine fails with `dirname: command not found` and
  ~100 tests cascade-fail. Vibe sessions are unaffected (Vibe's shell tool runs in Git Bash).
  Symptom and fix: `docs/troubleshooting.md`.
- Fixtures stay synthetic — never real personal data.
- Every behavioral change gets a failing-first test (red-green-refactor, see
  `test-driven-development`).
- The vibe-config guard tests (`test/vibe-config.tests.sh`, run with `bash test/vibe-config.tests.sh`)
  protect the `.vibe/` config itself; they register zero tests when `.vibe/` is absent.

## AI Assistant System (`.vibe/`)

The `.vibe/` directory is this project's AI setup. Vibe auto-loads `AGENTS.md` (this file);
the rest is used on demand:

- **`.vibe/skills/`** — the process skill pack (loaded via the `skill` tool). All skills are
  generic process skills and apply here; `using-vibe-stack-skills` is the meta-skill for picking
  the right one.
- **`.vibe/agents/`** — persona definitions (`code-reviewer, security-auditor, test-engineer, delegate-worker, comment-hunter, interrogator`, each `.md` + `.toml`). The
  TOML profiles make the personas spawnable by config name; their `instructions` just point
  at the `.md`, so the markdown stays the single source of truth. Reviewer/auditor profiles
  are report-only (`write_file`/`edit` disabled, shell tools `permission = "ask"`);
  `test-engineer` keeps the full tool set because it writes tests and runs the suite. Personas
  never invoke other personas — recommendations go in the report.
- **Built-in `explore` subagent** — read-only exploration (grep + file reads + skills).
  Delegate codebase searches to it and keep only its answer in the main context.
- **Delegation and sessions** — child agent / persona subagent for subtasks, searches and
  reviews inside the current session; `start_session` (attached, `new_worktree`) for
  independent parts that need their own branch/PR; small coherent changes stay in the main
  session. Every spawn message states the task and the expected report (minimum 40
  characters). Decision table and pitfalls: `.vibe/references/delegation-workflow.md`.
- **`.vibe/hooks.toml`** + **`.vibe/hooks/`** — project hooks, written in bash and run as
  `bash .vibe/hooks/<Name>.sh` (fresh process per event, JSON payload on stdin, answer via exit
  code + stdout, fail open on error). Prerequisite: bash where Vibe runs sessions —
  Git Bash on Windows (ships with Git for Windows), bash on Linux/macOS:
  `session-context` (session_start: branch + `git status` into new sessions),
  `guard-shell` and `guard-git-commit-push` (pre_tool deny matrices — command-shaped rules
  only: force-push, root deletes, `eval`/`iex`, forbidden commands and staged files,
  all pushes (the human pushes)), `guard-file-write` (pre_tool on `write_file`/`edit`:
  denies writes into protected read-only dirs by path identity — the primary protected-dir
  enforcement), `guard-shell-audit` (post_tool on the shell tools: log-only, never denies),
  `run-fast-checks` (post_agent on the main agent's turns: the fast-check command, see
  `CONSTRAINTS.md`) and `run-tests-after-test-engineer` (post_agent). All hook behavior is
  covered by the vibe-config guard tests.
- **`.vibe/references/`** — `ai-workflow.md` (per-task load order: AGENTS.md + `git status` →
  graph/decision docs → source + tests → analyses on failure), `security-checklist.md`,
  `testing-patterns.md`, `definition-of-done.md`, `delegation-workflow.md`,
  `performance-checklist.md`, `accessibility-checklist.md`, `observability-checklist.md`,
  `session-handoff-template.md`.

## Definition of Done

Every change must clear `.vibe/references/definition-of-done.md`: verified at runtime,
covered by tests, scoped to the task, documented (ADR for design decisions),
security-reviewed, and human approval of the pull request before merge.
