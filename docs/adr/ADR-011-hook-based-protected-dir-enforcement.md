# ADR-011: Protected-dir enforcement led by a file-tool pre_tool hook; shell rules fail toward allow; audit hook as instrument

**Status:** Accepted (2026-12-26) — direction adopted by human decision in the planning
session that produced [plans/guard-shell-protection](../plans/guard-shell-protection/plan.md);
 execution remains gated on that plan's measurement gates.

**Amends:** [ADR-009](ADR-009-protected-dir-enforcement-in-harness-config.md) **D1** — the
mechanism changes from "harness configuration instead" to "file-tool pre_tool hook primary,
harness config optional defense-in-depth". ADR-009 **D2** (rule-admission test), **D3**
(asymmetric failure modes) and **D5** (no enforcement claim before measurement) carry over
unchanged. ADR-009 D4 (read-only content risk accepted) is untouched.

**Related:** [ADR-007](ADR-007-protected-dir-write-targets.md) (textual write-target rules —
superseded in part by D2 below), [ADR-006](ADR-006-deny-matrix-semantics.md) (deny-matrix
boundary), [ADR-008](ADR-008-jq-required-bash-floor.md) (jq-only, fail-open contract).

## Context

ADR-009 (2026-12-25) moved protected-dir enforcement out of the deny matrix into harness
configuration: file-tool `denylist` scoped to the write tools, `sandbox.filesystem` `read`
rules for shell writes. Verified on the installed build on 2026-12-26, that direction has
three gaps:

1. **The sandbox half is inert.** `vibe/core/sandbox/` contains the policy resolver
   (`_layers.py`, `_policy.py`, `_resolver.py` read `[sandbox.filesystem]` rules and a
   `default`) but no enforcement backend is wired into the tool layer; the companion idea
   measured `sandbox.enabled` defaulting to `false`. Shell writes into protected dirs have no
   harness enforcement today.
2. **The denylist half covers file tools only.** `[tools.write_file]/[tools.edit].denylist`
   says nothing about `bash -c 'cp x references/y'`.
3. **The auto-approve behavior is contradictory across sources.** The `vibe:vibe` skill
   states that under `--auto-approve` calls run "without consulting allowlists or denylists";
   the target-runtime approval gate (`app_server/approvals/gate.py`, `_decide`) consults
   per-call rules for builtins and returns a denylist `deny` **before** the
   `mode.bypass()` early-allow. The local runtime is unverified. Hook execution
   (`app_server/_hook_runner.py`) contains no approval-mode check in either path.

