# Definition of Done

A standing, project-wide bar that every change must clear before it counts as done. Unlike
acceptance criteria, which vary per task and answer "did we build the right thing?", the
Definition of Done is the same every time and answers "is this finished to our standard?".

## Definition of Done vs. Acceptance Criteria

| | Acceptance Criteria | Definition of Done |
|---|---|---|
| Scope | Specific to one task or spec | Applies to every change |
| Changes | Different for each item | Fixed and reused |
| Answers | "Did we build *this thing*?" | "Is it *ready*?" |
| Owner | Defined when planning the task | Defined once for the project |
| Example | "Checkbox fields accept `/Yes` notation" | "Tests pass, no regressions, docs updated" |

A task is done only when **its** acceptance criteria are met **and** the standing Definition
of Done is satisfied.

## The Standing Checklist

Apply this to every change before declaring it done.

### Correctness
- [ ] All acceptance criteria for the task are met
- [ ] Code runs and behaves as intended, verified at runtime — not just read
- [ ] New behavior is covered by tests that fail without the change and pass with it
      (see `.vibe/references/testing-patterns.md`)
- [ ] Existing tests still pass; no regressions — `pwsh -NoProfile -File test/run-tests.ps1`
      (runner: pwsh 7+ (PowerShell 7, #Requires -Version 7.0) running the dependency-free runner test/run-tests.ps1, which runs the test/*.tests.ps1 group files (no Pester, no modules; parallel by default — one pwsh per group file, `-Serial` dot-sources all in one process))
- [ ] Edge cases and error paths are handled: missing files, malformed input, empty data —
      clean error message + non-zero exit, no stack traces


### Quality
- [ ] Code reveals intent through naming and structure; public functions carry doc comments
      matching the project's conventions
- [ ] No duplicated business logic
- [ ] No dead code, debug output, or commented-out blocks left behind
- [ ] Changes are scoped to the task; no unrelated refactors snuck in
- [ ] Style matches the repo (indentation, approved naming, strict error handling in scripts)

### Integration
- [ ] Change works when loaded the way the project loads it (entry point / module import flow)
- [ ] Output artifacts are written to the intended output location only; inputs are never modified
- [ ] Backward compatibility considered for any change to public signatures

### Documentation
- [ ] User-facing behavior (parameters, exit codes) documented in the project's doc style
- [ ] Architectural decisions worth preserving are recorded as an ADR in `docs/adr/`
      (numbered; see `documentation-and-adrs`)
- [ ] Documentation describes the current state in timeless language, not the change history
- [ ] `AGENTS.md` updated if the change affects conventions, layout, or commands

### Ship-readiness
- [ ] Security implications reviewed for untrusted input — see
      `.vibe/references/security-checklist.md` and the `security-and-hardening` skill
- [ ] No secrets or real PII in code, logs, fixtures, or commits (fixtures stay synthetic)
- [ ] Dependency changes are pinned, provenance-verified and recorded in an ADR
- [ ] The change does not weaken `CONSTRAINTS.md` (the standing quality floor; see
      `constraint-driven-development`)
- [ ] human approval of the pull request before merge


## How to Apply

- **Per task**: confirm Correctness and Quality before checking the task off.
- **Per feature**: confirm Integration and Documentation before considering the feature complete.
- **Per change**: Ship-readiness is the floor — no exceptions for "small" changes.

Tailor the list to the project once, then reuse it unchanged. A Definition of Done that is
renegotiated every sprint is not a Definition of Done.

## Red Flags

- "It's done, I just haven't run it yet": unverified work is not done.
- "Tests pass" used as a synonym for done while docs, regressions, or runtime verification are skipped.
- A different bar applied depending on deadline pressure.
- Acceptance criteria treated as the whole bar, with no standing quality floor.
- "Done" declared before human review on changes that need it (pull request + human approval before merge; the PR is the only path to main).
- Real data committed "just as a sample".
