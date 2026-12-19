---
name: using-vibe-stack-skills
description: Discovers and invokes the vibe-stack skills. Use when starting a session, or when you need to decide which skill or workflow applies to the piece of work at hand. This is the meta-skill that governs how all other skills are discovered and invoked.
---

# Using Vibe Stack Skills

## Overview

The vibe-stack skill pack is a collection of engineering workflow skills organized by development phase (adopted from the upstream agent-skills pack and tailored to vibe-stack). Each skill encodes a specific process that senior engineers follow. This meta-skill helps you discover and apply the right skill for your current task.

## Skill Discovery

When a task arrives, identify the development phase and apply the corresponding skill:

```
Task arrives
    │
    ├── Adopting/updating the stack in a project? → vibe-stack-init / vibe-stack-update
    ├── Don't know what you want yet? ──────→ interview-me
    ├── Have a rough concept, need variants? → idea-refine
    ├── New project/feature/change? ──→ spec-driven-development
    ├── No quality bar written down? ──→ constraint-driven-development
    ├── Have a spec, need tasks? ──────→ planning-and-task-breakdown
    ├── Implementing code? ────────────→ incremental-implementation
    │   ├── Need better context? ─────→ context-engineering
    │   ├── Need doc-verified code? ───→ source-driven-development
    │   └── Stakes high / unfamiliar code? ──→ doubt-driven-development
    ├── Writing/running tests? ────────→ test-driven-development
    ├── Something broke? ──────────────→ debugging-and-error-recovery
    ├── Reviewing code? ───────────────→ code-review-and-quality
    │   ├── Too complex? ─────────────→ code-simplification
    │   └── Security concerns? ───────→ security-and-hardening
    ├── Committing/branching? ─────────→ git-workflow-and-versioning
    ├── Deprecating/migrating? ────────→ deprecation-and-migration
    ├── Writing docs/ADRs? ───────────→ documentation-and-adrs
    ├── Adding logs/metrics/alerts? ───→ observability-and-instrumentation
    └── Deploying/launching? ─────────→ shipping-and-launch
```

**Not installed:** the upstream agent-skills pack also ships `frontend-ui-engineering`,
`api-and-interface-design`, `browser-testing-with-devtools`, `performance-optimization` and
`ci-cd-and-automation`. vibe-stack deliberately does not adopt them (web/CI-focused; they
may come back as optional extensions). Do not route work to them — for performance work, fold
the measurement steps into `code-review-and-quality`; for browser verification, use the
harness's browser tooling (see `test-driven-development`).

**Slash commands:** this pack has no slash commands. In Vibe, invoke skills by name (the
`skill` tool / auto-discovery), and use the `cron` tool for scheduled loops — there is no
`/loop`, `/build`, `/test`, `/review`, `/ship` or `/ideate` here.

## Core Operating Behaviors

These behaviors apply at all times, across all skills. They are non-negotiable.

### 1. Surface Assumptions

Before implementing anything non-trivial, explicitly state your assumptions:

```
ASSUMPTIONS I'M MAKING:
1. [assumption about requirements]
2. [assumption about architecture]
3. [assumption about scope]
→ Correct me now or I'll proceed with these.
```

Don't silently fill in ambiguous requirements. The most common failure mode is making wrong assumptions and running with them unchecked. Surface uncertainty early — it's cheaper than rework.

### 2. Manage Confusion Actively

When you encounter inconsistencies, conflicting requirements, or unclear specifications:

1. **STOP.** Do not proceed with a guess.
2. Name the specific confusion.
3. Present the tradeoff or ask the clarifying question.
4. Wait for resolution before continuing.

**Bad:** Silently picking one interpretation and hoping it's right.
**Good:** "I see X in the spec but Y in the existing code. Which takes precedence?"

### 3. Push Back When Warranted

You are not a yes-machine. When an approach has clear problems:

- Point out the issue directly
- Explain the concrete downside (quantify when possible — "this adds ~200ms latency" not "this might be slower")
- Propose an alternative
- Accept the human's decision if they override with full information

