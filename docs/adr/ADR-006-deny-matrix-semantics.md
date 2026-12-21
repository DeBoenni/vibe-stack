# ADR-006: Deny-matrix hardening — match the executed word, document the boundary

**Status:** Accepted (2026-12-21)

**Remediates:** audit findings M-1 (deny matrices bypassable via git global options and
shell quote semantics) and M-2 (git `core.quotePath` quoting defeats staged-file
patterns) in [docs/analyses/bash-project-surface-audit.md](../analyses/bash-project-surface-audit.md)
(fix slice 4).

## Context

The audit measured (reproduced on fix-branch HEAD `b9d7340`, fresh render): the deny
patterns match the raw command text, so `git -C sub push origin main`,
`git --git-dir=x push origin main`, `git push --''force origin main` all ALLOW while the
plain forms DENY; and a staged `dáta.log` is listed as `"d\303\241ta.log"`, whose
surrounding quotes defeat the `$` anchors of the forbidden patterns (ALLOW; `normal.log`
control DENY). Root cause class (shared with H-2): the matrices match raw text, not
executed semantics.

A first implementation pass was adversarially reviewed (security-auditor, code-reviewer,
interrogator — all report-only). The review measured two gaps in the first pass's claims:
the option fragment missed working global options (`-p`, `-P`, `--no-optional-locks`,
`--no-lazy-fetch`, `--no-advice`), and non-empty quote fragmentation (`'git' push …`,
`git push origin "ma"in` — execution-proven push to main) plus backslash word-splitting
(`\-\-force`) bypass the matching without being named in the residual list. This ADR
records the corrected decision after that review round.

## Decision

- **D1 — `normalize_cmd` (lib.sh).** Before matching, empty quote concatenations (`''`,
  `""`) are stripped from the decoded command string. Bash joins adjacent quoted
  fragments, so `--''force` executes as `--force`. Stripping never changes how bash
  joins adjacent fragments, but it is not semantics-preserving in general (measured):
  a standalone empty pair (`git '' status`) drops a real empty argument from the
  inspected text, and a pair inside the opposite quote type is literal text whose
  removal can add matches — over-denial, e.g. `git push origin "ma''in"` normalizes
  to `git push origin "main"` and hits the default-branch rule while bash executes
  the branch as `ma''in`. Execution is never affected — the string is only matched,
  and the deny direction is fail-closed. Quotes with content inside are deliberately
  untouched: non-empty quote fragmentation and backslash word-splitting still bypass
  text matching and are documented residuals (D4) — closing them needs shell-lexer
  fidelity whose false-positive trade-offs are rejected below. Applied in both
  command-matching hooks (Guard-Shell-Command, Guard-Git-Commit) behind a
  `declare -F normalize_cmd` guard, so an older lib.sh keeps the raw string and the
  patterns run in their pre-M-1 shape (fail-open contract, ADR-002) instead of
  disabling every rule.
- **D2 — `GIT_GLOBAL_OPTS` ERE fragment (lib.sh).** Deny patterns interpolate
  `git([[:space:]]+${GIT_GLOBAL_OPTS})*[[:space:]]+…` so git global options between
  `git` and the subcommand cannot hide a push/commit/force-push. The fragment covers
  the argument-taking forms `-C`/`-c` (attached or separate argument) and
  `--git-dir`/`--work-tree`/`--exec-path`/`--namespace`/`--config-env` (`=`-attached
  or separate), and the flag forms `-p`/`--paginate`, `-P`/`--no-pager`, `--bare`,
  `--no-replace-objects`, `--no-lazy-fetch`, `--no-optional-locks`, `--no-advice`,
  and the pathspec flags. **Option arguments are mandatory** in the fragment: this
  mirrors git semantics (those options require an argument) and stops ERE
  backtracking from reading the subcommand as an option argument —
  prototype-measured: with optional args, `git -C push status` matched a push
  pattern; the mandatory-arg allow-vectors are pinned in the repo-suite tests.
  The option list tracks the global options in git's usage line (verified on git
  2.56.1); print-and-exit options (`--html-path`, `--man-path`, `--info-path`, `-v`,
  `-h`, bare `--exec-path`) are deliberately excluded because no subcommand executes
  after them (measured: `git --html-path status` prints the doc path and exits).
  Options a future git adds are residual until the list is extended. Hooks
  reference `${GIT_GLOBAL_OPTS:-}` so an older lib.sh without the variable degrades
  to the pre-M-1 pattern shape instead of tripping `set -u` (fail-open contract).
  In Guard-Shell-Command the force-push rule moved out of the quoted rules heredoc
  (which cannot interpolate shell variables) into a prepended rule line; rule
  priority order is unchanged.
