# Plan: bash surface simplification

> **Status: implemented (2026-12-23), revision 4 (2026-12-23).** All tasks ticked; every
> blocked item carries a recorded reason inline. Implemented on branch
> `feat/bash-surface-simplification` (base `c857b7f`): commits `62f6cbe` (Task 4.1 record),
> `d7db509` (Phase 0), `96fd4cc` (Phase 1), `7e737a2` (Phase 2), `de41b1d` (review closure),
> `d09c6da` (Task 3.1), `42b26f2` (Task 3.2), `62da99d` (Phase 4: D6/D8 deletions + D7 keep
> record), plus the Task 5.1 metrics record and the PII-scrub reference update. History note
> (2026-12-23): the local branch history was scrubbed to remove a Windows user path and a
> session ID from the Task 4.1 verification record (user request); every commit hash above
> changed accordingly and all in-doc references were updated. Revision 4 records the executed state: hooks
> 7 → 5, hook-surface bash −34%, one JSON implementation, one hook run 195.7 ms (pre-Task-3.1,
> same timing primitives, cross-session) → 126 ms median, full suite 127/0 green, fresh-render
> guard suite 20/0. Remaining gaps, all recorded inline: the Debian (mawk) verification run
> (no Linux host in session — standing gate, section 11), the dogfood `.vibe/` refresh
> (human-initiated, decision 2026-12-23), and human review via PR (never push to main; do not
> tag 0.6.0 before the merge). Performance numbers were measured on Windows + Git Bash (bash
> 5.3.20, gawk 5.4.2, jq 1.8.2); after-column timings are medians of 5 per the benchmark
> checklist, before-column suite figures are single-run section-3 records (see the Task 5.1
> record).

## 1. Goal

Get complexity down first, test speed second. Combine:

1. Option A (D1): make jq a required prerequisite of the project surface and delete the awk
   JSON fallback in `stack/hooks/lib.sh`. This re-opens the jq-optional invariant (ADR-002
   D5, re-confirmed in `docs/plans/bash-project-surface/bash-modernization-followup/plan.md` section 8); the
   human confirmed the re-opening on 2026-12-22 (section 12, decision 1).
2. Option C (D2): enforce bash >= 5.2 at init and delete the bash <= 4.3 compatibility
   idioms. The human declared bash <= 4.3 out of scope on 2026-12-22; this plan encodes that
   decision as a checked prerequisite.
3. Perf option 1 only (D3): cut the external-process count inside hooks. Perf options 2 and
   3 (D4, D5) are deferred to section 6.
4. D6 to D8: delete hooks that native Vibe configuration already covers or that the human
   decided to drop (shapes decided in section 12), after verifying the native behavior first.

Target shape after this plan: hooks drop from 7 to 5, or 4 if the D7 verification allows,
hook-side JSON goes from two implementations to one, `stack/hooks/lib.sh` roughly halves,
and the deny-matrix keeps its current strength. The 2026-12-22 swarm research found that
strength is above every surveyed agent (section 5), so no weakening of the matrix is planned.

## 2. Precondition: audit state at HEAD `51722f2`

Landed on `fix/bash-surface-audit-findings`: slice 7 closed as no-finding (`d07126f`), slice 8
(`782403e`, guard-shell protected-dir rule matches the write target), slice 9 (`dc95f9f`, M-8
hexval), slice 10 (`a06ab7b`, force-push / refspec-less push / rm root-delete hardening),
slice 11 (`6e16dc6`, L-17 TAB rejection fixed, L-18/L-19 documented), S1 awk dedup (`ea772d`),
S2 builtins (`4d50d70`, `e8d9323`, `89d9069`).

Still open: proposed findings L-20 to L-25 (rm root-delete gaps: short-option clusters,
trailing tokens, `--` end-of-options, `~user` forms, dot-globs, plus M-10 refspec-less push
residuals), marked "proposed for a later slice, NOT fixed" in
`docs/analyses/bash-project-surface-audit.md`. This plan does not depend on them, but both
this plan and that future slice edit the guard templates, so coordinate sequencing if the
L-20 to L-25 slice lands first (sequencing confirmed in section 12, decision 7). Slice 10's
hardened templates are the base for all D1/D3 edits in this plan.

## 3. Measured baseline (2026-12-22, predates slices 8/10/11; re-measure at implementation)

| Measurement | Result | Per unit |
|---|---|---|
| 20x `bash -c true` | 0.464 s | ~23 ms per bash spawn |
| 20x awk spawn | 0.429 s | ~21 ms per awk spawn |
| 10x `git --version` | 0.305 s | ~30 ms per git spawn |
| 3x pwsh cold start | 0.646 s | ~215 ms per pwsh spawn |
| Full engine render (138 files) | 1.9 s | the engine is not the bottleneck |
| 10x one guard-hook run with a payload | 3.0 s | ~300 ms per hook run, about 10 to 13 spawns |
| One rendered guard suite run (24 tests) | 11.7 s | 24/24 pass |
| Full repo suite at HEAD `361065b` | 239 s, 117 passed / 0 failed | one run; a second suite ran concurrently and contaminated the last portion. Prior solo record: 185 s at slice-6c HEAD (`docs/analyses/test-suite-performance-fix-branch.md`) |

The limiter is spawn count times per-spawn cost. One hook run costs ~300 ms because
`stack/hooks/lib.sh` spawns jq or awk per JSON helper call, plus `head`, `sed` in
`regex_escape`, and `cat` for the stdin payload in every hook. On Linux the same spawns cost
1 to 2 ms (`docs/plans/test-suite-performance/plan.md` section 1).

## 4. Decisions

### D1: jq required (option A, confirmed in section 12 decision 1)

- `vibe-stack-init` checks `command -v jq` before rendering and aborts with per-OS install
  commands: `winget install jqlang.jq` on Windows, `apt install jq` on Debian/Ubuntu,
  `dnf install jq` on Fedora, `brew install jq` on macOS. jq is a ~4 MB static binary and is
  not shipped with Git for Windows (verified absent on the measured machine).
- `stack/hooks/lib.sh` deletes the awk JSON scanner and the `_JSON_TOPSCAN` machinery, the
  `command -v jq` branch in every JSON helper, the `declare -F` degradation guards for JSON
  helpers, and the jq-conditional test assertions. JSON extraction becomes single-pass: one
  jq call per hook run emits every key the hook needs.
- Runtime behavior when jq is missing on an initialized project (decided 2026-12-22,
  section 12 decision 2): one system_message warning, then fail open per the hook contract.
- Decision record: a new ADR-007 supersedes ADR-002 D5 and the followup plan section 8
  decision. The justification is H-2: the awk fallback mangled `\uXXXX` escapes and silently
  bypassed every deny rule on a default Git for Windows install
  (`docs/analyses/bash-project-surface-audit-walkthrough.md`, theme 2).
- Dependency posture note (swarm research, section 5): requiring jq makes vibe-stack stricter
  on hook dependencies than every surveyed agent, none of which require more than a plain
  shell. The human accepted this on 2026-12-22 (section 12, decision 1); the H-2 evidence
  carries the decision and the comparison is recorded in ADR-007.
- The render engine keeps awk (ADR-003) in this plan. Section 12 decision 3 records an engine
  rewrite as a separate follow-up plan after this simplification (section 6).

### D2: bash >= 5.2 enforced (option C)

- `vibe-stack-init` checks `BASH_VERSINFO` and aborts below 5.2 with a clear message. No new
  install: Git Bash 5.3.20, Debian 12 5.2.15, Ubuntu 24.04 5.2.21 (measured).
- Deletes the L-14 empty-array idiom `${arr[@]+"${arr[@]}"}` at its code sites
  (`templates/hooks/Guard-Git-Commit.sh.template:144`,
  `templates/hooks/Guard-Shell-Command.sh.template:97`,
  `templates/hooks/Validate-Subagent-Spawn.sh.template:54,71`; line numbers at HEAD
  `51722f2`) and the old-bash comments. D6 deletes Validate-Subagent-Spawn, so its idiom
  sites go with it.
