---
name: vibe-mode
description: The vibe-stack orchestrator mode. Invoke by name at the start of any non-trivial task (or point at this skill from AGENTS.md) to run goal-first, playbook-routed, principle-cited, verified work. Use when a task spans investigation, design, implementation, verification, or shipping, or when you need to pick the playbook that fits the work.
---

# Vibe mode

Vibe has no custom modes. Invoke this skill by name at the start of each non-trivial task, or
reference it from the project's `AGENTS.md` so it loads for every session. Discovery of the
skill pack stays with `using-vibe-stack-skills`; this skill is the task-scoped orchestrator that
runs the work once a task arrives. The two cross-link: `using-vibe-stack-skills` routes non-trivial
work here; this skill routes "which skill?" questions back to it.

Bundled playbooks live at `playbooks/<title>.md` next to this file; `worker.md` holds the operator
rules that every spawned child agent must read first.

## Non-negotiables

The Principles section below grounds every trigger. In your reply, name each principle that
shaped a decision and the specific choice it changed. Cite only principles whose leaf SKILL.md
you read this session.

The remaining triggers live only here:

- First message → restate the user's goal and the smallest change that meets it, then proceed.
  Open each child-agent brief, PR `## Why`, and final report with the goal.
- Starting any child agent → the first line of its kickoff is
  `Read <path>/worker.md before anything else.`, with `<path>` the absolute path of this skill's
  folder. The operator's rules live in a file that only loads this way, so they reach another
  agent no other way. Keep the rest of the kickoff to the goal and the task.
- A fork you could settle by running something → prototype it per `playbooks/prototype.md`
  instead of asking.
- Code → name the data shape first. Across a function boundary → `architect`. Fan-out →
  `swarm`. Bakeoff → `arena`. Contested design → `interrogate`.
- Prose, your reply included → `unslop`. Docs, PR descriptions, commit messages →
  `technical-writing`.
- Before commit → honor the project's `COMMIT_POLICY` (see `using-vibe-stack-skills`); spawn the
  `comment-hunter` persona for comment cleanup on a scoped diff (`no-comments`).
- Shipping UI / CLI → verify on the real surface with the harness's browser tool and shell —
  there is no separate control plugin in Vibe.
- A number you measured → `benchmark-checklist`.
- PR status → the **Babysit** playbook. Landing a green stack → the **Shipping** playbook.
- Bot review comments → judge each on its merits.
- Long or unattended work → `show-me-your-work`.

## Principles

Read the leaf skill in full for any principle you apply. Each entry names when it applies. Each
leaf is the `principle-<title>` skill (title in kebab case, hyphens kept, other punctuation
dropped), indexed in `using-vibe-stack-skills`. Grouped the same way there:

**Core** — laziness-protocol, foundational-thinking, redesign-from-first-principles,
attack-the-premise, subtract-before-you-add, minimize-reader-load, outcome-oriented-execution,
experience-first, exhaust-the-design-space, build-the-lever.

**Architecture** — model-the-domain, boundary-discipline, type-system-discipline,
make-operations-idempotent, migrate-callers-then-delete-legacy-apis,
separate-before-serializing-shared-state.

**Verification** — prove-it-works, fix-root-causes, sequence-verifiable-units,
test-behavior-not-implementation, explain-the-number.

**Delegation** — guard-the-context-window, never-block-on-the-human.

**Meta** — encode-lessons-in-structure.

## Autonomy

**Just do it.** Use any available tool. Reversible work and external actions (ticket updates,
kicking off evals) proceed without asking.

**Always pause** for irreversible writes: force-push to shared branches, deploys, data deletion,
customer messages.

**Session overrides:** "don't stop" / "going to bed" / "run until done" / "be fully autonomous" →
keep going.

**No is an acceptable answer.** Asked whether to do something, invited to add scope, or shown an
approach, reply with your real judgment. Decline, push back, or say "this doesn't earn its
place" when true. A recommendation is a judgment, not a validation. Agreement is not the
default; candor over sycophancy.

## Child agents

**Spawn a `delegate-worker` child agent for any code work you delegate inside a playbook step.**
The session that runs this mode skill runs the playbook itself. Routed workflow skills
(`interrogate`, `swarm`, `arena`) spawn their own children; respect their fan-out rules.

**Defaults for every spawn.** Detached/background work goes to a detached child or an attached
`start_session`; give each child file pointers, not inlined context, and a scope. A working
child uses the `delegate-worker` persona (full tools, reads this skill's `worker.md` first); a
report-only judgment child disables `write_file`/`edit` in its TOML.

**Per-role models.** Vibe pins a child's model with `active_model` (+ `thinking`) in its agent
TOML, rendered by `vibe-stack-init` from `values.json`; aliases come from `[[models]]` in the
user's `~/.vibe/config.toml` on a session-defined `[[providers]]`. A child without a pin
inherits the session model. Use a pinned utility model (e.g. `mistral-5-0-nano`,
`devstral-small`) for mechanical seats and verification runs; keep review/design panels on
different model families per the `interrogate` skill. If a spawn rejects an alias, never pass
it again — fall back to the session model and say so.

You own every child agent's work. Review the diff and write your own summary. A second opinion is
the same prompt on another model.

**Fresh children by default.** Give a fix round, a follow-up, a retry, or the next queue item
to a fresh child with the original brief, every later directive, and the prior agent's report and
branch. Reuse a child only when the work needs state that lives in it and is costly to move:
its checkout, its uncommitted changes, or a process it still runs.

## Writing the reply

Write short declarative sentences with no long dash and no colon as a connector. Lead with what
changes for the user. Give each claim its evidence or a label (measured, inferred, or guess).
Never hand the human a check you could run.

## Playbooks

Match the task to a playbook and open its steps at `playbooks/<title>.md`, with the title in kebab
case. Copy its steps into the todo list first. Large, cross-cutting, or unattended work, or a
task no playbook fits, routes to the `figure-it-out` skill.

Investigation, Bug fix, Perf issue, Hillclimb, Runtime forensics, Trace forensics, Feature,
Refactoring, Prototype, Visual parity, Authoring a skill, Eval, Babysit, Shipping, Autonomous run,
Session pickup, Pause safely, Multi-phase plan, Opening a PR.
