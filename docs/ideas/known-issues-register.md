# Idea: a known-issues register (`docs/known-issues.md`) — open bugs + security findings in one queue

> **Status: idea — not promoted to a plan, nothing decided beyond this page.** Companion
> conventions: [knowledge-layers-convention.md](../knowledge-layers-convention.md) (layer 2,
> canonical artifact map), [troubleshooting.md](../troubleshooting.md) (what this register is
> *not*). The blocking/non-blocking carve-out below amends
> `stack/skills/debugging-and-error-recovery/SKILL.md`.

## Problem

Findings from development — bugs and security findings — have no live home today:

- A bug found in passing during a session is either fixed inline (the session leaves its goal;
  agents in execution mode lose the bigger picture) or simply forgotten.
- Audit findings use severity classes H-x / M-x / L-x
  ([analyses/bash-project-surface-audit.md](../analyses/bash-project-surface-audit.md)) and ADRs
  reference them via `Remediates:` lines, but only *closed* findings are recorded that way; open
  ones live parked in plan documents (e.g. L-26, "for a future slice", per the ADR-005 addendum).
- [troubleshooting.md](../troubleshooting.md) is the user-facing instruction set for failure
  modes of the *installed* stack, each with its fix — not a development register.
- `docs/analyses/` holds post-mortems of resolved incidents, not the open queue.

Result: no single overview of what is broken or exposed, no classification to batch fixes by
area and severity, and fresh sessions re-debug known bugs because they cannot see them.

## Idea

One register file per project, `docs/known-issues.md`, class `template` when rendered by
vibe-stack-init (project-owned; `vibe-stack-update` never overwrites it):

1. **Overview table** — the classification instrument:

   | ID | Class | Severity | Area | Status | Summary |

   `class`: `bug` | `security`. `severity`: high | medium | low, aligned with the audit's H/M/L
   classes so audit findings, register entries and ADR `Remediates:` lines cross-reference.
   `status`: `open` | `triaged` | `fixed` | `wontfix` | `duplicate`. `area`: render engine |
   hooks | manifest & tests | skills & personas | docs | release. Sorted open-first by severity,
   then age. Fixed entries stay in the table with their commit link — the trail remains.

2. **Detail sections** per entry — `BUG-###` / `SEC-###`, numbered in discovery order, written
   for a fresh reader (full repro / exploit preconditions, observed vs. expected, suspected
   cause, evidence links into `docs/analyses/`). SEC entries add asset + STRIDE category per
   `.vibe/references/security-checklist.md`.

3. **Rules** (the part that keeps it safe next to the stop-the-line rule):
   - Blocking findings — broken build/suite, blocked current task, realistically exploitable
     security issue — are fixed **now** per `debugging-and-error-recovery`. The register is only
     for findings that do **not** block the work in progress.
   - In the finding session: register, don't fix; then continue the original task.
   - Review in a fresh session whose only inputs are the register and `git status` — at the
     start of a new feature branch, or when open entries pass 10, whichever comes first. Each
     open entry gets exactly one outcome: `triaged`, `fixed` (commit + ADR/analysis link),
     `wontfix` (reason), or stays `open`.

## What promoting this into vibe-stack touches

| File | Change |
|---|---|
| `templates/docs-known-issues-md.template` (new) | the register with rules + empty overview; render target `docs/known-issues.md`, mode `render`, class `template` |
| `skills/vibe-stack-init/references/install-map.json` | +1 row for the new target |
| `templates/agents-md.template` | knowledge-map line naming `docs/known-issues.md` (the vibe-config guard test then enforces the path exists) |
| `templates/references/ai-workflow.md.template` | load-order step 5: on failure, check open register entries before debugging |
| `templates/references/security-checklist.md.template` + `stack/skills/security-and-hardening/SKILL.md` | security findings found during development are registered as `SEC-###`, not just checked off |
| `stack/skills/debugging-and-error-recovery/SKILL.md` | amend the rationalization table ("I'll fix it in the next commit" → "Fix it now") with the blocking/non-blocking carve-out — without this the stack contradicts itself |
| `docs/knowledge-layers-convention.md` | canonical artifact-map row: which skill writes register entries, at which path |
| `stack/manifest.json` migrations + `test/regenerate-manifest.ps1` + suite | template change requires manifest regen; the "no project-specific content in templates" guard applies; existing projects get the file at next init (migration note) |

Repo-local first step (cheaper; validates the format before it ships): add
`docs/known-issues.md` in this repo + the AGENTS.md knowledge-map line + a `docs/README.md` index
row, and seed the overview with the known open leftovers (e.g. audit L-26).

## Open questions

1. **Name**: `docs/known-issues.md` (covers bug + security classes) vs `docs/bugs.md` (simpler,
   but bug-only connotation).
2. **Render always or interview-gated?** A register nobody reviews is worse than none. An init
   interview question (`RENDER_KNOWN_ISSUES`?) lets projects with an external tracker opt out —
   but then the AGENTS.md knowledge-map line must be conditional too, because the guard test
   enforces every named path to exist.
3. **Relationship to an external issue tracker**: the register stays the in-repo queue; entries
   may link out. One sentence in the template settles it.
4. **Scale**: single file until ~30 entries, then split to `docs/known-issues/<ID>.md` with the
   register file as index. Not built now.
5. **Seeding**: which historical open findings (audit leftovers parked in plans) become the first
   rows, and who decides a finding is open vs already covered by an accepted ADR?

## Acceptance criteria for promotion to a plan

- The register renders into a demo project at `docs/known-issues.md`, class `template`, and a
  `vibe-stack-update` run leaves a project-edited register untouched.
- The vibe-config guard test fails when the AGENTS.md knowledge-map line names the register but
  the file is absent; passes when both exist.
- `debugging-and-error-recovery` and the register rules no longer contradict: one carve-out,
  stated once, in the skill.
- Suite green: `pwsh -NoProfile -File test/run-tests.ps1` (from Git Bash on Windows) and
  `bash test/vibe-config.tests.sh`.
