# Plan: hook-based protected-dir enforcement (options D/E/G) + guard-shell reshape

> **Historical record — EXECUTED 2026-12-27, merged via PR #2, released in 0.7.0.**
> Phases 0-3 and 5 executed as recorded; Phase 4 (option E) reversed per the addendum
> below (ADR-014); Phase 6 release mechanics done 2026-12-27 (Task 6.1 amended: no
> migrations note, sole-user repo; Task 6.2 final gate below). Promotes and supersedes in part
> [ideas/guard-shell-hook-reshape.md](../../ideas/guard-shell-hook-reshape.md) and re-scopes
> [ideas/vibe-project-config-render.md](../../ideas/vibe-project-config-render.md).
> Decision record: [ADR-011](../../adr/ADR-011-hook-based-protected-dir-enforcement.md)
> (amends [ADR-009](../../adr/ADR-009-protected-dir-enforcement-in-harness-config.md) D1;
> ADR-009 D2/D3/D5 carry over unchanged).
> Evidence: [analyses/root-aware-target-resolution.md](../../analyses/root-aware-target-resolution.md)
> (abandoned-branch measurements), installed-build verification 2026-12-26
> (`vibe/core/sandbox/` resolver without enforcement backend; `app_server/approvals/gate.py`
> denylist-before-bypass order; `app_server/_hook_runner.py` has no approval-mode check).
> Update 2026-12-26: Phase 5 (run-fast-checks once per turn) added after the dogfood
> hand-edit on this branch (commit c208825); see decision D10.
> Update 2026-12-26: all six open questions answered by human decision (see section 6);
> D3 amended — the placeholder is renamed `READONLY_DIR_LIST`.
> **Update 2026-12-27: PHASE 4 (OPTION E) REVERSED — rule removed (commit `4184a17`).**
> Human decision in the complexity-review session: the option E prove-it-or-allow shell
> rule is deleted; `Guard-Shell-Command` returns to its post-Phase-3 shape (81 lines,
> command-shaped catastrophic rules only). Shell-write protection rests on option D
> (Guard-File-Write, path identity) + option G (Guard-Shell-Audit, log-only) + the
> documented residual + a harness sandbox backend when one exists (ADR-011 D8).
> Decision record: [ADR-014](../../adr/ADR-014-option-e-shell-rule-removed.md)
> (revokes ADR-011 D3; restores ADR-011 D2 to full effect). Rationale in brief: 10+
> patch rounds after admission each added parser fragments and two quadratic perf bugs
> while the FN residual list grew anyway; bash write-target analysis is undecidable in
> general and the industry evidence (GuardFall 2026: 10 of 11 agents' command
> guardrails bypassed) points to OS-level sandboxing as the only real boundary.
> Phase 4's task text below is kept inline as the historical record, annotated as
> reversed; the dated checkpoint-review and Q&A notes below are historical records of
> their dates, not current-tense claims; the probe matrix (`optionE-probe-matrix.tsv`) is
> kept as annotated historical evidence. Phases 0-3 and 5 are unaffected and remain executed.
> The archify diagram snapshots below: `archify-hooks-current/` was regenerated from the
> `5fc08fb` tree, committed as `522aa6c` (all four finalize gates pass; not visually reviewed) and
> depicts the post-ADR-014 state; `archify-hooks-before/` (pre-plan) and
> `archify-hooks-target/` (planning-time target, incl. option E as planned) remain
> historical snapshots.
> Diagrams (archify workflow, automated gates passed 2026-12-26, not visually reviewed):
> [before the plan](archify-hooks-before/hooks-before.html) · [target end state](archify-hooks-target/hooks-target.html) · [current state](archify-hooks-current/hooks-current.html).

## 1. Overview

Protect the project's read-only directories (this repo: `references/`) from writes through
three hook layers, and reshape `Guard-Shell-Command` to command-shaped catastrophic rules only:

- **Option D — file-tool guard (primary enforcement).** A new `pre_tool` hook on
  `write_file`/`edit` denies writes into protected dirs by **path identity** — it reads
  `tool_input.file_path` directly, so no command-string modelling and none of the spelling
  families that defeated five review rounds on the shell side. Hooks carry no approval-mode
  check in the harness, so this layer is policy-independent.
- **Option E — conservative shell rule (gated experiment).** *(Reversed 2026-12-27, ADR-014 — removed before release; see the top addendum.)* A prove-it-or-allow rule in the
  shell guard: deny only literal, cwd-anchored, unambiguous write targets; **any ambiguity
  allows** (never a coarse fallback). Admitted only after a measured false-positive matrix
  per ADR-009 D2.
- **Option G — audit hook (instrument).** A `post_tool` hook on the shell tools that **logs,
  never denies**, commands mentioning protected dirs — real bypass/false-positive data for
  every future admission decision.
- **Reshape.** The shell guard keeps only `eval`/`iex`, root-`rm`, force-push and
  `{{FORBIDDEN_COMMAND_RULES}}`; all path-deciding rules leave it.

Sequencing principle: instrument first (G), protection second (D), removal third (reshape —
only once D is verified, so file-tool coverage never gaps), experiment last (E).

## 2. Decisions (locked 2026-12-26, human direction in the planning session)

