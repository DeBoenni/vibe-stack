# Delegation and sessions — when to use which mechanism

Work is delegated through two different mechanisms. They differ in lifetime, isolation and
cost — match the mechanism to the work, don't use the heavier one by default.

| | Child agent / persona subagent (spawned in the current session) | `start_session` (separate session) |
|---|---|---|
| Lifetime | Dies with the current session; the result returns as a message | Lives on its own; survives this session (detached) or reports back and archives with it (attached) |
| Isolation | Shares this session's checkout and context | `new_worktree` = own branch + own files; `current_checkout` = sees uncommitted changes here |
| Best for | Parallel subtasks, codebase searches, independent review/verification, self-contained tasks that would flood this context | Independent parts that each need their own branch, PR or test run |
| Cost | Cheap; a child can be reused and keeps its context | Full session: own model, approval policy, todo list |

## Decision rule

1. **Needs its own branch/PR, or must outlive this session?** → `start_session`
   (`placement = "new_worktree"`, `link = "attached"` for a part of this session's task;
   `detached` when it should outlive it) — independent work off the default branch
   (`main`), one attached session per part, coordinated from the main session.
2. **A subtask, search or review within the current change?** → child agent in this session:

   - `explore` (built-in, read-only: shell grep + file reads + skills) for searches where only
     the answer is needed — "find all callers of X", "which ADRs constrain Y". Keep only the
     answer in the main context.
   - The persona subagents (code-reviewer, security-auditor, test-engineer, delegate-worker, comment-hunter, interrogator, spawned by config name from `.vibe/agents/*.toml`)
     for judgment work that must return a report. Personas never invoke other personas — the main
     session fans out and merges reports.
3. **Single coherent change, small edits, questions, reviews?** → stay in the main session,
   no delegation at all.

## Fan-out (parallel workers in one turn)

For N workers running in parallel — partition, race, or adversary panels — use the fan-out skills
instead of hand-rolling spawns:

- `swarm` — partition one job across N workers (or race identical briefs); one consolidated
  report at the end. Workers get their own writable output (worktree or scratch dir).
- `arena` — race N candidate solutions to the same task, cross-judge, pick a base, graft the
  best parts of the losers. Each candidate works in its own worktree.
- `interrogate` — adversarial review: N adversaries attack a change, and only findings proven
  by a run survive; re-verified once more before reporting.

Mechanics: spawn all workers in one turn (child agents via `agents.spawn`, or `start_session`;
at most 32 sessions per turn, nesting one level deep). Per-seat models come from `active_model`
in the persona TOMLs; unpinned seats inherit the session model. Every brief is self-contained:
goal, scope, slice/arm, how to verify, what to report (`PASS` / `ISSUES` / `BLOCKED` with
evidence). The main session aggregates — never paste raw worker dumps into the reply.


## Pitfalls

- Never use a subagent for work that must outlive the session — its context dies with it.
- Don't spawn a session for a two-line fix.
- At most 32 sessions per turn; attached sessions cannot start sessions themselves
  (keep nesting one level deep).
- Child agent names are permanent but reusable with their context intact.
- Subagents run on the session's model and can only narrow the session's tools/permissions
  (the persona profiles exploit this: reviewer/auditor personas have `write_file`/`edit` disabled).

## Enforcement (`.vibe/hooks.toml`, tested by the project's vibe-config guard tests)

- `validate-subagent-spawn` (`pre_tool` on `agents_spawn`): only `explore` or the persona
  config names may be spawned by name, and every spawn message must state task + expected
  report. Small edits stay in the main session.
- `guard-git-commit-push` (`pre_tool` on shell tools): no commits staging forbidden paths
  (\.(pdf|csv|xlsx|tmp|bak)$), no pushes to `main` (pull request + human approval before merge; the PR is the only path to main).
- `guard-shell` (`pre_tool` on shell tools; applies to subagent calls too): denies the
  forbidden commands (pwsh[^|;&]*-EncodedCommand	PowerShell -EncodedCommand hides the payload in base64; run scripts from files instead
(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba)?sh\>	never pipe a download straight into a shell).
- `run-tests-after-test-engineer` runs the test suite after each test-engineer turn;
  `review-verdict-notice` surfaces REQUEST CHANGES / CRITICAL verdicts; `session-context`
  injects branch + git status at session start.
- Hook names in this section: validate-subagent-spawn, guard-shell, guard-git-commit-push, run-fast-checks, run-tests-after-test-engineer, review-verdict-notice, session-context

Hooks fail open by design: a broken hook warns but never blocks a turn. What can be denied
at the tool boundary (unknown subagent, missing report contract, forbidden commit/push) is
enforced; what is merely inadvisable ("small fix") stays a documented judgment call.

## What knowledge the spawned agent loads

This file decides *who* does the work. *What knowledge* that agent loads per task — AGENTS.md
+ `git status`, the curated graph query, the decision docs the graph edges point to,
source + tests, the analyses directory first on failure — is defined in
[`ai-workflow.md`](ai-workflow.md). Every spawned child follows that load order; the
persona preambles in `.vibe/agents/*.md` ("Load first" sections) name the concrete files
for their role.