Over-denial remains the primary risk (ADR-009 Context: a guard that blocks legitimate work
teaches agents to spell around it — measured on this repo's own dogfood re-render and on the
abandoned branch's probes). The abandoned resolve-then-compare branch additionally proved:
two enforcement shapes never stay equal, and fail-closed-on-ambiguity paths (degenerate dir
→ coarse ERE fallback) are where over-denial hides.

## Decision

**D1 — File-tool pre_tool hook is the primary protected-dir enforcement.** A new hook
matching `re:write_file|edit` decides by **path identity** from `tool_input.file_path` — a
single path, not a command string, so the spelling families that defeated five review rounds
(path-qualified verbs, `cd`-relative targets, 8.3 names, `\\?\` prefixes) do not exist at
this layer. Normalization is builtin-only (strip `./`, collapse `..` against the hook cwd,
case-fold on Windows, strip trailing slashes). **Un-normalizable input allows** (`$`,
backtick, glob characters, `~`, drive-relative, `\\?\`/UNC, 8.3 segments): fail toward
ALLOW, never toward DENY. Symlink targets are an accepted residual. Harness config
denylists become optional defense-in-depth, not the primary mechanism. Rationale: hooks
carry no approval-mode check, so this layer is policy-independent — unlike config denylists,
whose auto-approve behavior is contradictory across sources (Context 3).

**D2 — The shell guard keeps only command-shaped catastrophic rules.** `eval`/`iex`,
root-`rm`, force-push, `{{FORBIDDEN_COMMAND_RULES}}` — per ADR-009 D2's admission test. All
path-deciding rules leave it. Re-baselined on mainline: template 127 → ~85 lines;
`stack/hooks/lib.sh` (177 lines, already jq-only) loses nothing — `regex_escape` stays
(called by `Guard-Git-Commit` and both test suites).

**D3 — A conservative shell rule is a gated experiment, not a shipped rule.** *(Revoked
2026-12-27 by [ADR-014](ADR-014-option-e-shell-rule-removed.md): the experiment was run,
admitted, shipped, and removed before release.)* Prove-it-or-
allow: deny only literal, cwd-anchored, unambiguous write targets; **any ambiguity allows**,
never a coarse fallback. Single shape, builtin-only, size cap in characters with
skip-on-cap. Admitted only after a measured false-positive matrix per ADR-009 D2
(threshold: human-confirmed, proposed zero).

**D4 — A post_tool audit hook ships with the reshape.** Log-only, never denies: records
shell commands mentioning protected dirs to a gitignored log, producing real bypass and
false-positive data for every future admission decision (past decisions were argued from
hypothetical vector matrices).

**D5 — One shape only; fail toward ALLOW everywhere.** No coarse fallback, no dual-shape
contract, no fail-closed-on-ambiguity path in any new rule.

**D6 — Perf budget as a written constraint.** Builtin-only decision path, one jq spawn per
hook run, size cap in characters with skip-on-cap; recorded in `CONSTRAINTS.md`.
Measured precedent: builtin-only proto 84 ms vs ERE hook 192 ms
(analyses/root-aware-target-resolution.md, Phase 0 record) — the ERE patterns were the
limiter, not spawns.

**D7 — `PROTECTED_DIR_LIST` re-pointed at the file-tool hook template** *(amended
2026-12-26 by human decision recorded in
[plans/guard-shell-protection](../plans/guard-shell-protection/plan.md) section 6, answer 4:
the placeholder is renamed `READONLY_DIR_LIST`)* — the rename ripples through the render
validation class, placeholder-parity test, init interview, detection map, test pins and
docs (plan Task 2.3); the implementation-phase ADR records it. The symlink residual in D1
was likewise confirmed accepted by human decision 2026-12-26 (answer 3).

**D8 — ADR-009 D3 and D5 unchanged.** Fail-open + loud for guard hooks; `strict = true` only
for `guard-git-commit-push` after non-zero failure exits. No doc may claim shell-write
enforcement until the sandbox trial measures a backend.

## Alternatives considered

- **Config-only (ADR-009 D1 original).** Insufficient today: no shell-write coverage (Context
  1–2) and contradictory auto-approve behavior (Context 3). Kept as optional
  defense-in-depth and as the future home of `sandbox.filesystem` rules once a backend exists.
- **Resolve-then-compare helper (abandoned branch).** Built, measured, reviewed five rounds,
  abandoned: premise cost (modelling the shell), dual-shape drift, fail-closed fallbacks.
  Its builtin-only perf data (84 ms) is reused as the D6 precedent.
- **Status quo textual ERE.** Over-denial measured (blocked this repo's own dogfood
  re-render); the ERE patterns were the hook's perf limiter.
- **Warn-only soft signals.** For `pre_tool`, `system_message` is a UI note; the model
  reliably sees only deny reasons — not an enforcement mechanism.
- **Post-hoc detection only.** Detection without prevention; kept as the D4 instrument, not
  as enforcement.

## Consequences

- **Coverage shape changes.** File-tool writes into protected dirs: denied, under every
  approval policy (D1). Shell writes: catastrophic commands denied (D2); literal unambiguous
  targets were denied only while D3's experiment was admitted (it was admitted and then
  removed — ADR-014); everything else is an accepted, documented
  residual until a sandbox backend exists (D8).
- **The reshape's multi-file cut shrinks.** `PROTECTED_DIR_LIST` is retargeted, not retired
  (D7): no placeholder-parity removal, no validation-class deletion, no interview-question
  removal — only re-pointing and wording.
- **Auto-approve question stays open** until the plan's Task 0.1 probes it empirically; D1
  does not depend on the answer.
- **Rendered hooks are project-owned:** the release needed a `migrations` note and version
  bump *(superseded 2026-12-27: plan Task 6.1 amended by human decision — no migrations
  note, sole-user repo with no initialized projects; see CHANGELOG Unreleased and ADR-014)*.
  "Merged" is not "deployed" remains true for any future deployed project.
- **Docs discipline:** no ADR, README, AGENTS.md or hook comment may claim protected-dir
  enforcement beyond what each layer measurably does (ADR-009 D5 carried over).
