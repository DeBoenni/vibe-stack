# How vibe-stack works as an AI assistant system

This document explains vibe-stack itself: what each part of this repository does, what its goal
is, and how the parts connect. It is written so it can be pasted into (or linked from) the
`README.md`. A visual version of the same content lives in
[`ai-system-visualization-i18n.html`](visualization/ai-system-visualization-i18n.html) (open it in a browser;
self-contained, works offline), and the init/update flows below are diagrammed in
[`vibe-stack-init-workflow.html`](visualization/vibe-stack-init-workflow.html) and
[`vibe-stack-update-workflow.html`](visualization/vibe-stack-update-workflow.html). The system it
installs into projects is described in
[`ai-assistant-system.md`](ai-assistant-system.md) and
[`knowledge-layers-convention.md`](knowledge-layers-convention.md).

## The one-paragraph answer

vibe-stack is a **distributable AI assistant stack for Mistral Vibe** (Vibe App + Vibe CLI). It
does not run by itself: a user-level skill (`vibe-stack-init`) renders it into **any project** as
`AGENTS.md` + a project-local `.vibe/` directory + guard tests, adapted to that project via a
short interview and repo analysis. From then on, every Vibe agent session in that project works
with the stack automatically (`AGENTS.md` is auto-loaded, hooks and skills come from `.vibe/`).
A second skill (`vibe-stack-update`) keeps the installed copy current by diffing manifests —
updating only the generic files and never overwriting the project-adapted ones. The whole loop
is guarded by tests on both sides, and the human stays in the loop: nothing reaches a default
branch without a PR and human approval.

Which script language runs where is decided by surface, not OS
([docs/runtime-environments.md](runtime-environments.md)): everything rendered into a project
or run inside a Vibe session (hooks, guard tests, the render engine) is bash, because Vibe
runs hook commands in the same shell as its bash tool (Git Bash on Windows, bash on
Linux/macOS); the repo-internal tooling under `test/` stays PowerShell.

```
Human ──task/goals──▶ Vibe agent session ◀──runs── vibe-stack-init / vibe-stack-update
                        │                              (skills/ in this repo)
                        ▼
              initialized project ── AGENTS.md + .vibe/ + guard tests ──┐
                        │                                            │
                        ▼                                            │
              agent works on the repo (skills, personas, hooks,       │
              knowledge layers) ──▶ PR ──▶ human reviews/approves ─────┘

vibe-stack repo itself ◀── PR + human approval ── proposed stack changes
        ▲
        └── stack/ + templates/ + skills/ + test/ + docs/   (this repository)
```

## The parts of this repository and their goals

| Part | What it is | Goal | Class |
|---|---|---|---|
| `stack/` | The generic, byte-identical-transferable part: 71 process skills (`stack/skills/`), 4 generic reference docs (`session-handoff-template.md`, performance/accessibility/observability checklists), and the universal hooks `Session-Context.sh` + `lib.sh` | One copy of the "how we work" process knowledge that every project gets 1:1; tracked with sha256 in `stack/manifest.json` so `vibe-stack-update` can safely refresh it | **generic** |
| `templates/` | Placeholder templates (`{{NAME}}`): `agents-md.template`, `constraints-md.template`, persona `.md`/`.toml` pairs, 5 workflow references, `hooks.toml` + 6 hook scripts, `vibe-config.tests.sh.template`, `manifest.json.template` | The project-adapted files, rendered per project at init (placeholders instead of hard-coded values); once rendered they are project-owned and **never overwritten** by update | **template** |
| `skills/` | The two meta-skills that operate the stack: `vibe-stack-init` (interview + repo analysis + render + self-check) and `vibe-stack-update` (manifest diff), plus the placeholder engine `vibe-stack-init/scripts/render-templates.sh` and `vibe-stack-init/references/install-map.json` + `defaults.json` | Make the stack initializable in any future project and maintainable afterwards — this is the "meta" layer that works *on* the stack, not in projects | meta |
| `test/` | Dependency-free test runner (`run-tests.ps1`) + tests for skills format, manifest hashes, and template rendering | Guard the stack repo itself: a broken skill/manifest/template fails loudly; `test/regenerate-manifest.ps1` refreshes `stack/manifest.json` after `stack/` edits | guard |
| `docs/` | The documentation: `README.md` (index), `ai-assistant-system.md` (the installed system), `knowledge-layers-convention.md` (five layers + two graph lifetimes), `runtime-environments.md` (script-language rule), `template-spec.md`, this document, plus historical records under `plans/` and `analyses/` | The "why" of the stack — the decision trail, kept in the repo so any agent (or human) can read the rationale | knowledge |
| `references/` | Gitignored local source material: the prior project's export, upstream `agent-skills`, `pstack` | Provenance only — nothing here is shipped into an initialized project | local-only |

