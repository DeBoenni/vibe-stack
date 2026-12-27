# Plan: switch the project surface from POSIX sh to bash (v0.5.0)

> **Status: executed (2026-12-21).** Implemented on `feat/bash-project-surface` in commits
> 736c325–3df7db9 (Phases 0–6; the Phase 3 prerequisite checks were folded into the Phase 1/2
> commits). Decision record: [ADR-002](../../adr/ADR-002-bash-project-surface.md) (Accepted).
> Verification 2026-12-21 (Windows + Git Bash): repo suite green —
> `pwsh -NoProfile -File test/run-tests.ps1`, **34 passed / 0 failed**; grep audit clean;
> adopt dry-run probed standalone (exit 0, kept=1). Not yet done: the Ubuntu/WSL run
> (Phase 6 step 5) — tracked in
> [bash-modernization-followup](../bash-modernization-followup/plan.md) and
> [ideas/linux-distro-runtime-testing](../../ideas/linux-distro-runtime-testing.md).
> Supersedes the language choice of [ADR-001](../../adr/ADR-001-runtime-environments-and-script-language.md).

## 1. Decisions (locked 2026-12-21)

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
  parsing, and PowerShell 7 (`pwsh`) for all repo-surface tooling (`test/*.ps1`).

## 2. Rationale (summary; full record goes into ADR-002)

- Target platforms — Windows with Git for Windows, Debian, Ubuntu, Fedora, Vibe CLI or
  Desktop — all ship bash at **zero extra install cost** (Git Bash includes it; all three
  distros include it). The POSIX sh rule was an insurance premium for minimal environments
  (slim containers, bash-less images, macOS bash 3.2) that are out of scope.
- PowerShell was rejected for the project surface: extra install on every Linux machine and
  the Windows PowerShell 5.1 / pwsh 7 dialect split. It stays for repo-surface tooling,
  where `pwsh` is preinstalled on GitHub-hosted runners.
- Maintainability: bash arrays, `[[ ]]`, and cleaner string handling remove the awkward
  POSIX-awk constructions (notably in `stack/hooks/lib.sh`).
- Accepted trades (recorded in ADR-002): macOS ships bash 3.2 (out of scope per targets);
  slim containers may lack bash (documented as a prerequisite).

### Alternatives considered (evidence for ADR-002)

- **Pwsh everywhere** (hooks, engine, tooling all PowerShell 7) — rejected 2026-12-21.
  Measured cold start on Windows + Git Bash (5 startups each): `pwsh -NoProfile` 1.14 s
  (~227 ms/process) vs `bash`/`sh` 0.14 s (~27 ms/process). Two hooks are hot:
  `guard-shell`/`guard-git-commit` are `pre_tool` on every bash/git_bash/process_start
  call and `run-fast-checks` is `post_tool` on every write_file/edit — pwsh hooks would
  add ~200 ms of perceived latency to every shell command and every edit. Further: the
  test dir shipping in the plugin clone does not put pwsh on consumer machines (repo
  verification is a maintainer activity; hooks run in initialized projects, not in the
  clone); `docs/plans/go-public/plan.md` anticipates other users, for whom pwsh would be
  an extra install and without which every hook fails open; and on Windows `pwsh` exists
  only where 7 was installed (5.1-only machines fail open; invocation must be explicit
  `pwsh -NoProfile -File`). Pwsh remains the repo-surface language (D5).
- **POSIX sh (status quo ante)** — rejected: insurance premium for minimal environments
  (slim containers, bash-less images, macOS bash 3.2) outside the target set, at real
  maintainability cost (POSIX-awk JSON parsing in `lib.sh`).
- **Per-OS variants / runtime-detection placeholder** — rejected (carried from ADR-001):
  doubles deny-matrix maintenance across regex dialects for no benefit.

## 3. Blast radius (researched 2026-12-21)

**Project-surface scripts (shebang + invocation):**

| File | Change |
|---|---|
| `skills/vibe-stack-init/scripts/render-templates.sh` | shebang, header comments, `sh -n` → `bash -n` (line ~528) incl. error text |
| `skills/vibe-stack-init/scripts/analyze-agents-md.sh` | shebang, header comments |
| `templates/hooks/*.sh.template` (6 files) | shebang + header comments |
| `templates/hooks/hooks.toml.template` | 7 × `command = "sh ..."` → `"bash ..."`, header comment |
| `templates/tests/vibe-config.tests.sh.template` | shebang + run instructions |
| `stack/hooks/Session-Context.sh`, `stack/hooks/lib.sh` | shebang + headers; `lib.sh` modernized (D3) |
| `stack/skills/*/scripts/*.sh` | audit all; normalize to `#!/usr/bin/env bash` (`log.sh` unchecked) |

**Invocation strings in prose/docs:** `skills/vibe-stack-init/SKILL.md`,
`skills/vibe-stack-update/SKILL.md`, `templates/agents-md.template`, `README.md`,
`docs/runtime-environments.md`, `docs/troubleshooting.md`, `docs/usage-examples.md`,
`docs/template-spec.md`, `docs/how-vibe-stack-works.md`, `CHANGELOG.md` (new entry only).