- Recorded in the same ADR-007.

### D3: spawn reduction inside hooks (perf option 1, kept)

- Single-pass JSON extraction from D1 removes the per-key spawns.
- Replace the `sed` spawn in `regex_escape` (`stack/hooks/lib.sh:299`) with a bash builtin or
  precomputed escaped patterns.
- Replace `payload=$(cat)` in every hook with a builtin stdin read, and drop the `head -n 1`
  spawns on the jq path.
- S2 (tr/sed/cut/wc to builtins) already landed (`4d50d70`, `e8d9323`, `89d9069`); verify
  during implementation that no hot-path sites remain.
- Target: one hook run from ~300 ms to under 100 ms on Git Bash, re-measured per the
  benchmark checklist (median of 5 runs). This is the only perf target in the active plan;
  it is subtraction that also pays the speed bill.

### D6: delete Validate-Subagent-Spawn (decided in section 12, decision 5)

- Native Vibe already rejects spawning an undefined config name (`subagent_not_found`) and
  narrows availability via `enabled_agents`/`disabled_agents`, so the config_name allowlist
  largely duplicates native behavior (swarm research, vibe-native slice; verify in Task 4.1).
- Decided shape (2026-12-22): delete the hook entirely and move the minimum-message-length
  rule to the AGENTS.md template prose. Enforcement becomes prose rather than code, accepted
  for the complexity-down goal.
- Precondition: Task 4.1 verification must confirm the native behavior before the deletion.
  If verification fails, the hook stays and the decision is revisited.

### D7: delete Session-Context if native project context covers it

- Native `include_project_context = true` (default) already injects git info and cwd into the
  system prompt (swarm research, vibe-native slice). Whether it contains branch and
  uncommitted-status exactly is unverified.
- Precondition: Task 4.1 verification must confirm the native context contents. If it covers
  branch plus status, delete `stack/hooks/Session-Context.sh` and its hooks.toml entry; if
  not, keep the hook and record why in this plan.

### D8: drop Review-Verdict-Notice (decided in section 12, decision 4)

- The hook is regex over `response_text`, hook-only, with no native equivalent.
- Decided (2026-12-22): drop it. Rationale: review verdicts remain visible in the transcript,
  the deletion aligns with the complexity-down goal, and it is reversible later if missed.

### Recorded but not planned

- `strict = true` on the pre_tool guards: native feature that escalates hook failure to a
  deny. Skipped for now: it reverses the fail-open contract and removes no complexity.
- Migrating deny rules to the native bash denylist: matching semantics are undocumented
  (third-party sources suggest prefix-style, unverified). Skipped for now: until verified it
  risks fragmenting the rule matrix across config plus bash, which is more complexity, not
  less. Revisit only if it provably replaces rules rather than duplicating them.
- Weakening the deny-matrix to reach industry parity: rejected. The swarm found vibe-stack
  above every surveyed agent; no competitor does structural command parsing, so parity would
  not be lost by weakening, but weakness is not the goal. The matrix stays as is.

## 5. Industry comparison (swarm research, 2026-12-22, read-only, cited)

- Hook posture: plain shell scripts with a JSON stdin/stdout contract is the industry norm
  (Claude Code, Gemini CLI, Copilot CLI, Amazon Q CLI, Codex CLI, Continue, Cline). Only
  OpenCode mandates a runtime for extensions (Bun plus JS/TS, `bun install` at startup).
  Sources: https://code.claude.com/docs/en/hooks , https://opencode.ai/en/docs/plugins ,
  https://cline.bot/blog/cline-v3-36-hooks , https://developers.openai.com/codex/hooks .
- Command matching: no surveyed agent parses shell commands structurally. Mainstream is
  prefix/glob matching plus approval prompts; Roo Code's naive sub-command splitting produced
  bypass CVEs; Claude Code's public parser had quote-concatenation and flag-reordering
  bypasses, a 50-subcommand deny-check cap, and prefix matching that ignores git global
  options. Sources: https://code.claude.com/docs/en/permissions ,
  https://safeguard.sh/resources/blog/roo-code-command-auto-approve-bypass-cve-2026-110206 ,
  https://adversa.ai/blog/claude-code-security-bypass-deny-rules-disabled/ .
- Verdict: vibe-stack's deny-matrix (quote-concatenation stripping, git-global-option
  fragments, NUL-separated staged files, documented residuals) is above mainstream practice
  and below the researcher-recommended shape. Deny-matrices are fail-open by construction;
  after bypass writeups the industry direction was to change the guard's shape (Flatt
  Security: Claude Code switched blocklist to allowlist in v1.0.93 after argument-abbreviation
  bypasses such as `--upload-pa`). Sources:
  https://flatt.tech/research/posts/pwning-claude-code-in-8-different-ways/ ,
  https://simonwillison.net/2025/Jun/16/the-lethal-trifecta/ ,
  https://genai.owasp.org/llmrisk/llm062025-excessive-agency/ .
- Consequence for this plan: recorded as context and as the justification for not weakening
  the matrix. It is not a rewrite mandate; a fail-closed allowlist would block most
  legitimate agent work. vibe-stack's documented git-global-option residual maps onto the
  real `--upload-pa` bypass class, so that residual stays documented, not fixed.

## 6. Deferred and follow-up work (scheduled after the simplification)

The goal of more test speed is explicitly scheduled after this simplification lands. Revisit
only if suite time still hurts then; D3 captures most of the perf win at negative complexity
cost. Baseline must be re-measured at that point (section 3 predates slices 8/10/11).

- D4 (deferred): batch the guard-suite sample matrix. Refactor the remaining hook templates
  into functions plus thin wrappers so `bash .vibe/hooks/<Name>.sh` is unchanged; drive the
  sample matrix in one bash process in `templates/tests/vibe-config.tests.sh.template`; keep
  one true end-to-end spawn per hook as smoke; share one render plus run across the repo tests
  at `test/templates.tests.ps1` lines 1063, 1083, 1107 (line numbers at HEAD `51722f2`) where
  assertions allow. Adds machinery (driver, wrappers, smoke bookkeeping), which is why it is
  deferred under a complexity-down goal.
- D5 (deferred): parallelize `test/run-tests.ps1` with `ForEach-Object -Parallel` after an
  isolation audit (git-index tests, manifest tests serialized or cloned). Target was under
  60 s on a 20-core machine, bounded by the longest single test (~14 s). Adds harness
  complexity, which is why it is deferred.
- Engine rewrite (follow-up plan, decided 2026-12-22 as section 12 decision 3): rewrite the
  render engine as its own plan after this simplification. Human rationale: jq will be a
  required dependency anyway after D1, and the awk engine carries a high maintenance burden;
  the rewrite is too complex for this plan. ADR-003 would need superseding at that point,
  with its D4 golden-diff gate as the acceptance method. Sequencing relative to D4/D5 is to
  be decided when that follow-up plan is drafted.

## 7. Scope boundaries

- The render engine keeps awk (ADR-003) in this plan; the rewrite is follow-up work
  (section 6). The ADR-003 D4 golden-diff gate applies if the engine is ever touched.
- WSL2 test legs and Defender exclusions are out of scope. They are environment mitigations,
  not repo changes.
- macOS stays out of scope (ADR-002 accepted trades).
- Deny-matrix semantics (ADR-006) and its strength are not touched.
- Optional, cheap, not scheduled: a one-paragraph sandbox recommendation in
  `docs/troubleshooting.md` (industry-aligned; Claude Code and Gemini CLI docs both disclaim
  their own command filters as security boundaries).

## 8. Blast radius

