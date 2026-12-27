# ADR-013: run-fast-checks fires once per main-agent turn (post_agent default), not after every edit

**Status:** Accepted (2026-12-26; recorded 2026-12-27 in the Phase 5 docs slice, Tasks 5.4/5.6) —
executes decision **D10** of [plans/guard-shell-protection](../plans/guard-shell-protection/plan.md)
(human decision 2026-12-26, open question 6: both triggers offered, `post_agent` default),
mirroring the dogfood hand-edit at commit `c208825`; implemented in the stack templates at
commit `de9e808`. Hook scripts run on the bash project surface ([ADR-002](ADR-002-bash-project-surface.md)).

## Context

The rendered `run-fast-checks` hook was a `post_tool` hook on `write_file`/`edit`: it fired
after every file edit. Tool calls within a turn run concurrently, so a turn with many edits
spawned one full check per edit at once. Measured in this repo's dogfood (commit `c208825`):
~1.9 s per run on a clean tree, scaling with dirtiness and concurrency — and minutes per edit
in projects whose `FAST_CHECK_COMMAND` is a full test suite. The per-edit trigger also had no
debounce, no payload path filter (the payload was read but unused), and no timeout, so a slow
command lengthened every session without bound.

## Decision

- **Default trigger: `post_agent` match `main`** — once per main-agent turn. A hard failure
  returns as a deny, which post_agent injects as a retry message, so the agent still fixes its
  own output.
- **The per-edit `post_tool` trigger stays offered** as a commented-out alternative block in
  `templates/hooks/hooks.toml.template` (swap instructions in the comment); under post_tool
  the same script applies a payload path filter (`FAST_CHECK_SKIP_PATHS`) and a 60 s debounce
  coalesce. Behavior keys off the payload shape (`tool_input.file_path` present = post_tool).
- **Emission split** — one JSON answer per run, exit 0 always: hard failures (fast-check
  rc≠0, floor-guard exit 1) accumulate into a deny; infrastructure problems (watchdog exceed,
  floor guard unrunnable, node missing, misconfigured cap) emit a warn-only system_message;
  never both. A watchdog exceed is warn-only: a slow check is not a failing check.
- **Watchdog cap** (`FAST_CHECK_TIMEOUT_SECONDS`, default 120, bash-builtin `read -t`
  deadline, no coreutils): exceed → kill + warn-only.
- **Clean-tree skip**: a completely clean work tree (including untracked files) skips
  silently; fail-open toward running when git is unavailable or this is not a work tree.
- **Seconds budget**: the template header contract states `FAST_CHECK_COMMAND` must complete
  in seconds; init guidance (Task 5.4) states the budget at init, and `analyze-agents-md.sh`
  detection prefers lint/typecheck/floor-guard candidates and never selects the full test
  suite (a lone full-suite candidate is reported missing with a rejection note).
- **Floor-guard wiring**: `--base {{DEFAULT_BRANCH}}`, silent skip when `floor-guard.mjs` is
  absent (default renders have not opted in; a per-turn warning would be noise).

## Consequences

- **The hook contract changes for every rendered project**: new renders get the once-per-turn
  default, and the rendered guard suite pins the trigger shape and emission behavior.
- **Existing projects keep their project-owned rendered hooks** (class `template`, never
  overwritten by `vibe-stack-update`) — they hand-edit or re-render to adopt the new trigger.
  The migrations note and version bump belonged to the plan's Phase 6 (release) and are
  deliberately not recorded here *(superseded 2026-12-27: Task 6.1 amended — no migrations
  note, sole-user repo; the version bump landed as 0.7.0).*
- Init detection, the init SKILL.md interview, and the rendered AGENTS.md / CONSTRAINTS.md
  guidance now state the seconds budget, so a rendered project does not wire a minutes-long
  full suite into a once-per-turn hook.
- Residuals recorded in the template header: killing the check does not kill its
  grandchildren; a check exiting exactly at the deadline may be misclassified as an exceed
  (fail-open direction: warn, not deny); window-boundary bursts can run twice; debounce guard
  files accumulate one per active window in the OS temp dir. *(Later fix-round residuals
  added in the template body, not here: bounded KILL grace for TERM-ignoring checks and
  poisoned/symlinked debounce-state validation — commits `78b3221`, `89cdc85`.)*