## How the parts connect: the init flow (`vibe-stack-init`)

Run in a new project, the init skill turns `stack/` + `templates/` into a working AI setup:

1. **Locate the stack root** — the checkout containing `stack/`, `templates/`, `skills/`;
   verify `stack/manifest.json` exists.
2. **Safety check** — abort if `AGENTS.md`/`.vibe/` already exist unless the user confirms;
   if `.vibe/manifest.json` exists, the project is already initialized → point at
   `vibe-stack-update`.
3. **Interview** (via the `interview-me` skill) — project purpose, run/test commands, default
   branch, commit/merge policy, knowledge map, untrusted inputs, protected dirs (the normalized
   answer feeds the `Guard-File-Write` pre_tool hook, which denies `write_file`/`edit` targets
   inside those dirs by path identity — the primary enforcement — and the
   `Guard-Shell-Audit` hook's log), forbidden commands/patterns, personas to install,
   conventions.
4. **Repo analysis** — fills the rest automatically: project name, layout tree, detected test
   runner/command, default branch, ephemeral dirs.
5. **Build `values.json`** — every `{{PLACEHOLDER}}` must be covered by values, template comment
   defaults, or `defaults.json`.
6. **Render** — `render-templates.sh` follows `install-map.json`:
   - `copy`/`copy-tree` entries (all of `stack/`) are written byte-identical → class `generic`
     (copy-tree stages with one `cp -r`, which copies empty directories and symlinks without
     listing them in the manifest — `stack/` contains neither today, measured 2026-12-21;
     semantics documented in the engine comments, audit finding L-12);
   - `render` entries (`templates/`) get `{{NAME}}` substituted. Resolution order (highest wins):
     `-Values` file → comment defaults in the template (`# default: NAME = value`) →
     `defaults.json`; substitution runs to a fixpoint; if any placeholder remains unresolved
     the engine exits 1 and writes **nothing** (`-DryRun` validates without writing);
   - the project manifest `.vibe/manifest.json` is rendered last (`{{STACK_NAME}}`,
     `{{STACK_VERSION}}`, `{{GENERATED_FILES}}`).
7. **Self-check + report** — no unresolved `{{...}}` may remain; the rendered guard tests
   (`test/vibe-config.tests.sh`) must pass; one hook is smoke-tested by hand. Then report
   what was created and that template-rendered files are project-owned.

Result in the project: `AGENTS.md`, `CONSTRAINTS.md`, `.vibe/skills/` (71 skills, generic),
`.vibe/agents/` (personas), `.vibe/references/`, `.vibe/hooks.toml` + `.vibe/hooks/`,
`.vibe/manifest.json`, and `test/vibe-config.tests.sh` — exactly the entries of
`install-map.json`.

## How the parts connect: the update flow (`vibe-stack-update`)

Run in an already-initialized project, the update skill diffs the two manifests:

- **class `generic`** (byte-identical copies from `stack/`): if the stack's sha256 changed
  *and* the project file still matches the recorded hash → copy the new file over. If the
  project file was **locally modified** → skip it and report "locally modified, left untouched".
- **class `template`** (rendered per project: `AGENTS.md`, `.vibe/agents/`, `.vibe/references/`,
  `.vibe/hooks.toml`, hook scripts, guard tests, `.vibe/manifest.json`) → **never overwritten**;
  reported as "yours, not updated".
- **new in the stack** (in `stack/manifest.json` but not in the project manifest) → copied only
  if the install map targets a path that does not exist yet; otherwise listed as "review manually".
- **migrations** — `stack/manifest.json` carries a `migrations` array; every note newer than the
  project's recorded `stack.version` is printed (behavior-changing updates of generic files).
- **verify** — re-run the project's guard tests and assert no `{{...}}` remains, then report a
  table of updated / skipped / project-owned / new files and bump `stack.version`.

## What the installed system does at runtime (in the project)

Once initialized, every Vibe session in the project is an AI assistant session running on the
stack (details: [`ai-assistant-system.md`](ai-assistant-system.md)):

- **Session start:** `AGENTS.md` is auto-loaded by Vibe; the `Session-Context` hook injects
  branch + `git status`.
- **Per task:** the agent follows the load order in `.vibe/references/ai-workflow.md` over the
  five knowledge layers ([`knowledge-layers-convention.md`](knowledge-layers-convention.md)):
  rules → decision docs (ADRs/specs/plans/analyses, indexed by the curated graph) → source + tests
  → known-failure analyses first when debugging → compact per `context-engineering`.
- **Skills** (`.vibe/skills/`) are loaded on demand by name — TDD, spec-driven, planning,
  security, git workflow, etc.
- **Personas** (`.vibe/agents/*.md` + `*.toml`) are spawned by config name as subagents for
  judgment work — six personas: code-reviewer, security-auditor, comment-hunter and interrogator
  are report-only; test-engineer and delegate-worker may write (see [personas.md](personas.md));
  the spawn contract (task + expected report, minimum 40 characters) is AGENTS.md prose;
  rationale in `.vibe/references/delegation-workflow.md`.
- **Hooks** (`.vibe/hooks.toml` + `.vibe/hooks/*.sh`) run as fresh processes per event:
  JSON payload on stdin, exit code + stdout answer, fail-open on error — but tool-boundary
  violations (force push, forbidden commands, forbidden staged files, push to the default branch)
  are denied outright. The `guard-git-commit-push` hook enforces the chosen commit policy.
- **Guard tests** (`test/vibe-config.tests.sh` in the project) enforce that persona↔TOML,
  hook↔script and AGENTS.md knowledge-map paths stay consistent — Vibe only warns on a broken
  config, so the tests make it fail loudly. They register zero tests when `.vibe/` is absent,
  so plain exports stay green.
- **Human in the loop:** PR + human approval per the Definition of Done is the only path to the
  default branch; session handoffs live only in the session scratchpad, never committed.

## Goals, summarized

1. **Initializable anywhere** — one skill turns any project into a Vibe-ready AI-assisted
   project (interview + analysis + placeholders instead of hard-coded values).
2. **Maintainable** — manifest-diff updates refresh generic files, never clobber project-owned
   template output, and print migration notes for behavior changes.
3. **Guarded, not trusted** — fail-open hooks plus guard tests on both sides (this repo's
   `test/`, the project's `vibe-config.tests.sh`) make a broken setup fail loudly.
4. **Human in the loop** — rules load automatically, but approval of specs, merges and stack
   changes stays with the human.

## Sources

- `ai-assistant-system.md` — the five layers and four building blocks of `.vibe/`
- `knowledge-layers-convention.md` — the five knowledge layers + two graph lifetimes
- `runtime-environments.md` — where vibe-stack runs and the script-language rule (ADR-001)
- `template-spec.md` — the placeholder engine and template quality criteria
- `plans/pstack-adoption/adoption-map.md` — which upstream files went where, and in which mode (historical)
- `skills/vibe-stack-init/SKILL.md`, `skills/vibe-stack-update/SKILL.md` — the meta skills
- `skills/vibe-stack-init/references/install-map.json` — the canonical init target list
- `stack/manifest.json` — hashes, classes and migrations of the generic part