| File | Change |
|---|---|
| `docs/adr/ADR-007-jq-required-bash-floor.md` (new) | Records D1 and D2 plus the dependency-posture comparison, supersedes ADR-002 D5; reflects the section 12 decisions |
| `docs/adr/ADR-002-bash-project-surface.md` | Accepted-trades update |
| `docs/runtime-environments.md` | Prerequisites: jq required, bash >= 5.2; hook-writing rules; hook list after D6 to D8 |
| `README.md`, `CHANGELOG.md`, `docs/troubleshooting.md` | Prerequisite docs; optional sandbox paragraph |
| `stack/manifest.json` | Minor version bump plus migrations note (decision 6; no deployed projects, ADR-002 D4) |
| `skills/vibe-stack-init/SKILL.md` | Prerequisite checks: bash version, `command -v jq` |
| `stack/hooks/lib.sh` | Delete the awk JSON fallback, single-pass jq extraction, builtin `regex_escape`, no `cat` |
| `stack/hooks/Session-Context.sh` | Deleted if D7 verification says native context covers it |
| `templates/hooks/Validate-Subagent-Spawn.sh.template` | Deleted (decision 5), gated on Task 4.1 |
| `templates/hooks/Review-Verdict-Notice.sh.template` | Deleted (decision 4) |
| `templates/hooks/*.sh.template` (remaining) | D1/D3 edits; L-14 idiom removal (D2) |
| `templates/hooks/hooks.toml.template` | Hook entries removed per D6 to D8 |
| `templates/agents-md.template` | Message-length rule moves here (decision 5) |
| `templates/tests/vibe-config.tests.sh.template` | Delete jq-absent paths; tests for deleted hooks removed |
| `test/vibe-config.tests.sh`, `.vibe/` copies | Dogfood refresh (also a known stale-copy follow-up) |
| `test/templates.tests.ps1` | Delete jq-conditional assertions and tests for deleted hooks |
| `test/run-tests.ps1` | No change in this plan (D5 deferred, section 6) |

After any edit under `stack/`: regenerate the manifest with
`pwsh -NoProfile -File test/regenerate-manifest.ps1` and run the suite. Historical plans are
never rewritten; the supersession of the followup plan section 8 is recorded in ADR-007 and
the CHANGELOG. The `docs/README.md` index is selective (in-flight plans such as
`bash-surface-audit-fix` are not listed), so no index edit is needed.

## 9. Task list

The checkboxes are the progress record. Implement top to bottom; each task leaves the suite
green. Tasks marked L are split into per-file subtasks at implementation time if they exceed
one session. All human decisions are recorded in section 12; no open questions remain.

### Phase 0: decision records

- [x] Task 0.1: write ADR-007 (D1 + D2 plus the dependency-posture comparison from section 5,
  reflecting the section 12 decisions), update the ADR-002 accepted trades,
  `docs/runtime-environments.md`, `README.md`, `CHANGELOG.md`, and the manifest version plus
  migrations note (decision 6). Record the D4/D5 deferral, the D6 to D8 decisions, and the
  engine-rewrite follow-up in the CHANGELOG entry.
  - Acceptance: ADR-007 written and reviewed by the human against section 12; docs state jq
    required and bash >= 5.2; manifest version bumped with a migrations note.
  - Verification: `pwsh -NoProfile -File test/run-tests.ps1` green (docs-only change).
  - Dependencies: none. Files: `docs/adr/`, `docs/runtime-environments.md`, `README.md`,
    `CHANGELOG.md`, `stack/manifest.json`. Scope: M.
  - Implementation note (2026-12-22): the new ADR is numbered **ADR-008**
    (`docs/adr/ADR-008-jq-required-bash-floor.md`) — ADR-007 is the slice-8 protected-dir
    record (`ADR-007-protected-dir-write-targets.md`). Every reference to "ADR-007" for the
    jq/bash-floor decision in this plan means ADR-008. `plugin.json` is bumped together with
    `stack/manifest.json` (the manifest tests pin them equal).

### Phase 1: D2 bash floor (independent, cheap)

- [x] Task 1.1: init checks `BASH_VERSINFO` >= 5.2 and aborts loud; delete the L-14 idiom
  sites (line numbers in section 4, D2) and the old-bash comments.
  - Implementation note (2026-12-22): the gate is an executable script,
    `skills/vibe-stack-init/scripts/check-prerequisites.sh` (bash version + git; the jq
    check joins it in Task 2.1), wired into SKILL.md step 0 — prose-only checks are not
    testable and the acceptance demands a failing-first abort test. Its optional
    major/minor arguments simulate an older bash for the test. The L-14 idiom was removed
    at ALL sites including Validate-Subagent-Spawn (deleted later in Task 4.2) so the
    zero-site grep audit passes at this task; the audit is pinned as a repo test
    (test/templates.tests.ps1). Red-green evidence: suite red on exactly the two new
    tests before the implementation, 126/0 after; rendered guard suite 24/0 on a fresh
    render.
  - Acceptance: a failing-first test proves init aborts on a simulated bash < 5.2; grep audit
    shows zero `${arr[@]+` sites; suite green.
  - Verification: suite plus rendered guard suite on Windows and Debian.
  - Dependencies: Task 0.1. Files: `skills/vibe-stack-init/SKILL.md`,
    `templates/hooks/*.sh.template`, `stack/hooks/lib.sh`. Scope: M.

### Phase 2: D1 jq required (confirmed, decision 1)

- [x] Task 2.1: init checks `command -v jq` and aborts with the per-OS install commands.
  - Implementation note (2026-12-22): the jq check lives in
    `skills/vibe-stack-init/scripts/check-prerequisites.sh` (added in Task 2.1 to the
    gate created in Task 1.1) and is wired into SKILL.md step 0. Failing-first test
    pins the abort with jq's directory filtered out of PATH (portable stub/PATH
    simulation) and asserts the message names all four install commands; suite red
    before, green after.
  - Acceptance: a failing-first test proves init aborts when jq is absent from PATH; the
    error text names the install command per OS.
  - Dependencies: Task 0.1. Files: `skills/vibe-stack-init/SKILL.md`. Scope: S.
- [x] Task 2.2: single-pass jq extraction in `lib.sh`; delete the awk fallback, the
  per-helper branching, and the `declare -F` JSON guards; implement the decided runtime
  behavior (decision 2: one warning, then fail open).
  - Implementation note (2026-12-22): the awk fallback, `_JSON_TOPSCAN`,
    `json_get_str`, `json_extract_obj`, `json_has_key` and `json_get_str_top` are
    deleted; the single replacement is `json_load <scope> <key>...` — ONE jq call reads
    stdin and sets `JSON_<key>` plus `JSON_<key>_PRESENT` (the L-1 present-vs-absent
    distinction) per key, NUL-separated via `mapfile -d ''`. `lib.sh` went from 341 to
    145 lines. Values are truncated at the first line and one trailing `\r` is stripped:
    measured on this host that jq 1.8.2 writes stdout in text mode (\n -> \r\n) and the
    old path's `$( )` capture stripped the `\r\n`, so without the `\r` strip a
    multi-line command kept a stray `\r` that silently weakened the M-10 refspec-less
    push rule (caught by the existing suite test, fixed, re-verified). The no-jq
    runtime path (decision 2) is implemented inside `json_load`: one system_message
    warning naming the install commands, return 1, hook fails open — pinned by a test
    that filters jq's directory out of PATH. Structural pins: exactly one jq invocation
    in lib.sh, one json_load call per parsing hook, zero deleted-helper references.
    H-2 payload (`\u002d\u002dforce`) verified denied via the jq path on a fresh
    render. Suite 129/0; fresh-render guard suite 24/0; dogfood suite 30/0.
  - Acceptance: every JSON helper issues at most one jq call per hook run; the H-2 attack
    payload (`\u002d\u002dforce`) is still denied; the no-jq runtime path emits one warning
    and fails open; suite green.
  - Dependencies: Task 2.1. Files: `stack/hooks/lib.sh`, `templates/hooks/*.sh.template`.
    Scope: L.