- **D3 — NUL-separated staged listing.** Guard-Git-Commit lists staged files with
  `git -c core.quotePath=false diff --cached --name-only -z` and reads them with
  `read -d ''`, so patterns match raw path bytes (non-ASCII names, embedded
  newlines) instead of the quoted form.
- **D4 — Documented boundary.** The matrix is defense-in-depth, not a security
  boundary. Residual evasions, all measured to still ALLOW post-fix: variable
  indirection
  (`f=--force; git push $f`, `rm -rf $HOME`); quoted option arguments that hide the
  subcommand (`git -C "" push …`, `git -c "x=y z" push …`); non-empty quote
  fragmentation (`'git' push …`, `git push origin "ma"in`); backslash word-splitting
  (`git push \-\-force …`); shell aliases, functions, subshells and encoded
  payloads; non-ASCII `\uXXXX` wire escapes on jq-less machines (H-2 residual);
  git global options a future git version adds. Legit-command allow-vectors
  (`git -C sub status`, `git -C sub push origin feature-x`, the mandatory-arg pins
  `git -C push status` / `git -C push origin main` / `git -C push --force status`)
  are pinned as ALLOW expectations in the committed tests so a future change cannot
  silently over-deny them; the evasion residuals are documented, not pinned. The
  residuals are named in `docs/runtime-environments.md` and, for the command-string
  classes, in both template headers.

## Alternatives Considered

- **Deny all git global-option forms outright.** Smallest diff, but denies legitimate
  read-only and feature-branch usage (`git -C sub status`, `git -C sub push origin
  feature-x`). Rejected: over-denial breaks cooperating-agent workflows.
- **Optional option arguments in the fragment.** Prototype-measured false positives via
  ERE backtracking (`git -C push status`, `git -c push.status=x status` matched push
  patterns). Rejected; mandatory args match git semantics exactly.
- **Normalize the string by deleting global options instead of embedding the fragment
  in patterns.** Mutation risks false positives from rewritten text and duplicates
  parsing logic; pattern-embedded matching keeps one ERE dialect (ADR-002 D5b) and
  leaves the inspected string intact for reasons/messages. Rejected.
- **Full quote/backslash normalization (strip content-bearing quotes and backslash
  escapes).** Rejected: not semantics-preserving (`"a b"` word-splitting, `"*"`
  globbing, `"$HOME"` expansion, `\"` escapes are all context-dependent), so it
  trades bypasses for false positives on legit commands; complete closure requires a
  shell lexer, which is out of scope for a text-match guard. These vectors are
  documented residuals (D4) instead. A human decision to fund lexer-grade
  normalization would be a new slice.
- **Fix only the measured instances** (`-C`, `--git-dir`, `--force` only). Rejected per
  fix-the-class: the fragment covers git's documented global-option family as of the
  measured version, pinned by sample vectors.

## Consequences

- Every bypass vector named by the audit and by the review round now DENYs
  (measured post-fix probe, 40/40 expectations, including `-p`/`-P`/
  `--no-optional-locks`/`--no-lazy-fetch`/`--no-advice` and `&&`-compound forms);
  regression coverage lives in `defaults.json` deny samples, the rendered guard
  suite (M-2 staged-file test + over-denial control), and three repo-suite
  Test-Cases with deny and allow/pin vectors.
- `lib.sh` gains two API additions (`normalize_cmd`, `GIT_GLOBAL_OPTS`); rendered
  template-class hooks reference them defensively (`declare -F` guard,
  `${GIT_GLOBAL_OPTS:-}`), so old-lib.sh/new-hook combinations keep pre-M-1
  enforcement and fail open instead of erroring.
- Legit commands with global options keep working: allow and mandatory-arg pin
  vectors are part of the committed tests.
- Residual risk accepted and documented (D4): deliberately evading commands
  (quote fragmentation, backslash splitting, variable indirection, aliases,
  encoded payloads) can still bypass text matching; the human review + fail-open
  contract remain the boundary. Closing those classes needs lexer-grade
  normalization — a product decision for a future slice, not silently absorbed here.
- Measured on Git Bash (bash 5.3.20, gawk 5.4.2, git 2.56.1, jq absent) only; mawk
  class tracked in slice 7 / M-4; the option list tracks git 2.56.1's usage line.