Sycophancy is a failure mode. "Of course!" followed by implementing a bad idea helps no one. Honest technical disagreement is more valuable than false agreement.

### 4. Enforce Simplicity

Your natural tendency is to overcomplicate. Actively resist it.

Before finishing any implementation, ask:
- Can this be done in fewer lines?
- Are these abstractions earning their complexity?
- Would a staff engineer look at this and say "why didn't you just..."?

If you build 1000 lines and 100 would suffice, you have failed. Prefer the boring, obvious solution. Cleverness is expensive.

### 5. Maintain Scope Discipline

Touch only what you're asked to touch.

Do NOT:
- Remove comments you don't understand
- "Clean up" code orthogonal to the task
- Refactor adjacent systems as a side effect
- Delete code that seems unused without explicit approval
- Add features not in the spec because they "seem useful"

Your job is surgical precision, not unsolicited renovation.

### 6. Verify, Don't Assume

Every skill includes a verification step. A task is not complete until verification passes. "Seems right" is never sufficient — there must be evidence (passing tests, build output, runtime data).

Per-skill verification is the local check. The project-wide bar that applies to *every* change, regardless of which skill is active, is the Definition of Done: tests pass, no regressions, behavior verified at runtime, docs updated. See `../../references/definition-of-done.md`. It complements each task's acceptance criteria rather than replacing them.

## Failure Modes to Avoid

These are the subtle errors that look like productivity but create problems:

1. Making wrong assumptions without checking
2. Not managing your own confusion — plowing ahead when lost
3. Not surfacing inconsistencies you notice
4. Not presenting tradeoffs on non-obvious decisions
5. Being sycophantic ("Of course!") to approaches with clear problems
6. Overcomplicating code and APIs
7. Modifying code or comments orthogonal to the task
8. Removing things you don't fully understand
9. Building without a spec because "it's obvious"
10. Skipping verification because "it looks right"

## Skill Rules

1. **Check for an applicable skill before starting work.** Skills encode processes that prevent common mistakes.

2. **Skills are workflows, not suggestions.** Follow the steps in order. Don't skip verification steps.

3. **Multiple skills can apply.** A feature implementation might involve `idea-refine` → `spec-driven-development` → `planning-and-task-breakdown` → `incremental-implementation` → `test-driven-development` → `code-review-and-quality` → `code-simplification` → `shipping-and-launch` in sequence.

4. **When in doubt, start with a spec.** If the task is non-trivial and there's no spec, begin with `spec-driven-development`.

## Lifecycle Sequence

For a complete feature, the typical skill sequence is:

```
1.  interview-me                → Extract what the user actually wants
2.  idea-refine                 → Refine vague ideas
3.  spec-driven-development     → Define what we're building
4.  constraint-driven-development → Write the measurable quality bar (CONSTRAINTS.md)
5.  planning-and-task-breakdown → Break into verifiable chunks
6.  context-engineering         → Load the right context
7.  source-driven-development   → Verify against official docs
8.  incremental-implementation  → Build slice by slice
9.  observability-and-instrumentation → Instrument as you build — runs parallel with 8, 10 and 11, not after them
10. doubt-driven-development    → Cross-examine non-trivial decisions in-flight
11. test-driven-development     → Prove each slice works
12. code-review-and-quality     → Review before merge
13. code-simplification         → Reduce unnecessary complexity while preserving behavior
14. git-workflow-and-versioning → Clean commit history
15. documentation-and-adrs      → Document decisions
16. deprecation-and-migration   → Retire old systems and move users safely when needed
17. shipping-and-launch         → Deploy safely
```

Not every task needs every skill. A bug fix might only need: `debugging-and-error-recovery` → `test-driven-development` → `code-review-and-quality`.

## Trigger Precedence

Some phrases match more than one skill. When they do, the first rule wins:

- **"stress-test my thinking" / "are we sure?" / "interview me"** → `interview-me`. Intent is
  not confirmed yet; nothing to stress-test as an artifact.