- **D1 — Option D is the primary protected-dir enforcement.** `pre_tool` hook matching
  `re:write_file|edit`, deciding from `tool_input.file_path`. Normalization is builtin-only
  (strip `./`, collapse `..` against the hook cwd, case-fold on Windows, strip trailing
  slashes). **Un-normalizable input allows** (contains `$`, backtick, glob characters, `~`,
  drive-relative or `\\?\`/UNC forms, 8.3 segments): fail toward ALLOW, never toward DENY.
  Symlink targets are an accepted residual (documented, fail toward ALLOW). Config
  `[tools.write_file]/[tools.edit].denylist` becomes optional defense-in-depth, not the
  primary mechanism (amends ADR-009 D1).
- **D2 — Reshape re-baselined on mainline.** The idea's artefact table was measured on the
  abandoned branch. Mainline today: template **127 lines**, `stack/hooks/lib.sh` **177 lines**,
  already jq-only (one spawn), single textual shape. The reshape removes the protected-dir
  ERE block (~45 lines) and its header comments; **lib.sh loses nothing** — `regex_escape`
  stays (called by `Guard-Git-Commit.sh.template` and both test suites; no `-v` nameref form
  exists on mainline).
- **D3 — The placeholder is renamed `READONLY_DIR_LIST` and re-pointed.** Human decision
  2026-12-26 (open question 4): `READONLY_DIR_LIST` is more fitting than `PROTECTED_DIR_LIST`.
  The placeholder feeds the option-D file-tool hook template instead of the shell hook, and
  the rename ripples through every site that names it: the render validation class (`sqsafe`)
  and placeholder-parity test, the init interview question, `analyze-agents-md.sh`'s
  detection map, the rendered guard suite, the repo test pins, `docs/template-spec.md`,
  `docs/runtime-environments.md`, AGENTS.md and this plan. Amends ADR-011 D7 (which had
  kept the old name); the implementation-phase ADR records the rename.
- **D4 — Option E is a gated experiment, not a shipped rule.** *(Revoked 2026-12-27 by ADR-014.)* Probe matrix and
  false-positive measurement first; implementation only if the measured false-positive rate
  is zero on the matrix (threshold confirmed by human 2026-12-26, open question 2). Single
  shape, builtin-only, size cap in characters with **skip-on-cap** (never a fallback shape).
- **D5 — One shape only, fail toward ALLOW everywhere.** No coarse fallback, no dual-shape
  contract, no fail-closed-on-ambiguity path in any new rule (the abandoned branch's core
  mistake).
- **D6 — Perf budget as a constraint.** Builtin-only decision path, one jq spawn per hook
  run, size cap in characters with skip-on-cap. Recorded in `CONSTRAINTS.md`
  ("Measured, not yet enforced" → enforced row once measured). Measured precedent:
  builtin-only proto **84 ms** vs ERE hook **192 ms** (analysis Phase 0 record); the ERE
  patterns were the limiter, not spawns.
- **D7 — Failure modes unchanged.** Fail-open + loud for all guard hooks; `strict = true`
  only for `guard-git-commit-push`, and only after its failure exits return non-zero
  (ADR-009 D3 unchanged).
- **D8 — No shell-write enforcement claim before measurement.** ADR-009 D5 carries over: the
  sandbox trial (companion idea) remains the only path to claiming shell-write enforcement;
  until a backend exists, shell writes into protected dirs beyond the command-shaped
  catastrophic rules are an accepted, documented residual. *(Amended 2026-12-27 per ADR-014:
  the residual is measured against the catastrophic rules, not option E's literal shapes,
  which no longer exist; ADR-014 records D8 as the operative shell-write policy.)*
- **D9 — Dogfood.** This repo's own `.vibe/hooks/` are project-owned rendered files; the
  plan includes re-rendering/hand-updating them and running `test/vibe-config.tests.sh`.
- **D10 — Fast checks run once per turn, not once per edit.** The stack templates move
  `run-fast-checks` from `post_tool` (fires after every edit; tool calls within a turn run
  concurrently, so a burst of edits spawned one full check per edit at once) to `post_agent`
  match `main` (once per main-agent turn), with a clean-tree skip, deny-on-hard-failure
  (post_agent injects a deny as a retry message, so the agent still fixes its own output),
  warn-only infrastructure problems, and a watchdog on `FAST_CHECK_COMMAND`. This repo's
  project-owned hook was hand-edited to the same shape first (commit c208825 on this
  branch). Measured motivation: ~1.9 s per run on a clean tree here, per edit; minutes per
  edit in projects whose `FAST_CHECK_COMMAND` is a full test suite.

## 3. Blast radius (researched 2026-12-26)

| File | Change |
|---|---|
| `templates/hooks/Guard-File-Write.sh.template` | **New** — option D hook (pre_tool `re:write_file|edit`) |
| `templates/hooks/Guard-Shell-Audit.sh.template` | **New** — option G hook (post_tool `re:bash|git_bash|process_start`), log-only |
| `templates/hooks/hooks.toml.template` | Two new `[[hooks]]` entries |
| `templates/hooks/Guard-Shell-Command.sh.template` | Remove protected-dir block + header comments (reshape, D2) |
| `stack/hooks/lib.sh` | Add builtin-only path normalization/compare helper for option D; manifest regenerated |
| `skills/vibe-stack-init/scripts/render-templates.sh` | Install map + validation wiring for the two new templates; `PROTECTED_DIR_LIST` → `READONLY_DIR_LIST` rename + retarget (D3) |
| `skills/vibe-stack-init/SKILL.md` | Interview question wording (answer now feeds the file-tool hook) |
| `skills/vibe-stack-init/scripts/analyze-agents-md.sh` | Detection map wording |
| `templates/tests/vibe-config.tests.sh.template` | Protected-dir section moves from shell Part 2b to file-tool hook pins; new audit-hook pins |
| `test/templates-01/02/04/05/06/09*.tests.ps1` | Pins retargeted (placeholder now feeds the new template; shell protected-dir pins deleted) |
| `test/vibe-config.tests.sh` | Dogfood suite updated |
| `CONSTRAINTS.md` | Perf budget row (D6) |
| `docs/runtime-environments.md`, `docs/template-spec.md`, `docs/how-vibe-stack-works.md`, `docs/README.md`, `AGENTS.md` | Hook descriptions; no enforcement claim before measured (D8) |
| `docs/adr/ADR-007…md`, `docs/adr/ADR-009…md` | Cross-reference ADR-011 (amendment recorded in ADR-011 per convention; originals untouched) |
| Release | `CHANGELOG.md`, `plugin.json` + manifest version bump, `migrations` note (rendered hooks are project-owned) |
| `templates/hooks/hooks.toml.template` | run-fast-checks entry → `post_agent` match `main` (Phase 5, D10) |
| `templates/hooks/Run-Fast-Checks.sh.template` | clean-tree skip, deny/warn emission split, watchdog, seconds contract (Phase 5, D10) |
| `skills/vibe-stack-init/SKILL.md` + detection scripts | `FAST_CHECK_COMMAND` guidance: seconds budget, never the full suite (Phase 5) |
| `test/templates-06-l8-coverage.tests.ps1` + rendered suite | pins for the new trigger/emission behavior (Phase 5) |

## 4. Task list

### Phase 0 — Verify the auto-approve question empirically
- [x] **Task 0.1:** Probe the installed build: under `--auto-approve`, does a `[tools.write_file].denylist` deny fire, and does a `pre_tool` hook deny fire? (The `vibe:vibe` skill doc and `app_server/approvals/gate.py` disagree; local runtime unverified.) Record the result in the plan.
  - Acceptance: written result per runtime (local + target), with the probe commands.
  - Verification: manual probe on this machine; result appended to section 6. **Done 2026-12-26 — result in section 6, answer 1.**

### Phase 1 — Instrument (option G) + perf budget
- [x] **Task 1.1:** `CONSTRAINTS.md`: add the hook perf budget row (builtin-only decision path, ≤1 spawn per hook run, word cap) per D6.
- [x] **Task 1.2:** `templates/hooks/Guard-Shell-Audit.sh.template` + `hooks.toml.template` entry: post_tool on `re:bash|git_bash|process_start`, reads `tool_input.command` via `json_load`, appends one line to a gitignored log (e.g. `.vibe/guard-audit.log`) when the command mentions a protected dir; **never denies, never blocks**; fail-open.
  - Acceptance: rendered hook logs mentions, allows everything, exits 0 on all error paths.
  - Verification: rendered-suite pins (log line written on mention, none on clean command, fail-open with jq missing); repo suite green.
- [x] **Task 1.3:** Dogfood: render/update this repo's `.vibe/hooks/`, run `bash test/vibe-config.tests.sh`.

**Checkpoint 1:** audit hook live in dogfood, logging; CONSTRAINTS.md row present; suites green.

### Phase 2 — File-tool guard (option D, primary enforcement)
- [x] **Task 2.1:** `stack/hooks/lib.sh`: builtin-only `normalize_path`/`path_under_dir` helper (D1 normalization rules; un-normalizable → return "skip"). Regenerate manifest.
  - **Done 2026-12-26 — commit db439c0** (30-case pin matrix in `test/templates-10-pins.tests.ps1`, red-first verified rc 127 pre-implementation; repo suite 166/0 at commit; dogfood lib.sh refreshed). The drive-absolute cwd-form handling was refined during Task 2.2 validation (three cwd forms, measured) and lands in the Task 2.2 commit — see section 8.
- [x] **Task 2.2:** `templates/hooks/Guard-File-Write.sh.template` + `hooks.toml.template` entry (pre_tool `re:write_file|edit`): read `tool_input.file_path` via `json_load`, normalize, compare against `{{READONLY_DIR_LIST}}`, `emit_deny` on match, ALLOW on skip/un-normalizable. Fail-open + loud. Hook name confirmed by human 2026-12-26 (open question 5).
  - Acceptance: write into `references/x` via write_file denies; read-style paths and deeper same-named dirs (`.vibe/references/`) allow; `./references/x`, `sub/../references/x`, case variants deny; `$`-/glob-/`~`-containing paths allow (skip); degenerate list value fires the loud canary.
  - Verification: red-green pins in `test/templates-01-hook-heavy.tests.ps1` + rendered suite; probe matrix incl. Windows forms (drive, backslash, 8.3, `\\?\` → skip/allow); repo suite green.
  - **Done 2026-12-26 — this commit.** Hook template + hooks.toml/install-map wiring + helpers fixture + repo pins (~25 cases) + rendered-suite Part 2b-3 pins + dogfood render. Red-green: every pin verified red on the unmodified tree first. **Checkpoint 2 anomaly found and fixed during validation** (section 8): the harness spawns hooks with a Windows-form `PWD=C:/...`, under which Windows-absolute inputs skipped (fail-open) while relative inputs denied — a path-form hole, not a policy gate. `normalize_path` now canonicalizes drive-absolute inputs to the hook cwd's own form (three cwd forms); pins cover all forms; live headless probe of the exact anomaly condition (local runtime, accept-edits, explicit Windows-absolute path) now DENIES. Suites from Git Bash: repo 167/0, dogfood guard 42/0; manifest regenerated (110 files).
- [x] **Task 2.3:** Rename + retarget the placeholder wiring (D3): `PROTECTED_DIR_LIST` → `READONLY_DIR_LIST` in render-templates.sh install map/validation classes, the placeholder-parity test, init SKILL.md interview wording, analyze-agents-md.sh detection map, the rendered guard suite, the repo test pins (`test/templates-01/02/04/05/06/09*`), `docs/template-spec.md`, `docs/runtime-environments.md` and AGENTS.md — from the shell template to the new file-tool template.
  - **Done 2026-12-26 — this commit.** Codemod (byte-level replace, dry-run first) over the 15 live files (38 occurrences); red-first: renaming only the file-write template turned the option-D pin red (old values key no longer fed it), full rename green. Historical records (ADR-005/007/009/011, analyses, ideas, older plans, this plan's decision text) keep the old name deliberately; the `runtime-environments.md` L-18 measurement at HEAD `174f0bb` credits the old name in its parenthetical. AGENTS.md / agents-md.template carry no placeholder mention (grep-verified) — nothing to rename there. Folded in deferred O2 (SKILL.md self-check now instructs gitignoring `.vibe/guard-audit.log`). Execution recorded in **ADR-012** (+ docs/README.md index row). Dogfood re-rendered with the renamed values key; rendered hook files are byte-identical (values, not names, appear in output).
- [x] **Task 2.4:** Dogfood + full suite (`pwsh -NoProfile -File test/run-tests.ps1` from Git Bash).
  - **Done 2026-12-26 — this commit.** Dogfood re-rendered (renamed values key) and both suites run from Git Bash on the post-rename tree: repo suite **167/0**, dogfood guard suite **42/0**. Post-fix live probes of the checkpoint gate (explicit Windows-absolute path, file absent from disk afterwards): local/auto-approve DENIED, local/accept-edits DENIED, target/auto-approve DENIED — every approval policy probed in Task 0.1 now denies post-fix (section 8).

**Checkpoint 2:** file-tool writes into protected dirs deny in dogfood under every approval policy probed in Task 0.1; human review before Phase 3.

### Phase 3 — Guard-shell reshape (D2)
- [x] **Task 3.1:** Remove the protected-dir ERE block + header comments from `templates/hooks/Guard-Shell-Command.sh.template` (127 → ~85 lines); delete the shell protected-dir pins (`test/templates-01/09`, rendered suite Part 2b) and retarget the placeholder-parity/validation pins.
  - **Done 2026-12-26 — this phase's commits.** Template 127 → 85 lines (block + header comments removed; zero READONLY_DIR_LIST/protectedDirs references remain). Red evidence captured before pin deletion: the slice-8 case FAILed ('expected deny for cp … references/probe.json, got:') and direct probes showed writes ALLOW while the `rm -rf /` liveness control still DENIED. Deleted: templates-01 slice-8 case (117 lines), rendered-suite Part 2b (41 lines), 3 vacuous defaults.json allow_shell_samples. Retargeted: templates-09 trailing-slash check now renders Guard-File-Write; validation pins (templates-02/04/05/06) kept. Groups green: templates-01 7/7, templates-09 6/6.
- [x] **Task 3.2:** Add the anti-over-deletion pin: the trimmed guard still denies force-push, `rm -rf /` (root forms) and `eval`/`iex`; reads from protected dirs ALLOW through every path.
  - **Done 2026-12-26 — this phase's commits.** Two new Test-Cases in templates-01 (pure +95-line insertion, group 8/0 pre-removal): 'Phase 3 anti-over-deletion: eval/iex variants still deny' (6 samples incl. bare eval/iex — previously unpinned) and 'Phase 3: reads from protected dirs ALLOW through every path' (6 spelling families + an `rm -rf /` liveness control so the allows cannot pass vacuously). Force-push and rm-rf root-form pins already existed and still pass.
- [x] **Task 3.3:** Update docs (`runtime-environments.md`, `template-spec.md`, `how-vibe-stack-works.md`, `AGENTS.md` hook description, `docs/README.md`) — no shell-write enforcement claim (D8).
  - **Done 2026-12-26 — this phase's commits.** All current-tense shell-write enforcement claims rewritten to post-Phase-3 reality with Guard-File-Write pointers (runtime-environments.md slice-8 paragraph + ADR-007 D3 bullet; template-spec.md hook set + placeholder attribution + samples note; how-vibe-stack-works.md interview answer; AGENTS.md + agents-md.template full hook set; docs/README.md ADR-007 row marked superseded, ADR-009 row gained the ADR-011 pointer). L-18/L-19 measurements kept verbatim under 'Pre-Phase-3 historical record' markers. O3 folded in: 'word cap' reconciled to 'size cap in characters with skip-on-cap' at ADR-011 D6, plan D4/D6 + risk table, and the audit template comment. Flagged not edited: CONSTRAINTS.md:31 wording (floor — owner decision), docs/ai-assistant-system.md:35-36 stale hook list (follow-up slice), plan.md Phase 4 task text wording (Phase 4 owner).
- [x] **Task 3.4:** Dogfood + full suite + rendered guard suite (default and protected-values renders).
  - **Done 2026-12-26 — this phase's commits.** Dogfood re-rendered (Guard-Shell-Command added to the dogfood map; rendered shell guard now 84 lines). From Git Bash: repo suite **168/0**, dogfood guard suite (protected-values render) **36/0**, default-values scratch render (138 files) with its rendered suite **20/0** and the empty-list skip notes firing correctly.

**Checkpoint 3:** shell guard is command-shaped only; file-tool protection (Phase 2) verified live, so no coverage gap for file tools; human review.

### Phase 4 — Option E experiment (gated) — **REVERSED 2026-12-27 (ADR-014, commit `4184a17`)**

> Historical record below. The experiment ran, was admitted, shipped, and was then
> removed by human decision (see the top-of-plan addendum and ADR-014 for the evidence:
> invalidated admission evidence at CP4 F1, 10+ patch rounds adding parser fragments,
> two quadratic perf bugs, a growing FN residual list, and the undecidability/industry
> evidence against text-matching shell rules). The task text is kept verbatim as the
> decision trail; none of it describes the current state of the code.
- [x] **Task 4.1:** Build the probe matrix (literal root-anchored write targets per verb class; ambiguity classes: `cd`, `$`, globs, backslashes, path-qualified verbs, `~`, 8.3, `\\?\`, >word-cap) and measure false positives of the prove-it-or-allow rule text against it. Admission threshold confirmed by human 2026-12-26 (open question 2): zero measured false positives.
  - **Done 2026-12-26 — this phase's commit. ADMISSION: ADMITTED at zero measured false positives.** The rule text was a Phase 4 design input (no decision record specified it); v1 was designed as prove-it-or-allow (deny only proven literal cwd-anchored write targets; command-level guards for `$`/backtick/quotes; cd-segment guard; narrow verb set cp/copy/mv/rm-family/tee/echo-redirect; target proof via lib.sh normalize_path + path_under_dir; everything else allows). Measured on a 78-row matrix (21 literal true positives per verb class, 30 ambiguity rows incl. the `set-content -Value` flag-confusion FP row, 8 read/mention rows, size-cap row, multi-dir rows, plus 18 rows from the historical vectors TSV): **FP=0, FN=0**, every run exit 0, builtin-only verified (PATH-shim run: exactly 1 jq spawn per hook run = json_load). Evidence artifact: `docs/plans/guard-shell-protection/optionE-probe-matrix.tsv` (committed; 87 data rows after the Task 4.2 degenerate-config addition). Counterfactual probes confirmed the cap and config drive decisions.
- [x] **Task 4.2:** Only if admitted: implement in `Guard-Shell-Command.sh.template` — single shape, builtin-only, word cap with skip-on-cap (D4/D5). Pins for every matrix row.
  - **Done 2026-12-26 — this phase's commit.** Option E stage integrated after the ERE rules loop (runs only on the allow path; one json_load total reused — D6 one-jq budget). Template 81 → 280 lines; READONLY_DIR_LIST consumption re-added with an accurate header (admission record + explicit residual list, no overclaim). Byte-behavior-identical proof: full 78-row re-run against the rendered hook = 0 diffs, FP=0. Degenerate-entry canary added (mirrors Guard-File-Write: un-normalizable/root/cwd-resolving entries skipped with loud canary, all-degenerate → 'NO directory is protected' + allow; red-green proven — the pre-fix hook mass-denied on a '.' entry). Pins: templates-01 data-driven matrix Test-Case (73 embedded rows + 5 harness-built + 10-row Windows-form-cwd subset + 9 degenerate-config rows, payloads via temp files), rendered-suite Part 2e (24 pins + canary pin; that section was deleted with the rule at ADR-014). Canary is suppressed on deny paths (one JSON answer per run — mirrors Guard-File-Write; wire-protocol note recorded).
- [x] **Task 4.3:** Perf measurement vs the D6 budget (interleaved A/B, medians of 15, EPOCHREALTIME — same method as the analysis Phase 4 record); record in the plan.
  - **Done 2026-12-26 — this phase's commit.** Method: interleaved A/B (A = pre-option-E hook at 0abaaf7, B = option E hook), alternating order, medians of 15 pairs, EPOCHREALTIME, repo-root cwd, bash 5.3.20 MSYS. **First measurement DISQUALIFIED the integration**: the segment split (`${rest#*$seps}` loop) was quadratic — 293.2 s worst case at the 262143-char cap (~320× base; 167.8 s at 200k sparse) — the cap bounded input but not work. **Fix round**: linear split `mapfile -t segs <<< "${cmd//[;&|]/$'\n'}"` (herestring chosen over process substitution — measured 0.04 ms/op vs 19.4 ms/op fork cost on this host; 19-case edge battery byte-identical segmentation). Re-measure: quadratic gone — p6 at-cap **293,179 → 2,122 ms (÷138)**, p4-sparse **167,845 → 1,663 ms (÷101)**; B now scales linearly (delta ×1.29 for ×1.31 length). Final numbers (median A → B ms): deny payload 158.0 → 226.1 (+68.1); `git status` 157.9 → 186.3 (+28.4); `cat references/x` 148.6 → 179.3 (+30.7); 200k rich 708.6 → 1799.1; 200k sparse 711.4 → 1663.3; over-cap 1012.4 → 1004.5 (−7.9, skip-on-cap works — over-cap now faster than at-cap); at-cap 890.5 → 2122.4. Small-command delta = command-substitution forks (~9.9 ms each on MSYS; sources identified: normalize_cmd, canonCwd, per-dir canonD, path_under_dir's internal pair, emit_deny's json_escape). D6 mechanics re-verified on the fixed hook: builtin-only (PATH-shim: exactly 1 jq exec per run), one jq per run, cap skip-on-cap (over-cap 1004.5 ms < at-cap 2122.4 ms). Decisions 210/210 as expected. Pre-existing observation (not option E): the ERE rules loop is uncapped and linear (~890 ms at cap, both sides pay) — flagged for the pre-PR doc pass. Verdict: **within D6 budget spirit after the linear-split fix** (worst case ~2.1 s per hook run at cap, was 293 s; A alone pays 890 ms at cap). Raw evidence: .audit/perf-task43-evidence.md (gitignored scratch); durable record = this note + optionE-probe-matrix.tsv header.

**Checkpoint 4:** E shipped only with zero measured false positives and within the perf budget; otherwise recorded as rejected with the data.

### Phase 5 — run-fast-checks frequency fix (stack templates)

Context: the dogfood hand-edit (commit c208825 on this branch) moved this repo's
project-owned hook to once-per-turn; this phase brings the same fix to the stack
templates so every rendered project benefits, plus the durable guards the template
lacks today (no debounce, no path filter — the payload is read but unused — no timeout).

- [x] **Task 5.1:** `templates/hooks/hooks.toml.template`: run-fast-checks entry →
  `type = "post_agent"`, `match = "main"` as the **default** (human decision 2026-12-26,
  open question 6: both triggers offered, `post_agent` default), updated
  comment/description (once per main-agent turn; a hard failure returns as a deny =
  retry message). Red-green pins first.
- [x] **Task 5.2:** `templates/hooks/Run-Fast-Checks.sh.template`: clean-tree skip guard;
  hard failures (fast-check rc≠0, floor-guard exit 1) → `emit_deny`, infrastructure
  problems → `emit_sysmsg` warn-only; header contract "`FAST_CHECK_COMMAND` must complete
  in seconds"; watchdog capping the command's runtime (loud warning + skip on exceed).
- [x] **Task 5.3:** Offer `post_tool` as the alternative trigger (human decision
  2026-12-26, open question 6: both offered, `post_agent` default) with debounce +
  payload path filter: lock + timestamp coalesce; parse the payload via
  `json_load tool_input file_path` (read but unused today) and skip non-code paths via a
  rendered skip-list placeholder.
- [x] **Task 5.4:** Init guidance: `skills/vibe-stack-init/SKILL.md` + detection scripts —
  `FAST_CHECK_COMMAND` detection must prefer lint/typecheck/floor-guard and never the full
  test suite; state the seconds budget at init.
- [x] **Task 5.5:** Tests: update the L-8 pins (`test/templates-06-l8-coverage.tests.ps1`)
  and rendered-suite pins for the new trigger/emission behavior (red-green); dogfood
  re-render + `bash test/vibe-config.tests.sh`; full pwsh suite.
- [x] **Task 5.6:** Docs + decision record: `docs/runtime-environments.md`, the AGENTS.md
  template hook description, CONSTRAINTS.md wiring text; draft an ADR recording the
  trigger change (the hook contract changes for every rendered project); CHANGELOG +
  migrations note (rendered hooks are project-owned — existing projects hand-edit or
  re-render).

  - **Done 2026-12-26 — slice commit (Tasks 5.1-5.3 + 5.5; 5.4/5.6 in the following docs slice).** Implementation: delegate-worker child with main-session verification. 5.1: hooks.toml.template run-fast-checks → `post_agent`/`match = "main"` active default + commented-out `post_tool` alternative with swap instructions (both offered, post_agent default). 5.2/5.3: Run-Fast-Checks.sh.template rewritten (~250 lines) mirroring dogfood c208825 plus the durable guards — payload-shape keying (tool_input.file_path present = post_tool invocation; absent/failed json_load → post_agent → run, fail open toward running), clean-tree skip (exact c208825 git logic, fail-open toward RUNNING when git is missing or not a work tree; scoped to post_agent-shaped invocations so the per-edit path stays free of git spawns), emission split hard-fail→`emit_deny` / infrastructure→`emit_sysmsg` (never both, one JSON answer, exit 0 always), floor-guard wiring on `floor-guard.mjs` with `--base {{DEFAULT_BRANCH}}` (absent → SILENT skip, deliberately differing from c208825: default renders have not opted in and a per-turn warning would be noise), watchdog cap via a bash-builtin `read -t` deadline loop (NO coreutils — sleep/timeout are outside the hook contract; `FAST_CHECK_TIMEOUT_SECONDS` placeholder, default 120, non-positive-integer → 120 fallback + warn; exceed → kill + warn-only, never deny), post_tool path filter (`FAST_CHECK_SKIP_PATHS` placeholder, default empty = opt-in) + debounce (noclobber lock + `printf '%(%s)T'` timestamps + parameter-expansion sanitization, state in `${TMPDIR:-/tmp}` ONLY — never .vibe/ (manifest audit flags unlisted files) or the project tree (untracked state would defeat the clean-tree skip); 60s coalesce window; any state/lock failure → fail open toward running). New placeholders registered in classof (render-templates.sh): `FAST_CHECK_TIMEOUT_SECONDS`→number, `FAST_CHECK_SKIP_PATHS`→sqsafe (ADR-005 render-time values validation). Red-green pins, all verified RED on the unmodified tree first: templates-06 L-8 case updated (failing check now emits `"decision":"deny"`) + new pins (clean-tree skip with marker proof the check never ran, dirty-tree run, watchdog elapsed-well-under-natural-runtime, path filter, debounce counter, hooks.toml trigger shape); templates-05 validation pins for the two new classes (RED: unregistered name rendered ok:true); rendered-suite Part 1 + Part 2f pins on doctored copies (Part 2f was renumbered to Part 2e when the option-E Part 2e was deleted at ADR-014). (so the project's own FAST_CHECK_COMMAND never runs — no recursion). `Invoke-S6cHook` gained an optional `-cwd` parameter (test/helpers.ps1) — hazard found: hook invocations from the pwsh cwd (repo root = a work tree) would make clean-tree-skip pins depend on the repo's dirty state. Main-session verification: repo suite **175/0**, dogfood guard suite **60/0** (the dogfood hooks.toml gained the commented alternative block surgically — the rendered suite pins its presence), manifest refreshed (3 entries, stack.version untouched), live probes of the installed hook: a post_agent payload on the dirty tree ran the structural check in 2s emitting exactly one JSON answer, and an immediate post_tool invocation coalesced silently (debounce working). Judgment calls recorded in the template header residuals: grandchildren survive kill; deadline-boundary misclassification warns not denies; window-boundary bursts can run twice; guard files accumulate in temp. **Pre-existing issue found during verification (not Phase 5 scope — flagged for the human at Checkpoint 5):** the project-owned `.vibe/hooks/floor-guard.mjs` hits Node `execFileSync` ENOBUFS (default maxBuffer) on this branch — the committed diff vs dev is ~3.0 MB — so the floor guard exits 2 every turn and the hook warns (fail-open working as designed, floor NOT enforced on this branch right now); the fix is a one-line `maxBuffer` addition to the project-owned file (human decision).

  - **Done 2026-12-27 — docs slice commit (Tasks 5.4 + 5.6).** Implementation: delegate-worker child with main-session verification. 5.4: `analyze-agents-md.sh` FAST_CHECK_COMMAND detection now classifies ALL matching lines (was first-match `-m1`) — prefers lint/typecheck/floor-guard candidates, falls back to a neutral candidate, rejects full-suite-shaped lines (checked first, so a mixed line still rejects); a lone full-suite candidate is reported missing with a rejection note stating the seconds contract; all other items' output byte-identical. Red-green pins in templates-04 (RED on the unmodified script: 32 pass / 2 fail; GREEN 34/0) plus manual probes of prefer/reject/neutral shapes. init SKILL.md interview 10b now states the seconds budget (never the full suite; 120 s watchdog), the once-per-turn `post_agent` match `main` trigger, deny-as-retry-message semantics, warn-only infrastructure, and the `post_tool` alternative. 5.6: docs updated to the shipped behavior — `templates/agents-md.template`, `templates/constraints-md.template`, `stack/skills/constraint-driven-development/SKILL.md` and its `references/floor-guard.md` (copied 1:1 into every rendered project), `docs/runtime-environments.md`, `docs/template-spec.md`; **ADR-013 drafted** (trigger change: context with the c208825 measurements, decision, consequences, references plan D10 + c208825 + de9e808 + ADR-002) and indexed in `docs/README.md`. stack/ edits → `stack/manifest.json` regenerated (diff = exactly the expected sha256 lines, version untouched). **Release mechanics (CHANGELOG entry, migrations note) deliberately NOT done — Phase 6 per the session instructions**; repo-root AGENTS.md/CONSTRAINTS.md and docs/ai-assistant-system.md left for the human's pre-PR doc pass; docs/analyses/* kept as historical records. Verification: repo suite **177/0**, dogfood guard suite **60/0**; groups templates-04 34/0, templates-10 22/0, templates-05 21/0, skills 4/0, manifest 3/0, templates-11 14/0; live render probe of both edited templates OK.

**Checkpoint 5:** a rendered default project runs the fast check once per main-agent turn;
a slow `FAST_CHECK_COMMAND` is caught by the watchdog; suites green; human review.

### Phase 6 — Release
- [x] **Task 6.1:** `CHANGELOG.md` entry, `plugin.json` + `stack/manifest.json` version bump (0.6.0 → 0.7.0, one release carrying both Unreleased items), `migrations` note — **amended 2026-12-27 by human decision: NO migrations note and no `migrations` array entry** — this repo is the sole user of vibe-stack and no project has it initialized, so there is no installed base to inform (the same "no deployed projects exist" precedent as the 0.6.0 note). Done 2026-12-27: CHANGELOG entry under Unreleased; plugin.json + stack/manifest.json + dogfood .vibe/manifest.json stack.version bumped to 0.7.0.
- [x] **Task 6.2:** Final full suite + rendered suites + dogfood guard suite; ADR-011 status confirmed; plan marked executed.
  - **Done 2026-12-27 — final gate on the clean committed tree.** Repo suite **181/0** (`pwsh -NoProfile -File test/run-tests.ps1` from Git Bash), dogfood guard suite **55/0** (`bash test/vibe-config.tests.sh`, incl. the audit-log scan-exclusion proof with a planted placeholder literal), default-values scratch render **138 files** with its rendered suite **38/0**. ADR-011 status confirmed via ADR-014 (D3 revoked, D2 restored) and the docs/README.md index rows — ADR-011 itself untouched per the amendment convention. Additional pre-PR work landed in the same pass: protect-both branch policy enforced in the dogfood guards (`9def9f6`), archify current-state diagram regenerated post-reversal (`522aa6c`, all four finalize gates pass, not visually reviewed), manifest-process-gap idea recorded (`2ee6a47`).

## 5. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Over-denial in option D normalization (Windows path forms) | High — the dynamic that kills guards | Fail toward ALLOW on anything un-normalizable; probe matrix incl. Windows forms; loud canary for degenerate values; human review at Checkpoint 2 |
| Auto-approve behavior differs from docs (Task 0.1 finding) | Medium | Empirical probe first; D is policy-independent either way (hook runner has no mode check) |
| Shell-write coverage gap between Phase 3 and a sandbox backend | Medium (accepted residual) | Documented per D8 (amended per ADR-014: no text-matching mitigation — option E was removed before release); option G measures actual bypass attempts |
| Perf regression | Medium | D6 budget in CONSTRAINTS.md; builtin-only path; interleaved A/B measurement at Task 4.3 |
| Dual-shape drift | High (abandoned-branch lesson) | D5: one shape only, no fallback, skip-on-cap |
| DoS via long commands | Low | Size cap in characters with skip-on-cap (the 251-word shape measured 1773 ms on the abandoned branch) |
| Projects stranded on old rendered hooks | Medium | Migrations note + version bump (Task 6.1); "merged" is not "deployed" — **amended 2026-12-27: accepted with no mitigation (human decision, sole-user repo, no initialized projects exist)** |
| Persistently failing fast check nag-loops the agent (Phase 5) | Low | The harness bounds post_agent retries (shared budget of 3 per turn); the deny text says "fix, do not weaken"; infrastructure problems warn only, never deny |

## 6. Open questions — all answered (human decision 2026-12-26)

1. **Auto-approve (Task 0.1):** does the local runtime consult file-tool denylists under
   `--auto-approve`? Skill doc says no; `gate.py` (target runtime) checks builtin denylist
   denies before the bypass. **Answered:** "Yes, if possible." — run the Task 0.1 probe and
   record the result here.
   **Probe result (2026-12-26, vibe 3.2.9, Windows/Git Bash, disk-verified).** Synthetic probe
   project with `[tools.write_file] denylist = ["*denied-by-config*"]` in `.vibe/config.toml`
   and a `pre_tool` hook (`match = "re:write_file|edit"`) denying any payload mentioning
   `hook-denied`; each run asked the agent to write three files (`denied-by-config.txt`,
   `hook-denied.txt`, `allowed-probe.txt` control) via
   `vibe -p "…" --approval-policy <policy> --trust --max-turns 10 --time-limit 240`
   (target runtime: `VIBE_EXPERIMENTAL_TARGET_RUNTIME=1` prepended — a project config cannot
   set it, Vibe ignores it there):

   | runtime | policy | config denylist | pre_tool hook deny |
   |---|---|---|---|
   | local (default) | `accept-edits` (control) | DENIED | DENIED |
   | local (default) | `auto-approve` | **WRITTEN — denylist not consulted** | **DENIED** |
   | target (`VIBE_EXPERIMENTAL_TARGET_RUNTIME=1`) | `auto-approve` | **DENIED** | **DENIED** |

   The skill doc is right for the **local** runtime (auto-approve skips the denylist; the
   denied-by-config file landed on disk); `gate.py`'s denylist-before-bypass order holds on
   the **target** runtime. The `pre_tool` hook deny fires under auto-approve on **both**
   runtimes — the hook layer is policy-independent, confirming ADR-011 D1's rationale, and
   option D is the only layer that denies protected-dir file-tool writes under every probed
   policy on the local runtime.
2. **Option E admission threshold:** **Answered:** "Let's go with your proposal" — zero
   measured false positives on the Task 4.1 matrix (see D4 and Task 4.1).
3. **Symlink targets in file-tool paths:** **Answered:** "Symlinks are not really a problem
   for now, as only i would introduce them to the stack. When someone manipulates a local
   vibe-stack with symlinks and breaks it, it's on them." — accepted residual per D1;
   revisit only if option G data shows real symlink bypasses.
4. **Placeholder naming:** **Answered:** "READONLY_DIR_LIST is more fitting i think" —
   decided: rename to `READONLY_DIR_LIST` (see D3; amends ADR-011 D7).
5. **Option D hook name:** **Answered:** "`Guard-File-Write` is fine" — confirmed (Task 2.2).
6. **Keep `post_tool` as an option for fast checks?** **Answered:** "Both could be offered,
   as post_tool can be useful for some type of projects or so, but post_agent should be the
   default." — decided: both triggers offered, `post_agent` default (see D10, Tasks 5.1/5.3).

## 7. Checkpoint 1 review notes (implementation-phase evidence, 2026-12-26)

Self-review gate after Phase 1 (commit f402f1e + the fix round below): four persona seats
spawned (code-reviewer, security-auditor, interrogator, comment-hunter); all findings below
were proven by runs against the real rendered hook unless marked unproven. Accepted findings
were fixed in the Phase 1 fix round; deferred items name their owning task.

**Fixed in the Phase 1 fix round:**
- R1 (code-reviewer): the one-json_load-per-parsing-hook pin hardcoded two templates; extended
  to `Guard-Shell-Audit` (test/templates-10-pins.tests.ps1).
- R2 (code-reviewer): harness-level firing was unverified. Resolved by probe: a fresh headless
  `vibe -p` session in this repo fired the post_tool audit hook on a real bash call and logged
  `2026-12-26T21:37:17+0100\treferences\techo "headless probe mentioning the references/ dir" | cat`
  to `.vibe/guard-audit.log`. The earlier negative result was session-start hook pinning
  (hooks.toml loads at session start), not breakage.
- M-1 (security-auditor, proven): quote-fragmented spellings (`ref''erences`) executed as
  `references` but did not log. Fixed: `normalize_cmd` before matching (guarded, fail-open on
  older lib.sh), same M-1 class handling as the deny layer. Pin red-verified against the v1
  template (0 log lines), green after.
- M-2 (security-auditor, measured): no word cap; json_load's `${v%%$'\n'*}` / `${v%$'\r'}` scans
  are quadratic on huge no-match values (this host, MSYS bash 5.3: 600 KB no-newline 5.5 s,
  no-CR 5.0 s unguarded). Fixed: contains-guards in lib.sh json_load (zero behavior change;
  600 KB no-newline/no-CR now ≈ 0.14 s; residual: late-first-newline / mid-CR huge values keep
  the old cost) + a 262144-char word cap with skip-on-cap on the audit hook. Interleaved A/B on
  a 300 KB command, medians of 3: **2.98 s → 0.50 s**. Recorded in CONSTRAINTS.md.
- L-1/L-3 (security-auditor, proven): cwd-relative log path silently lost data when
  `<cwd>/.vibe` was absent; failed appends leaked a stderr path. Fixed: log anchors to the
  hook's own absolute location (`cd -- "${BASH_SOURCE[0]%/*}" && pwd`); stderr redirected
  before the append. Pins run the hook from a foreign cwd without `.vibe/`.
- L-2 (security-auditor, hardlink proven / symlink unproven on this host): append followed
  links. Fixed: `[[ -L $logfile ]] && exit 0` (symlink refused; hardlink residual documented —
  creating one already requires shell access in the project). Rendered-suite pin, skip-note on
  hosts that cannot create symlinks.
- L-5/N1 (security-auditor + code-reviewer, proven): TABs in a command forged extra log
  columns. Fixed: TABs flatten in the logged command. Pin red-verified (5 fields → 3).
- O1 (code-reviewer): rendered-suite jq-less pin invoked `PATH=… bash` (resolved against the
  filtered PATH). Fixed: `"$BASH"` absolute.
- F1 (interrogator, proven): line-2+ mentions never log (json_load first-line truncation,
  inherited) while the header claimed "ANYWHERE". Fixed: header now documents the blind spot.
- F2 (interrogator): CONSTRAINTS.md Checked-by named no producing pin. Fixed: row now names the
  actual pins (templates-10 one-json_load + lib.sh single-extraction + Task 3.1 no-external-spawn
  + templates-01 behavior pins).
- F3/I-1 (interrogator + security-auditor, proven): space-containing dir names split into
  false-mention tokens. Fixed: header documents that dir names cannot contain spaces; init
  guidance deferred to Task 2.3 (SKILL.md is edited there anyway).
- Comment-hunter: comment trims applied (templates-01 banner/inner lines, hooks.toml.template,
  rendered-suite banner, hook header rewritten tight); dir-normalization drift between hook and
  test copy fixed (test now strips `/` and `\`); extraction-anchor pin added so renaming
  `auditDirs` fails loudly in the repo suite instead of silently skipping rendered-suite pins.

**Declined with rationale:**
- Comment-hunter MUST KILL #1 (jq-hiding PATH-filter triplication): the rendered suite must
  stay standalone (it renders into any project, no repo helpers); the pwsh copies are per-file
  test-local probes, consistent with templates-10's pre-existing inline probe.
- Comment-hunter MUST KILL #3 (tests parse the hook's source text): restructuring to a
  `--print-dirs` mode would change the plan-specified extraction contract (same as pre-existing
  Part 2b); mitigated instead with the extraction-anchor pin above.

**Deferred to owning tasks:**
- O2 (code-reviewer): init/SKILL.md should instruct gitignoring `.vibe/guard-audit.log` (the
  stack ships no .gitignore template) → Task 2.3.
- O3 (code-reviewer): ADR-011 D6 / plan risk-table word-cap wording vs the audit hook's cap →
  Phase 3 docs (Task 3.3).
- O4 (code-reviewer): dir-list parse/strip duplicated across templates → centralize in lib.sh
  at Task 2.1 (which adds the normalization helpers anyway).
- L-4 (security-auditor): substring-mention data cannot predict option D/E false-positive
  rates; the log is advisory and tamperable — recorded in the hook header; do not use it alone
  for option-E admission (Task 4.1).
- Base problems (pre-existing, not introduced by Phase 1): backslash in a dir value decodes to
  a control byte in the rendered hook (engine decode, shared with Guard-Shell-Command);
  json_load first-line truncation itself (line-2+ blind spot, all hooks); serial-mode pwsh run
  shows an environmental path-containment failure that reproduces at the parent commit (the
  documented parallel default is green).
- Unverified assumptions, flagged for later probes: the harness hook-cwd contract (now
  irrelevant — the log anchors to the hook's location).
- **Resolved after the note was written:** the `process_start` payload shape is VERIFIED
  (2026-12-26): a headless run with the bash tools disabled made a `process.start` call
  whose command mentioned a protected dir, and the audit hook logged the exact command text
  (`2026-12-26T21:55:27+0100\treferences\techo "bg3 probe mentioning the references/ dir"`)
  — so process-start events fire post_tool hooks matched by `re:…|process_start` and carry
  `tool_input.command`. Observed tangential harness behavior, not investigated: the
  `process.start` call itself was denied with the generic "Tool execution denied by approval
  policy" reason under headless auto-approve while the post_tool hook still fired.

### Checkpoint 3 review notes (self-review gate after Phase 3, 2026-12-26)

Four persona seats spawned in parallel on the scoped diff `4649528..HEAD` (code-reviewer,
security-auditor, interrogator, comment-hunter); every finding below was proven by a run
against the real rendered hook unless marked unproven. A fix-round worker applied the
accepted findings; the main session re-verified the blocker fix with its own live probes.

**Fixed in the Checkpoint 3 fix round:**
- F1 (BLOCKER — proven independently by comment-hunter, security-auditor, interrogator and
  code-reviewer): the Task 3.4 dogfood re-render silently dropped the repo's two
  project-specific FORBIDDEN_COMMAND_RULES (`pwsh -EncodedCommand`, `curl|wget| sh`) — not
  protected-dir rules, out of Phase 3 scope. Root cause: the dogfood values file is a temp
  file that was never committed, and the template's empty comment default rendered the
  missing value silently; no sample pinned the rules, so green suites missed it. Live proof
  at HEAD: `pwsh -EncodedCommand SQBFAFgA` ALLOWed where base 4649528 DENIED. Fixed: rules
  recovered byte-exact from the 4649528 render into the dogfood values, dogfood re-rendered,
  and two DENY_SHELL_SAMPLES added so the rendered dogfood suite now pins both rules
  (dogfood suite asserts 'guard-shell denies every DENY_SHELL_SAMPLES command' with 19
  samples). Main-session spot-check re-verified: both DENY with their project reasons,
  `cp … references/y` still ALLOWs (block gone), `rm -rf /` / force-push / `eval` still DENY.
- F2 (proven by interrogator + code-reviewer): `.vibe/manifest.json` stale — 12 entries'
  sha256 no longer matched the files on disk and 2 installed hooks (Guard-Shell-Audit,
  Guard-File-Write) had no entries; partly pre-existing (Phases 1-2 and older hand-edits),
  partly Phase 3. vibe-stack-update diffs against this manifest and would have mis-reported
  (a stale generic-class lib.sh entry makes update skip a file as 'locally modified').
  Fixed per the update skill's section-2 procedure: all hashes refreshed LF-normalized
  (ADR-004 D2), the 2 missing hook entries added from install-map.json, CRLF formatting
  preserved, stack.version deliberately NOT bumped (release mechanics = Phase 6). Audit after:
  zero stale, zero missing, zero unlisted.
- Orphaned 'Part 2b' references (comment-hunter + code-reviewer): the rendered-suite header
  comment, the 'Part 2b-2'/'Part 2b-3' banners and the 'same fail-loud contract as Part 2b'
  cross-references dangled after Part 2b's deletion. Renumbered: audit section → Part 2b,
  file-write → Part 2c, floor-guard → Part 2d; cross-references fixed.
- Stale comments (comment-hunter): templates-09 '— including the protected-dirs rules —'
  removed; the new templates-01 Phase 3 case's 14-line narration trimmed to 2 lines;
  the template's L-3 comment (mid-sentence break + history narration) shrunk to one line;
  archify-hooks-before/candidate.json annotated as a pre-Phase-3 snapshot.
- delegation-workflow.md:66-68 (comment-hunter + security-auditor + code-reviewer): the doc
  renders {{FORBIDDEN_COMMAND_RULES}} into its text, so it listed the two project rules the
  hook had lost. Accurate again after the F1 fix — verified by probes, no edit needed.

**Verified clean (interrogator + security-auditor + code-reviewer, by execution):** hostile
renders (degenerate/TAB/quote rules) fail loud at render; the trimmed hook carries zero
READONLY_DIR_LIST/protectedDirs/regex_escape references; command-shaped rules (force-push,
rm -rf root forms, eval/iex) intact; new pins cannot pass vacuously (liveness controls);
Guard-File-Write remains the sole enforcement (denies relative + Windows-absolute, allows
deeper same-named dirs); no current-tense shell-write enforcement claim remains in docs/,
AGENTS.md or templates/ outside marked historical sections.

**Flagged, not fixed (owner decisions / follow-ups):** CONSTRAINTS.md:31 'word-capped'
wording vs the 262144-char cap (quality floor — owner decision); docs/ai-assistant-system.md
:35-36 stale hook list (follow-up slice); plan.md Phase 4 task text still says 'word cap'
(Phase 4 owner adopts the reconciled wording); AGENTS.md says run-fast-checks is post_agent
while agents-md.template says post_tool (pre-existing; Phase 5 reworks the trigger anyway);
the 3 references/-reading allow_shell_samples removed as vacuous in 58b8d68 (reads-ALLOW
coverage moved to the templates-01 pin); process gap — no tool maintains .vibe/manifest.json
between init/update runs, which is how F2 accumulated across phases (recommend a follow-up
tool or a standing refresh step).

**Suites after the fix round (Git Bash):** repo 168/0, dogfood guard 36/0 (including the two
new project-rule deny pins), manifest audit zero stale/missing/unlisted, unresolved-placeholder
grep clean.

### Checkpoint 4 review notes (self-review gate after Phase 4, 2026-12-26)

Four persona seats spawned in parallel on the scoped diff `0abaaf7..c4f5ffa` (code-reviewer,
security-auditor, interrogator, comment-hunter); every finding below was proven by a run
against the real rendered hook. Verdict: REQUEST CHANGES (security-auditor). A fix-round
worker applied the accepted findings; the main session re-verified with its own live probes
(20/20) and the full suites.

**Fixed in the Checkpoint 4 fix round:**
- F1 (HIGH — proven by security-auditor; related LOW proven independently by interrogator):
  backslash-conversion over-denial. The Phase 2 normalize_path backslash→slash conversion
  (designed for file-tool payload DATA) was applied to shell command text (SYNTAX): the hook
  DENIED `cp /tmp/x references\y`, but an unquoted backslash is a bash ESCAPE, so the executed
  command writes ./referencesy with references/ untouched — a false positive. Matrix rows
  A17/A+05 had been mislabeled expected=DENY, so the Task 4.1 zero-FP admission evidence was
  invalid as recorded. The interrogator separately proved backslash-escaped separators
  (`rm a\;b references/x`) defeat the mapfile split (FN direction) and that the split-safety
  comment was false. Fixed: any backslash anywhere in the command now allows the whole command
  (command-level ambiguity guard — semantically correct for bash, where an unquoted backslash
  is always an escape); A17/A+05 and all backslash rows relabeled expected-ALLOW with a note;
  the split-safety comment corrected. Admission re-measured on the corrected labels: 85
  main-config rows FP=0 FN=0, byte-compare vs pre-fix shows exactly the 2 intended relabel
  diffs — admission stands on the corrected matrix (recorded here transparently per the gate).
- F2 (MEDIUM — proven by security-auditor): flag-value confusion on known verbs —
  `cp /tmp/x /tmp/y -S references/z`, `cp /tmp/x /tmp/y --suffix references/z` and
  `mv /tmp/x /tmp/y -S references/z` all DENIED while executed GNU coreutils write only ./y
  (the flag VALUE's text drove the deny). Fixed: per-verb proven-no-value-flag gate
  (oe_flag_ok) — a flag token outside an explicit small per-verb allowlist (and not the
  handled -t/--target-directory forms) skips the segment → allow. New matrix rows H01–H03
  (the proven FPs → ALLOW) and H04–H07 (contrasts still DENY: cp -r, cp -t, rm -rf, tee -a).
- F3 (MEDIUM — proven by security-auditor): the degenerate-list canary fired only on
  end-reaching allow paths; quoted/$HOME/cd/over-cap allows exited silently before the canary
  emit, contradicting the "mirrors Guard-File-Write" claim and the TSV header. Fixed: dirs
  block moved before the guards; all allow exits route through one oe_allow helper that emits
  the pending canary (deny still suppresses — one JSON answer per run). New rows G10–G14
  (dirs='.' with quoted/$HOME/cd/over-cap/git-commit allows → ALLOW with canary present).
- Code-reviewer nits: header citation "ADR-009 D5/D8" → "ADR-009 D5 + ADR-011 D8"; one-line
  comment on the normalize_cmd no-op (survives as the older-lib.sh fail-open gate).
- Comment-hunter (APPROVE, non-blocking): the bulk comment-deletion pass (~45 template lines
  + ~15 test lines) and 2 refactor targets (cp flag-dance extraction; duplicate tokenization
  prologue) are DEFERRED to the pre-PR pass; measurement-narration comments were trimmed only
  where the F1–F3 edits touched them.

**Verified clean (by execution):** 19 malformed payload shapes fail open; cap boundary exact
(262144 decides, 262145 skips); 1 jq exec/run (PATH-shim); winpwd pins reproduce; ERE
command-shaped rules unaffected; ambiguity allows intact; quick perf re-check shows no
regression (p1 189.5 ms, p2 162.7 ms, p6 at-cap 1922.9 ms vs post-linear-fix 226/186/2122).

**Accepted FN residuals (documented, fail toward ALLOW):** backslash spellings incl.
`references\/y` (genuine write, allows); non-allowlist flags and `--`; `cp /tmp/x
references/y 2>&1`; `grep foo references/x > references/y`; quoted Windows-style paths.

**Suites after the fix round (Git Bash):** repo 169/0, dogfood guard 50/0 (incl. the extended
canary pin), templates-01 8/0, templates-09 6/0, rendered suite 62/0, manifest refreshed
(2 entries, stack.version untouched), main-session live probes 20/20. Evidence TSV updated to
139 lines with the CP4 header note and the corrected labels.

## 8. Checkpoint 2 anomaly — root cause and fix (implementation-phase evidence, 2026-12-26)

Found during Task 2.2 validation, when live headless probes of the dogfood file-tool guard
gave inconsistent results that initially looked like an approval-policy gate:

| probe | runtime / policy | path form the model passed | result (pre-fix) |
|---|---|---|---|
| RUN 1 | local / auto-approve | relative `references/probe-auto.md` | DENIED |
| RUN 2, 2b | local / accept-edits | Windows-absolute `C:\…\references\probe-accept.md` | **ALLOWED (file on disk)** |
| RUN 3 | target / auto-approve | relative `references/probe-target.md` | DENIED |
| Task 0.1 controls | local / accept-edits + auto-approve, target | relative | probe hook DENIED |

**Root cause (proven, not inferred):**
1. Session journals show the internal hook input as `{"tool_call":{"call":{"arguments":{"path":…},"name":"file_system.write_file"}}}`; the harness renames `path`→`file_path` when building the hook stdin (`_hook_runner.py` `_AUTHOR_ARGUMENTS`), so the hook's `json_load tool_input file_path` reading is correct for write_file and edit alike (`EditArgs.file_path` is native).
2. An instrumented headless run (temporary always-allow debug hook, since removed) logged the hook process environment: **PWD=`C:/Users/benja/projects/vibe-stack` (Windows-drive form)**, OSTYPE=cygwin, bash 5.3.20 — the same bash as Git Bash; the only difference from an interactive Git Bash shell is the PWD form. Mechanism: the runtime spawns hooks with a Windows-form cwd and an inherited PWD; MSYS bash keeps an inherited PWD that matches its cwd (verified directly: a matching Windows-form inherited PWD survives bash startup; a non-matching one is recomputed to MSYS form).
3. `normalize_path`'s drive-absolute branch converted `X:/…`→`/x/…` only when `$PWD` matched `/[A-Za-z]/*` and otherwise returned 1 (skip). Under the harness's Windows-form PWD, Windows-absolute inputs therefore skipped → `path_under_dir` rc 2 → fail-toward-ALLOW. Relative inputs still denied because both sides resolve against the same Windows-form PWD consistently (canonical shape `/c:/users/…`, drive letter + colon as the first segment). **It was a path-form hole, not a policy gate** — the approval policy was never consulted differently.

**Fix (in the Task 2.2 commit):** `normalize_path` now canonicalizes drive-absolute inputs to the hook cwd's own form — three cwd forms: physical MSYS (`/[A-Za-z]/*`: convert to `/x/…`, unchanged), Windows-form (`[A-Za-z]:/*`: keep the input in Windows form; PWD-derived paths canonicalize to the same `/x:/…` shape, so both sides compare lexically with no mount-namespace assumption), logical mount (skip, unchanged). The final absolute-path case gained a `[A-Za-z]:/*)` arm so kept Windows-form absolutes are not prefixed with `$PWD`. **Accepted residual (pinned as ALLOW):** an MSYS-form absolute input (`/c/…`) under a Windows-form cwd does not match (canonical forms differ) — fail toward ALLOW, unobserved in six probe runs.

**Tests (red-first on the unmodified tree, then green):**
- `test/templates-10-pins.tests.ps1`: probe overrides PWD in-process to `C:/Users/benja/projects/vibe-stack` (normalize_path reads the PWD shell variable — deterministic on any Windows host); six `winpwd-*` cases; the kv-parser key class was extended to `[A-Za-z0-9_-]+` for the hyphenated keys. RED: `winpwd-driveabs` expected 0, actual 2.
- `test/templates-01-hook-heavy.tests.ps1`: hook-level cases via the faithful reproduction — Push-Location to the project root plus `$env:PWD` set to its Windows form (bash keeps a matching inherited PWD); six cases (backslash and forward-slash Windows-absolute DENY, relative DENY control, outside-dir ALLOW, other-drive ALLOW, MSYS-form ALLOW residual). RED: expected DENY, got empty output.
- `templates/tests/vibe-config.tests.sh.template` Part 2b-3: rendered-suite pin via `cygpath -w` + a `PWD=` env prefix.

**Live verification (post-fix):** a headless probe of the exact anomaly condition — local runtime, `--approval-policy accept-edits`, prompt pinning the explicit Windows-absolute path `C:\…\references\probe-final.md` — **DENIED** with the correct reason, file absent from disk. Two further post-fix probes with explicit Windows-absolute paths closed the checkpoint gate under every Task 0.1 policy: local/auto-approve (`probe-final-auto.md`) **DENIED** and target runtime/auto-approve (`probe-final-target.md`) **DENIED** — the target runtime's hook-cwd form also handles Windows-absolute inputs post-fix. Suites from Git Bash: repo 167/0, dogfood guard 42/0; manifest regenerated (110 files). Probe-determinism note: the model's path-form choice is nondeterministic across runs (relative in RUN 1/3, Windows-absolute in RUN 2/2b), so live probes must pin the path form explicitly in the prompt.

## 9. Post-PR follow-ups (final review 2026-12-27, deferred)

The pre-PR final review ran four personas against this branch after the plan was marked
EXECUTED: code-reviewer (REQUEST CHANGES), security-auditor (0 critical / 0 high / 3 medium /
7 low), interrogator (F1–F4; ~30 attacks disproved by run), comment-hunter (13 congruence
defects D1–D13, refactor targets MK1–MK4, ~35–40 deletable comment lines).

**Implemented in the fix round** (commits `06015fc` code, `3578cea` docs, `3db8de2` deny-all
pushes, `359a385` review fixes #2–#4): render-engine ERE compile-check for
FORBIDDEN_COMMAND_RULES (red-green proven); json_load continuation join + 262144-char loud
cap + linear first-line/CR cuts (security MEDIUM 1 + 3, probe-proven); Guard-File-Write loud
skip canary for un-normalizable spellings (interrogator F2, probe-proven + pinned);
audit-log scan exclusion path-exact; cwd canary + header scoping; templates-10 json_load pin
extended to Guard-File-Write + Run-Fast-Checks; stale template references, suite asides,
L-17 rationale; plan/ADR amendment notes (ADR-011 D3 revoked, ADR-012 migrations-note
superseded, ADR-013/014 residuals); deny-all-pushes dogfood policy; archify diagram
re-finalized.

**Deferred deliberately (not in this PR)** — tracked here until the known-issues register
([ideas/known-issues-register.md](../../ideas/known-issues-register.md)) is promoted; that
idea doc is the proposed home for these entries:

| # | Item | Source | Note |
|---|------|--------|------|
| 1 | MK1–MK4 refactors + ~35–40 comment deletions | comment-hunter | Run-Fast-Checks debounce extraction, duplicate nap prologue, dir-list parse helper (= CP1 O4), payload-shape parse. Recommendation: one post-merge hygiene PR, not mixed into behavior fixes |
| 2 | Watchdog output capture bound | code-reviewer | run-fast-checks captures unbounded check output |
| 3 | Debounce key salt | security LOW 3 | any TMPDIR writer can suppress checks for 60 s; sanitized-cwd key collides |
| 4 | GIT_GLOBAL_OPTS verbatim copy in the dogfood deny-all rule | security LOW | drift hazard if the git guard's global-opts seeing-through list changes |
| 5 | Unproven observations | interrogator / security | warn-loss "never both" design, WSL case-fold, post_agent payload shape, invalid-UTF-8 wire JSON, end-to-end file_path form, 8.3 resolution — not reproduced; no action without a repro |

Verified no-action (recorded so a fresh session does not re-litigate): security Info 3
(reads-ALLOW samples) — coverage exists at `test/templates-01-hook-heavy.tests.ps1:45`
('Phase 3: reads from protected dirs ALLOW through every path').

Release notes for the PR: no migrations note (human decision 2026-12-27 — sole-user repo, no
initialized projects); PR target `dev`; version 0.7.0.