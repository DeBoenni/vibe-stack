# ADR-014: Option E shell rule removed — shell-write protection rests on D + G + documented residual + sandbox backend

**Status:** Accepted (2026-12-27) — human decision in the review session that produced the
complexity analysis; implemented at commit `4184a17`.

**Amends:** [ADR-011](ADR-011-hook-based-protected-dir-enforcement.md) **D3** — revoked.
The gated experiment it authorized was run (plan Phase 4), admitted at a measured zero false
positives, shipped, and then removed after the evidence below. ADR-011 **D2** ("the shell
guard keeps only command-shaped catastrophic rules; all path-deciding rules leave it") is
thereby restored to full effect — Phase 4 had temporarily re-added a path-deciding stage
that D2 had just removed. ADR-011 **D1** (file-tool hook primary), **D4** (audit hook),
**D5** (one shape, fail toward ALLOW), **D6** (perf budget) and **D8** (no shell-write
enforcement claim before a measured sandbox backend) carry over unchanged — D8 is now the
operative shell-write policy.

**Related:** [ADR-009](ADR-009-protected-dir-enforcement-in-harness-config.md) D5 (no
enforcement claim before measurement — the principle that predicted this outcome),
[plans/guard-shell-protection](../plans/guard-shell-protection/plan.md) Phase 4 (the
reversed experiment) and its addendum.

## Context

ADR-011 D3 admitted option E as a gated experiment: a prove-it-or-allow stage in the shell
guard denying only proven literal cwd-anchored write targets, any ambiguity allowing. The
experiment ran (plan Phase 4, Tasks 4.1–4.3) and was admitted at zero measured false
positives on a 78-row matrix. What happened next is the evidence for this ADR:

1. **The admission evidence was invalidated by the first review round.** CP4 F1 proved two
   matrix rows mislabeled (unquoted backslash is a bash escape, not a path separator — the
   hook denied commands that wrote elsewhere). The zero-FP admission held only after
   relabeling. A rule whose admission evidence its own review round must correct is
   outpacing the process that is supposed to control it.
2. **Ten-plus patch rounds, each adding parser fragments.** CP4 F1–F3 (backslash guard,
   per-verb flag allowlists — an embedded coreutils flag-semantics database, canary
   routing), pre-PR fixes A–F (cd-like verb walk with a shell-keyword list, comment-semantics
   truncation, degenerate-ancestor canary, stdin-redirect skipping), and a parallel
   round-2 review (R1: a second quadratic perf bug — the paren-strip loop, ~105 s
   extrapolated at the size cap, the same class that disqualified the first integration at
   Task 4.3 with 293 s; R2: a pin that was vacuous as ordered). Each round made the rule
   more correct on the matrix and less maintainable in reality; the template grew 81 → 404
   lines and its header carried a ~30-line list of what it still cannot see.
3. **The false-negative residual list grew anyway.** Quoted targets, `$` substitution,
   backticks, backslash spellings, cd-like verbs (`pushd references && cp x y` allows),
   path-qualified verbs, wrapper verbs, attached redirects, `&>`, unknown flags — all
   documented ALLOW. The rule only ever caught the simplest literal shapes, which is
   exactly the case an honest agent hits by accident and exactly the case the audit hook
   (D4) already records.
4. **The theoretical ceiling is known.** Statically deciding write targets from command
   text is analysis of a Turing-complete language (bash parsing is undecidable —
   oilshell.org, "Parsing Bash is Undecidable"); no text-matching rule can be complete.
   Industry evidence matches: GuardFall (Adversa AI, June 2026) found a structural
   shell-injection bypass class that defeated the command-safety guardrails of 10 of 11
   popular open-source AI coding agents — an architectural pattern, not individual defects.
   The industry consensus is that deny rules are speed bumps, not security boundaries; the
   real boundary is OS-level sandboxing (Landlock, sandbox-exec, seccomp), which Codex
   ships by default and Claude Code offers.
5. **The threat model does not need the rule.** Against a deliberately evading agent,
   option E was nearly useless (quoting alone allows everything) — the boundary must be the
   OS sandbox, a harness feature this stack cannot build (ADR-011 Context 1, D8). Against
   an honest agent making accidental mistakes, the file-tool hook (D1) covers the primary
   write path with no parsing problem at all, and the audit hook (D4) records shell
   attempts for human review.

## Decision

- **Option E is removed.** `Guard-Shell-Command` returns to its post-Phase-3 shape: 81
  lines, command-shaped catastrophic rules only (`eval`/`iex`, root-`rm`, force-push,
  `{{FORBIDDEN_COMMAND_RULES}}`). ADR-011 D2 is fully in effect; no path-deciding rule
  returns to the shell guard.
- **Shell-write protection is: D + G + documented residual + sandbox backend.**
  Guard-File-Write (ADR-011 D1) denies file-tool writes by path identity under every
  approval policy; Guard-Shell-Audit (D4) logs shell commands mentioning protected dirs;
  shell writes into protected dirs beyond the catastrophic rules are an accepted, documented
  residual (ADR-011 D8) until a harness sandbox backend exists and is measured — the only
  path to claiming shell-write enforcement.
- **No replacement text-matching rule may be admitted without new evidence.** Any future
  proposal to re-add shell-command path decoding must cite what changed since this ADR
  (e.g. a measured sandbox backend, or audit-log data showing real bypass attempts that
  D + G demonstrably miss) — not another vector matrix.
- **The probe matrix is kept as historical evidence** (`optionE-probe-matrix.tsv`,
  annotated), not deleted: it is the record of what the experiment measured and what its
  review rounds found.

## Alternatives considered

- **Freeze option E's deny coverage** (fix false positives only, never add coverage).
  Rejected: the rule's value was its deny coverage; frozen, it is a perf cost and a review
  surface with no benefit over the audit log.
- **Shrink option E to a minimal literal rule** (unflagged two-operand cp/mv/rm/tee only).
  Rejected: still a parser fragment with a residual list, still invited evasion-driven
  patching; the accidental case it caught is already covered by D + G + human review.
- **Keep option E as shipped.** Rejected: the arms-race evidence above — every review round
  produced new findings after admission, and the FN residual list grew regardless.

## Consequences

- **~1,350 lines deleted** across the template, dogfood hook, and three test files
  (commit `4184a17`); the shell guard's perf profile returns to the pre-Phase-4 baseline
  (the ~2.1 s at-cap worst case and the ERE-loop cost observations go with it).
- **The Pre-PR fix C degenerate-ancestor canary survives in Guard-File-Write only** — its
  shell half died with the rule; the file-write half's pins were kept.
- **README/AGENTS/docs discipline unchanged** (ADR-011 D8): no doc may claim shell-write
  enforcement; the residual is documented, not hidden.
- **Process hazard found during removal (follow-up, not fixed here):** the dogfood
  suite's "no unresolved placeholders" scan covers all of `.vibe/`, and the gitignored
  `guard-audit.log` records shell commands verbatim — any investigation command that
  mentions a protected dir and contains a `{{PLACEHOLDER}}` pattern pollutes the log and
  trips the pin. The scan should exclude the audit log (or the log should live outside
  `.vibe/`); recorded here so the next session does not rediscover it.
  *(Resolved later in the same branch, commits `9def9f6`/`5fc08fb`: the scan now excludes
  the log by exact path, with a planted-literal proof recorded in plan Task 6.2.)*
- **Rendered hooks are project-owned:** existing projects would keep their rendered option E
  hook until they re-render; the Phase 6 migrations note was to say so *(superseded
  2026-12-27: Task 6.1 amended by human decision — no migrations note, sole-user repo with
  no initialized projects, so no installed base can strand).*