- [x] Task 2.3: delete the jq-conditional assertions and jq-absent test paths; refresh the
  dogfood copies. — test-side done; dogfood refresh explicitly OUT OF SCOPE per human
  decision 2026-12-23 (see note).
  - Implementation note (2026-12-22/23): the `HookJsonJqPresent` flag and all five
    path-conditional branches are deleted — every assertion is now the jq-path behavior,
    and the awk-path residual comments were rewritten (those residuals are moot: a
    jq-less runtime fails open before parsing). The `json_has_key` probe test was
    rewritten against `json_load`'s `JSON_<key>_PRESENT` flag.
    DOGFOOD REFRESH — HUMAN DECISION 2026-12-23, OUT OF SCOPE: an initial hook-surface
    refresh of `.vibe/hooks/*.sh`, `.vibe/hooks.toml` and `test/vibe-config.tests.sh`
    was implemented and then REVERTED the same day. Rationale (human): the dogfood
    `.vibe/` copies and `test/vibe-config.tests.sh` are project-owned rendered files;
    refreshing them belongs to the human-initiated vibe-stack-update/init process, not
    to agent implementation of this plan. The refresh is therefore deferred to that
    process, and this task's dogfood item is explicitly blocked with this recorded
    reason. The known stale-copy drift (`.vibe/` dates from the 2026-12-21 init render,
    commit 559e75f, and predates several stack changes) remains tracked as the
    follow-up it always was. DEBIAN GAP (standing gate, section 11): no Linux host was
    available in this session — all verification ran on Windows + Git Bash (bash
    5.3.20, gawk 5.4.2, jq 1.8.2); the Debian (mawk) run remains outstanding. The
    engine awk is untouched (ADR-003), and hook-side awk is deleted, so the mawk
    exposure is now engine-only.
  - Acceptance: no test branches on jq presence (met); `test/vibe-config.tests.sh` and
    the `.vibe/` copies match the templates (BLOCKED — human decision 2026-12-23:
    dogfood refresh is human-initiated, out of agent scope); suite green on Windows
    (met, 129/0) and Debian with jq present (blocked — no Linux host in session).
  - Dependencies: Task 2.2. Files: `test/templates.tests.ps1`,
    `templates/tests/vibe-config.tests.sh.template`, `test/vibe-config.tests.sh`, `.vibe/`.
    Scope: M.
- Checkpoint 2: suite green on Windows + Debian (mawk) with jq present; rendered guard suite
  green; the H-2 payload is denied via the jq path. — **Met on Windows, Debian blocked**:
  suite green on Windows, rendered guard suite green, H-2 denied via the jq path (Task 2.3
  record); the Debian (mawk) leg is blocked — no Linux host in session (standing gate,
  section 11).

### Phase 3: D3 spawn reduction

- [x] Task 3.1: builtin `regex_escape`, builtin stdin read, drop the `head` spawns; verify no
  S2 leftovers in hot paths.
  - Acceptance: one hook run spawns at most the jq call plus git where needed; grep audit of
    the hook hot paths shows no `cat`, `head`, `sed`.
  - Dependencies: Task 2.2. Files: `stack/hooks/lib.sh`, `templates/hooks/*.sh.template`.
    Scope: M.
  - Implementation note (2026-12-23): every external spawn except jq/git/bash eliminated from
    the hook hot paths — builtin `regex_escape` (parameter expansion, backslash first so the
    introduced backslashes are not re-escaped; byte-identical output pinned against the sed
    form on a 22-input battery), `${BASH_SOURCE[0]%/*}` replaces the `dirname` spawn in all
    7 hook source lines (hooks are always invoked as `bash .vibe/hooks/<Name>.sh` per
    hooks.toml.template, so the path carries a slash; a slash-less invocation degrades to the
    documented fail-open), `IFS= read -r -d ''` replaces `payload=$(cat)` in the three
    non-parsing hooks and the two `$(cat <<'EOF')` heredocs in the guard templates (with a
    one-trailing-newline strip; when a rendered placeholder leaves a trailing empty line one
    extra newline remains, which the downstream empty-line skip guards absorb — behavior
    equivalent, pinned by the guard suite), and `mapfile` replaces
    `grep -c`/`head -n 50` in Session-Context. The no-jq runtime probe in
    test/templates.tests.ps1 was simplified accordingly (the hook needs no external commands
    on the no-jq path since this task, so the dirname stub and precondition clause became
    vestigial and were removed). AGENTS.md hook dependency line updated (hooks need
    bash >= 5.2, jq and git; everything else is bash builtins). Failing-first: suite red on
    exactly the new structural audit pin (137 passed / 1 failed, listing all 15 spawn sites)
    before the implementation; the two parity pins (regex_escape battery, Session-Context
    50-entry truncation) are green before and after by design. Green after: 138/0,
    fresh-render guard suite 24/0.
  - Review round on the Task 3.1 diff: code-reviewer REQUEST CHANGES (2 required doc-drift
    fixes — the runtime-environments.md source-line snippet and the stale no-jq test
    comment — both fixed; optionals taken: audit patterns widened to $()/backtick/command
    forms, the regex_escape battery extended to all 15 escaped characters with
    line-anchored assertions, a porcelain-invariant comment added); security-auditor PASS
    (1 LOW: a slash-less hand-invocation now fails open where the dirname form worked —
    accepted as a documented residual outside the supported invocation contract, recorded
    in docs/runtime-environments.md; 3 INFO: heredoc trailing-newline shape inert, stale
    comment fixed, audit pin widened; regex_escape byte-parity independently fuzz-verified
    on 51,000 inputs); comment-hunter 5 flags (1 stale comment, 4 phrase trims — all
    applied; the failing-first narration keeps were convention-keeps per section 13).
- [x] Task 3.2: re-measure one hook run (target under 100 ms, median of 5 runs per the
  benchmark checklist) and record the result in `docs/analyses/`.
  - Dependencies: Task 3.1. Files: `docs/analyses/` (new record). Scope: S.
  - Implementation note (2026-12-23): recorded in
    `docs/analyses/hook-spawn-reduction-benchmark.md`. **Target missed, win real**: one
    Guard-Shell-Command run (default render, allow payload) went from 195.7 ms to 131.2 ms
    median (5 alternating runs per side, ranges non-overlapping) — but the under-100 ms target
    is not met on this machine. Limiter named per the benchmark checklist: jq startup ~57 ms +
    bash startup ~25 ms + ~50 ms script work (json_load construction + ERE rule matching);
    removing the jq spawn would mean abandoning jq (decided, section 12 decision 1). The
    section 3 baseline (~300 ms) was measured jq-absent and predates slices 8/10/11, so the
    honest before is the pre-3.1 render measured here. Debian run still outstanding.
- Checkpoint 3: hook run under 100 ms measured. — **Measured and missed**
  (Task 3.2 note): 131.2 ms median on this machine, limiter named in
  `docs/analyses/hook-spawn-reduction-benchmark.md`; the D3 win itself is measured
  (195.7 → 131.2 ms median). Suite green. Phase 5 re-measured the same byte-identical hook
  at 126 ms median (single-side cross-session, within recorded drift — see the Task 5.1
  record).

### Phase 4: hook deletions (D6 to D8; D6 and D8 decided, D7 gated on verification)

