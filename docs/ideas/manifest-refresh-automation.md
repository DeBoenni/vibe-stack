# Idea: standing manifest refresh + committed dogfood render inputs

> **Status: idea — not promoted to a plan, nothing decided beyond this page.** Evidence
> gathered 2026-12-27 during the guard-shell-protection pre-PR pass (commits `9def9f6`,
> `5fc08fb`); earlier instances: plan Checkpoint 3 findings F1/F2
> ([plans/guard-shell-protection/plan.md](../plans/guard-shell-protection/plan.md)).

## Problem

Two related process gaps around the project-owned rendered files (`.vibe/` hooks, the
guard suite, `.vibe/manifest.json`) have now bitten three times:

1. **`.vibe/manifest.json` has no maintaining tool between init/update runs.** Hashes go
   stale as project-owned files are hand-edited or re-rendered. Checkpoint 3 F2 found 12
   stale + 2 missing entries; `vibe-stack-update` diffs against the stale manifest and
   mis-reports (a stale generic-class entry makes update skip a file as "locally
   modified"). The only refresher is a gitignored scratch script
   (`.audit/manifest-refresh.py`) that each session recreates ad hoc — it preserves CRLF,
   hashes LF-normalized bytes (ADR-004 D2), adds missing entries from `install-map.json`,
   and never bumps the version, but nothing runs it on a schedule or guards it with a test.
2. **The dogfood re-render inputs are ephemeral.** The install-map subsets and values
   files live in `/tmp` and are wiped between sessions. On 2026-12-27 the Guard-Git-Commit
   pass values (project `MERGE_POLICY` and `FORBIDDEN_PATTERN_LIST` overrides) had to be
   reconstructed from the *rendered hook* — the original inputs were unrecoverable except
   from the artifact they produced. Checkpoint 3 F1 was the same class one level up: the
   dogfood values file was never committed, so a re-render silently dropped the project's
   `FORBIDDEN_COMMAND_RULES` and only the suite pins caught it.
3. **The standing procedure lives in gitignored scratch** (`.audit/HANDOFF.md`), which may
   not persist across machines or cleanups.

Result: every re-render is a small archaeology exercise, and the failure mode is silent
drift (lost rules, stale hashes) rather than a loud error.

## Idea

Three small, separable pieces:

1. **A standing manifest-refresh tool with a documented trigger.** Repo-side
   `test/refresh-dogfood-manifest.ps1` (pwsh, matching repo tooling) implementing exactly
   what the scratch script does today: LF-normalized sha256 (ADR-004 D2), CRLF
   preservation, add-missing-entries from `install-map.json`, never bump `stack.version`.
   Document the trigger in AGENTS.md: "after editing anything under `.vibe/`, `AGENTS.md`
   or `CONSTRAINTS.md`, run the refresh". Optionally promote the same logic into the stack
   as a project-side tool so initialized projects get it too.
2. **Committed dogfood render inputs + a one-command render script.** Track the per-pass
   map/values files (main pass, Run-Fast-Checks pass, git-guard pass) under a tracked
   directory outside `.vibe/` (the manifest audit flags unlisted `.vibe/` files — e.g.
   `test/dogfood/`), plus `test/render-dogfood.sh` that reproduces the dogfood hooks and
   suite from `templates/` in one command. Project-specific values (`FORBIDDEN_COMMAND_RULES`,
   `MERGE_POLICY`, `DENY_SHELL_SAMPLES`, …) become versioned, reviewable diffs instead of
   /tmp archaeology — and a values loss turns into a red suite (the pins already catch
   dropped rules) or a visible diff, never a silent one.
3. **A guard pin for manifest freshness.** Automate the Checkpoint 3 F2 audit (zero stale,
   zero missing, zero unlisted entries) as a test in the pwsh suite or the rendered guard
   suite, so staleness fails loudly instead of being discovered by hand.

## Alternatives considered

- **Hand discipline (status quo).** Proven insufficient three times (CP3 F1, CP3 F2,
  2026-12-27 reconstruction); each instance was caught only because a human or a pin
  happened to look.
- **Have `vibe-stack-update` refresh hashes as part of its diff.** Changes update
  semantics (update currently reports, never writes project-owned state); better kept as
  an explicit, separately-runnable tool.
- **Render the dogfood manifest fresh on every render.** A fresh render writes only
  map-listed entries (5 of 137) — it would drop the rest; the manifest must be refreshed,
  not re-rendered, which is why piece 1 exists.

## Open questions

- Does the refresh tool belong repo-side only (pwsh) or also in `stack/` for rendered
  projects (bash/jq, honoring the hook runtime contract)?
- Should `test/render-dogfood.sh` also refresh the manifest and run both suites (a single
  "dogfood cycle" command), or stay single-purpose?
