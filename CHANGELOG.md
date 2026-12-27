# Changelog

Repo-level releases of vibe-stack. **For initialized projects** the changelog is the `migrations`
array in `stack/manifest.json`: `vibe-stack-update` prints every note newer than the project's
recorded `stack.version`.

## Unreleased

## 1.0.0 — first public release

- First public release of vibe-stack. No functional changes since 0.7.0 — this release prepares
  the public repository: `SECURITY.md`, the CI workflow (`.github/workflows/ci.yml`), the
  release-package workflow (`.github/workflows/release.yml`) attaching the minimal plugin zip to
  each tag (`docs/release-package.md`), and docs congruence fixes (the curated graph
  `docs/graphs/` is marked optional — it is not present in this repo).
- Prior-project references generalized to "a prior private project" across the working tree
  (go-public Gate 3). The project-specific-content guard test and its gitignored
  `test/.banned-terms.txt` list were removed (owner decision 2026-12-27, go-public plan
  decision 9); template-spec criterion 4 is now a manual review criterion.

## 0.7.0 — jq-only render engine + hook-based protected-dir enforcement

- Hook-based protected-dir enforcement, guard-shell reshape, and once-per-turn fast checks
  (`docs/plans/guard-shell-protection/plan.md`, ADR-011…ADR-014). **New hooks:**
  `Guard-File-Write` (pre_tool on `write_file`/`edit` — the PRIMARY protected-dir enforcement,
  deciding by path identity from `tool_input.file_path` with builtin-only normalization,
  fail toward ALLOW on un-normalizable input; denies under every approval policy, unlike
  config denylists which the local runtime skips under auto-approve) and `Guard-Shell-Audit`
  (post_tool on the shell tools — log-only instrument recording commands that mention
  protected dirs to the gitignored `.vibe/guard-audit.log`, never denies).
  **Guard-Shell-Command reshaped** to command-shaped catastrophic rules only (`eval`/`iex`,
  root `rm`, force-push, project `FORBIDDEN_COMMAND_RULES`); all path-deciding rules left it.
  The placeholder `PROTECTED_DIR_LIST` is renamed `READONLY_DIR_LIST` and re-pointed at the
  file-tool hook (ADR-012). **run-fast-checks** moved from post_tool (after every edit) to
  post_agent match `main` — once per main-agent turn — with clean-tree skip, watchdog cap,
  post_tool debounce alternative, and a deny/warn emission split (ADR-013). **Option E** (a
  prove-it-or-allow shell rule denying literal write targets) was implemented in plan Phase 4
  and **removed before release** (ADR-014): ten-plus patch rounds after admission each added
  parser fragments and two quadratic perf bugs while the false-negative residual list grew —
  shell writes into protected dirs beyond the catastrophic rules are a documented residual
  until a harness sandbox backend exists (ADR-011 D8). The rendered suite's placeholder scan
  now excludes the gitignored `guard-audit.log` (it records commands verbatim). No migrations
  note: no deployed projects exist (sole-user repo, human decision 2026-12-27).
- Render-engine hardening and cleanup (`docs/plans/jq-only-render-engine/hardening-and-cleanup-plan.md`,
  implemented on `feat/jq-only-render-engine-v2`). **Security:** install-map `target` and
  `source` must be normalised paths inside their roots, and every map field (`mode`, `class`
  included) refuses TAB/CR/LF, so a crafted map can no longer write outside the project or
  forge extra ops in the engine's own transport; the no-tar copy fallback refuses symlinked
  directory components and replaces (rather than follows) a link at the destination. **Contract:**
  a placeholder still present after the 10-pass fixpoint now aborts (exit 1, nothing written)
  instead of being written into the project, matching the documented no-placeholder guarantee;
  `\\r\\r\\n` in a template collapses to one CRLF; both stdout arrays are JSON-escaped, so a
  token containing a quote no longer breaks the `ok:false`/`ok:true` contract. **Refactors:**
  one comment-directive grammar instead of three, plan rows built by one jq program, one EOL
  normalizer, and a single `gsub` for the GNU escaped-filename decode. No shipped template or
  map entry is affected — golden-diff stays byte-identical (9/9) — so initialized projects need
  no migration.