- [x] Task 4.1: verify the native behaviors the deletions rely on, and write the findings
  into this plan: (a) Vibe rejects spawning an undefined config name natively;
  (b) `enabled_agents`/`disabled_agents` narrow spawn availability; (c) the native project
  context (`include_project_context`) contents, specifically whether branch and
  uncommitted-status appear.
  - Acceptance: a verification record for (a), (b), (c) exists in this plan; any behavior that
    fails verification blocks the corresponding deletion (D6 stays if (a) or (b) fails; D7
    stays if (c) fails).
  - Dependencies: none (run first). Files: this plan. Scope: S.

  **Verification record (2026-12-22, runtime, Vibe 3.2.7 on Windows + Git Bash, session
  `<session-id>` in `<repo-root>`):**

  - **(a) PASS — native rejection of an undefined config name.** Method: the project's
    `validate-subagent-spawn` pre_tool hook was temporarily neutralized (script moved aside so
    the hook command fails open), then `agents.spawn` was called with
    `config_name: "task41-undefined-probe"`. Native Vibe rejected it with `ToolError` code
    `subagent_type_not_found`: "Unknown subagent type 'task41-undefined-probe'. Available
    types: code-reviewer, comment-hunter, delegate-worker, explore, interrogator,
    security-auditor, test-engineer". Control with the hook active: the same spawn was denied
    earlier by the hook itself (`tool_skipped`, the hook's allowlist reason), proving the hook
    fires on sandbox-nested tool calls and that the second probe reached native validation.
    Hook script restored afterwards; `git status` clean. Consequence: the hook's config_name
    allowlist duplicates native behavior for undefined names; a defined-but-unlisted name is
    over-denial, not coverage (the allowlist is rendered from the same `.vibe/agents/`
    directory native reads); a present-but-empty `config_name` fails the native tool schema
    (`minLength: 1`) — schema-level, not runtime-tested here.
  - **(b) PASS — `enabled_agents`/`disabled_agents` narrow spawn availability.** Method:
    headless `vibe -p --trust` runs in this repo (prompt file in /tmp, since deleted) asking
    the agent to spawn `config_name: "explore"` with a hook-passing message. With
    `VIBE_DISABLED_AGENTS='["explore"]'`: native rejected with `subagent_type_not_found`,
    "Unknown subagent type 'explore'. Available types: code-reviewer, comment-hunter,
    delegate-worker, interrogator, security-auditor, test-engineer" (explore removed; the
    project hook had passed the spawn, so the rejection is native). With
    `VIBE_ENABLED_AGENTS='["default"]'` (names the primary agent, not explore): native
    rejected with `subagent_type_not_found`, "Available types: none". Nuance measured: with
    `VIBE_ENABLED_AGENTS='["code-reviewer"]'` (names only a subagent config, no primary
    agent), the explore spawn SUCCEEDED — an enabled_agents list that names no primary agent
    does not narrow subagent availability. Matches the bundled `vibe:vibe` skill documentation
    ("`disabled_agents = ["explore"]` turns it off, and so does an `enabled_agents` list that
    names a primary agent but not `explore`"). Control evidence that explore exists natively:
    it appears in this session's `agents.list_configs`.
  - **(c) FAIL for the D7 deletion criterion — native context does NOT cover
    uncommitted-status.** Method: this session's own journal
    (`~/.vibe/logs/session/unified/<session-id>-…/journal/0000000000000001.jsonl`). The native
    `include_project_context` block in the system instructions (`checkpoint_system_instructions`)
    contains exactly: current branch, main branch, and the 5 most recent commits — no
    working-tree status, no uncommitted-changes list (the tree held an untracked file at
    session start; it does not appear). The builtin `pre_agent_turn` hook
    `builtin:session_start_context` passed the first user message through unchanged
    (`type: continue`, no added context). The project's `Session-Context.sh` provides branch +
    `git status --porcelain` (up to 50 entries) — content native context does not provide.
    Consequence: **D7 stays** — `stack/hooks/Session-Context.sh` is kept; the target hook
    count is 7 → 5 (D6 + D8), not 4. Recorded again at Task 4.3.
- [x] Task 4.2 (D6, decision 5): delete Validate-Subagent-Spawn, gated on the Task 4.1(a)(b)
  result; move the message-length rule to `templates/agents-md.template` prose.
  - Acceptance: hook entry removed from `templates/hooks/hooks.toml.template`, template
    deleted, message-length rule present in `templates/agents-md.template`, its tests
    removed; suite green. If Task 4.1 failed, the hook stays and this task is re-planned.
  - Dependencies: Task 4.1, Task 0.1. Files: `templates/hooks/Validate-Subagent-Spawn.sh.template`,
    `templates/hooks/hooks.toml.template`, `templates/agents-md.template`,
    `test/templates.tests.ps1`. Scope: M.

  **Implementation record (2026-12-23):** gate PASSED (Task 4.1(a)(b) above). Deleted
  `templates/hooks/Validate-Subagent-Spawn.sh.template` and its `[[hooks]]` block; the
  message-length rule (task + expected report, minimum 40 characters) moved to
  `templates/agents-md.template` prose (Delegation and sessions bullet) and to
  `templates/references/delegation-workflow.md.template` (Spawn contract paragraph in the
  Decision rule section — the canonical rule + rationale site per the Phase-4 comment-hunter
  round). Also removed: the install-map entries, the `deny_spawn_samples` /
  `allow_spawn_samples` defaults, the `PERSONA_NAME_LIST` / `SPAWN_MIN_MESSAGE_LENGTH`
  validate.awk type-map entries (the integer class died with SPAWN_MIN_MESSAGE_LENGTH), the
  spawn-sample tests in `templates/tests/vibe-config.tests.sh.template`, and the spawn-hook
  tests in `test/templates.tests.ps1`. Two fail-open pins (garbage-wrapped payload,
  malformed payload) were RE-POINTED from the spawn hook to Guard-Shell-Command so the
  shared json_load strict-parser contract stays pinned for the surviving hooks; the
  spawn-specific deny behaviors (unknown/empty/non-string config_name, short message) died
  with the hook. Failing-first: with the templates deleted but the tests still present the
  suite went red 91 passed / 40 failed (every full-map render failed on the missing
  template); green 120/0 after the test updates.
  Evidence-gap acceptance (Phase-4 security review, LOW-4): native rejection of a
  present-but-empty / non-string `config_name` is schema-claimed (`minLength: 1`), not
  runtime-probed. Worst case is treatment as a generic spawn — which the old hook also
  allowed when `config_name` was absent — so the impact is nil; accepted without a further
  probe (a probe would require neutralizing the live dogfood hook, which is out of agent
  scope per human decision 2026-12-23).
- [x] Task 4.3 (D7): delete `stack/hooks/Session-Context.sh` and its hooks.toml entry if
  Task 4.1(c) says native context covers branch plus status; otherwise keep the hook and
  record why in this plan.
  - Acceptance: decision recorded with evidence; if deleted, hook file, hooks.toml entry, and
    Session-Context tests removed; suite green.
  - Dependencies: Task 4.1. Files: `stack/hooks/Session-Context.sh`,
    `templates/hooks/hooks.toml.template`, `test/templates.tests.ps1`. Scope: S.

  **Implementation record (2026-12-23): KEEP — no deletion.** Task 4.1(c) measured that
  native `include_project_context` injects current branch + main branch + recent commits
  ONLY — no working-tree status (evidence: the Task 4.1 verification record above).
  `stack/hooks/Session-Context.sh` stays with its hooks.toml entry and its tests untouched.
  Hook count target confirmed as 7 → 5 (D6 + D8), not 4.
- [x] Task 4.4 (D8, decision 4): drop Review-Verdict-Notice.
  - Acceptance: template, hooks.toml entry, and its tests removed; suite green.
  - Dependencies: Task 0.1. Files: `templates/hooks/Review-Verdict-Notice.sh.template`,
    `templates/hooks/hooks.toml.template`, `test/templates.tests.ps1`. Scope: S.

  **Implementation record (2026-12-23):** deleted
  `templates/hooks/Review-Verdict-Notice.sh.template`, its `[[hooks]]` block and the
  `REVIEW_PERSONA_MATCH` placeholder (comment default in hooks.toml.template + dqsafe entry
  in the render engine's validate.awk); removed its L-8 coverage test and its entry in the
  json_load-once structural-pin loop. Verdicts stay visible in the transcript (human
  decision 4). Living docs updated to the 5-hook reality: AGENTS.md,
  docs/ai-assistant-system.md, docs/how-vibe-stack-works.md, docs/personas.md,
  docs/usage-examples.md, docs/template-spec.md, docs/ai-system-visualization-i18n.html.
  Historical docs (ADRs, analyses, other plans, CHANGELOG) untouched per the append-only
  rule; the dogfood `.vibe/` copies and `test/vibe-config.tests.sh` remain stale by human
  decision 2026-12-23 (refresh is human-initiated).
- Checkpoint 4: hook count reduced from 7 to 5, or 4 if Task 4.1(c) allows D7; suite green on
  Windows and Debian; rendered guard suite green; no guard coverage lost that native config
  does not provably cover. — **Met on Windows, Debian blocked**: hook count 7 → 5 (D7 kept
  per Task 4.1(c)); suite green on Windows; rendered guard suite green on a fresh render;
  the two re-pointed fail-open pins keep the json_load contract covered for the surviving
  hooks, and the deleted spawn allowlist is provably covered natively (Task 4.1(a)(b)).
  Debian (mawk) run still outstanding — no Linux host in session (standing gap, section 11).

### Phase 5: measure the result

- [x] Task 5.1: record the after-state in `docs/analyses/`: lines of bash, hook count,
  hook-side JSON implementations, one hook run in ms, full suite in seconds, each next to the
  section 3 baseline.
  - Acceptance: before/after numbers recorded with the benchmark checklist method (median of
    5 runs for timings).
  - Dependencies: Checkpoint 4. Files: `docs/analyses/` (new record). Scope: S.

  **Implementation record (2026-12-23):** recorded in
  `docs/analyses/bash-surface-simplification-metrics.md`. Headline numbers: hook-surface
  bash 842 → 556 lines (−34%), lib.sh 341 → 177, hooks 7 → 5, JSON implementations 2 → 1,
  one hook run 195.7 → 126 ms median (same timing primitives, single-side cross-session).
  Drift control, the honest negatives (slower suite wall times, the missed 100 ms target)
  and the limiter decomposition live in that record's Method and Honest notes — the
  canonical site. Debian (mawk) run still outstanding.
- Checkpoint 5: complexity metrics improved (fewer hooks, one JSON implementation, smaller
  `lib.sh`); suite green; deferred D4/D5 and the engine-rewrite follow-up re-evaluated with
  the new baseline (section 6). — **Met on Windows, Debian blocked**: hooks 7 → 5, JSON
  implementations 2 → 1, lib.sh 341 → 177 lines, hook-surface bash −34%; suite green
  (127/0). Re-evaluation of the deferrals with the new baseline (Task 5.1 record): D4/D5
  stay deferred — suite wall time went UP (252.8 s median vs 185 s prior solo; causes in
  the metrics record's Honest notes), so the test-speed follow-up is now better motivated,
  not less; the engine rewrite stays a separate follow-up plan (decision 3) — the engine
  (`render-templates.sh`, 905 lines of bash with embedded awk) stays out of scope for this
  plan. Debian (mawk) run still outstanding — no Linux host in session.

## 10. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| jq missing on user machines | init aborts; hooks degrade | loud init error with install commands; one-time warning plus fail open at runtime (decision 2); docs |
| D1 reverses a recorded decision (ADR-002 D5, followup plan section 8) and is stricter than all surveyed agents | process and adoption risk | decision 1 recorded in section 12; ADR-007 carries the H-2 evidence and the section 5 comparison |
| Hook deletions (D6 to D8) remove coverage native config does not actually provide | guard coverage loss | Task 4.1 verification first; any failed verification blocks the deletion and the hook stays |
| Deleting hooks based on unverified native behavior claims from web research | wrong deletion | all native claims re-verified locally in Task 4.1 before any deletion; web claims labeled inferred until then |
| mawk still required by the engine until the follow-up rewrite | engine tests on Debian | the Debian run stays in verification; mawk remains in scope for engine awk until section 6 follow-up |
| D3 perf target missed | partial delivery | benchmark checklist: name the limiter before claiming a win; targets are hypotheses until measured |
| Deferred D4/D5 and the engine rewrite never revisited | suite stays slow; awk burden stays | Checkpoint 5 re-evaluates them against the new baseline; the deferrals are recorded in section 6, not forgotten |

## 11. Verification (standing gates)

- Every behavioral change gets a failing-first test (repo convention).
- `pwsh -NoProfile -File test/run-tests.ps1` green after each task, plus
  `bash test/vibe-config.tests.sh` in a fresh render.
- After any edit under `stack/`: `pwsh -NoProfile -File test/regenerate-manifest.ps1`, then
  the suite.
- The Debian (mawk) run stays mandatory for the engine awk; jq is required everywhere after
  D1.
- Performance numbers follow the benchmark checklist: median of 5 alternating runs, range,
  and the named limiter.
- The ADR-003 D4 golden diff applies if the engine is ever touched (follow-up plan, section 6).
- Complexity metrics (lines of bash, hook count, JSON implementations) are recorded before
  and after in `docs/analyses/` (Task 5.1).

## 12. Decisions recorded (2026-12-22, human)

All former open questions are decided. No open questions remain; the Task 4.1 verification
results can still block individual deletions (D6, D7) per the risk table in section 10.

1. jq required: confirmed. D1 proceeds; ADR-007 supersedes ADR-002 D5 and the followup plan
   section 8. The stricter-than-industry dependency posture (section 5) is accepted, carried
   by the H-2 evidence.
2. Runtime without jq: one system_message warning, then fail open per the hook contract.
   Implemented in Task 2.2.
3. Engine: rewrite the render engine as a separate follow-up plan after this simplification
   (recorded in section 6). Human rationale: jq will be a required dependency anyway after
   D1, and the awk engine carries a high maintenance burden; the rewrite is too complex for
   this plan. ADR-003 supersession and its golden-diff gate apply at that point; sequencing
   relative to D4/D5 is decided when that plan is drafted.
4. D8: drop Review-Verdict-Notice. Verdicts remain visible in the transcript; reversible
   later if missed. Executed in Task 4.4.
5. D6 shape: delete Validate-Subagent-Spawn entirely; the message-length rule moves to
   `templates/agents-md.template` prose. Gated on Task 4.1(a)(b). Executed in Task 4.2.
   Note (Phase-4 security review, LOW-1, accepted): the 40-character floor is now
   prose-only — no native or hook-based enforcement re-checks it. This is a delegation-
   discipline control, not a security boundary (the guard-shell/guard-git deny matrices are
   untouched); recorded here so a future auditor does not re-litigate it as an accidental
   gap.
6. Version bump: minor with a migrations note in `stack/manifest.json`, no migration needed
   (no deployed projects per ADR-002 D4). Executed in Task 0.1.
7. Sequencing: confirmed. Implementation starts on a new branch off
   `fix/bash-surface-audit-findings` now that slices 8/10/11 have landed; coordinate with the
   proposed L-20 to L-25 slice if it starts first (both edit guard templates); test speed
   (D4/D5) and the engine rewrite (decision 3) come after this simplification.

## 13. Review closure record (2026-12-23)

Three report-only reviewers ran on `c857b7f..HEAD` (the four commits at handoff):
code-reviewer (verdict REQUEST CHANGES), security-auditor (PASS with conditions: 0 Critical /
0 High / 1 Medium / 4 Low), and comment-hunter (report from the previous session, ~94
flaggable comment lines, 4 MUST-KILL targets). Dispositions below; "commit A" is the
review-closure commit on this branch. Per the standing process, every later phase diff gets
its own code-reviewer + security-auditor + comment-hunter pass before committing.

### Addressed in commit A

| Finding | Disposition |
|---|---|
| CR-R2: AGENTS.md still said "jq optional" and omitted jq from the hook dependency list | AGENTS.md updated: jq required (ADR-008 D1), bash >= 5.2 (D3); the render engine keeps awk (ADR-003) |
| SA-M1 (MEDIUM): a present-but-broken or pre-1.6 jq (no `-j`) passed the presence-only init gate and then failed open SILENTLY at runtime | (a) `check-prerequisites.sh` now runs a functional probe (`printf '{"a":1}' \| jq -e -j '.a'`) and aborts naming the install commands; (b) `json_load` probes jq's environmental health on the failure path and emits the same one-warning-per-hook-run shape only when jq itself is broken — an unparseable payload with a working jq stays silent (decided L-1). Failing-first tests pin both |
| CR-O1 + SA-L3: `json_load`'s "keys must be valid shell identifiers" contract was documented but not enforced (scope/keys are interpolated into the jq program text) | `json_load` validates scope (`.` or dotted identifiers) and keys (identifiers) and returns 1 on violation; failing-first test (trailing-space scope, dotted key) |
| CR-O2 + SA-L2: a decoded NUL inside a value splits a NUL-separated record and misaligns subsequent value/PRESENT assignments; the comment's "fail-open either way" was inaccurate | record-count invariant (`1 + 2*keys`) returns 1 on any split; comment corrected; failing-first test (`\u0000` payload) |
| CR-O5: the trailing-CR strip is unconditional, so a value genuinely ending in `\r` loses it on binary-stdout platforms (fail-closed) | documented in the `json_load` doc block; conditioning the strip on detected CRLF deferred (machinery, fail-closed direction, no bypass) |
| CR-N1: the simulated-version regex allowed leading zeros ("08" → octal arithmetic error, gate sailed through with exit 0) | regex tightened to `^(0\|[1-9][0-9]*)$`; failing-first test |
| CR-N2: usage exit 2 documented but unpinned; single-argument semantics undocumented | pinned (exit 2 + usage message; a single argument pairs the simulated major with the host's real minor, now documented in the script header) |
| CR-N3: the structural pin counted matching lines, not occurrences | pin now counts regex occurrences |
| CR-N4: "one system_message warning" read as per-session; it is per hook run (fresh process per event) | reworded in `docs/runtime-environments.md`, ADR-008, CHANGELOG, and the manifest migrations note |
| CR-O3: the no-jq runtime test assumed jq's directory is separable from dirname's | the probe now asserts its own precondition (jq hidden AND dirname available) and fails loud on inseparable layouts |
| CH-1: bash-floor/empty-array comment in 4 copies | the lib.sh header keeps ONE canonical invariant rationale (plain array expansion safe under `set -u` on bash >= 4.4; floor enforced at init); the two guard-template site copies deleted; change-history phrasing dropped. The Validate-Subagent-Spawn copy goes with the Task 4.2 deletion |
| CH-2: `json_load` contract restated at 4 call sites | the two surviving guard call sites now carry a one-line pointer to the lib.sh doc block; the other two go with the Tasks 4.2/4.4 deletions |
| CH-3: "truncates at first line / jq-less fails open" echoed in >= 6 places | trimmed to short pointers at the two rule-design sites (Guard-Git-Commit M-10, Guard-Shell force-push); the canonical statement stays in the lib.sh doc block |
| SA-L4: security-checklist.md threat model still described the jq-optional/awk architecture | verified the GENERIC sources (`templates/references/security-checklist.md.template` + `defaults.json`) are already clean — only the dogfood `.vibe/` copy (rendered 2026-12-21) is stale; its refresh is human decision 8 scope (out of agent work), recorded here |

### Deferred with recorded reasons

| Finding | Reason |
|---|---|
| CR-R1 + SA-L1: the 0.6.0 release notes (CHANGELOG, ADR-008, manifest note) assert the 7→5 hook drop before the deletions land | resolved by landing Tasks 4.2/4.4 on this branch before merge (D6/D8 decisions stand, not re-opened). RELEASE GATE: do not tag 0.6.0 until Tasks 4.2/4.4 have landed |
| SA-M1c: jq version floor >= 1.7.1 (CVE-2023-50246) | HUMAN DECISION POINT, not agent scope: a 1.7.1 floor would block Debian 12 (jq 1.6). Recorded for the human; the functional probe catches pre-1.6 jq meanwhile |
| SA-M1d: runtime `BASH_VERSINFO` floor warning in `json_load` | not testable on this host (no sub-5.2 bash available); the init gate covers the supported path. Open item |
| SA-INFO1 optional: strip ALL trailing CRs | the single-strip is verified load-bearing and not weakening (auditor INFO); changing it alters the verified parity. Open optional |
| CR-O4: MSYS `command -v` treating empty .exe stubs as executable (test sensitivity) | host-verified green; MSYS-version-sensitive; recorded, no change |
| CH-4: `json_load`'s `__prog` string-concatenation shape forces its long doc block (MUST-KILL refactor) | behavior-adjacent refactor of the most subtly verified code on the branch (CR-strip parity measured; the M-10 weakening was caught by the suite in Task 2.2); needs its own red-green cycle; doc-block length is driven by the ADR-006 D4 measured-behavior documentation convention. Open follow-up. Precedent: the audit doc records the same rejection for drive-by refactors of multi-round-verified code |

### Red-green evidence (commit A)

Failing-first: the suite ran red on exactly the new pins before implementation (127 passed /
7 failed; two of the seven were probe bugs in the new tests themselves — a pwsh `Get-Command
jq` that fails when the suite is not launched from Git Bash, and a pipeline that ran
`json_load` in a subshell so its `JSON_*` assignments never propagated — both fixed and
re-verified red with standalone probes against the pre-fix code). Green after implementation:
see the commit message. Both reviewers were report-only with no shell: they read the full
diff and HEAD files but did not re-run the suite; plan-recorded results were taken as
recorded, and the main session re-runs the suite on every phase.

### Round 2 — reviewers on the commit-A diff (2026-12-23)

code-reviewer: APPROVE (2 Optional, 3 Nits). security-auditor: PASS with 1 LOW + 1 INFO.
comment-hunter: NOT clean (round-attribution narration re-introduced in the new test
comments, two duplicated in-function comments in lib.sh). All addressed in commit A before
committing:

| Finding | Disposition |
|---|---|
| SA LOW: the warning-suppression gate treated any non-empty first record as "jq worked", so a stdout-noisy broken jq still failed open silently | condition changed to skip the probe only for the demonstrated scope flag `"0"` (`!= 0` instead of `-z`); failing-first test with a stdout-noisy stub (passes the init gate by design, breaks at runtime) |
| CR Optional: both probes asserted exit status only — a no-op jq (exit 0, no output) passed gate and runtime probe | both probes now assert the probe OUTPUT (`== 1`); failing-first pins: no-op stub aborts the gate and warns at runtime (verified `jq -j` emits exactly one byte `1`, no CR, on Windows) |
| CR Optional: the narrowed old-style pin regex let a future `jq -e` extraction without `-j` evade all pins | added a `jq -e\b` occurrence-count pin (only the probe literal may match) |
| CR Nit: identifier validation ran before the jq presence gate, so an invalid key on a jq-less machine returned 1 silently against the doc's unconditional warning wording | validation moved after the presence gate (no current call site passes invalid keys — pinned) |
| CR Nit: the broken-jq probe's false.exe copy had no precondition assert | loud precondition added, mirroring the no-jq probe |
| CR Nit: false.exe may fail via a missing msys-2.0.dll on some Windows versions | failure-mode comment added; verified clean on this host |
| SA INFO: probes use fixed public inputs, satisfiable by a malicious stub | ADR-008 D1 now records that the probes target accidental breakage, not adversarial PATH control (out of the ADR-006 D4 threat model) |
| CH: round-attribution narration re-introduced in the five new test comments | rewritten to durable references (plan section 13 finding IDs); mechanism and pre-fix evidence kept per the test-file convention |
| CH: two in-function lib.sh comments duplicated the doc block | deleted |
| CH: lib.sh header narrated the awk-fallback deletion | sentence dropped (ADR-008 records it) |
| CH: attribution phrases in the no-jq precondition comment and the structural-pin comment | trimmed |
| CH (rejected with reason): wholesale deletion of the new tests' failing-first narration | the test-file convention carries finding references and pre-fix evidence inline (existing instances at the D3/D1 gate tests, L-7, L-1 etc. were kept through prior comment-hunter rounds); the ephemeral round attribution was removed, the durable references kept |
| Green-run catches: (a) the rewritten D1 gate control ran inside the restricted-PATH block, so its bash-side `command -v jq` found nothing (133 passed / 1 failed); (b) the no-op gate phase relied on pwsh resolving `true.exe`/`chmod`, which the launch environment may not list (134 passed / 1 failed) | (a) control moved outside the restricted-PATH block; (b) no-op phase rewritten as a bash probe outside the restricted block with a script stub (extensionless shebang scripts verified executable on Git Bash) that prepends PATH so the stub genuinely executes — pre-fix sail-through re-verified standalone; suite re-run green |

Re-verification on the final commit-A diff (all three reviewers, follow-up rounds):
code-reviewer APPROVE (no remaining findings; every round-2 fix traced branch by branch),
security-auditor APPROVE (0 Critical/High/Medium/Low/Info remaining; the round-1 LOW and
INFO verified closed), comment-hunter APPROVE with 3 phrase-level trims (residual
round-attribution phrases in the round-2 delta's own new comments) plus one rewrap nit —
applied; the persona noted no re-run was needed for the mechanical fix. Final evidence:
repo suite 135 passed / 0 failed (129 at handoff + 6 new tests), fresh-render guard suite
24/0, manifest regenerated, standalone probes re-verified every new behavior including the
decided silent paths.

### Round 3 — reviewers on the Phase-4 diff (Tasks 4.2/4.3/4.4, 2026-12-23)

code-reviewer: REQUEST CHANGES (1 required, 3 optional, 1 nit). security-auditor: APPROVE
(4 LOW, 2 INFO). comment-hunter: NOT CLEAN (14 findings, 0 MUST KILL). All addressed
before committing:

| Finding | Disposition |
|---|---|
| CR required: the re-pointed garbage-wrap pin wrapped an allow-listed command (`git status`), so a lenient-parser regression would stay green — the pin was vacuous | payload now wraps a deny-worthy command; the comment states the discriminating power explicitly (strict jq fails open silent = green; a lenient brace-matching parser denies = red) |
| CR optional / CH stale: SKILL.md interview Q11 still referenced "the spawn validator" | clause deleted (no hook consumes PERSONA_NAMES; hooks use TEST_PERSONA) |
| CR optional: README.md layout comment said "guard/notice/fast-check" | updated to the 4 surviving hook scripts |
| CR optional: "writes 138 files" / "~138 per-file spawns" counts drifted (render now writes 136) | README updated to 136; render-templates.sh comments made count-agnostic (measurement kept as "measured at 138 files") |
| CR nit / SA LOW-3 / CH stale: SKILL.md "enum/integer shaped" — the integer class died with SPAWN_MIN_MESSAGE_LENGTH | reworded to "enum/number shaped" |
| SA LOW-1: the 40-char spawn floor is now prose-only (enforcement loss, accepted decision 5) | accepted; note appended to section 12 decision 5 so a future auditor does not re-litigate it as an accidental gap |
| SA LOW-2: ADR-005 still described the removed integer class and three validated names | addendum appended to ADR-005 (append-only per the historical-doc rule; the D1/D4 bullets keep their pre-Phase-4 text, the addendum is the current truth) |
| SA LOW-4: native rejection of empty/non-string config_name is schema-claimed, not runtime-probed | accepted without a probe, recorded in the Task 4.2 implementation record (worst case = generic spawn, which the old hook also allowed; a probe would require neutralizing the live dogfood hook — out of agent scope per human decision 2026-12-23) |
| SA INFO-1: the empty-stdin fail-open instance pin was lost with the spawn tests | restored as an assertion inside the re-pointed guard-shell malformed-payload test (same json_load return-1 path) |
| SA INFO-2: dogfood `.vibe/` staleness | no action — human decision 2026-12-23 (refresh is human-initiated) |
| CH (a): "Re-pointed from the deleted spawn hook (Phase 4, D6)" narration in the two re-pointed test comments | lines deleted; comments rewritten to behavior (contract + discriminating power); the re-point origin stays recorded here and in the Task 4.2 record |
| CH (a): the spawn-contract paragraph sat under the Enforcement heading while stating it is not hook-enforced | reworded to behavior and moved to the Decision rule section of delegation-workflow.md.template (canonical rule + rationale site) |
| CH (b): rule + rationale duplicated at docs/personas.md, docs/how-vibe-stack-works.md, docs/usage-examples.md | trimmed to rule + pointer; the full rationale lives only at the canonical site (delegation-workflow.md.template) |
| CH (d) stale leftovers: ai-assistant-system.md "(enforced by hook)"; template-spec.md class list still listing `integer`; how-vibe-stack-works.md "6 hook scripts"; AGENTS.md "templates/ (28 files)"; usage-examples.md "written: 138" / "49 placeholders" | all fixed; the usage-examples numbers re-measured (DryRun lists 48 placeholders; full render writes 136 files; templates/ now 26 files) |
| CH base-state problems (3, pre-existing at base, not caused by this diff): measurement-history lines in test comments, the L-8 "previously" comment, usage-examples suite-count drift | deferred — out of this diff's scope; the measured-evidence lines are kept per the test-file convention (pre-fix evidence inline, established in rounds 1-2) |
| Observed pre-existing drift: AGENTS.md layout says "docs/ (27 files)", actual 35 | deferred — informational count, predates this diff; the guard tests enforce paths, not counts |

Post-fix verification: templates.tests.ps1 120/0, skills.tests.ps1 4/0 (single-file runs),
then the full suite and fresh-render guard suite re-run on the final tree (results in the
commit message).

### Round 4 — reviewers on the Phase-5 diff (Task 5.1 + finalize, 2026-12-23)

code-reviewer: APPROVE (2 Optional, 2 Nits). security-auditor: APPROVE (1 LOW, 2 INFO).
comment-hunter: NOT CLEAN (5 findings + 2 minor, docs-only prose hygiene). All addressed
before committing:

| Finding | Disposition |
|---|---|
| CR Optional: "identical method" claim vs the Task 3.2 record (which also interleaved A/B sides and deny-checked) | deny-payload spot-check added (exactly one deny); claim scoped to "same timing primitives" with the interleaving difference stated |
| CR Optional: hook-count row could confuse a spot-checker opening the stale dogfood `.vibe/hooks.toml` (still 7) | clarifying clause added (stale per human decision 2026-12-23) |
| CR Nit: header "195.7 → 126 ms" compresses provenance (195.7 is pre-Task-3.1, not branch-base) | "pre-Task-3.1" qualifier added |
| SA LOW: "identical method"/"controlled comparison" overstates drift control (single-side cross-session vs the reference's interleaved A/B) | reworded in all locations: same timing primitives, drift control NOT replicated, the drift-controlled comparison attributed to the Task 3.2 record (195.7 → 131.2 ms); 126 vs 131.2 ms on byte-identical code recorded as cross-session drift |
| SA INFO: blanket "all timings median of 5" vs single-run before-cells | intro scoped to after-column; before-cells annotated "(single run)" / "(single contaminated run)" / "(single prior solo record)" |
| SA INFO: Checkpoint 2 lacked the Debian-blocked annotation the other checkpoints carry | annotation added |
| SA pre-existing observation: the Task 4.1 verification record (commit 62f6cbe, not in this diff) contained a Windows user path and session ID | RESOLVED 2026-12-23 (user request): scrubbed from the working tree and the local branch history (range-limited filter-branch; merge base with main preserved); commit hashes changed and all in-doc references updated — see the header history note |
| CH: Revision-3 history narration in the status header | sentence deleted (decisions live at their canonical site, section 12); header keeps current status + provenance |
| CH: suite-grew + jq-cost rationale told 3x (metrics Honest notes, Task 5.1 record, Checkpoint 5) | plan passages trimmed to headline numbers + pointer; canonical site = metrics record Honest notes |
| CH: limiter decomposition told 3x; ~44 vs ~50 ms script-work residual could read as contradictory across the two records | decomposition kept once (metrics Method bullet) with an explicit cross-reference explaining the residual as cross-session drift; plan record drops to a pointer; Honest notes 3 reduced to one line |
| CH: "~300 ms not comparable" caveat told 4x | Honest notes 4 deleted (intro caveat + table cell carry it) |
| CH: Checkpoint 5 factual error — "the engine is 905 lines of awk and untouched by this plan" | fixed: "`render-templates.sh`, 905 lines of bash with embedded awk, stays out of scope"; "untouched" dropped (the branch delta is 906 → 905) |
| CH minor: header median-of-5 clause blanket; Checkpoint 3 vs header 131.2/126 ms reader confusion | header clause scoped to after-column; Checkpoint 3 pointer to the Phase-5 re-measurement added |
