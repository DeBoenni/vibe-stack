# Constraints

Last reviewed: 2026-12-27 by Mistral Vibe (guard-shell-protection plan, pre-PR pass incl. option E removal, ADR-014)

The measurable quality floor for this project, maintained with the `constraint-driven-development`
skill. Relationship to the Definition of Done (`.vibe/references/definition-of-done.md`): the
DoD is the per-change bar every change clears ("is this finished to our standard?"); this file is
the standing floor ("what is good enough to ship, with numbers and the commands that enforce
them"). The DoD points here; this file does not replace the DoD.

Do not weaken this file to make a change pass. Route exceptions through the Exceptions table with
an owner and an expiry.


## Floor (always enforced, no setup required)

- No new suppression comments: `@ts-ignore`, `eslint-disable`, `# noqa`, `# type: ignore`
- No unimplemented stubs: `throw new Error("Not implemented")`, empty `catch {}`
- No skipped or deleted tests without a reason in the commit message
- No secrets in source
- This file does not get weakened to make a change pass

Enforced diff-scoped against the integration branch `dev` by the floor guard
(`.vibe/skills/constraint-driven-development/references/floor-guard.md`, invoked with
`--base dev` — `main` is this repo's init stub and receives dev merges via PR at releases),
wired into the `run-fast-checks` hook (once per main-agent turn).

## Enforced with numbers

| Dimension | Rule | Checked by | Runs at |
|-----------|------|-----------|---------|
| Hook perf budget (ADR-011 D6) | Every guard hook's deny-decision path is bash-builtin-only, at most one jq spawn per hook run, and any size-capped rule (cap in characters, e.g. the audit hook's 262144) skips on cap (never a fallback shape) | `pwsh -NoProfile -File test/run-tests.ps1` — templates-10 one-json_load-per-parsing-hook pin + lib.sh single-jq-extraction pin + Task 3.1 no-external-spawn pin + templates-01 behavior pins; `bash test/vibe-config.tests.sh` | every suite run |

Every row names the command that produces the verdict — a dimension with a number and no command
is an aspiration, not a constraint.

## Measured, not yet enforced

| Metric | Today | Direction |
|--------|-------|-----------|
| Guard-hook decision-path latency (D6 budget) | Precedent: builtin-only proto 84 ms vs ERE hook 192 ms (analyses/root-aware-target-resolution.md Phase 0). Checkpoint 1 A/B, 300 KB command, interleaved medians of 3: 2.98 s → 0.50 s after the json_load guard fix (stack/hooks/lib.sh). Post-review-fix (2026-12-27, json_load 262144-char cap + linear first-line cut + continuation join), measured on this host (MSYS bash 5.3): 200 KB no-newline 986 ms, 200 KB late-newline 1261 ms, 600 KB over-cap ~970 ms with the cap firing loud fail-open (jq parse dominates; pre-fix late-newline 600 KB was 6.11 s, quadratic cut) | must stay within the D6 budget |

## Exceptions

| ID | Rule | Path | Reason | Owner | Expires |
|----|------|------|--------|-------|---------|
| W1 | | | | | |