- Render engine is now **jq-only** (`docs/plans/jq-only-render-engine/plan.md`, implemented on
  `feat/jq-only-render-engine-v2`): **awk is eliminated from the render engine**. All JSON
  parsing, values validation, and the manifest hash join run in jq (the join ships as
  `skills/vibe-stack-init/scripts/jq/hashjoin.jq`), and template text substitution runs in an
  in-process bash renderer (zero spawns in the render loop, batched shape preserved);
  `skills/vibe-stack-init/scripts/awk/` is deleted. Engine dependencies are now bash >= 5.2,
  jq >= 1.6, and coreutils (sha256 via sha256sum/shasum/openssl as before). ADR-003 (keep awk)
  and ADR-010 (ship awk files) are superseded; ADR-003's D4 golden-diff gate carries over as
  the acceptance method, automated in `test/golden-diff.sh`. Non-ASCII `\uXXXX` escapes now
  decode to UTF-8 (human decision, plan section 10 answer 1). Accepted output drifts
  (duplicate-key last-wins, jq 1.6 vs 1.7+ number-literal normalization, root-shape paths,
  NUL-in-template truncation, CRLF preservation for non-.sh targets on Git Bash) are recorded
  in the plan's section 6.12. Measured on Windows/MSYS: full render 1579 ms → 1949 ms (+23%
  vs the dev baseline), accepted as the cost of awk elimination; the regression is isolated to
  the bash renderer's line-processing floor on MSYS. The analyzer's last awk one-liner
  (`analyze-agents-md.sh:115`) was also replaced with a bash while-read loop in this
  change — awk is eliminated from the entire project surface.

## 0.6.0 — bash surface simplification

- Bash surface simplification (`docs/plans/bash-project-surface/bash-surface-simplification/plan.md`, decision
  record: `docs/adr/ADR-008-jq-required-bash-floor.md`, supersedes ADR-002 D5's jq-optional
  invariant): **jq is now a required prerequisite** — `vibe-stack-init` aborts without it or
  with a non-functional one (functional probe), naming the per-OS install command; at runtime
  a missing or broken jq emits one system_message warning per hook run and the hooks fail open
  per the contract. **bash >= 5.2 is enforced at init** and the
  bash <= 4.3 compatibility idioms (the L-14 empty-array form) are deleted. Hook-side JSON
  parsing becomes jq-only: the awk fallback in `stack/hooks/lib.sh` is removed (one JSON
  implementation, single-pass extraction, roughly halved `lib.sh`). Hooks drop from 7 to 5:
  Validate-Subagent-Spawn is deleted (native Vibe rejects undefined config names and narrows
  spawn availability via `enabled_agents`/`disabled_agents` — verified at runtime, plan Task
  4.1; the spawn message-length rule moves to AGENTS.md prose) and Review-Verdict-Notice is
  dropped (human decision; verdicts stay visible in the transcript). Session-Context stays:
  the Task 4.1 verification measured that native project context injects branch + recent
  commits but no working-tree status. Deferred follow-ups, not in this change: test-speed
  work (D4/D5) and the render-engine rewrite (plan section 6; ADR-003 stays in force). Minor
  version 0.5.1 → 0.6.0 with a migrations note, no migration (no deployed projects); rendered
  hooks and `hooks.toml` are project-owned, so already-initialized projects keep their old
  hooks until they re-render or hand-edit.

## 0.5.1 — bash modernization follow-up

- Follow-up to the 0.5.0 bash switch (`docs/plans/bash-project-surface/bash-modernization-followup/plan.md`):
  the two scripts that missed the switch (`idea-refine.sh`, `log.sh`) are modernized
  (`[[ ]]`, `printf`; `log.sh` also had CRLF line endings, which abort bash off Windows),
  all six pipe-to-while loops became process substitution, and the listed external
  `tr`/`sed`/`cut`/`wc` calls collapsed into bash builtins.
- `Guard-Git-Commit` staged-file check restructured into `is_forbidden_staged_path()`:
  fixes a latent unbound-`found` bug that would have silently disabled the guard under
  `set -u` (non-zero exit = fail-open), and flattens the triple-nested loop.
- `set` flags standardized: hooks get `set -u` via `lib.sh` (deliberately not `set -e` —
  the fail-open contract), tooling scripts `set -euo pipefail`, the guard tests `set -u`.
- `re_match_i` no longer leaks `nocasematch` into the sourcing shell (the old `local -`
  form did on current Git Bash); hook scripts source `lib.sh` via `BASH_SOURCE[0]`.
- Render engine: triplicated awk `hexval`/`unescape` deduplicated into a shared
  `jsonlib.awk` loaded via repeated `-f` (net -65 lines); the guard tests' PID-based temp
  file replaced with `mktemp`.
- Verification: repo suite 34/0 after every slice; old-vs-new engine A/B byte-identical;
  rendered hooks smoke-tested under `set -u`. Not yet done: the Ubuntu/WSL run (mawk
  two-file `-f` smoke test) — tracked in `docs/ideas/linux-distro-runtime-testing.md`.

## 0.5.0 — project surface: sh → bash

- Project-surface scripts are now **bash**, not POSIX sh (decision:
  `docs/adr/ADR-002-bash-project-surface.md`, details: `docs/runtime-environments.md`):
  every project-surface script uses `#!/usr/bin/env bash`, `hooks.toml` commands are
  `bash .vibe/hooks/<Name>.sh`, and `lib.sh` / hook templates / the guard tests use bash
  idioms (arrays, `[[ ]]`, `printf -v`). The render engine's syntax guard is `bash -n`.
  Repo-side tooling (`test/*.ps1`) stays PowerShell 7. Requires Git Bash on Windows,
  bash on Linux/macOS. No migration needed — no deployed projects exist.
