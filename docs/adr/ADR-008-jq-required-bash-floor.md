# ADR-008: jq required, bash >= 5.2 floor for the project surface

**Status:** Accepted (2026-12-22, human decisions recorded in
[docs/plans/bash-project-surface/bash-surface-simplification/plan.md](../plans/bash-project-surface/bash-surface-simplification/plan.md)
section 12)

**Supersedes:** the jq-optional invariant of [ADR-002](ADR-002-bash-project-surface.md) D5 and
the jq-optional decision of `docs/plans/bash-project-surface/bash-modernization-followup/plan.md` section 8.
(Numbered ADR-008 because ADR-007 is the slice-8 protected-dir record; the simplification
plan's references to "ADR-007" for this decision mean this record.)

**Related:** [ADR-003](ADR-003-keep-awk-batch-dont-rewrite.md) (superseded by the
[jq-only render engine plan](../plans/jq-only-render-engine/plan.md), the follow-up rewrite this
ADR named), [ADR-006](ADR-006-deny-matrix-semantics.md)
(deny-matrix semantics unchanged).

## Context

The project surface carried two hook-side JSON implementations: a jq path and a bash/awk
fallback in `stack/hooks/lib.sh`, with per-helper branching and degradation guards. Audit
finding H-2 measured the cost of the fallback: on a default Git for Windows install (jq
absent) the awk scanner mangled `\uXXXX` wire escapes, so a payload like `\u002d\u002dforce`
inspected literal while Vibe executed the decoded `--force` — every deny rule was silently
bypassed (`docs/analyses/bash-project-surface-audit-walkthrough.md`, theme 2). The
simplification plan's goal is complexity down first: one JSON implementation, a roughly
halved `lib.sh`, fewer hooks, the deny-matrix at its current strength.

The human confirmed on 2026-12-22 (plan section 12, decisions 1 and 2): jq becomes a required
prerequisite, and a runtime without jq emits one system_message warning per hook run and then
fails open per the hook contract. The human also declared bash <= 4.3 out of scope, encoded here
as a checked bash >= 5.2 floor (decision D2 below).

Dependency posture (swarm research, plan section 5): requiring jq makes vibe-stack stricter on
hook dependencies than every surveyed agent, none of which require more than a plain shell.
The human accepted this on 2026-12-22; the H-2 evidence carries the decision.

## Decision

- **D1 — jq is a required prerequisite.** `vibe-stack-init` checks `command -v jq` before
  rendering and aborts with per-OS install commands: `winget install jqlang.jq` on Windows,
  `apt install jq` on Debian/Ubuntu, `dnf install jq` on Fedora, `brew install jq` on macOS.
  jq is a ~4 MB static binary, not shipped with Git for Windows. The gate also runs a
  functional probe (`printf '{"a":1}' | jq -e -j '.a'`, output-asserting): a present-but-broken,
  pre-1.6 (no `-j` flag), or no-op jq aborts at init instead of failing open silently at
  runtime (plan section 13). The probes target accidental breakage, not adversarial PATH
  control — an attacker who can place an executable named `jq` on PATH already has code
  execution as the user (ADR-006 D4 threat model). `stack/hooks/lib.sh` deletes
  the awk JSON scanner and the `_JSON_TOPSCAN` machinery, the per-helper `command -v jq`
  branching, and the `declare -F` degradation guards for JSON helpers; JSON extraction becomes
  single-pass (one jq call per hook run emits every key the hook needs).
- **D2 — runtime without jq:** one system_message warning per hook run, then fail open per the
  hook contract (exit code + stdout JSON; plan section 12 decision 2). The same warning shape
  covers a jq that is present but environmentally broken (plan section 13); an
  unparseable payload with a working jq stays silent (L-1). A jq-less machine gets no
  deny-matrix enforcement at all — louder and more honest than the old silent
  escape-mangling bypass (H-2).
- **D3 — bash >= 5.2 enforced at init.** `vibe-stack-init` checks `BASH_VERSINFO` and aborts
  below 5.2 with a clear message. No new install on the target platforms (Git Bash 5.3.20,
  Debian 12 5.2.15, Ubuntu 24.04 5.2.21, measured). The bash <= 4.3 compatibility idioms —
  the L-14 empty-array form `${arr[@]+"${arr[@]}"}` and the old-bash comments — are deleted at
  their code sites.
- **D4 — hook deletions decided with this change** (plan section 12 decisions 4 and 5,
  gated on the plan's Task 4.1 runtime verification): Validate-Subagent-Spawn is deleted
  entirely (native Vibe rejects undefined config names with `subagent_type_not_found` and
  narrows spawn availability via `enabled_agents`/`disabled_agents` — both verified at
  runtime on Vibe 3.2.7; the spawn message-length rule moves to `templates/agents-md.template`
  prose, enforcement becomes prose rather than code, accepted for the complexity-down goal);
  Review-Verdict-Notice is dropped (verdicts remain visible in the transcript; reversible
  later if missed). Session-Context **stays**: the Task 4.1 verification measured that native
  `include_project_context` injects branch + main branch + recent commits but no
  working-tree status, so the D7 deletion precondition failed.

## Alternatives considered

- **Keep jq optional (ADR-002 D5 status quo).** Rejected — the awk fallback is the H-2
  silent-bypass vector and the second JSON implementation this change exists to remove.
- **Require jq only for the guard hooks.** Rejected — keeps two implementations and the
  per-helper branching; the complexity-down goal removes the fallback everywhere.
- **Fail closed when jq is missing at runtime.** Rejected — reverses the fail-open hook
  contract (ADR-002) and would block all agent tool calls on a misconfigured machine; the
  one-warning fail-open was the human's explicit decision.
- **Lower bash floor (4.4) or keep the compatibility idioms.** Rejected — the human declared
  bash <= 4.3 out of scope; every target platform ships >= 5.2, so the idioms buy nothing.

## Consequences

- Init aborts on machines without jq or with bash < 5.2, naming the install command; docs
  (`docs/runtime-environments.md`, `README.md`) state both prerequisites.
- One hook-side JSON implementation; `lib.sh` roughly halves; one jq call per hook run.
- Hooks drop from 7 to 5 (Validate-Subagent-Spawn and Review-Verdict-Notice no longer
  rendered; Session-Context kept per D4).
- The render engine is jq-only: the follow-up rewrite plan named here was executed on
  `feat/jq-only-render-engine-v2` and superseded ADR-003 — JSON parsing, values validation,
  and the manifest hash join run in jq, template text substitution in in-process bash, and
  `skills/vibe-stack-init/scripts/awk/` is deleted. ADR-003's D4 golden-diff gate carried over
  as the acceptance method (automated in `test/golden-diff.sh`). The standing Debian run now
  gates jq version variance (1.6 vs 1.7+ number-literal preservation) instead of awk variance
  (mawk vs gawk) — see `docs/runtime-environments.md`.
- Rendered hooks and `hooks.toml` are project-owned and never overwritten: projects
  initialized before this change must re-render their hooks (or hand-edit them) when
  updating — the refreshed generic `lib.sh` no longer provides the JSON helpers the old
  rendered hooks call, so until re-rendered those hooks fail open. Generic files
  (`lib.sh`, `Session-Context.sh`) refresh via `vibe-stack-update`. No migration — no
  deployed projects exist (ADR-002 D4); shipped as minor 0.5.1 → 0.6.0 with a migrations
  note in `stack/manifest.json`.
- The jq-absent-specific deny-matrix residuals recorded in ADR-006 D4 / ADR-007 D3 (non-ASCII
  `\uXXXX` wire escapes, multi-line command truncation) are moot after this change: a jq-less
  runtime fails open entirely instead of inspecting mangled text.