**Repo-surface harness (stays pwsh):** `test/templates.tests.ps1` — `Find-Sh` → `Find-Bash`
(locate `bash.exe`: `Git\bin\bash.exe`, `Git\usr\bin\bash.exe`, `/bin/bash`; keep the MSYS
path conversion), `Invoke-ShArgs` → `Invoke-BashArgs`, all `sh -n` assertions → `bash -n`.

**Out of scope:** `references/agent-skills/**` (dormant, gitignored, not in the install map);
the pwsh test suite language itself; historical docs entries (old CHANGELOG entries,
`docs/plans/test-suite-performance/plan.md`) — add new entries, never rewrite history.

## 4. Phases

### Phase 0 — Decision record & versioning
1. Write `docs/adr/ADR-002-bash-project-surface.md` superseding ADR-001's language choice:
   rationale (section 2), alternatives considered (POSIX sh, PowerShell, per-OS variants),
   accepted trades, and the no-migration note (D4).
2. Update the living doc `docs/runtime-environments.md` to match (tables, prerequisite
   wording, hook-writing rules, examples).
3. Bump `stack/manifest.json` version `0.4.0` → `0.5.0` and add a `0.5.0` entry to its
   `migrations` notes: project surface is now bash (`#!/usr/bin/env bash`,
   `bash .vibe/hooks/<Name>.sh`); no migration needed — no deployed projects exist.
4. CHANGELOG entry for 0.5.0, marked as the sh → bash switch.

### Phase 1 — Mechanical switch (shebangs + invocation strings)
Apply the section-3 table: every project-surface shebang becomes `#!/usr/bin/env bash`;
every `sh <script>` invocation string (hooks.toml commands, SKILL.md instructions,
agents-md.template prose, README/docs examples) becomes `bash <script>`; the render
engine's syntax guard becomes `bash -n` with updated error messages.

### Phase 2 — Modernize internals (D3)
- `stack/hooks/lib.sh`: bash arrays for shared data, `[[ ]]` conditionals, `printf -v`,
  cleaner string handling. JSON parsing stays jq-optional (bash has no native JSON);
  the POSIX-awk fallback shrinks where bash builtins cover it.
- Hook templates: arrays instead of heredoc+while-read for the deny matrices;
  `[[ =~ ]]` where it simplifies (still ERE — the regex dialect rule is unchanged).
- `templates/tests/vibe-config.tests.sh.template`: bash test idioms.
- `render-templates.sh`: **moderate** modernization only — it is the critical path;
  flag the diff for extra review.

### Phase 3 — Prerequisite checks
- `vibe-stack-init/SKILL.md`: `command -v sh` → `command -v bash`; Git for Windows
  prerequisite reworded (Git Bash provides bash).
- Verify no other `command -v sh` hides in the engine or templates.

### Phase 4 — Repo-surface harness (stays pwsh)
- `test/templates.tests.ps1`: `Find-Sh` → `Find-Bash`, `Invoke-ShArgs` → `Invoke-BashArgs`,
  `sh -n` assertions → `bash -n`, comment updates.
- Keep the suite green at each phase boundary:
  `pwsh -NoProfile -File test/run-tests.ps1`.

### Phase 5 — Docs sweep
- `README.md`, `docs/usage-examples.md`, `docs/troubleshooting.md`,
  `docs/template-spec.md`, `docs/how-vibe-stack-works.md`, both `SKILL.md`s.
- Leave historical entries untouched (old CHANGELOG entries, old plan docs).

### Phase 6 — Verification
1. Full pwsh suite green (`pwsh -NoProfile -File test/run-tests.ps1`).
2. Render a throwaway project ( `-DryRun`, then a real render into a temp dir); run the
   rendered guard tests via `bash test/vibe-config.tests.sh`.
3. Smoke-test each rendered hook with deny/allow sample payloads
   (e.g. `echo '{"tool_input":{"command":"git push --force origin main"}}' | bash .vibe/hooks/Guard-Shell-Command.sh`).
4. Grep audit: zero `sh .vibe` / `sh test` / `sh skills` invocations left in
   project-surface files.
5. On a real Ubuntu machine or WSL (dash present as `/bin/sh`): prove `bash` invocation
   works end-to-end.

## 5. Risks

- **Engine modernization (Phase 2) is the riskiest diff** — `render-templates.sh` is the
  critical path; keep its changes minimal and review carefully.
- **Regex dialect drift:** `[[ =~ ]]` and `grep -E` are both ERE, but word-boundary and
  case-insensitivity idioms differ; keep the ERE-only rule and test deny matrices after
  any rewrite.
- **Silent behavior change under dash:** none for new renders (invocation is `bash`), but
  anyone hand-running a new script with `sh script.sh` on Ubuntu gets dash — the docs must
  say `bash` everywhere (Phase 5 grep audit is the guard).

## 6. Open items for implementation time — resolution

- lib.sh JSON helpers: modernized in Phase 2; remaining optimizations moved to
  [bash-modernization-followup](../bash-modernization-followup/plan.md).
- `log.sh`: not modernized in the switch (follow-up findings C1/C2: CRLF endings, POSIX
  idioms) — tracked in the follow-up plan.
- ADR-002 wording: written and Accepted (Phase 0, commit 736c325).
