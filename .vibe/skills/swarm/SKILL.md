---
name: swarm
description: "Fan out N parallel workers, drain them, and return one report. Use for parallel coverage, races, gauntlets, and exploration: partition one job across workers, or race identical briefs."
---

# Swarm

## Start

Open a todolist with one entry per phase before launching anything.

1. Frame
2. Fan out
3. Aggregate
4. Report

## Phase A: Frame

1. State the done predicate and the artifact or report the swarm must return.

2. Choose the shape. Partition into slices, race N workers on identical briefs, or mix both. For a race or mixed shape, declare `first pass`, `rank all`, or `best-of` before spawning.

3. Pick the worker model. In Vibe, a child's model is pinned per role with `active_model` (+ `thinking`) in its agent TOML (rendered by `vibe-stack-init` from `values.json`; aliases come from `[[models]]` in `~/.vibe/config.toml`); a child without a pin inherits the session model. Mechanical swarm workers default to a pinned utility alias (e.g. `mistral-5-0-nano` or `devstral-small`); judgment seats keep the session model or their own pin. For a model race, name each arm's alias up front. If a spawn rejects an alias, never pass it again — fall back to the session model and say so. Pick each child's model for the job, per the Child agents section of the `vibe-mode` skill.

4. Give each worker its own writable output when it writes (own worktree via `start_session` with `placement: "new_worktree"`, or a scratch dir). When workers verify or measure commits, each brief names the exact SHAs. A measurement brief also names the method (sample count, what one sample is, order). The worker records both in its result.

## Phase B: Fan out

Spawn all N workers in one turn (child agents via `agents.spawn`, or sessions via `start_session`; at most 32 sessions per turn, nesting one level deep). Detached/background work goes to a detached child or session. A worker that needs the user's local machine runs in the current checkout (`current_checkout` / in-session child); one that must start from a non-default pushed branch gets its own worktree off that branch.

Every brief stands alone. Include the goal, scope, exact slice or race arm, how to verify, and what to report. Reports use `PASS`, `ISSUES`, or `BLOCKED` with evidence. A worker that can prove a defect reports `ISSUES` and lists every issue it can prove, not only the first.

If a worker drops out, proceed with N-1 and note it.

## Phase C: Aggregate

Read the terminal results. Drop a result that does not record the SHAs and method its brief names, and respawn that worker once. After a second miss, record a gap. A gap does not count as a pass. For coverage, every required slice needs a result. For a race, apply the selection rule declared up front. Use first pass, rank all, or best-of. Do not paste raw worker dumps.

## Phase D: Report

Return one consolidated in-chat report with a result table, issue one-liners, gaps or dropouts, and the race rule when used.
