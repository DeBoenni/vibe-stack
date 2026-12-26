# Constraints

Last reviewed: <date> by <who>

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

Enforced diff-scoped against the default branch `main` by the floor guard
(`.vibe/skills/constraint-driven-development/references/floor-guard.md`), wired into the
`run-fast-checks` hook (once per main-agent turn).

## Enforced with numbers

| Dimension | Rule | Checked by | Runs at |
|-----------|------|-----------|---------|
| <!-- e.g. Types: zero type errors --> | | | |

Every row names the command that produces the verdict — a dimension with a number and no command
is an aspiration, not a constraint.

## Measured, not yet enforced

| Metric | Today | Direction |
|--------|-------|-----------|
| <!-- e.g. project test coverage --> | | must not fall |

## Exceptions

| ID | Rule | Path | Reason | Owner | Expires |
|----|------|------|--------|-------|---------|
| W1 | | | | | |
