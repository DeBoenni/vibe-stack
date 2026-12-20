# Skills overview — the 71 process skills in `stack/skills/`

All skills are class `generic`: copied 1:1 into `.vibe/skills/` of every initialized project,
follow the [agent-skills](https://github.com/addyosmani/agent-skills) format (`SKILL.md` + YAML
frontmatter `name`/`description`), and none sets `user-invocable: false`. The
`using-vibe-stack-skills` meta-skill carries the phase → skill routing map; invoke any skill by
name (`/test-driven-development …`) or let the model match your request against the frontmatter
`description`. Descriptions below are abridged from the skills' own frontmatter.

## Orchestrator and meta

| Skill | Use when |
|---|---|
| `vibe-mode` | Any non-trivial task spanning investigation, design, implementation, verification, or shipping — goal-first, playbook-routed (19 playbooks + `worker.md` live under the skill), principle-cited, verified work. Invoke by name at task start or point at it from `AGENTS.md` |
| `using-vibe-stack-skills` | Starting a session, or deciding which skill/workflow applies to the work at hand (discovery index + routing map) |

## Principles (24 redirect one-pagers, cited mid-task by name)

`principle-attack-the-premise` · `principle-boundary-discipline` · `principle-build-the-lever` ·
`principle-encode-lessons-in-structure` · `principle-exhaust-the-design-space` ·
`principle-experience-first` · `principle-explain-the-number` · `principle-fix-root-causes` ·
`principle-foundational-thinking` · `principle-guard-the-context-window` ·
`principle-laziness-protocol` · `principle-make-operations-idempotent` ·
`principle-migrate-callers-then-delete-legacy-apis` · `principle-minimize-reader-load` ·
`principle-model-the-domain` · `principle-never-block-on-the-human` ·
`principle-outcome-oriented-execution` · `principle-prove-it-works` ·
`principle-redesign-from-first-principles` ·
`principle-separate-before-serializing-shared-state` · `principle-sequence-verifiable-units` ·
`principle-subtract-before-you-add` · `principle-test-behavior-not-implementation` ·
`principle-type-system-discipline`

## Process skills (adopted from a prior private project, 20)

| Skill | Use when |
|---|---|
| `interview-me` | An ask is underspecified — one-question-at-a-time interview until the intent is clear |
| `idea-refine` | An idea is still vague; stress-test assumptions before committing to a plan |
| `spec-driven-development` | Starting a new project/feature/significant change with no specification yet |
| `planning-and-task-breakdown` | You have a spec or clear requirements and need implementable tasks |
| `test-driven-development` | Implementing any logic, fixing any bug, changing any behavior (red-green-refactor) |
| `incremental-implementation` | A change touches more than one file — deliver in thin, verifiable slices |
| `debugging-and-error-recovery` | Tests fail, builds break, anything unexpected |
| `code-review-and-quality` | Before merging any change |
| `code-simplification` | Code works but is harder to read/maintain than it should be |
| `security-and-hardening` | Anything accepting untrusted data, auth, sessions, external integrations |
| `git-workflow-and-versioning` | Committing, branching, conflicts, PRs |
| `shipping-and-launch` | Preparing a production launch / pre-launch checklist |
| `observability-and-instrumentation` | Adding logging, metrics, tracing, alerting; production features |
| `documentation-and-adrs` | Recording ADRs and the reasoning behind design choices |
| `deprecation-and-migration` | Removing old systems/APIs, migrating users or schemas |
| `constraint-driven-development` | Establishing the project's measurable quality floor (`CONSTRAINTS.md`) |
| `context-engineering` | New session, degrading output quality, task switches, compaction |
| `doubt-driven-development` | Stress-testing a plan — fresh-context adversarial review before it stands |
| `source-driven-development` | Verifying an approach against official docs before implementing |
| `using-vibe-stack-skills` | (meta — see above) |

## Situational skills (ported from pstack, 26)

| Skill | Use when |
|---|---|
| `how` / `why` / `teach` / `recall` | Codebase walkthroughs, design rationale, plain explanations, reconstructing context from the record |
| `swarm` / `arena` / `interrogate` | Fan-out: N parallel workers with one report / N candidates with best-parts grafted / multi-model adversary review with proven findings only |
| `architect` / `blast-radius` | Design types and module shape before code / prove what a change could break by running real code |
| `benchmark-checklist` / `show-me-your-work` | Vetting a measured number before reporting it / keeping a reviewable TSV decision trail |
| `create-verification-skill` / `maintain-verification-skill` / `create-formal-verification-skill` / `maintain-formal-verification-skill` | Project-local "drive the app like a user" verification skills, lightweight and formal |
| `sharpen` / `reframe` / `in-your-own-words` | Deepening a prompt, borrowing expert vocabulary, restating the goal to confirm understanding |
| `correct` / `reflect` / `figure-it-out` | Making recurring mistakes impossible via structure / mining the session for durable learnings / designing an auditable playbook when none fits |
| `unslop` / `no-prose` / `no-comments` / `technical-writing` / `typescript-best-practices` | Writing hygiene: cut AI tells, replace prose with enforceable structure, strip deletable comments, layered doc standards, TS practices |

Provenance: which upstream file each skill came from and in which mode —
[plans/pstack-adoption/adoption-map.md](plans/pstack-adoption/adoption-map.md) (historical).