- Distribution: the repo is now an Agent Plugins 1.0 package (`plugin.json` at the root).
  Install with `git clone <repo> ~/.vibe/plugins/vibe-stack` + `/reload-plugins`; the
  meta-skills run as `/vibe-stack:vibe-stack-init` / `/vibe-stack:vibe-stack-update`. Copying the
  meta-skills alone into `~/.vibe/skills/` is no longer supported — they resolve `stack/` +
  `templates/` relative to themselves.
- `render-templates.sh` locates the stack root itself: `-StackRoot` → `$VIBE_STACK_ROOT` →
  nearest ancestor of the script containing `stack/manifest.json`. `-StackRoot` and `-Map`
  are now optional arguments.
- Adopt mode for projects with an existing `AGENTS.md`: `vibe-stack-init` now analyzes the
  existing file first (`scripts/analyze-agents-md.sh` — reports present/missing/auto per
  stack-required item with line evidence), then the user chooses extend vs rewrite. Extend =
  engine `-Adopt`: the existing `AGENTS.md` is kept byte-identical, recorded in the project
  manifest (class `template`, never overwritten by `vibe-stack-update`), and the rendered
  template is written to `.vibe/references/agents-md.stack-rendered.md` as a merge reference.
- Fixes from the prior-project init test: the `DENY_PUSH_SAMPLES` default now follows the project
  (`git push origin {{DEFAULT_BRANCH}}` — the rendered guard suite no longer fails when the
  default branch is not `main`); `FORBIDDEN_PATTERN_LIST` is no longer substituted into a hook
  comment (multi-line values broke `sh -n`) and the rendered Guard-Git-Commit hook splits
  comma-separated values into one ERE per line, so the documented comma-separated form works.
- Documentation restructured: `docs/README.md` index added; executed plans/audits moved to
  `docs/plans/pstack-adoption/` and `docs/analyses/` and marked historical; runtime-environments
  decision recorded as `docs/adr/ADR-001`; new articles: `usage-examples.md`, `personas.md`,
  `skills-overview.md`, `troubleshooting.md`; root README slimmed down.

## 0.4.0

- Project-surface scripts are now POSIX sh, not PowerShell (decision:
  `docs/adr/ADR-001-runtime-environments-and-script-language.md`, details:
  `docs/runtime-environments.md`): hooks render to `.vibe/hooks/*.sh` (`sh .vibe/hooks/<Name>.sh`,
  helpers in `lib.sh`), `Session-Context.sh`, guard tests `test/vibe-config.tests.sh`, and the
  placeholder engine `skills/vibe-stack-init/scripts/render-templates.sh`. Repo-side tooling
  (`test/*.ps1`) stays PowerShell. Requires Git Bash on Windows, `/bin/sh` on Linux/macOS.
  Projects initialized before 0.4.0 keep their `.ps1` hooks (class template, never overwritten).

## 0.3.0

- pstack adoption (MIT): +47 generic skills — 24 `principle-*` redirects, `vibe-mode`
  orchestrator + `worker.md` + 19 playbooks, `swarm`/`arena`/`interrogate`, `how`/`why`/`teach`/
  `recall`, `architect`/`blast-radius`, `benchmark-checklist`/`show-me-your-work`, the
  verification-skill quartet, `sharpen`/`reframe`/`in-your-own-words`,
  `unslop`/`no-comments`/`no-prose`/`correct`/`reflect`/`figure-it-out`/`technical-writing`/
  `typescript-best-practices`; 12 existing skills extended; `test-driven-development` gained the
  upstream tdd skip conditions. New rendered personas: `delegate-worker`, `comment-hunter`,
  `interrogator` (default-on, per-project opt-out via `PERSONA_NAMES`). New repo-side guard:
  no Cursor/agent-skills residue in `stack/skills` or `templates/`. Full provenance:
  `docs/plans/pstack-adoption/adoption-map.md` (historical).

## 0.2.0

- Skills audit applied to `stack/skills/`: artifact locations now follow the knowledge-layers
  convention (`docs/plans/<slug>/plan.md`, `docs/specs/`, `docs/adr/`, plus `docs/ideas/`,
  `docs/intent/`, `docs/runbooks/`); slash-command references removed (`/loop` → Vibe `cron` tool);
  harness references mapped to Vibe; project-specific residue removed; commit authority is
  user-choosable via `COMMIT_POLICY`. New generic references: performance/accessibility/
  observability checklists. New rendered files at init: `CONSTRAINTS.md` and the `run-fast-checks`
  post-edit hook. Audit record: `docs/analyses/vibe-stack-skills-audit.md` (historical).