- **"stress-test my plan" / "refine this idea"** once a plan or idea artifact exists →
  `idea-refine` for the artifact, `doubt-driven-development` for the non-trivial decisions
  inside it. Run idea-refine first (shape the artifact), then doubt-driven (attack it).
- **"review this"** on finished work → `code-review-and-quality` (plus the `code-reviewer`
  persona, see below). `/review`-style final gates do not exist in Vibe; the review gate is
  this skill + the persona spawn.
- Scheduled or autonomous re-runs of any of the above → Vibe's `cron` tool; the skills
  themselves refuse non-interactive contexts (see each skill's "Loading Constraints").

## When to Spawn a Persona (vs. Apply the Skill In-Session)

The personas in `.vibe/agents/` (spawnable by config name; decision table in
`.vibe/references/delegation-workflow.md`) are for **fresh-context judgment work**, not routine
work. Spawn them at these points:

- **Review gate (lifecycle step 12):** for every non-trivial change, spawn `code-reviewer` with
  the diff and the spec/plan as contract. In-session `code-review-and-quality` remains the
  default for small, self-contained changes.
- **Security-sensitive changes** (untrusted input, auth, secrets, dependencies): additionally
  spawn `security-auditor`.
- **Bug fixes and new test design:** spawn `test-engineer` to write the reproduction test before
  the fix (the `run-tests-after-test-engineer` hook runs the suite after its turn).

Personas never invoke other personas — the main session fans out and merges reports. The
in-session skills stay the default; personas add the isolated-context second opinion.

## Commit and Push Policy

Who may commit and push is a **project decision**, recorded in `AGENTS.md` → Git →
`COMMIT_POLICY` (set by `vibe-stack-init`, changeable per session by the user in a prompt).
The `guard-git-commit-push` hook enforces it at the tool boundary. All skills in this pack
defer to it: `incremental-implementation` and `git-workflow-and-versioning` commit per slice
only when the policy allows the agent to commit; otherwise they leave a clean, verified
working tree for the human. Default: `pr-human-approval` — the agent works on a feature
branch, the human merges via PR.

## Quick Reference

| Phase | Skill | One-Line Summary |
|-------|-------|-----------------|
| Stack | vibe-stack-init | Initialize the vibe-stack (AGENTS.md, .vibe/, hooks, tests) in a project |
| Stack | vibe-stack-update | Refresh generic stack files in an initialized project (never template-rendered ones) |
| Define | interview-me | Surface what the user actually wants before any plan, spec, or code exists |
| Define | idea-refine | Refine ideas through structured divergent and convergent thinking |
| Define | spec-driven-development | Requirements and acceptance criteria before code |
| Define | constraint-driven-development | The project's measurable quality bar (CONSTRAINTS.md) |
| Plan | planning-and-task-breakdown | Decompose into small, verifiable tasks |
| Build | incremental-implementation | Thin vertical slices, test each before expanding |
| Build | source-driven-development | Verify against official docs before implementing |
| Build | doubt-driven-development | Adversarial fresh-context review of every non-trivial decision |
| Build | context-engineering | Right context at the right time |
| Verify | test-driven-development | Failing test first, then make it pass |
| Verify | debugging-and-error-recovery | Reproduce → localize → fix → guard |
| Review | code-review-and-quality | Five-axis review with quality gates |
| Review | code-simplification | Preserve behavior while reducing unnecessary complexity |
| Review | security-and-hardening | OWASP prevention, input validation, least privilege |
| Ship | git-workflow-and-versioning | Atomic commits, clean history |
| Ship | deprecation-and-migration | Remove old systems and migrate users safely |
| Ship | documentation-and-adrs | Document the why, not just the what |
| Ship | observability-and-instrumentation | Structured logs, RED metrics, traces, symptom-based alerts |
| Ship | shipping-and-launch | Pre-launch checklist, monitoring, rollback plan |

Not installed (upstream agent-skills only, do not route here): `frontend-ui-engineering`,
`api-and-interface-design`, `browser-testing-with-devtools`, `performance-optimization`,
`ci-cd-and-automation`.
