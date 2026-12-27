# bash-project-surface audit — findings, evidence, verdict

> **Audit record** — read-only audit of `feat/bash-project-surface` executed 2026-12-21
> (Windows + Git Bash). Scope: `git diff dev...HEAD`, merge-base `50603bb`, HEAD `6609ef2`
> (22 commits, 34 files; the branch had moved +3 commits since the audit was drafted —
> perf commits `6ba1082`, `0fbd7ee`, `6609ef2` — re-scoped to current HEAD).
> Verdict: **REQUEST CHANGES**. Fix prompt: [bash-project-surface-audit-fix-prompt.md](../plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md).

Baseline reproduced by the auditor: `pwsh -NoProfile -File test/run-tests.ps1` → exit 0,
34 passed / 0 failed; real render into a temp dir → exit 0, 138 files, 1.9s; rendered
`bash test/vibe-config.tests.sh` → exit 0, 15 passed / 0 failed.

Method: three read-only audit lanes (render engine / hooks+lib.sh security / tests+manifest+docs)
plus independent re-verification of every high finding by the main session. Evidence labels:
**measured** = executed with command + output + exit code; **inferred** = code reading only.
Environment: bash 5.3.20, gawk 5.4.2, **jq absent** (default Git for Windows state),
`core.autocrlf=true`. Ubuntu/WSL/mawk not executed.

Finding IDs are stable; the fix prompt references them. "Pre-existing" means the pattern
already existed at merge-base `50603bb` and was carried through the branch's rewrites.

## High

### H-1 — Arbitrary code injection via rendered placeholder values (measured, pattern pre-existing)

- **Files:** `templates/hooks/Guard-Git-Commit.sh.template:30` (also
  `Validate-Subagent-Spawn.sh.template:30`, `Guard-Shell-Command.sh.template:32`,
  `Run-Fast-Checks.sh.template:17`, `Run-Tests-After-Test-Engineer.sh.template:17`);
  substitution engine `skills/vibe-stack-init/scripts/render-templates.sh`.
- **Finding:** placeholder values are substituted raw into single-quoted shell assignments,
  herestrings and `[[ ]]` contexts — no escaping or validation. `DEFAULT_BRANCH` is
  auto-detected from `git branch --show-current` during init, and git refnames may contain
  `' $ ( ) ;` (verified: `git check-ref-format` accepts them).
- **Evidence (reproduced by auditor):** values.json with
  `"DEFAULT_BRANCH": "main'; touch /tmp/l2-1-pwned; #"` → render exit 0; injected line at
  rendered `Guard-Git-Commit.sh:25` (`defaultBranch='main'; touch /tmp/l2-1-pwned; #'`);
  `bash -n` passes; executing the hook with a benign payload created the marker file.
- **Blast radius:** any project initialized from attacker-influenced repo content; injected
  code runs with user privileges on every pre_tool hook invocation.
- **Fix direction:** per-placeholder validation at render time (refname format +
  metacharacter rejection for `DEFAULT_BRANCH`; integer checks for numeric values) and/or
  escaping on substitution. Design choice (reject vs escape for free-text values) is a
  human decision — prototype and recommend.

### H-2 — `\uXXXX` mangling in the awk JSON fallback bypasses deny matrices when jq is absent (measured, acknowledged-but-unfixed in plan §8)

- **File:** `stack/hooks/lib.sh:61` (`else out = out e` in `json_get_str` awk fallback).
- **Finding:** unknown escapes are appended literally (`\u002d` → `u002d`), so the hook
  inspects a different command string than the one Vibe JSON-decodes and executes.
- **Evidence (reproduced by auditor):** jq absent (`command -v jq` rc=1);
  `echo '{"tool_input":{"command":"git push \u002d\u002dforce origin main"}}' | bash …/Guard-Shell-Command.sh`
  → exit 0, empty stdout (ALLOW); pwsh `ConvertFrom-Json` decodes the same payload to
  `git push --force origin main`.
- **Blast radius:** all JSON-parsing guard hooks on every jq-less machine — the default
  Git for Windows / default distro install. Silent bypass of every deny rule.
- **Fix direction:** decode `\uXXXX` in the awk fallback (a `hexval` helper already exists
  in the engine's `jsonlib.awk` to adapt); at minimum document the bypass in lib.sh and
  `docs/runtime-environments.md`.

### H-3 — Manifest sha256 entries hash CRLF working-tree bytes, not LF git blobs (measured, pre-existing at 50603bb, perpetuated by branch manifest regen 3df7db9)

- **Files:** `stack/manifest.json` files[]; `test/manifest.tests.ps1:27-35`;
  `test/regenerate-manifest.ps1`.
- **Finding:** 106/110 manifest entries match this machine's CRLF working-tree bytes, not
  the LF blob content. Hash verification is machine-dependent.
- **Evidence (reproduced by auditor):** `stack/skills/architect/SKILL.md` — blob (LF)
  sha256 `a4506e20…` ≠ manifest `b1185c97…` = CRLF worktree hash;
  `git ls-files --eol` → `i/lf w/crlf attr/`; `core.autocrlf=true` (system); same mismatch
  already present in `git show 50603bb:stack/manifest.json`.
- **Blast radius:** the pwsh suite and update hash-checks fail on any LF checkout
  (Linux/macOS/Windows autocrlf=false) — contradicting the branch-rewritten
  `docs/runtime-environments.md` cross-platform claims.
- **Fix direction:** pin endings repo-wide (`.gitattributes`), `git add --renormalize`,
  regenerate the manifest from LF bytes (or hash blob content). Shares its root cause
  with H-4 and L-4 — fix the class once.

### H-4 — Silent `\r\r\n` corruption of non-`.sh` rendered targets from CRLF templates on binary-reading awks (measured via simulation; mechanism pre-existing, carried into rewritten `render_one`)

- **File:** `skills/vibe-stack-init/scripts/render-templates.sh:300-311` (`render_one`
  output loop: `out = out line` keeps the trailing `\r`; separator adds `crlf ? "\r\n"`).
- **Finding:** on awks that read files in binary mode (Linux/WSL/macOS), a CRLF template
  renders non-`.sh` targets (`.md`, `.toml`, `hooks.toml`) with `\r\r\n` on every line,
  exit 0, silent. `.sh` targets are safe (`gsub(/\r/,"")` at :301). Latent on Git Bash
  (MSYS text-mode reads strip `\r`).
- **Evidence:** lane measured via `awk -v BINMODE=1` wrapper simulation (`od -c` shows
  `\r \r \n`); auditor verified the code mechanism and that the same `crlf` logic exists
  at base (dev lines 310-319). Reachable because `.gitattributes` covers only `*.sh`,
  not `*.template` (see L-4).
- **Blast radius:** rendered docs/TOML corruption on supported Linux targets; silent.
- **Fix direction:** build output from the `\r`-stripped line (`chk`) and emit one
  separator per line; or normalize all render output to LF.

## Medium

### M-1 — Deny matrices bypassable via git global options and shell semantics (measured, pre-existing on dev)

- **Files:** `templates/hooks/Guard-Shell-Command.sh.template:22-27`,
  `templates/hooks/Guard-Git-Commit.sh.template:33`.
- **Evidence (reproduced by auditor):** `git -C sub push origin main`,
  `git --git-dir=x push origin main` → empty stdout (ALLOW) while plain form denies; lane
  also measured `git push --''force`, `f=--force; git push $f`, `rm -rf $HOME` (vs denied
  `rm -rf ~`). Case/whitespace/tab variants ARE denied. Same regex shape exists on dev.
- **Fix direction:** deny `git -C`/`-c`/`--git-dir` forms; strip `''`/`""` concatenations
  before matching; document in `runtime-environments.md` + template headers that the
  matrix is defense-in-depth, not a security boundary. Add bypass samples to
  `references/defaults.json` deny lists.

### M-2 — git `core.quotePath` quoting defeats staged-file patterns (measured)

- **File:** `templates/hooks/Guard-Git-Commit.sh.template:84`.
- **Evidence (reproduced by auditor):** scratch repo with only `dáta.log` staged →
  `git diff --cached --name-only` outputs `"d\303\241ta.log"`; hook → exit 0, empty
  stdout (ALLOW); control `normal.log` → deny. The trailing `"` defeats `$` anchors.
- **Fix direction:** `git -c core.quotePath=false diff --cached --name-only` or `-z` with
  `read -d ''`.

### M-3 — Signal traps don't exit (measured by lane)

- **Files:** `render-templates.sh:121`, `analyze-agents-md.sh:51`
  (`trap 'rm -rf "$work"' EXIT HUP INT TERM`).
- **Evidence:** self-signal demo — handler runs, script continues after TERM, exit 0.
  Ctrl-C during the tar write can delete staging mid-pipe → partial project write +
  re-init guard blocks retry without `-Force`.
- **Fix direction:** `trap 'rm -rf "$work"; exit 130' INT` (143 TERM, 129 HUP); keep EXIT
  trap for normal paths.

### M-4 — mawk unverified on a supported target; in-script comment overstates verification (measured contradiction; risk inferred)

- **Files:** `render-templates.sh:125-128` (comment claims mawk smoke test), `:287`
  (`split("", arr)` array-clear), all repeated `awk -f` call sites; plan header
  `docs/plans/bash-project-surface/bash-modernization-followup/plan.md:10-12` says the test is NOT done.
- **Risk (inferred):** repeated `-f` concatenation semantics and `split("")` clearing on
  Ubuntu's mawk 1.3.4; under the new batching (6ba1082) one leaked per-job state corrupts
  many files instead of one.
- **Fix direction:** run the planned Ubuntu/WSL smoke test, or adopt the plan's own
  sidestep (runtime `cat` concatenation + single `-f`; explicit `delete` loops). Fix the
  overstated comment either way. Cannot be verified on a Windows-only host — record as
  residual risk if deferred.

### M-5 — Stale install instructions in branch-rewritten doc (measured)

- **File:** `docs/runtime-environments.md:48-49` prescribes
  `~/.vibe/skills/vibe-stack-init` + `/vibe-stack-init`, contradicting `README.md:89-91`
  (user-level plugin install) and the plugin model this repo now ships.
- **Fix direction:** rewrite to plugin install + `/vibe-stack:vibe-stack-init`.

### M-6 — `json_escape` emits invalid JSON for C0 control chars (measured by lane)

- **File:** `stack/hooks/lib.sh:20-27` (only `\n \r \t` escaped).
- **Evidence:** `emit_deny` with a `\x01` byte → strict JSON parsers reject the output →
  Vibe fails open → the guard action is lost. Reachable via staged filenames embedded in
  deny reasons (directly on Linux, where control-byte filenames are legal).
- **Fix direction:** escape all C0 controls as `\u00XX`.

### M-7 — Find-Bash `Get-Command` shortcut can resolve WSL's System32 bash.exe (existence measured; capture inferred)

- **File:** `test/templates.tests.ps1:37-55`.
- **Evidence:** `Test-Path C:\Windows\System32\bash.exe` → True on this machine; Git bash
  wins here only because of PATH order. On WSL machines with different PATH order, engine
  invocations would run inside WSL where `C:\` paths are invalid.
- **Fix direction:** try curated Git candidates first; reject `*\System32\*` results.

### M-8 — Engine `jsonlib.awk` `hexval` maps hex letters b-f/B-F to 10, rendering wrong chars for `\uXXXX` escapes (measured, discovered during slice 2; pre-existing)

- **File:** `skills/vibe-stack-init/scripts/render-templates.sh:130-140` (`hexval` in the
  embedded `jsonlib.awk`), consumed by `unescape()` at :158.
- **Finding:** awk string arithmetic (`"d" - "a"`) coerces non-numeric strings to 0, so
  `c - "a" + 10` always yields 10: every hex letter b-f/B-F maps to 10 (`a`/`A` → 10 is
  accidentally correct). Render-time `\uXXXX` decoding emits the wrong char for escapes
  whose hex digits include b-f (e.g. `\u002d` → `*` instead of `-`, `\u000d` → LF instead
  of CR). The < 0x80 decode-vs-literal branch decision is unaffected (verified
  exhaustively: 0/65536 branch mismatches — only the emitted char value is wrong).
- **Evidence (measured):** `hexval("002d")` = 42 (expect 45), `hexval("00e9")` = 169
  (expect 233), `hexval("0041")` = 65 (correct, digits only); brute force over all 65536
  four-hex-digit inputs: 50895 value mismatches, exactly the escapes containing a b-f
  digit, 0 branch mismatches. Discovered when slice 2 adapted this helper for
  `stack/hooks/lib.sh` (which uses an index-based `hexval` instead).
- **Blast radius:** any defaults.json/values.json string value containing a `\uXXXX`
  escape with b-f hex digits renders with a wrong character, silently, exit 0.
- **Fix direction:** index-based `hexval` (as in `stack/hooks/lib.sh` after slice 2);
  regression test with b-f-digit escape vectors through the engine.

### M-9 — Guard-Shell force-push rule's `.*` crosses command separators, over-denying legitimate compounds (measured; discovered in the slice-4 review round, promoted by human direction 2026-12-21)

- **File:** `templates/hooks/Guard-Shell-Command.sh.template` (force-push rule, prepended
  line since slice 4; pre-existing shape carried from the original heredoc rule).
- **Finding:** the pattern `git…push\>.*(--force|(^|[[:space:]])-f\>)` lets `.*` span
  `;`/`&&`/`|` separators, so a benign compound whose later segment merely mentions
  `--force` is denied as a force push. Guard-Git-Commit's push rule uses `[^|;&]*` and
  does not have this issue.
- **Evidence (measured 2026-12-21, HEAD `3bc8e4c`, fresh render):** payload
  `git push origin feature-x && echo --force` → DENY ("force push is not allowed");
  `git push origin feature-x; echo --force` → DENY; controls `git push origin feature-x
  && echo hello` → ALLOW, `git push --force origin main` → DENY, `git push origin
  feature-x` → ALLOW. (Inferred from bash `&&`/`;` semantics, not executed: the denied
  compounds run a plain feature-branch push plus an echo — no force push executes.)
- **Blast radius:** cooperating agents hit false denials on compound commands (the
  interrogator's own probe scripts were denied this way during the slice-4 review);
  fail-closed direction, so no security bypass — an availability/workflow defect.
- **Fix direction:** bound the gap between `push` and the force flag like
  Guard-Git-Commit's rule (`[^|;&]*` instead of `.*`); decide newline handling;
  keep ERE-only; regression tests: separator-compounds mentioning --force must ALLOW,
  real force pushes (incl. slice-4 global-option forms) must still DENY. Scheduled as
  slice 10.

### M-10 — bare `git push` without refspec bypasses the push-to-default-branch rule (measured; discovered in the slice-4 review round, promoted by human direction 2026-12-21)

- **File:** `templates/hooks/Guard-Git-Commit.sh.template` (push-to-default-branch pattern).
- **Finding:** the pattern requires `\<defaultBranch\>` after `push`, so a refspec-less
  `git push` (optionally with just a remote) matches nothing. On the default branch with
  an upstream configured, bare `git push` pushes to the default branch — the exact
  operation the rule exists to deny.
- **Evidence (measured 2026-12-21, HEAD `3bc8e4c`, fresh render):** payload `git push`
  → ALLOW (also with trailing space); controls `git push origin main` → DENY,
  `git push origin feature-x` → ALLOW. `git push --force` is caught by Guard-Shell's
  force rule (DENY), but a plain bare push is invisible to both hooks.
- **Blast radius:** policy bypass of the merge policy on the default branch; requires
  the session cwd to be on the default branch with an upstream — a realistic agent
  situation, not a contrived one.
- **Fix direction:** deny refspec-less push forms; scope decision (bare `git push` only
  vs. also `git push <remote>` with no refspec) is a product decision for the slice —
  flag to the human. Add deny samples + rendered/repo tests. Scheduled as slice 10.

### M-11 — rm root-delete pattern misses multi-char dot targets (`./`, `..` forms) (measured; discovered in the slice-4 review round, promoted by human direction 2026-12-21)

- **File:** `templates/hooks/Guard-Shell-Command.sh.template` (rm rule target
  alternation `(\.|\*|/|~|--no-preserve-root)[[:space:]]*$`).
- **Finding:** the target group matches a single trailing character class, so
  multi-char dot targets slip through: `rm -rf ./`, `rm -rf ./*`, `rm -rf ./.git`,
  `rm -rf ..` and `rm -rf ../` all ALLOW while `rm -rf .`, `rm -rf /` and `rm -rf ~`
  DENY. `rm -rf ./.git` destroys the repository's history; `rm -rf ..` deletes the
  parent directory.
- **Evidence (measured 2026-12-21, HEAD `3bc8e4c`, fresh render):** `rm -rf ./` → ALLOW,
  `rm -rf ./*` → ALLOW, `rm -rf ./.git` → ALLOW, `rm -rf ..` → ALLOW, `rm -rf ../` →
  ALLOW, `rm -rf ../..` → ALLOW; controls `rm -rf .` → DENY, `rm -rf /` → DENY,
  `rm -rf ~` → DENY. Mechanism: after the flag group the remaining text cannot satisfy
  the single-char target alternation plus `$`.
- **Blast radius:** bypass of the working-tree-root delete rule — the most destructive
  command class the matrix guards — extended to the parent directory.
- **Fix direction:** extend the target alternation to deny bare `..` and all
  `./`-/`../`-prefixed targets (adding only `\./`/`\.\./` alternatives would still miss
  `./*`, `./.git` and bare `..`, since the group is followed by `[[:space:]]*$`);
  regression tests for the measured vectors plus the existing controls. Scheduled as
  slice 10.

## Low

| ID | File:line | Finding | Fix direction |
|---|---|---|---|
| L-1 | `Validate-Subagent-Spawn.sh.template:23-27,46` | Fails **closed** on malformed/empty payload (deny JSON) — contradicts the fail-open contract in spirit; empty `config_name` skips the allowlist | Distinguish unparseable payload (exit 0 silent) from parsed-but-invalid (deny) |
| L-2 | `stack/hooks/lib.sh:35-40` | `json_get_str` reads the first key occurrence anywhere in the payload, not `tool_input.<key>` | Scope extraction to `tool_input` (jq: `.tool_input[$k]?`) |
| L-3 | `Guard-Shell-Command.sh.template:43-46` | Custom `FORBIDDEN_COMMAND_RULES` line without a TAB silently no-ops (pattern matches, reason empty) | Validate rule lines at render/init; abort or warn |
| L-4 | `.gitattributes:1` | Only `*.sh text eol=lf` pinned; `*.sh.template`, `*.toml.template`, `stack/**/*.md` unpinned (`attr/` empty) | Extend pin; shares root cause with H-3/H-4 |
| L-5 | `CHANGELOG.md:7-30` | "## Unreleased" contains `### 0.5.1` and `### 0.5.0` headings while plugin.json/manifest declare 0.5.1; no git tags exist | Move entries under released headings or tag releases |
| L-6 | `docs/runtime-environments.md:85-86` | Stale hook-writing rules: doc says `dirname "$0"` sourcing and `grep -Ei` matching; actual code uses `${BASH_SOURCE[0]}` and `[[ =~ ]]` | Update the doc |
| L-7 | `templates/tests/vibe-config.tests.sh.template:174-193` | Vacuous-pass sample assertions: empty rendered sample list gives 0==0 → silent pass | Assert sample count > 0 before comparing |
| L-8 | `test/*.ps1` | Coverage gaps: no vibe-stack-update behavioral tests; 4 hooks (Review-Verdict-Notice, Run-Fast-Checks, Run-Tests-After-Test-Engineer, Session-Context) get only `bash -n`; **no LF/CRLF assertion anywhere**; default-branch render's guard suite never executed; regenerate-manifest.ps1 untested | Add the missing tests (see fix prompt slice 6) |
| L-9 | `render-templates.sh:187-199,360` | "JSON inputs are parsed strictly" (header) overstated: invalid escapes in *unreferenced* values never validated; raw control chars inside strings silently truncate values via TSV transport | Validate escapes/control chars in `parse_string_raw` |
| L-10 | `analyze-agents-md.sh:47` | `json_esc` escapes only `\` and `"` — raw tab/CR bytes emitted in JSON strings (pre-existing) | Escape `\t \r \n` |
| L-11 | `analyze-agents-md.sh:74` | `b=$(git … \|\| git …)` aborts under `set -e` with no JSON if both git commands fail (corrupt HEAD edge) | Append `\|\| true` |
| L-12 | `render-templates.sh:505-513` | copy-tree semantics changed vs base: `cp -r` preserves empty dirs (absent from manifest/`written` count) and dereferences symlinks; no current effect (no empty dirs/symlinks in stack/) | Document semantics or expand per-file as base did |
| L-13 | `render-templates.sh:405-406` | hashjoin fixed-width `substr` parse of sha256sum output breaks on escaped-filename form (leading `\`) | Use `sha256sum --zero` + `RS='\0'`, or reject such paths |
| L-14 | `stack/hooks/lib.sh:15` + array iterations | `set -u` + `"${arr[@]}"` on empty arrays errors on bash ≤ 4.3 → hook exits 1 → fail-open (inferred; out-of-scope targets per ADR-002) | `${arr[@]+...}` idiom or document bash ≥ 4.4 |
| L-15 | `stack/hooks/Session-Context.sh:10-25` | Outside a git repo, emits "branch: \n(clean working tree)" — git errors swallowed, reported as clean | Distinguish "not a repo" from "clean tree" |
| L-16 | `docs/plans/test-suite-performance/plan.md` §4.1 | Plan section prescribes a pure-bash BASH_REMATCH rewrite that its own header records as deviated from (renderer stays in awk, batched) | Amend §4.1 inline |

## Judged acceptable (no action)

- `skills/vibe-stack-update/SKILL.md:39` `sh .vibe/hooks/...` — historical/conditional
  description of 0.4.x projects, not an invocation instruction.
- `docs/adr/ADR-001…:29`, `CHANGELOG.md:67` `sh` references — historical record; plans
  forbid rewriting history.
- `TEST_COMMAND`/`FAST_CHECK_COMMAND` repo-file detection (`Run-Fast-Checks.sh.template:17-24`)
  — documented trust tradeoff; worth recording in ADR-002 "Accepted trades".

## Coverage matrix (ADR-002 D1–D5 + plan claims)

| Item | Status | Evidence |
|---|---|---|
| D1 shebang | verified | 13/13 repo + 8/8 rendered `#!/usr/bin/env bash` |
| D2 invocation strings | verified | 7/7 hooks.toml `bash .vibe/hooks/<Name>.sh`; stale-`sh` grep clean except acceptable historical refs |
| D3 modernization (C2/C3/S1–S4/M1–M3/L1–L3) | verified | all confirmed applied; zero pipe-to-while project-wide |
| D4 versioning | verified | plugin.json = manifest = 0.5.1; migration notes present (L-5 placement issue) |
| D5a LF endings | verified on Git Bash; **failed as cross-platform claim** | H-3, H-4 |
| D5b ERE-only regexes | verified | no `\b`/`grep -P`/`[[:<:]]` |
| D5c fail-open contract | verified with exceptions | L-1, M-6 |
| D5d jq-optional parsing | present; **bypass found** | H-2 |
| D5e pwsh repo tooling | verified | suite exit 0, 34/0 (reproduced) |
| C1 log.sh CRLF | verified fixed | CR census clean |
| C4 unbound `found` | verified resolved | no `found` remains; staged deny re-tested firing |
| Perf commits output-preserving | verified | 138/138 byte-identical base/mid/HEAD, tar + no-tar; 37.2s → 5.0s → 2.0s |
| "34 passed / 0 failed" | reproduced | auditor run: exit 0, 34/0 |
| Rendered guard tests | reproduced | auditor run: exit 0, 15/0 |
| Ubuntu/WSL/mawk run | not run | no Linux host; consistent with plans |

## Commands run by the auditor (main session)

`git rev-list --count dev..HEAD` (22) · `git diff --stat dev...HEAD` (34 files) ·
`bash -n` over all project-surface `.sh` (all OK) · shebang audit (13/13) · stale-`sh` grep ·
CRLF census over `*.sh`/`*.template`/`*.toml` (clean) ·
`pwsh -NoProfile -File test/run-tests.ps1` (exit 0, 34/0) · dry-run render (exit 0) ·
real render into `/tmp/vibe-stack-audit.EA7Et2/project` (exit 0, 138 files, 1.9s) ·
rendered `bash test/vibe-config.tests.sh` (exit 0, 15/0) · manifest hash check
(110 files, 0 mismatches on this CRLF machine — see H-3) · blob-vs-worktree-vs-manifest
sha256 comparison (H-3 evidence) · hook smoke payloads incl. adversarial bypasses
(H-1, H-2, M-1, M-2 reproductions) · `git ls-files --eol` · `git check-attr`.

## Re-verification status — 2026-12-21, HEAD `bdc470f` (branch `fix/bash-surface-audit-findings`)

> Slice references follow the fix prompt
> (`docs/plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md`). Baselines
> reproduced on this HEAD: repo suite exit 0, 34 passed / 0 failed; fresh render exit 0,
> 138 files; rendered guard suite exit 0, 15/0; jq absent; `core.autocrlf=true`;
> bash 5.3.20, gawk 5.4.2. Evidence labels as defined in the header above: **measured** =
> executed with command + output + exit code; **inferred** = code/doc reading only.

- **H-1: reproduced (measured, slice 0).** Render exit 0 with
  `DEFAULT_BRANCH="main'; touch /tmp/h1-repro-pwned; #"`; injected line at rendered
  `Guard-Git-Commit.sh:25` (`defaultBranch='main'; touch /tmp/h1-repro-pwned; #'`); `bash -n`
  passes; executing the hook with a benign payload created the marker file.
- **H-2: reproduced (measured, slice 0).** jq absent; `\u002d\u002dforce` payload → exit 0,
  empty stdout (ALLOW); plaintext `--force` control → DENY.
- **H-3: reproduced (measured, slice 0).** `git ls-files --eol` → `i/lf w/crlf attr/`;
  blob sha `a4506e20…` ≠ manifest `b1185c97…` = CRLF worktree hash; `core.autocrlf=true`.
- **H-4: reproduced (measured via gawk `BINMODE=1` simulation, slice 0).** CRLF template
  renders `alpha\r\r\n…` (od -c), exit 0, silent; text-mode control renders clean LF
  (latent on Git Bash, as audited).
- **M-1: reproduced (measured, slice 0).** `git -C sub push origin main`,
  `git --git-dir=x push origin main`, `git push --''force`, `f=--force; git push $f`,
  `rm -rf $HOME` all ALLOW; plaintext controls (`git push origin main`, `git push --force`,
  `rm -rf ~`) DENY.
- **M-2: reproduced (measured, slice 0).** Staged `dáta.log` listed as `"d\303\241ta.log"` →
  ALLOW; `normal.log` control → DENY.
- **M-3: reproduced (measured, slice 0).** Self-signal demo with the identical trap line
  continues after TERM, exit 0; trap lines confirmed at `render-templates.sh:121` and
  `analyze-agents-md.sh:51`.
- **M-4: reproduced (inferred, slice 0).** `render-templates.sh:125-128` comment claims the
  mawk smoke test ran; the plan header (`bash-modernization-followup/plan.md`) records it as
  "Not yet done" — contradiction confirmed. `split("")` array-clears and repeated `-f` sites
  present. Ubuntu/WSL execution not possible on this host (residual risk).
- **M-5: reproduced (inferred, slice 0).** `docs/runtime-environments.md:48-49` prescribes
  `~/.vibe/skills/vibe-stack-init` + `/vibe-stack-init`, contradicting the plugin model.
- **M-6: reproduced (measured, slice 0).** `emit_deny` with a 0x01 byte emits it raw;
  System.Text.Json strict parse rejects ("'0x01' is invalid within a JSON string").
- **M-7: reproduced (measured + inferred, slice 0).** `Test-Path C:\Windows\System32\bash.exe`
  → True; `Find-Bash` (`test/templates.tests.ps1:37-55`) tries `Get-Command bash` (PATH
  order) before the curated Git candidates.
- **L-1: reproduced (measured, slice 0).** Malformed and empty payloads → DENY (fail-closed,
  contradicting the fail-open contract); empty `config_name` with a long message → silent
  ALLOW (allowlist skipped); unknown-name and valid-spawn controls behave.
- **L-2: reproduced (measured, slice 0).** A top-level `"command"` key shadows
  `tool_input.command` → force-push payload ALLOWs; normal-payload control DENYs.
- **L-3: reproduced (measured, slice 0).** A TAB-less custom rule line silently no-ops
  (ALLOW) and stops the rule loop; the TAB+reason control DENYs.
- **L-4: reproduced (measured + inferred, slice 0).** `.gitattributes` pins only `*.sh`;
  working-tree `*.template` / `stack/**/*.md` are CRLF with `attr/` empty.
- **L-5: reproduced (inferred + measured, slice 0).** CHANGELOG "Unreleased" holds
  `### 0.5.1` / `### 0.5.0` headings while plugin.json/manifest declare 0.5.1; `git tag`
  is empty.
- **L-6: reproduced (inferred, slice 0).** Doc prescribes `dirname "$0"` sourcing and
  `grep -Ei` matching; the code uses `${BASH_SOURCE[0]}` and `[[ =~ ]]`.
- **L-7: reproduced (inferred, slice 0).** Sample assertions compare count-vs-count; an empty
  rendered sample list passes vacuously (0==0).
- **L-8: partially invalid (slice 0).** "Default-branch render's guard suite never executed"
  is stale — the master-branch guard-suite test existed at audit HEAD `6609ef2` (added in
  `50603bb`). Confirmed sub-claims: no vibe-stack-update behavioral tests (mentions are
  comments/structural only); Review-Verdict-Notice, Run-Fast-Checks,
  Run-Tests-After-Test-Engineer and Session-Context get only `bash -n`; no LF/CRLF assertion
  in any test; `regenerate-manifest.ps1` untested.
- **L-9: reproduced (measured, slice 0).** Invalid escape in an *unreferenced* value →
  render exit 0 (the header's "parsed strictly" is overstated); a raw newline inside a
  string value silently truncates via the TSV transport (rendered `defaultBranch='"mai'`).
- **L-10: reproduced (inferred, slice 0).** `json_esc` (`analyze-agents-md.sh:47`) escapes
  only `\` and `"`.
- **L-11: reproduced (inferred, slice 0).** `b=$(git … || git …)`
  (`analyze-agents-md.sh:74`) can abort under `set -e` with no JSON if both git commands
  fail (corrupt-HEAD edge).
- **L-12: reproduced (inferred + measured, slice 0).** copy-tree stages with one `cp -r` and
  expands via `find -type f`; no empty dirs or symlinks exist under `stack/` today
  (no current effect).
- **L-13: reproduced (inferred, slice 0).** `hashjoin.awk` parses sha256sum output with
  fixed-width `substr($0,1,64)` / `substr($0,67)`; the escaped-filename form (leading `\`)
  breaks the parse.
- **L-14: not re-verified by execution (inferred, slice 0).** bash 5.3 here cannot demo
  bash ≤4.3 empty-array `set -u` behavior; those targets are out of scope per ADR-002.
- **L-15: reproduced (measured, slice 0).** Outside a git repo, Session-Context emits
  "branch: \n(clean working tree)" — git errors swallowed, reported as clean.
- **L-16: reproduced (inferred, slice 0).** Plan §4.1 body still prescribes the pure-bash
  `BASH_REMATCH` rewrite while its own heading records the batched-awk deviation.

## Fix status — slice 1 (line-ending class H-3, H-4, L-4), 2026-12-21, branch fix/bash-surface-audit-findings

- **H-3: fixed-in-slice-1 (measured).** `.gitattributes` now pins canonical sources to
  `text=auto eol=lf` (ADR-004 D1); `regenerate-manifest.ps1` + `manifest.tests.ps1` hash
  LF-normalized bytes (D2). Verified: manifest sha256 == index blob sha256 for 110/110
  stack files (was 4/110 pre-fix); repo suite 36 passed / 0 failed exit 0; fresh temp
  render exit 0 + rendered guard suite 15/0; project-local guard suite 15/0.
  `git add --renormalize .` staged 0 content changes (all 320 blobs were already i/lf —
  measured); 167 canonical worktree files refreshed CRLF→LF via rm + `git checkout --`
  (`checkout-index -f`, `checkout -f --`, `restore --worktree` all skip stat-clean files on
  Git for Windows 2.56.1 — measured).
- **H-4: fixed-in-slice-1 (measured).** `render_one` output loop now appends the
  `\r`-stripped line (`chk`) plus one separator per line (ADR-004 D3). Red-green: the new
  regression test failed pre-fix (`alpha<CR><CR><LF>beta<CR><CR><LF>`) and passes post-fix;
  suite 36/0. The pre-fix manual BINMODE=1 repro showed `\r \r \n` via `od -c`; the post-fix
  manual re-run was denied by the live guard-shell hook (false positive: `cp` into a /tmp
  path containing `references/`) — the automated test encodes the same repro and is the
  post-fix evidence.
- **L-4: fixed-in-slice-1 (measured).** EOL pin extended beyond `*.sh` to `stack/**`,
  `templates/**`, `skills/**`, `docs/**`, `test/*.ps1` and named root files. Human-owned
  rendered files (`.vibe/` non-`.sh` files, `AGENTS.md`, `CONSTRAINTS.md`) deliberately
  unpinned and verified byte-identical (sha256 before/after); `test/vibe-config.tests.sh`
  keeps its existing `*.sh` pin. New test: no `w/crlf` under stack/+templates/ (was 135,
  now 0).

Residual risks / follow-ups from slice 1:
- Clones pulled before this fix must run the ADR-004 D4 refresh once; the no-`w/crlf` test
  fails loudly with the file list until then.
- Pre-fix copies outside this diff are a human follow-up (vibe-stack-update): the plugin
  install (`~/.vibe/plugins/vibe-stack`) carries the pre-fix `render_one` and pre-fix
  manifest hashes; this repo's `.vibe/manifest.json` carries pre-fix (CRLF-era) generic
  hashes (this repo's `.vibe/` has no engine copy).
- H-3 hashing choice settled by experiment (LF-normalized worktree bytes == git blob hash,
  110/110) and recorded in ADR-004.
- Hook false positive to review: guard-shell's protected-`references/` rule text-matches
  any `cp`/`rm`/`echo` command whose path string contains `references/`, including reads
  from `skills/vibe-stack-init/references/` and writes to /tmp or docs (reproduced twice in
  slice 1).

## Fix status — slice 2 (H-2), 2026-12-21, branch fix/bash-surface-audit-findings

- **H-2: fixed-in-slice-2 (measured).** `stack/hooks/lib.sh` `json_get_str` awk fallback now
  decodes `\uXXXX` for ASCII code points (< 0x80) via an index-based `hexval`; non-ASCII
  stays literal (portable awk cannot emit UTF-8 locale-independently) and invalid escapes
  stay undecoded, backslash dropped (fail open). Verified with jq absent: the
  `\u002d\u002dforce` payload now DENYs (was ALLOW, exit 0 empty stdout); 11 decode vectors
  pass (ASCII `\u002d\u002dforce`, `\u0041`, `\u003d`, uppercase `\u002D`, plain text, tab,
  quote, backslash, invalid `\u00zz`, truncated `\u00`, non-ASCII `\u00e9` literal).
  Regression coverage: new `deny_shell_raw_samples` key in
  `skills/vibe-stack-init/references/defaults.json` plus a raw-JSON-sample loop in
  `templates/tests/vibe-config.tests.sh.template` — plain-command samples cannot express
  wire escapes because `run_shell_samples` json_escapes them into literal backslashes
  (measured). Red: rendered guard suite 16 passed / 1 failed exit 1 and repo suite 35/1
  exit 1 pre-fix; green: repo suite 36/0 exit 0, fresh render exit 0 + rendered guard suite
  17/0 exit 0; project-local guard suite 15/0 exit 0 (pre-fix live `.vibe` copy — no
  slice-2 signal; the dogfood refresh is the known follow-up). Residuals: on jq-less
  machines non-ASCII `\uXXXX` still inspects literal while Vibe executes the decoded char
  (deny matrices are ASCII-pattern based; project-added non-ASCII rules re-open this);
  decode vectors measured on gawk 5.4.2 only — mawk (jq-less Ubuntu path) unverified here,
  extend the slice-7 mawk smoke test to `json_get_str`; further pre-existing residuals
  (NUL, key escapes, duplicate keys) tracked below.

## Findings discovered during slice 2 — triage status

- **Engine `jsonlib.awk` `hexval` bug: promoted to finding M-8** (human direction
  2026-12-21) — see the Medium section; fix scheduled as slice 9, before slice 3.

- **H-2-class residuals (pre-existing at base, proven at decoder level; reachability on the
  live Vibe wire unverified — Vibe runtime not runnable here):** (a) `\u0000` — gawk emits
  NUL, bash `$(...)` drops it, so the inspected string still diverges for that code point;
  (b) `\uXXXX` in key names — the raw needle search does not decode keys
  (`"\u0063ommand"` extracts empty → ALLOW); (c) duplicate `command` keys — the fallback
  takes the first, strict JSON last-wins. All three predate slice 2. Recommended: triage
  together with L-2 (`json_get_str` scoping, slice 6).

## Fix status — slice 9 (M-8, engine hexval), 2026-12-21, branch fix/bash-surface-audit-findings

- **M-8: fixed-in-slice-9 (measured).** `hexval` in the embedded `jsonlib.awk`
  (`skills/vibe-stack-init/scripts/render-templates.sh`) is now index-based
  (`index("0123456789abcdef", tolower(c))`), matching the lib.sh fix from slice 2.
  Exhaustive verification: all 65536 four-hex-digit inputs decode correctly in both
  cases (0 mismatches; invalid or truncated (<4 chars) inputs return -1, longer inputs
  read the first 4 — all live callers pass exactly 4). Regression test:
  'engine decodes \uXXXX escapes with b-f hex digits correctly (M-8)' in
  test/templates.tests.ps1 — vectors cover b-f digits, uppercase hex, the 0x7f/0x80
  decode/literal boundary, invalid hex and non-ASCII (literal passthrough), and
  \u000d -> CR (escaped control chars decode in render.awk after the TSV transport;
  raw control bytes in the JSON source are the L-9 class) — red pre-fix (repo suite
  36/1 exit 1; old engine renders wrong chars incl. LF-for-CR), green post-fix
  (repo suite 37/0 exit 0, fresh render exit 0 + rendered guard suite 17/0 exit 0,
  project-local 15/0 exit 0). The engine's strict invalid-escape-letter behavior
  (PARSE_ERROR) and the < 0x80 literal rule are unchanged. Residual: measured on
  gawk 5.4.2 only (mawk class tracked in slice 7 / M-4).

## Fix status — slice 3 (H-1, placeholder injection), 2026-12-21, branch fix/bash-surface-audit-findings

- **H-1: fixed-in-slice-3 (measured).** Product decision (human, 2026-12-21): free-text values
  may contain shell metacharacters in markdown-only contexts; shell/TOML/JSON contexts are
  restricted; free-form command values get lossless escaping. Recorded in ADR-005. Mechanism:
  (a) the engine validates every values.json entry on the DECODED value (same unescape() as
  lookup(), so \u-encoded wire forms cannot bypass) and aborts with a JSON ok:false before
  anything is written — per-placeholder classes refname (DEFAULT_BRANCH), integer
  (SPAWN_MIN_MESSAGE_LENGTH), number (HOOK_TIMEOUTS), enum (COMMIT_POLICY), sqsafe (no single
  quote, newline, CR — the newline/CR rejection also covers the bash comment render sites of
  FIXTURE_DIR_LIST and PROTECTED_DIR_LIST, review finding: proven comment breakout into live
  shell: FIXTURE_DIR_LIST, PROTECTED_DIR_LIST, PERSONA_NAME_LIST, EPHEMERAL_DIRS,
  FORBIDDEN_STAGED_FILE), dqsafe (no " \\ $ backtick newline CR: MERGE_POLICY, TEST_PERSONA,
  REVIEW_PERSONA_MATCH, DISPLAY_NAME, INTERROGATOR_MODEL, INTERROGATOR_THINKING,
  ALLOWED_WRITE_PATHS); (b) a global rule rejects {{ and }} in all values.json values
  (measured chaining vector: DEFAULT_BRANCH="{{COMMIT_POLICY}}" rendered
  defaultBranch='human-commits-only'); comment defaults and defaults.json refs keep the
  fixpoint; (c) render.awk pass() supports :sq (lossless single-quote escape) and :toml
  (TOML basic-string escape incl. C0 controls) markers — applied at
  Run-Tests-After-Test-Engineer.sh:17, Run-Fast-Checks.sh:17, the test-engineer.toml
  description, and the defaults.json persona_scope.working transport into the persona TOML
  multi-line strings; any other/empty marker and any malformed {{...}} token aborts as
  unresolved; (d) validate.awk and the renderer's loadinto() split values.tsv on the FIRST tab
  only — the TSV transport can carry extra tabs (decoded \t in keys, raw control bytes in
  strings), and validation must inspect the same token the renderer substitutes (review
  finding: tab/key-tab vectors bypassed every class rule pre-fix, marker file created);
  (e) raw config lines: heredoc-rendered values (FORBIDDEN_COMMAND_RULES, FORBIDDEN_PATTERN_LIST,
  DENY_*/ALLOW_* samples) may not contain a line equal to the heredoc delimiter EOF (review
  finding: proven heredoc breakout into live shell), and TOOL_PERMISSIONS, PERSONA_SCOPE,
  ACTIVE_MODEL_LINE must not be set via values.json at all (stack-authored TOML config).
  Original repro now flips: render exit 1 with
  `{"ok":false,"error":"invalid value for DEFAULT_BRANCH: refname characters only, no shell
  metacharacters"}`, nothing written. Red-green: 20 new Test-Cases in test/templates.tests.ps1
  (9 from test-engineer + 11 main-session/review-driven vectors) — red pre-fix (repo suite
  37/9 exit 1 at the first red run; 56/1 and 57/1 exit 1 with the review vectors), green
  post-fix (repo suite 57/0 exit 0, fresh render exit 0 + rendered guard suite 17/0 exit 0,
  project-local 15/0 exit 0). Every review PoC re-run manually against the fixed engine now
  aborts or renders escaped (tab value, \t-in-key, heredoc EOF, heredoc EOF\r, TEST_COMMAND
  \"\"\" TOML breakout, TOOL_PERMISSIONS override, newline-in-comment). Residuals (ADR-005): json.awk raw-control-byte strictness is a follow-up in the
  L-9 class (slice 6); a ref:defaults.json#… values entry resolves only against
  caller-supplied -Defaults (out of threat model); validation measured on gawk 5.4.2 only
  (mawk class in slice 7); the live .vibe/references/security-checklist.md entry ("TEST_COMMAND
  and FAST_CHECK_COMMAND must never contain single quotes") is outdated — edit proposed to the
  human, .vibe/ refresh remains a human follow-up.

## Fix status — slice 4 (M-1, M-2 deny-semantics class), 2026-12-21, branch fix/bash-surface-audit-findings

- **M-1: fixed-in-slice-4 (measured).** Re-produced on HEAD `b9d7340` fresh render
  (14/14 audit vectors match pre-fix expectations: `git -C sub push origin main`,
  `git --git-dir=x push origin main`, `git push --''force origin main`,
  `git -c x=y push --force origin main` ALLOW; plain controls DENY). Fix (ADR-006):
  `normalize_cmd` in `stack/hooks/lib.sh` strips empty quote concatenations (`''`,
  `""`) from the decoded command string before matching (not semantics-preserving in
  general — measured counterexamples in ADR-006 D1: a standalone empty pair drops a
  real empty argument from the inspected text, and an opposite-quote pair can add
  matches, i.e. over-deny, fail-closed); the `GIT_GLOBAL_OPTS` ERE fragment (mandatory option arguments,
  mirroring git semantics — optional args produced prototype-measured false positives
  via ERE backtracking) is interpolated into the push/commit patterns of
  `Guard-Shell-Command.sh.template` (force-push rule moved out of the quoted rules
  heredoc into a prepended line; rule priority unchanged) and
  `Guard-Git-Commit.sh.template`; hooks reference `${GIT_GLOBAL_OPTS:-}` and guard the
  `normalize_cmd` call with `declare -F`, so an older lib.sh keeps pre-M-1 enforcement
  (fail-open). Post-fix probe against a fresh render (v2, after the review round
  below): 40/40 expectations — every audit and review bypass vector now DENYs,
  controls unchanged, allow- and pin-vectors stay ALLOW. Red-green: new defaults.json deny samples +
  rendered-suite assertions failed pre-fix (rendered suite 14/4 exit 1: shell samples
  6 expected/3 denied, raw \u samples 3/2, push samples 3/1) and pass post-fix
  (19/0 exit 0 after the review round added the over-denial control); three new repo-suite Test-Cases (test-engineer) failed pre-fix
  (repo suite 56/4 exit 1) and pass post-fix (60/0 exit 0). Residual limitations
  (variable indirection `f=--force; git push $f`, `rm -rf $HOME`; quoted option
  arguments `git -C "" push …`, `git -c "x=y z" push …`; non-empty quote
  fragmentation `'git' push …`, `git push origin "ma"in`; backslash word-splitting
  `\-\-force`; aliases/functions/encoded payloads; future git global options)
  documented in `docs/runtime-environments.md` + ADR-006 D4 + the command-string
  classes in both template headers —
  the matrix is defense-in-depth, not a security boundary. Pinned as ALLOW
  expectations: the legit allow-vectors and the mandatory-argument pins
  (`git -C push status`, `git -C push origin main`, `git -C push --force status`);
  the evasion residuals are documented, not pinned.
- **M-2: fixed-in-slice-4 (measured).** Re-produced on HEAD `b9d7340`: staged
  `dáta.log` listed as `"d\303\241ta.log"` → ALLOW; `normal.log` control → DENY. Fix:
  `Guard-Git-Commit.sh.template` lists staged files with
  `git -c core.quotePath=false diff --cached --name-only -z` read via `read -d ''`
  (NUL-separated raw bytes). Post-fix: the listing emits `d 303 241 t a . l o g \0`
  (od -c) and the hook DENYs staged `dáta.log`; over-denial control staged `dáta.txt`
  stays ALLOW. Red-green: new rendered-suite M-2 test +
  `forbidden_staged_file_nonascii` defaults.json key (new placeholder
  `FORBIDDEN_STAGED_FILE_NONASCII`, sqsafe class in validate.awk) failed pre-fix
  ("no deny") and pass post-fix; repo-suite M-2 Test-Case red pre-fix, green post-fix.
- **Gates at slice-4 green:** repo suite `pwsh -NoProfile -File test/run-tests.ps1` →
  exit 0, 60 passed / 0 failed (57 baseline + 3 new); fresh temp render exit 0
  (138 files); rendered guard suite exit 0, 19/0 (17 baseline + M-2 test +
  over-denial control); project-local `bash test/vibe-config.tests.sh` exit 0, 15/0
  (live `.vibe/` copy untouched — pre-fix behavior there until the human refreshes
  it). Manifest regenerated after the lib.sh change. ADR-006 records the design
  decision.
- **Review round (security-auditor + code-reviewer + interrogator, all report-only,
  all initially REQUEST CHANGES):** measured gaps in the first pass — the option
  fragment missed `-p`/`-P`/`--no-optional-locks`/`--no-lazy-fetch`/`--no-advice`
  (all verified to execute subcommands on git 2.56.1), and non-empty quote
  fragmentation plus backslash word-splitting bypassed matching without being named
  in the residual list (interrogator execution-proved `git push origin "ma"in`
  pushes to main). Fixed within the slice: fragment extended and re-validated
  against git's usage line (print-and-exit options `--html-path`/`--man-path`/
  `--info-path`/`-v`/`-h`/bare `--exec-path` deliberately excluded — measured: no
  subcommand executes after them); the quote-fragmentation/backslash classes added
  to the documented residual boundary (ADR-006 D4) with the overreaching claims
  corrected — closing them needs lexer-grade normalization, a product decision
  flagged to the human; the `declare -F` guard makes the old-lib.sh degradation real
  (pre-M-1 enforcement preserved, no stderr noise); mandatory-arg allow-pins, the
  rendered M-2 `core.quotePath true` pin and over-denial control added. Re-verified:
  prototype matrix 0 failures, post-fix probe 40/40, gates as above. Pre-existing
  issues noticed by reviewers were re-verified on HEAD `3bc8e4c` (fresh render,
  measured) and promoted by human direction (2026-12-21) to findings M-9 (force-push
  rule's `.*` crosses command separators — over-denial), M-10 (bare `git push`
  without refspec — ALLOW gap) and M-11 (`rm -rf` with multi-char dot targets
  (`./`, `..` forms) — ALLOW gap, incl. `./.git` and the parent directory `..`);
  scheduled as slice 10 in the fix prompt.
- **Residual risks:** measured on Git Bash (bash 5.3.20, gawk 5.4.2, git 2.56.1,
  jq absent) only — mawk class tracked in slice 7 / M-4; the deliberate-evasion
  classes listed under M-1 above remain open by design (documented boundary,
  ADR-006 D4); the live `.vibe/` hooks still carry the pre-slice-4 patterns until
  the human refreshes the rendered copy (known follow-up).

## Fix status — slice 5 (M-3, signal traps), 2026-12-21, branch fix/bash-surface-audit-findings

- **M-3: fixed-in-slice-5 (measured).** Both trap setups replaced: `render-templates.sh`
  (finding cited :121) and `analyze-agents-md.sh` (finding cited :51) now use an
  EXIT-only cleanup trap plus `trap 'exit 129' HUP` / `trap 'exit 130' INT` /
  `trap 'exit 143' TERM` — the EXIT trap is the single cleanup path and also runs on
  the signal exit, so cleanup happens exactly once and the exit code is 128+signal.
  Pre-fix repros re-measured on HEAD `dcb6ca3`: self-signal demo with the identical
  trap line continues after TERM, exit 0; analyzer end-to-end (SIGTERM mid-loop,
  deterministic via a ~30MB no-match AGENTS.md) exits 2 with 281 bytes of corrupt
  unterminated partial JSON on stdout and the result file deleted mid-loop; engine
  end-to-end (SIGTERM during the defaults parse, deterministic via a ~100MB valid
  `-Defaults` file — a FIFO is rejected by the engine's `-f` input checks) exits 1
  with a misleading "defaults file is not valid JSON" error after the trap deleted
  the staging dir mid-render. Post-fix re-measured on the real scripts: INT → 130,
  HUP → 129, TERM → 143, no continuation, cleanup done in every case; analyzer
  stdout 0 bytes; engine 0 project files written, staging dir removed. Red-green:
  two new Test-Cases in `test/templates.tests.ps1` (test-engineer) — red pre-fix
  (repo suite 60 passed / 2 failed, exit 1: SCRIPT_EXIT=1 and SCRIPT_EXIT=2 with
  STDOUT_BYTES=281), green post-fix (62 passed / 0 failed, exit 0). Gates:
  `bash -n` OK on both scripts; fresh temp render exit 0 (138 files); rendered
  guard suite 19/0 exit 0; project-local guard suite 15/0 exit 0. Test-design note
  (mechanism verified by probe, 2026-12-21): TERMing the signaled script's children
  too can mask the pre-fix bug via `set -e` — when a command-substitution child dies
  from the signal, the assignment returns 128+signal and `set -e` exits the script
  with that code (probe: child-only TERM kills a `set -e` script 143 with the TERM
  trap never running; without `set -e` the script continues) — so the analyzer test
  TERMs the parent only (parent+child measured pre-fix: exit 143 / 0 bytes, masking
  the bug; parent-only: exit 2 / 281 bytes). The engine test TERMs the children once
  because the post-fix trap is deferred while the multi-second defaults parse runs
  (without it the bounded parent-only loop would expire into the hard-kill fallback,
  137); pre-fix that choreography exits 1 via the parse command's `||` guard, which
  is the recorded red value. Both harnesses hard-kill after the TERM loop so a
  regression can never hang the suite.
  Residuals: SIGKILL is uncatchable (by design); a group-signal during the final tar
  write phase can still leave a partial ProjectRoot write (the exit code is now
  correct, but write-phase atomicity is unchanged pre-existing architecture, out of
  M-3's fix scope); measured on Git Bash (bash 5.3.20) only.
- **Review round (security-auditor + code-reviewer, both APPROVE with Low/Optional
  findings; fixes landed in-slice and re-measured):** (a) EXIT-trap hardening — under
  `set -e` a failing cleanup command inside the EXIT trap masked the pending exit
  code (measured on the pre-hardening shape: TERM with failing cleanup → exit 1, not
  143); both EXIT traps now end in `|| printf "warning: …" >&2`. Measured
  post-hardening: TERM + failing cleanup → 143 + warning; normal exit + failing
  cleanup → 0 + warning; working-cleanup paths unchanged (143 / 0, silent, dir
  removed). (b) The "INT → 130" claim is scoped to foreground invocation: a script
  spawned as a background job of a non-interactive shell inherits SIGINT ignored and
  cannot trap it (POSIX async-command semantics, measured; identical pre-fix; real
  invocations are foreground) — the `&`-spawn test harnesses therefore exercise TERM
  (HUP → 129 verified in ad-hoc repro harnesses; no committed test sends HUP), not INT. (c) Both test harnesses now emit and assert `ANCHOR=found` (a
  missed timing anchor fails loudly instead of potentially passing vacuously) and
  enumerate children portably (`ps -ax -o pid=,ppid=` first, MSYS `ps -ef` field
  fallback — measured working on this Git Bash; the GNU/BSD form is unverified on
  macOS, no macOS CI exists). Suite re-run after the round: 62/0 exit 0; all repro
  harnesses still flip (130/129/143, 0 partial output, cleanup done); gates green
  (render 138 files, rendered guard 19/0, project-local 15/0).

## Fix status — slice 6a (M-5, M-6, L-5, L-6, L-10, L-11, L-12, L-13, L-15, L-16), 2026-12-21, branch fix/bash-surface-audit-findings

Scope (human direction): the docs + safe-code group of slice 6. L-1/L-2/L-3/L-7/L-8/L-9/
L-14 and M-7 remain for later sub-slices; M-4 = slice 7, hook false positives = slice 8,
M-9..M-11 = slice 10.

- **M-5: fixed-in-slice-6a (doc, verified by diff).** `docs/runtime-environments.md` now
  prescribes the plugin install (`git clone <repo-url> ~/.vibe/plugins/vibe-stack` +
  `/reload-plugins`) and `/vibe-stack:vibe-stack-init`, matching `README.md`; the
  environment-table Init cell updated too.
- **M-6: fixed-in-slice-6a (measured).** `stack/hooks/lib.sh` `json_escape` now escapes
  every remaining byte < 0x20 as `\u00XX` (28-iteration parameter-expansion loop covering
  \x01-\x08 \x0b \x0c \x0e-\x1f, after the existing backslash/quote/\n/\r/\t
  substitutions; NUL cannot occur in a bash variable). DEL (0x7f) and multibyte UTF-8
  pass through raw — both valid unescaped in JSON. Repro flip (measured): `emit_deny`
  with reason bytes 0x01 0x02 0x1b emitted them raw pre-fix (System.Text.Json: "'0x01'
  is invalid within a JSON string") and now emits `\u0001\u0002\u001b`, strict parse OK,
  round-trip byte-exact. Red-green: new Test-Case red pre-fix (strict parse threw),
  green post-fix. Review round: the security-auditor swept all bytes 0x01-0x1f + DEL +
  backslash + quote + é + literal `\u0001`/`\n` text under three locales — byte-exact
  round-trip, zero raw C0, substitution order safe. Residual (pre-existing,
  parser-dependent; measured in the comment-hunter round): invalid UTF-8 bytes ≥ 0x80
  still pass through raw — System.Text.Json defers the failure (Parse(bytes) succeeds
  but reading the string value throws 'Cannot transcode invalid UTF-8 JSON text to
  UTF-16 string'), so a byte-level consumer still loses the answer; other parsers may
  reject at parse time — same class as the tracked H-2 residuals.
- **L-5: fixed-in-slice-6a (doc).** CHANGELOG `### 0.5.1` / `### 0.5.0` promoted to
  `## 0.5.1` / `## 0.5.0` (matching the 0.4.0/0.3.0/0.2.0 style); `## Unreleased` kept
  as an empty placeholder. Content unchanged. `git tag` is still empty — tagging
  releases remains a human release action.
- **L-6: fixed-in-slice-6a (doc).** runtime-environments.md hook-writing rules now
  describe `${BASH_SOURCE[0]}` sourcing and `[[ =~ ]]` via the `re_match`/`re_match_i`
  helpers (was `dirname "$0"` + `grep -Ei`).
- **L-10: fixed-in-slice-6a (measured).** `analyze-agents-md.sh` `json_esc` rewritten
  from sed to parameter expansions (backslash, quote, \t \r \n) plus the same C0
  `\u00XX` loop as lib.sh. Repro flip: evidence with an interior raw TAB emitted raw
  0x09 pre-fix (strict parse failed at byte 1253); now escaped `\t`, strict parse OK,
  tab round-trips. Red-green Test-Case red pre-fix, green post-fix.
- **L-11: fixed-in-slice-6a (measured).** A 7-state HEAD matrix found the abort
  reachable exactly when HEAD is a symref outside refs/heads (`ref: refs/foo/bar`:
  rev-parse guard exit 0, both branch commands exit 128 → analyzer exit 128 with 173
  bytes of truncated JSON); garbage/deleted/empty HEAD make rev-parse itself fail, so
  the outer else-branch runs (exit 0, no abort). Fix: `|| true` on the assignment →
  exit 0, complete JSON, DEFAULT_BRANCH missing. Review round: the inner-else evidence
  text corrected to 'no branch derivable from git; interview asks' (the old 'not a git
  repo' was false on this path — the repo is a work tree); the L-11 test asserts the
  new string (red against the old text). Red-green Test-Case red pre-fix (exit 128),
  green post-fix. Out-of-scope observations for the human: (a) the analyzer's first
  command `git symbolic-ref --short refs/heads/HEAD` always exits 128 (dead code; the
  `branch --show-current` fallback does the work) — pre-existing, not touched;
  (b) the analyzer's OUTER guard still checks rev-parse's exit code only, so a bare
  repo or .git dir is treated as a work tree there (same class as the L-15 review
  finding, pre-existing, not in the finding list).
- **L-12: fixed-in-slice-6a (documented; mechanism corrected in review round).**
  Semantics documented at three engine sites + `docs/how-vibe-stack-works.md`; no
  behavior change (the finding's "document semantics" option). Measured: `stack/` has
  0 symlinks and 0 empty dirs (no current effect). **Correction to the finding's
  inferred mechanism** (finding text unchanged per the append-only rule): the finding
  says `cp -r` "dereferences symlinks" — measured in the slice-6a review round, that
  claim was an artifact of MSYS `ln -s` degrading to a content copy on Git Bash
  (`test -L` false); on real GNU coreutils (measured on WSL by the reviewers) `cp -r`
  copies encountered symlinks AS symlinks and `find -type f` skips them — so a symlink
  under `stack/` would land in the project unlisted in the manifest (absolute-target
  ones point outside the project and break on relocation). Empty dirs are likewise
  copied but unlisted. If `stack/` ever gains either, the engine comment prescribes
  expanding per-file or rejecting explicitly.
- **L-13: fixed-in-slice-6a (measured via simulated GNU output — backslash/newline
  filenames cannot exist on Windows).** `hashjoin.awk` (embedded in
  `render-templates.sh`) now parses the GNU escaped-filename form: strip a leading
  `\`, keep the same 64/67 offsets, unescape left-to-right (`\\`→`\`, `\n`→newline,
  unknown sequences kept literal); a write.tsv source with no hash entry aborts
  non-zero with a stderr message naming the path (was: silent empty sha256). The
  JSON-escaping gsub lines are byte-identical to HEAD (diff-verified). Repro flip:
  consistent escaped-form input now joins to the correct sha256 (was silent empty);
  join miss exits 1 naming the path (was exit 0 silent). Two red-green Test-Cases
  (join + abort), red pre-fix, green post-fix; the normal-filename control is a pin.
  **Fix-direction deviation from the finding's suggestion** (recorded per reviewer):
  the finding suggested `sha256sum --zero` + `RS='\0'` or rejection; parse-and-abort
  was chosen because `--zero` is a GNU-only flag (the shasum/openssl fallbacks would
  need dual-format parsing) and the awk-side decode is portable and testable on this
  host. Residuals: the `\n`-unescape vector is untested (newline filenames break the
  line-based write.tsv upstream anyway); the GNU format claim rests on coreutils
  documentation + simulated fixtures, not a real Linux `sha256sum` run — when a Linux
  host is available (slice 7), run one real escaped-filename render and extend the
  mawk smoke test to `unescape_name` + the `/dev/stderr` abort path (`/dev/stderr` is
  already used pre-existing in jsonlib.awk; the new code is POSIX awk otherwise).
- **L-15: fixed-in-slice-6a (measured, strengthened in review round).**
  `Session-Context.sh` now checks `git rev-parse --is-inside-work-tree` OUTPUT
  (`!= true`), not the exit code — a bare repo or `.git` dir exits 0 printing `false`
  (measured), which the first exit-code guard let through to the same dishonest
  clean-tree claim (reviewer-measured end-to-end). Outside a work tree the hook emits
  "Session context — not inside a git work tree; branch and status unavailable",
  exit 0. Repro flip: outside a repo pre-fix emitted "branch: \n(clean working tree)";
  post-fix the honest message; bare repo and .git dir also honest (review round).
  Fail-open verified on 7 paths by the security-auditor (outside repo, bare repo,
  .git dir, work tree, detached HEAD, git broken, git absent — all exit 0, valid
  JSON). Red-green: Test-Case red pre-fix; the review-round bare-repo case was red
  against the exit-code guard and green after the output-check fix.
- **L-16: fixed-in-slice-6a (doc).** `docs/plans/test-suite-performance/plan.md` §4.1
  item 1 carries an inline amendment blockquote recording that the pure-bash
  `BASH_REMATCH` prescription was NOT executed (the batched-awk renderer shipped, per
  the status header); the original prescription kept as the plan record.

Gates at slice-6a green (after the review round): repo suite
`pwsh -NoProfile -File test/run-tests.ps1` → exit 0, **68 passed / 0 failed**
(62 baseline + 6 new); fresh temp render exit 0 (138 files, ok:true); rendered guard
suite 19/0 exit 0; project-local guard suite 15/0 exit 0; manifest regenerated
(110 files, hashes match). Red evidence: the test-engineer run pre-fix → 62 passed /
6 failed exit 1 (all 6 new tests red); review-round additions red against the
intermediate code (L-15 bare-repo case, L-11 evidence text) → 66/2, then green.

Review rounds: security-auditor APPROVE (round 1: 1 Low + Info items; round 2:
APPROVE, all resolved) and code-reviewer REQUEST CHANGES → fixes → APPROVE (round 2).
Review-round fixes beyond the original finding list: the L-15 output-check guard
(bare repo / .git dir), the analyzer evidence text, the L-12 mechanism correction,
the M-6 test scan tightening, comment rewords. Test-harness quirk found and
documented in-test: a bare hex literal (0x0a) in pwsh argument mode binds as int 10
but its [string] cast returns the token text "0x0a", which Assert-Equal's string
comparison fails spuriously — the M-6 test uses the decimal literal 10.

Residual risks / follow-ups:
- All measurements on Windows + Git Bash (bash 5.3.20, gawk 5.4.2, git 2.56.1, jq
  absent); WSL was used by the reviewers only for the cp -r symlink semantics. mawk
  still unexecuted (slice 7 / M-4) — extend its smoke test to hashjoin per L-13 above.
- The L-13 GNU escaped-form fixtures are simulated (Windows cannot create such
  filenames); one real Linux render remains outstanding.
- Pre-existing, out of scope, flagged for the human: the analyzer dead first command
  (`symbolic-ref --short refs/heads/HEAD`); the analyzer outer guard exit-code-only
  (bare repo/.git dir treated as work tree); the repo's own `.vibe/` rendered hooks
  are stale (known human follow-up — never refreshed unprompted).

## Fix status — slice 6b (L-1, L-2, L-3, L-7), 2026-12-22, branch fix/bash-surface-audit-findings

Scope (human direction): the hook-JSON + validation group of slice 6. M-7, L-8, L-9,
L-14 remain for slice 6c; M-4 = slice 7, hook false positives = slice 8, M-9..M-11 =
slice 10. All four findings re-verified measured on HEAD 06a85ae before fixing.

- **L-1: fixed-in-slice-6b (measured).** `Validate-Subagent-Spawn.sh.template` now
  distinguishes an unparseable payload (no brace-matched tool_input object → exit 0
  silent, fail-open contract restored) from parsed-but-invalid (present-but-empty or
  non-string `config_name` → deny; absent `config_name` → generic spawn allowed,
  design preserved). The silent class is precisely defined ("no brace-matched
  tool_input object found") and pinned by tests; on the awk path garbage-wrapped text
  with a brace-matched tool_input is still judged by policy (deny), on the jq path
  unparseable input fails open silent (strict parser) — divergence documented and
  pinned path-conditionally.
- **L-2: fixed-in-slice-6b (measured, two review rounds).** `json_get_str` kept
  byte-stable (the post_agent Review-Verdict-Notice hook reads `response_text` with
  anywhere-semantics); scoping done via new `stack/hooks/lib.sh` helpers —
  `json_extract_obj` (brace-matched top-level object extraction), `json_get_str_top`
  (depth-1 decoded string read), `json_has_key` (key-position presence check) — all
  used behind `declare -F` guards in the three pre_tool hooks with the legacy
  `json_get_str` fallback (slice-4 degradation pattern; old-lib/new-hook and
  new-lib/old-hook mixes measured to behave identically to HEAD). Round 1 closed
  top-level decoy keys; the security-auditor round-1 MEDIUM (nested shadow keys
  INSIDE tool_input still under-deny on the awk path) was closed in round 2 by the
  depth-1 read. Interrogator adversarial pass (bypass class): 105+ measured payloads
  across 8 attack classes (nested/top-level/escaped/duplicate decoys, malformed and
  garbage-wrapped shapes, key positions, value shapes, over-deny probes) — no bypass
  found on the shipped configuration. H-2-class residuals triaged together, documented
  in the lib.sh header, NOT fixed: (a) `\u0000` NUL (unfixable in bash; applies on
  both parsing paths — bash `$(...)` drops it regardless of parser), (b) escaped key
  names (awk-path invisible; spawn-hook allowlist-skip under-deny consequence
  documented), (c) duplicate keys first-wins on the awk path vs strict-JSON
  last-wins. Reachability of (a)(b)(c) on the live wire is inferred-none, UNVERIFIED
  (Vibe parses and re-serializes tool calls; runtime not runnable here).
- **L-3: fixed-in-slice-6b (measured, two layers).** Render-time: `validate.awk`
  (embedded in `render-templates.sh`) rejects every non-empty `FORBIDDEN_COMMAND_RULES`
  line from values.json that is not `<ERE pattern><TAB><reason>` — TAB-less or
  empty-side lines abort the render (exit 1, ok:false, names the value, 0 files
  written); `\r` rejected; `\u0009` TAB decoded and accepted; multi-TAB lines are
  harmless (interior TAB lands in the reason text). values.json is the untrusted
  boundary; stack-authored defaults are trusted. Runtime defense-in-depth: the
  Guard-Shell rules loop skips empty-reason lines (no TAB or nothing after the TAB)
  instead of breaking with an empty deny that masked every later rule.
- **L-7: fixed-in-slice-6b (measured).** Five "renders at least one sample" guards
  added to `templates/tests/vibe-config.tests.sh.template`, mirroring the existing
  raw-samples guard pattern: an empty rendered sample list now fails the rendered
  suite naming the guard (was a vacuous 0==0 pass, reproduced at HEAD by the
  comment-hunter). Red-green Test-Cases in `test/templates.tests.ps1`.

Gates at slice-6b green (after all review rounds): repo suite
`pwsh -NoProfile -File test/run-tests.ps1` → exit 0, **94 passed / 0 failed**
(68 slice-6a baseline + 26 new: 19 round-1 test-engineer + 6 round-2 + 1 residual
pin); fresh temp render exit 0 (138 files); rendered guard suite **24/0** exit 0
(19 + 5 L-7 guards); project-local guard suite 15/0 exit 0; manifest regenerated
(110 files, hashes match). Red evidence: round-1 tests pre-fix → 74 passed / 13
failed exit 1; round-2 tests red against the round-1 code → 89/4; green 93/0, then
94/0 after the residual pin. Hook-level repro probe (fresh render): all
nested/top-level decoy payloads DENY with the correct reason on all three hooks;
controls and silent-class pins unchanged.

Review rounds: security-auditor REQUEST CHANGES (round 1: MEDIUM nested shadows +
LOWs) → in-round fixes → APPROVE (round 2, independently re-ran suite + gates +
42 lib probes); code-reviewer APPROVE both rounds (round-1 optionals all closed;
round-2 nits — header parenthesis, multi-TAB doc claim — fixed in-round);
interrogator (bypass-class pass on L-2): no bypass found, verdict "the L-2 closure
holds"; comment-hunter: 6 findings (F1–F6) all fixed in-round — materially F1: three
comments stated awk-scanner behavior unconditionally and the garbage-wrapped test
would go red on jq-present machines (GitHub-hosted ubuntu runners have jq); fixed by
scoping the comments to the awk path and making the garbage-wrapped and residual-pin
assertions path-conditional via a `$script:HookJsonJqPresent` flag (jq-path
expectations inferred and labeled; jq absent on this host).

Residual risks / follow-ups:
- **HUMAN DECISION POINT (carried from the security-auditor):** the duplicate-key
  first-wins contract (residual c). Confirm the "Vibe re-serializes, duplicates
  unreachable" assumption, or switch the scanner to last-wins — if duplicates are
  ever judged reachable this escalates to Medium (same class as the closed round-1
  MEDIUM). The residual pin test flips red deliberately if the contract changes.
- jq fast paths untested (jq absent on this host); the path-conditional test
  assertions carry inferred jq-path expectations — run the suite once on a
  jq-present machine to convert them to measured.
- Degradation-mix behavior (old lib.sh + new hooks, new lib.sh + old hooks) measured
  by the auditor and interrogator but not pinned by a repo test (would need old-lib
  fixtures) — coverage gap suggested by the interrogator.
- Rollout note for the PR (interrogator-measured): lib.sh is stack-generic (refreshed
  by vibe-stack-update) while rendered hooks are project-owned and never overwritten
  — already-rendered projects keep the legacy bypassing read path until their hooks
  are re-rendered or hand-edited. "Merged" ≠ "deployed everywhere".
- Residuals (a)(b)(c) live-wire reachability UNVERIFIED (Vibe runtime not runnable
  here); all measurements on Windows + Git Bash (bash 5.3.20, gawk 5.4.2, git 2.56.1,
  jq absent).

## Fix status — slice 6c (M-7, L-9, L-14, L-8), 2026-12-22, branch fix/bash-surface-audit-findings

Scope (human direction): the remaining slice-6 group. M-4 = slice 7, hook false
positives = slice 8, M-9..M-11 = slice 10. Findings re-verified on HEAD e8fdd6e
before fixing (M-7 measured: System32 bash.exe exists and Get-Command was tried
first; L-9 measured via red tests; L-14 inferred-only per slice 0 — bash 5.3 here
cannot demo bash <= 4.3; L-8 sub-claims confirmed except the two already-stale ones).

- **M-7: fixed-in-slice-6c (measured red-green).** `Find-Bash` (test/templates.tests.ps1)
  now tries the curated Git candidates FIRST and uses `Get-Command bash` only as a
  fallback, rejecting `*\System32\*` results — WSL's C:\Windows\System32\bash.exe exists
  on this machine (measured) and the old order resolved whatever PATH served first.
  Red test (zzz-slice6c.tests.ps1): a stub bash.exe first in PATH and a System32-only
  PATH both resolved wrong pre-fix (measured), curated Git bash post-fix; the
  non-Windows branch pins a working bash (Linux/macOS fall through to Get-Command).
  Residual (documented, not fixed): no `--version` sanity check on curated candidates —
  requires a broken/malicious git earlier on PATH, outside the practical threat model.
- **L-9: fixed-in-slice-6c (measured red-green, parser boundary + review rounds).**
  `parse_string_raw` (json.awk in render-templates.sh) now validates escape letters
  (quote/backslash/slash/b/f/n/r/t/u via index()), requires 4 hex digits after \u, and
  rejects raw control chars < 0x20 inside strings (CTRL built in BEGIN, NUL included —
  sprintf("%c",0) yields a matchable NUL on gawk 5.4.2, probe-verified after the
  interrogator and auditor disputed the mechanism). Rejection happens in the PARSER,
  so unreferenced entries of every JSON input (-Map/-Values/-Defaults) are validated —
  previously only looked-up values were decoded (measured gap: -Defaults unreferenced
  invalid escape rendered exit 0; -Values escape letters were already caught downstream
  by slice-3 validate.awk). Non-ASCII \uXXXX (valid hex >= 0x80) still passes through
  literally at unescape() — deliberate (awk cannot emit UTF-8 locale-independently);
  only INVALID hex is rejected. **Review-round additions (security-auditor MEDIUMs):**
  (a) raw NUL bytes — gawk carries them through substr/index, so a NUL inside a string
  rendered exit 0 with the byte reaching written files incl. executable hook heredocs
  (past bash -n); fixed at two layers: NUL in the awk CTRL set AND an awk-agnostic
  bash-side `json_no_nul` (POSIX tr -d '\000' | cmp -s) pre-check over all four JSON
  inputs before parsing (covers mawk today; slice 7 re-probes both layers on mawk);
  (b) decoded-key control chars — object keys are DECODED before entering the TSV path
  column, so an escaped \n/\t in a key forged transport boundaries (measured phantom
  entry: {"ZZ\nDEFAULT_BRANCH": "evil"} rendered defaultBranch='evil' exit 0); fixed by
  rejecting decoded keys containing CTRL chars in parse_object. **Contract
  unification:** the five json.awk parse-failure wrappers (four inputs + rendered-
  manifest self-check) now emit the ok:false JSON contract on stdout with
  `json_err_escape`-escaped paths (full C0 as \u00XX, mirroring lib.sh json_escape) —
  previously plain stderr text, a pre-existing inconsistency; two slice-3 H-1 tests
  assert ok:false and went red against the parser-level rejection, so the wrappers
  were unified rather than the tests weakened. The M-8 test's \u00zz literal-
  passthrough vector was removed in the same wave (invalid hex is now a parse error);
  non-ASCII passthrough vectors unchanged. New awk code is mawk-safe (no interval
  quantifiers, no \x regex escapes) per the slice-7 decision. Red vectors
  (zzz-slice6c.tests.ps1): bad \u hex, raw newline, -Defaults unreferenced escape,
  raw NUL, key control char, control-char path (MSYS-built; catches a real \uXX
  2-hex-digit bug found in review round 2 and fixed to \u00XX) — all red pre-fix
  (exit 0 / invalid stdout JSON, measured), green post-fix. Pins: valid escapes,
  multi-line JSON, CRLF input, DEL in keys, escaped controls in values.
- **L-14: fixed-in-slice-6c (doc + idiom; old-bash benefit inferred, untestable here).**
  ADR-002 declares bash <= 4.3 targets out of scope, so the fix is the documented
  floor plus graceful degradation: lib.sh documents the floor near set -u, and the
  four array-expansion sites where the array can render empty (protectedDirs in
  Guard-Shell, fixtureDirs in Guard-Git-Commit, personaList x2 in
  Validate-Subagent-Spawn) use the ${arr[@]+"${arr[@]}"} idiom — identical on
  bash >= 4.4, no unbound-variable abort (hook exit 1 = silent allow = guard no-op)
  on <= 4.3. Never-empty sites (parts, forbiddenPatterns, allowed) deliberately
  untouched. Pins: empty PROTECTED_DIR_LIST/FIXTURE_DIR_LIST/PERSONA_NAME_LIST
  renders still behave (measured on bash 5.3; the idiom measured identical to the
  plain form on empty and non-empty arrays under set -u).
- **L-8: fixed-in-slice-6c (coverage tests, green pre-fix by design).** New
  test/zzz-slice6c.tests.ps1 (24 Test-Cases): smoke payloads for the four hooks that
  had only bash -n (Review-Verdict-Notice REQUEST CHANGES/CRITICAL/silent,
  Run-Fast-Checks stub/fail/pass, Run-Tests-After-Test-Engineer always-emits,
  Session-Context in-repo/not-a-repo); a rendered-output LF assertion (no CR byte in
  any rendered *.sh, ADR-004); a project-manifest substrate test for vibe-stack-update
  (rendered .vibe/manifest.json sha256/class/version consistency — the update skill is
  prose-only, so its mechanical substrate is what is tested; the copy/skip decisions
  themselves are agent prose); regenerate-manifest.ps1 determinism (byte-identical
  rebuild from a temp copy) and its NUL-binary guard. Sub-claim triage: the repo-side
  CRLF assertion already existed (manifest.tests.ps1, slice 1) and the
  default-branch-render sub-claim was stale (slice 0) — the genuinely missing pieces
  were the rendered-output LF check and the project-side manifest.

Gates at slice-6c green: repo suite **118 passed / 0 failed** exit 0 (94 baseline +
24 new); fresh render exit 0 (138 files); rendered guard suite 24/0; project-local
15/0; manifest regenerated (110 files). Red evidence chain: 110 passed / 4 failed on
unfixed HEAD (L-9 x3 + M-7; log C:\tmp\s6c-fullrun.log) → review-round vectors red
(114/3, then 117/1 catching a real \uXX 2-hex-digit bug in the new C0 loop) → green
118/0. Quoted/control-char path vectors: full vectors run off-Windows in the tests
(.NET APIs refuse such filenames); on Windows they were verified end-to-end via MSYS
by the reviewers, and the tests pin the contract on the reachable vector.

Review rounds: test-engineer wrote the first 19 tests + red run and flagged the M-8
test conflict and the -Defaults gap. security-auditor: REQUEST CHANGES round 1
(MEDIUM NUL bypass, MEDIUM decoded-key injection, LOW path escaping) → APPROVE
round 2 (both MEDIUMs verified fixed; new LOW: C0 gap in json_err_escape) → APPROVE
round 3 (C0 verified byte-exact through Python's strict RFC-8259 parser; \u00XX fix
verified; suite 118/0 independently re-run). code-reviewer: REQUEST CHANGES round 1
(tree had moved mid-review — an operator revert, since repaired and re-verified;
required wrapper re-application, zzz line-selection fix, NUL pre-check, stale-comment
refresh) → REQUEST CHANGES round 2 (real bug: \uXX 2-hex instead of \u00XX in the new
C0 loop, measured end-to-end via an MSYS-built control-char path) → APPROVE round 3
(fix verified at three levels; suite 118/0 independently re-run; no findings).
interrogator: no bypass in the escape/control logic, no false-positives on valid
JSON; its NUL mechanism claim (sprintf %c 0 yields empty) was disproven by probe —
the auditor's reading was correct on gawk 5.4.2. comment-hunter: 10 findings, all
addressed — comment/label corrections (decode-point claims per input, H-1 layering
history, pin-vs-regression labels, ADR-002 attribution wording, fail-open wording,
mawk deferral wording, stale process narration), the rawnul test vector switched to
a referenced key so its pre-fix claim is exact, an ok:false-contract assertion added
to the badescape test so it distinguishes pre/post, and one behavior gap surfaced:
the WIRE-FORM \u0000 escape in a referenced value still renders (see residuals).

Residual risks / follow-ups:
- mawk still unexecuted (slice 7): re-probe both NUL layers (awk CTRL sprintf("%c",0)
  and the bash tr/cmp pre-check), the C0 escape loop, and the new parse_string_raw /
  parse_object code under mawk.
- L-14 old-bash benefit inferred only (no bash <= 4.3 on this host).
- Number laxness (parse_number accepts 01, 1.2.3, +1 — measured exit 0): pre-existing,
  out of L-9 scope, documented here as a residual.
- The \u0000 WIRE-FORM NUL remains the slice-6b H-2a residual on the lib.sh side; the
  engine now rejects raw NUL bytes in input files (both layers). **Engine-side
  wire-form instance (comment-hunter-measured, security-auditor-assessed):** a \u0000
  escape in a referenced VALUE is valid JSON, decodes via sprintf("%c",0) to a real
  NUL on gawk, and renders exit 0 with a literal NUL byte in the output file
  (measured: AGENTS.md and, past bash -n, the Guard-Git-Commit.sh heredoc; keys are
  covered by the decoded-key CTRL check, classified names by validate.awk). Severity
  Low (init-time tool, integrity corruption not compromise; bash consumers drop NUL
  anyway). The security-auditor's recommendation is reject-at-decode in unescape()
  (fail closed — no placeholder semantics legitimately need NUL) — a strictness/
  product decision (valid-JSON rejection) left to the human; documented here as a
  residual pending that decision. Verdict: APPROVE-with-residual-documented.
- Engine parse-failure output shape changed (plain stderr → ok:false JSON on stdout):
  callers scraping stderr text would notice; the init skill reads the JSON summary,
  which is strictly improved.
- Operational note (reviewer-observed, environment not tree): suite runs launched
  inside the agent runtime can stall transiently on MSYS tool spawns (cygpath /
  nested bash); plain-terminal runs are unaffected; every component passes standalone.
- Uncommitted 2-line status note in docs/plans/bash-project-surface/bash-surface-audit-fix/…prompt.md (not
  from this session) left out of the slice-6c commit — flagged to the human.

Post-6c chore (test-file merge): the slice-6c tests were merged from
test/zzz-slice6c.tests.ps1 into test/templates.tests.ps1 (section "Slice 6c tests" at
the end of that file). The zzz- load-order workaround is gone; the "helpers are
visible" setup test was removed as redundant (suite 118 -> 117, all green). The
references to test/zzz-slice6c.tests.ps1 above describe that file's content at slice
time; its current home is test/templates.tests.ps1.

## Debian verification session (2026-12-22, branch fix/bash-surface-audit-findings)

First real-Linux run of the suite (all prior measurements were Windows + Git Bash).
Debian 12 bookworm, bash 5.2.15, mawk 1.3.4 (default) and gawk 5.2.1, pwsh 7.7.1,
jq 1.6. Full prompt: docs/plans/bash-project-surface/bash-surface-audit-fix/debian-verification-session-prompt.md.

**Suite results (after test-infra fixes, commit 7933779):** 117/0 both with jq present
and jq absent, on both mawk and gawk. **M-4/mawk concern NOT reproduced** — mawk and
gawk produce identical results. Slice 7 (M-4) is closed as no-finding.

**Three PowerShell-on-Linux test infrastructure bugs found and fixed (commit 7933779):**

1. **Find-Bash null env var crash** (test/templates.tests.ps1:50): `Join-Path
   $env:LOCALAPPDATA 'Programs'` threw on Linux where the variable is $null. Fixed by
   building the candidate array conditionally.
2. **Get-ChildItem hidden-directory skip**: PowerShell on Linux treats dot-directories
   as hidden; `Get-ChildItem -Recurse` without `-Force` skipped `.vibe/`. Fixed by
   adding `-Force` to all 40 recursive calls. (Windows unaffected — `.vibe` is not
   hidden there.)
3. **jq/awk exit code divergence** (lib.sh `json_has_key`): on malformed JSON the jq
   strict parser returns exit 4 (parse error) vs the awk scanner's exit 1 (not found).
   Both mean "key not present." Test updated to accept any non-zero on the jq path.
   No lib.sh behavior change — the divergence is documented as implementation detail.

**Step 5 residual probes (real Linux measurements):**

- **L-13 (GNU sha256sum escaped filenames): PASS.** hashjoin.awk correctly strips the
  leading `\`, unescapes `\\`→`\` and `\n`→newline, produces correct sha256. Confirmed
  with real GNU coreutils sha256sum.
- **L-12 (cp -r symlink semantics): RESIDUAL CONFIRMED on Linux.** Symlinks under
  `stack/skills/` (copy-tree mode) land in the project via `cp -r` but are absent from
  the manifest (`find -type f` skips them). Measured: 2 symlinks on disk, 0 in manifest.
- **M-3 (real POSIX signals): PASS.** SIGTERM mid-render (100MB JSON parse window)
  exits 143 with no partial project written.
- **Wire-form `\u0000`: RESIDUAL CONFIRMED on Linux.** `"PROJECT_PURPOSE": "a\u0000b"`
  in a values file decodes to a literal NUL byte in rendered AGENTS.md (offset 0000360).
  Render exits 0.
- **L-14 (bash ≤ 4.3): NOT MEASURED** — bash 5.2.15, no docker/podman available.

**Step 4: fresh render + rendered guard suite: 138 files, 24/0, exit 0.** The bash
render engine and all hooks work correctly on Linux.

**Human decisions on open residuals (2026-12-22):**

- **Wire-form `\u0000` (H-2a engine-side): ACCEPTED as residual.** Human direction:
  "don't change the user-facing behaviour of JSON, the user should fix his files."
  No code change. The security-auditor's reject-at-decode recommendation is declined;
  valid JSON input is not rejected. Documented here and in the slice-6c residuals.
- **L-12 (symlinks in stack/): ACCEPTED as residual.** Human direction: "it doesn't
  make sense to have symlinks in the stack directory. Document this trap, but don't
  change anything." No code change. Already documented at the engine header, copy-tree
  staging comment, copy-tree expansion comment, docs/how-vibe-stack-works.md, and here.

## Fix status — slice 7 (M-4, mawk), 2026-12-22, branch fix/bash-surface-audit-findings

**Human decision (2026-12-22, this session): slice 7 CLOSED AS NO-FINDING.** The
Debian verification session above measured mawk 1.3.4 (Debian 12 default) and gawk
5.2.1 both passing the full suite 117/0, jq present and absent — the M-4 concern was
not reproduced. The human confirmed closure as no-finding and declined the plan's
sidestep (runtime `cat` concatenation + single `awk -f`; explicit `delete` loops
instead of `split("")`): no code restructuring. Note `split("")` no longer appears
anywhere in the engine (grep: 0 matches), so part of the sidestep was already moot.

**Work done (comment-only, no behavior change):** three stale mawk comments in
`skills/vibe-stack-init/scripts/render-templates.sh` corrected to cite only measured
facts (audit doc "Debian verification session", 2026-12-22, mawk 1.3.4 + gawk 5.2.1,
suite 117/0 on both awks x jq present/absent):

- jsonlib.awk header (lines 138-143): removed the overstated "mawk smoke test:
  Ubuntu/WSL run" claim (that run never happened); now cites the real Debian
  measurement and keeps the real gawk 5.4.2 Windows verification.
- parse_string_raw NUL comment (lines 271-278): replaced "mawk unverified here —
  tracked as M-4/slice 7" with the Debian measurement; genuinely unverified claims
  kept marked as such (older mawk e.g. 1.3.3 untested; parser-side `sprintf("%c",0)`
  NUL needle not isolated on mawk — the bash-side tr/cmp pre-check backstops NUL
  regardless of awk).
- json_no_nul comment (lines 633-640): same correction; the unproven universal
  "no POSIX-portable awk check expresses a NUL needle on every awk" reworded to the
  measured status ("no awk-side NUL needle is verified on every awk — gawk 5.4.2
  only; not isolated on mawk").

**Review gate:** comment-hunter pass on the scoped diff before commit — 3 findings
(redundant tail clause in the parse_string_raw comment; detached caveat on the
json_no_nul universal; off-by-one line citation here), all fixed; 0 MUST KILL
targets; verdict otherwise clean. security-auditor + code-reviewer not spawned
(comment-only slice; human directed no further persona passes).

**Remaining residuals (unchanged, not slice-7 scope):** older mawk versions (e.g.
1.3.3, which lacks interval expressions) untested; awk-side NUL needle on mawk not
isolated (bash-side tr/cmp backstops); L-14 (bash <= 4.3) still unmeasured (no
docker/podman on the Debian machine); the duplicate-key first-wins contract
(HUMAN DECISION POINT, ~line 871) remains undecided.

## Human decisions — residual scope (2026-12-22, post-slice-7 session)

- **Older mawk (e.g. 1.3.3) and bash <= 4.3 (L-14): OUT OF SCOPE by human direction.**
  Human: "we don't need to support older mawk and bash, it's enough that it runs on
  current setups." Measured current setups: Debian 12 bookworm (bash 5.2.15, mawk 1.3.4
  default, gawk 5.2.1 — suite 117/0 on both awks x jq present/absent) and Windows Git
  Bash (bash 5.3.20, gawk 5.4.2 — suite 117/0). L-14 accepted without measurement; the
  "older mawk untested" caveats in the render-templates.sh comments remain factually
  true but are accepted residuals, not open risks. No portability work scheduled.
- **Duplicate-key first-wins contract (residual c, HUMAN DECISION POINT ~line 871):
  carried forward.** Human direction: tackle before slice 8, context to be explained
  before deciding. See the next section when recorded.

## Fix status — duplicate-key contract (residual c) DECIDED, 2026-12-22, branch fix/bash-surface-audit-findings

**Human decision (2026-12-22): residual (c) CONFIRMED AS DOCUMENTED — the awk scanner
keeps first-wins; the residual is accepted. No scanner change.** The residual pin test
(test/templates.tests.ps1, "L-2 residual pins") keeps its assertions; only its
"pending human decision" wording was updated to record this decision.

**Basis — reachability upgraded from inferred to documented.** The slice-6b record
(~line 830) called "Vibe re-serializes, duplicates unreachable" inferred/UNVERIFIED.
Checked against the authoritative source (the vibe:vibe skill, "Hooks — Wire protocol"
section, loaded in-session 2026-12-22): its pre_tool payload example shows tool_input
as a JSON object ("tool_input": {"command": "ls"}), and it documents that raw argument
text appears only as tool_input_raw when the model's arguments are not a JSON object —
with tool_input then null, so the hooks extract nothing and fail open by design.
pre_tool/post_tool payloads therefore carry tool_input as a PARSED JSON object. A
parsed object cannot contain duplicate keys (any parser collapses them), and the hook
receives the same object the tool executes, so hook inspection and execution cannot
diverge on duplicates on the live wire. Documented behavior, not a direct live-wire
measurement (no hook-stdin logs exist to measure one).

**Where the divergence can still bite (accepted residual):** hand-crafted or manual
payloads piped directly to the hooks on jq-absent machines (this Windows host, minimal
Linux) — the awk path is first-wins there while strict parsers are last-wins.
Escalates to Medium only if a future runner pipes raw duplicate-key JSON to the hooks.
Observation (not decided here): the same wire-protocol argument applies to residual
(b) (escaped key names — Vibe's parser decodes key escapes before the hook sees them).

**Also in this change:** the three "older mawk untested" comments in
skills/vibe-stack-init/scripts/render-templates.sh annotated as accepted out of scope
(see "Human decisions — residual scope" above). Current comment spans after
annotation: jsonlib.awk header lines 138-143, parse_string_raw NUL comment lines
271-278, json_no_nul comment lines 633-640. Citation note: the slice-7 section above
cites 138-143 and 271-278, which are unchanged and still exact (net-0 line shift);
its json_no_nul citation "633-640" was off-by-one as committed (pre-annotation span
633-639) and is exact only in the post-annotation layout.

## Fix status — residual (b) DECIDED + lib.sh reachability wording, 2026-12-22, branch fix/bash-surface-audit-findings

**Human decision (2026-12-22): residual (b) (escaped key names) is documentation-only —
accepted as a documented residual, no code change** (human: "isn't it just something to
document?"). Same shape as residual (c): on the live wire Vibe parses tool_input before
the hook sees it (vibe:vibe skill, "Hooks — Wire protocol"), so an ASCII-escaped key
arrives decoded and the awk needle matches; the residual bites only on hand-crafted
payloads piped directly to the hooks on jq-absent machines. Caveat kept honest:
non-ASCII serializer re-escaping is not documented (serializer-dependent) — relevant
only to project-added non-ASCII deny rules, not to schema keys like "command".

**Also in this change (stack/hooks/lib.sh comment-only; manifest regenerated):**
- header residual block: the blanket "reachability on the live wire is UNVERIFIED for
  all of them" replaced — (b) and (c) live-wire reachability is documented unreachable
  (wire protocol; human decisions 2026-12-22); the (b) tail "Vibe's serializer emitting
  plain ASCII keys is inferred, not verified" replaced; the (c) tail "(inferred)"
  replaced with the documented basis + decision reference.
- both jq/awk divergence notes sharpened: residuals (b)/(c) bite only on hand-crafted
  payloads on jq-absent machines (on the live wire the parsed tool_input carries
  neither).
- L-14 comment annotated: fail-open allow documented (Vibe wire protocol +
  docs/runtime-environments.md); L-14 itself accepted out of scope per human decision
  2026-12-22 (see "Human decisions — residual scope").
- test/templates.tests.ps1: residual (b) pin comment and one assert message updated to
  record the decision (assertions unchanged).

## Fix status — wording consistency sweep, 2026-12-22, branch fix/bash-surface-audit-findings

**Human direction (2026-12-22): "everything should be updated to stay consistent"** —
all remaining stale "inferred / runtime not runnable here" wording in canonical
sources upgraded to the documented basis (comment/wording-only, no behavior change):

- templates/hooks/Guard-Shell-Command.sh.template L-14 comment: "fail-open allow,
  inferred — runtime not runnable here" replaced with the documented basis (Vibe wire
  protocol fail-open + docs/runtime-environments.md UI warning) and the L-14
  accepted-out-of-scope annotation, matching stack/hooks/lib.sh. The other two hook
  templates' L-14 comments (Guard-Git-Commit, Validate-Subagent-Spawn) carry no stale
  claim and were left unchanged.
- test/templates.tests.ps1: all jq-path "(inferred)" markers converted to MEASURED —
  the Debian verification session (2026-12-22) ran the full suite 117/0 with jq
  present (jq 1.6), which exercises every path-conditional jq-branch assertion. This
  closes the slice-6b residual "run the suite once on a jq-present machine to convert
  the inferred jq-path expectations to measured". Spots updated: the HookJsonJqPresent
  flag comment, the garbage-wrap comment + assert message, the residual-pins header
  comment, the escaped-key and duplicate-key jq-path assert messages.
- test/templates.tests.ps1 L-14 pin comment: "(inferred, untestable on this host)"
  annotated with the accepted-out-of-scope decision + documented fail-open basis.
- Verified post-edit: zero remaining "inferred"/"UNVERIFIED"/"runtime not runnable"
  markers in stack/hooks/, templates/hooks/, test/ (grep). Historical mentions in
  docs/analyses/ and docs/plans/ are append-only records and intentionally untouched.

## Findings discovered during slice 8 — triage status (security-auditor rounds 1-4 + code-reviewer rounds 1-4, 2026-12-22; all measured on fresh renders; proposed IDs pending human triage)

- **PROPOSED L-17 — TAB in PROTECTED_DIR_LIST passes render validation and corrupts the rule lines.** `validate.awk`'s `sqsafe` class rejects `'`, `\n`, `\r` but not TAB; a value like `"a\tb/"` renders (rc=0) and at runtime the extra TAB splits pattern/reason early in the hook's rules loop, truncating the pattern (measured: `cp /tmp/x apple/y` falsely DENied). Pre-existing class (the old single rule was equally TAB-separated). Recommended: add a TAB rejection to `sqsafe` (future slice; render-behavior change needs its own red-green).
- **PROPOSED L-18 — protected dirs starting with a non-word char never match.** `PROTECTED_DIR_LIST="/tmp/x/"` (or `./rel/`) renders rc=0 but every rule is a no-op: the patterns anchor `\<` immediately before the dir and `/` is a non-word char (measured on both old and new rule shapes). Pre-existing, not a slice-8 regression. The rendered-suite Part 2b canaries it (write samples FAIL loudly, suite rc=1). Recommended: document or fix in a future slice.
- **PROPOSED L-19 — protected-dir verb coverage gaps (pre-existing, unchanged by slice 8).** Measured ALLOW on both old and new rule generations: `install`, `dd of=`, `printf >`, `find -delete`/`-exec rm`, `xargs rm`, the `cpi` PowerShell alias forms, backslash splitting, variable indirection, echo `&>`/`>|` redirect forms. Same deliberate-evasion/coverage class as ADR-006 D4. Recommended: triage with any future deny-matrix hardening slice.
- **Sample component-collision assumption (not a finding; documented in ADR-007 consequences).** The defaults.json allow samples and the Part 2b read sample use `/tmp/…` targets; a project protecting a dir named `tmp` sees them fail loudly — which correctly canaries the rule's component-matching over-breadth (the old rule denied all `/tmp` commands for such a project too, measured).
- **Follow-up for the Debian verification session (from code-reviewer round 1, recorded in ADR-007 consequences):** the widened cp tail anchor has nested-quantifier ambiguity that may backtrack exponentially on glibc engines; measured flat on MSYS2 bash 5.3 (newlib) by auditor and reviewer. Run the ReDoS probe on Debian (glibc) before relying on the anchor there.

## Fix status — slice 8 (hook false positives — protected references/ rule), 2026-12-22, branch fix/bash-surface-audit-findings

- **Slice-1 residual (hook false positive): fixed-in-slice-8 (measured).** The guard-shell protected-dir rule no longer text-matches any path in the command string; it matches the write target per verb class (ADR-007): `cp`/`copy` deny a last-operand target (tail anchor ignores trailing flags/redirections/comments) plus GNU target-directory flag forms (`-t`, bundled short flags ending in `t`, `--target-directory` and its unambiguous prefixes, plus literal `-destination` for the PowerShell cp alias); the PowerShell copy family (`copy` alias and `Copy-Item`) denies `-Destination` and its prefixes; `mv`/delete verbs and `tee`/`set-content`/`out-file`/`add-content` deny any operand; `echo` denies only a redirection target. Canonical source `templates/hooks/Guard-Shell-Command.sh.template` (protected-dirs loop). Reads from a protected dir now ALLOW; writes into it still DENY.
- **Red-green (measured, four rounds).** Round 1 red on unfixed HEAD `e3e379c`: repo suite exit 1, 117 passed / 1 failed (new Test-Case: read from skills/vibe-stack-init/references/ denied); protected-values render suite exit 1, 27/2; live guard denied the same read via the bash tool. Round 2 red on round-1 code: repo suite exit 1, 117/1 (trailing-flag/redirect/comment deny vectors ALLOWing); protected render suite exit 1, 29/1 (`cp -t` write sample ALLOWed) — matching the security-auditor's measured HIGH/MEDIUM. Round 3 red on round-2 code: repo suite exit 1, 117/1 (abbreviation deny vectors `cp --t …` ALLOWing) — matching the code-reviewer's measured Required. Round 4 red on round-3 code: repo suite exit 1, 117/1 (alias deny vectors `copy -Destination …` ALLOWing) — matching both reviewers' measured alias findings (live-pwsh real writes). Green on final code: repo suite exit 0, **118 passed / 0 failed**; default fresh render exit 0 (138 files) + rendered guard suite **24/0** exit 0 (protected section skips with a note); protected-values render (`PROTECTED_DIR_LIST='references/'`) exit 0 + rendered suite **30/0** exit 0 (read ALLOWs; cp target, cp -t, rm, echo-redirect writes all DENY); project-local guard suite **15/0** exit 0 (unchanged — tests the stale rendered `.vibe/` copy). No `stack/` edits → no manifest regen. Prototype matrices (/c/tmp/slice8-proto.sh … proto4): final matrix 57 vectors, fail flag 0; zero NEW=DENY/OLD=ALLOW vs the old any-position rule across all rounds (no new over-denial vs base; ~150 probes per round by the auditor).
- **Regression coverage:** `defaults.json` allow_shell_samples +3; rendered guard suite Part 2b dynamic section (`templates/tests/vibe-config.tests.sh.template`) extracts the protected dir list from the rendered hook and pins read-ALLOW / write-DENY (cp target, cp -t, rm, echo redirect) per dir, with a precise skip contract (empty/absent → note; degenerate zero-usable-dir values → loud sampling-assert canary); repo-suite Test-Case `test/templates.tests.ps1` (26 deny vectors incl. compounds, trailing flags/redirects/comments, `-t`/`--target-directory`/abbreviation/`-Destination`/alias/embedded-PowerShell forms; 16 allow vectors incl. read guards; documented-residual pins: bare-dir, attached -tDIR, cpi pre-existing gap (x2), multi-line path-conditional via HookJsonJqPresent; the contested cp -D… PS-alias prefix pins are added only after human acceptance of that proposed residual).
- **Residuals (accepted, ADR-007 D3):** same-named deeper directory in target position still denies; cp with a target-directory flag family form (-t/-T/--target-directory/--no-target-directory, incl. prefixes) still denies a protected path in source position (fail-closed, base-consistent; same for the PowerShell copy family); attached `-tDIR` form ALLOWs (pre-existing word-boundary gap, old rule also ALLOW); multi-line command strings ALLOW the write (patterns stored one per line; jq-present machines truncate at line 1 — residual bites jq-absent only); bare dir target without trailing slash (incl. flag form) still ALLOWs (pre-existing); `cpi` alias forms ALLOW (pre-existing gap, old rule also ALLOW — tracked in proposed L-19); quoted `>` text, input redirects, echoed-`cp`-word text, and broken single-operand cp with trailing redirect still deny (over-denial, base-consistent). **ACCEPTED residual (human decision 2026-12-22):** the PowerShell `cp`-alias prefix forms (`cp -D…`/`cp -De…`) ALLOW — real writes only via embedded PowerShell (they error in the guarded Git Bash), ambiguous with the pinned GNU `cp -d` read under case-insensitive matching; the old rule denied them textually, so the acceptance is an explicit base-regression acceptance (both reviewers measured the trade-off as forced; code-reviewer round 4 verdict: APPROVE conditional on this acceptance — recorded 2026-12-22, pins added).
- **Rollout note:** rendered hooks are project-owned — already-rendered projects (including this repo's live `.vibe/`) keep the old over-denying rule until re-rendered or hand-edited; refreshing this repo's `.vibe/` needs explicit human authorization.
- **Review rounds:** security-auditor round 1 — REQUEST CHANGES (HIGH: cp target-directory flag forms bypassed the last-operand rule; MEDIUM: trailing flags/redirects/comments/newlines defeated the tail anchor; LOWs recorded above as proposed L-17/L-18/L-19 + sample collision note) → round-2 fixes → round 2 verified CLOSED. Code-reviewer round 1 — REQUEST CHANGES (Required: option-abbreviation bypass `cp --t …`/`Copy-Item -D …`) → round-3 fixes (flag rules split per verb family with prefix coverage) → reviewer round 2 re-verify. Security-auditor round 3 + code-reviewer round 3 — REQUEST CHANGES (HIGH: PowerShell alias forms `copy -Destination …`/`cp -Destination …`/`copy -D …` reopened by the round-3 verb narrowing, live-pwsh real writes) → round-4 fixes (B1 verb restored to cp|copy + literal -destination; B2 anchor widened to `\<copy\>`) → round 4: security-auditor verified all alias shapes closed except the proposed cp -D… residual, zero NEW=DENY/OLD=ALLOW across ~150 probes/round; code-reviewer round 4 verdict **APPROVE, conditional on the human recording acceptance of the cp -D… residual before merge — acceptance recorded 2026-12-22 (see "Human decisions — slice 8 residual + slice 10 scheduling" below)**, pins added. Comment-hunter pass done: contradictions fixed (stale B1-verb narration replaced, cp -D… t-ending carve-out propagated to all scoped files, round-attribution numbering removed from code comments, bare-dir gap added to runtime-environments.md, ADR-007 status condition + authoritative-template note added, -tv/-vt pair note added, vector count corrected); its MUST-KILL code refactors (named rule builders, extraction refactor) rejected as out-of-scope drive-by refactors of four-round-verified code, and convention-required residual documentation in template headers retained per ADR-006 D4.
- **Session incident (reported to human):** mid-session the tracked file `docs/plans/bash-project-surface/bash-surface-audit-fix/debian-verification-session-prompt.md` vanished from the worktree (cause undetermined — no deletion command in any retained session record; the auditor's round-2 timeline self-exclusion holds). Restored byte-identical from HEAD (`git restore --worktree`); full tree integrity re-verified via `git status` + complete diff review before commit; explicit staging used; no recurrence after restore.

## Human decisions — slice 8 residual + slice 10 scheduling, 2026-12-22

- **cp -D… PowerShell-alias prefix residual: ACCEPTED as documented residual.** The `cp -D…`/`cp -De…` forms (PS `cp` alias + abbreviated `-Destination`) stay ALLOW, documented in ADR-007 D3 and docs/runtime-environments.md; the ALLOW pins were added to the slice-8 Test-Case. Rationale recorded: real writes only via embedded PowerShell (they error in the guarded Git Bash), and case-insensitive matching cannot distinguish them from the pinned GNU `cp -d` read — both reviewers measured the trade-off as forced. This is an explicit base-regression acceptance (the old rule denied those strings textually).
- **Slice 10 scheduling: WAIT.** The human directed not to start slice 10 (M-9/M-10/M-11) after slice 8; it resumes in a later session.
- **M-10 scope decision (recorded for the future slice-10 session): deny bare `git push` AND `git push <remote>` with no refspec** (both push to the upstream, which on the default branch is the default branch). Feature-branch pushes name a refspec and stay allowed. Implement in slice 10 with red-green + deny samples + rendered/repo tests.

## Human decisions — slice 10 session start (2026-12-22, pre-implementation batch)

- **M-11 scope CONFIRMED (human, session-start batch):** implement the recorded fix
  direction — deny bare `..` and ALL `./`-/`../`-prefixed `rm -rf` targets — accepting
  that benign `rm -rf ./build` becomes DENY (workaround: drop the `./` prefix;
  `rm -rf build/` stays ALLOW, the recorded control). PLUS same-class extensions measured
  while reading the rule, approved in the same batch: `rm -rf .*`/`..*` (dotfile glob,
  incl. `.git`), `rm -rf ~/`/`~/*` (home contents), `rm -rf //` and more slashes
  (multi-slash root) join the denied target alternation — no benign use exists for them.
  Two PRE-EXISTING gaps in the same rm rule measured out of the recorded M-11 scope: the
  flag group matches only short-option clusters (`rm --recursive --force .` ALLOWs) and
  the `$` tail anchor admits trailing tokens (`rm -rf . # comment` ALLOWs) — recorded as
  proposed L-20/L-21 below for a later slice, NOT fixed in slice 10.
- **Proposed L-20 — rm root-delete flag group matches only short-option clusters.**
  `-[a-z]*[rf][a-z]*` cannot match `--recursive`/`--force` (double dash), so
  `rm --recursive --force .` ALLOWs while `rm -rf .` DENYs (measured in the slice-10
  prototyping session, 2026-12-22). Same rule as M-11, different mechanism. Fix would
  need long-option + abbreviation coverage without false-matching `--preserve-root`/
  `--verbose` (both contain r/f) — own slice, own red-green.
- **Proposed L-21 — rm root-delete `$` tail anchor admits trailing tokens.**
  `rm -rf . # comment`, `rm -rf . && echo done`, `rm -rf . 2>/dev/null` ALLOW (measured
  in the slice-10 prototyping session, 2026-12-22) because the target group is followed
  by `[[:space:]]*$`. The slice-8 cp rule learned the same trailing-token lesson (its
  tail anchor ignores trailing flags/redirects/comments); the rm rule never got it. Own
  slice.
- **L-17: go-ahead to schedule as the slice after slice 10** (human, session-start
  batch): reject TAB in `validate.awk`'s `sqsafe` class in
  `skills/vibe-stack-init/scripts/render-templates.sh`; render-behavior change
  (previously-accepted values now abort) with its own red-green + gates.
- **L-18: document-only now** (human, session-start batch): protected dirs starting
  with a non-word char never match — recorded as a known limitation; the rendered-suite
  Part 2b canaries it loudly. Revisit only if a project needs absolute/relative-path
  protected dirs.
- **L-19: document-only** (human, session-start batch): protected-dir verb coverage
  gaps stay in the ADR-006 D4 deliberate-evasion/coverage residual class; no code change.
- **Live `.vibe/` re-render: DEFERRED** (human, session-start batch): no re-render in
  the slice-10 session; the live guard keeps running the stale pre-slice-8 rules until a
  later explicitly-authorized re-render.
- **Degradation-mix coverage gap: DEFERRED** (human, session-start batch): old-lib/new-
  hook and new-lib/old-hook mixes stay unpinned by a repo test; the fail-open
  degradation contract is documented in the template headers.
- **glibc ReDoS probe (slice-8 widened cp tail anchor): blocked-on-Debian** — owned by
  the Debian verification session; not claimed verified on this Windows host.

## Proposed findings recorded — slice 10 review rounds (2026-12-22, security-auditor rounds 1-2)

- **Proposed L-22 — rm root-delete flag group cannot consume the `--` end-of-options
  marker.** `rm -rf -- .` ALLOW (new and base hooks; auditor-measured 2026-12-22; real bash
  deletes the working tree). Same flag-group mechanism as proposed L-20; fix belongs with
  the L-20 slice.
- **Proposed L-23 — rm root-delete misses `~user` home forms.** `rm -rf ~root` ALLOW (new
  and base; auditor-measured) — deletes another user's home directory. The slice-10 M-11
  widening covered `~`, `~/` and `~/*` only (approved list).
- **Proposed L-24 — rm root-delete misses dot-globs beyond `.*`/`..*.** `rm -rf .??*` ALLOW
  (new and base; auditor-measured) — the glob matches `.git`. Slice 10 covered `.*` and
  `..*` only (approved list); wider dot-glob coverage belongs with a future slice.
- **Proposed L-25 — M-10 refspec-less push rule: deliberate-evasion residuals.** Auditor-
  proven live refspec-less pushes that the v2 rule ALLOWs (2026-12-22, round 2): unambiguous
  long-option abbreviations of the argument-taking push options (`git push --rece
  git-receive-pack origin`, `--push-opt ci.skip origin`, `--exe …`), bundled short options
  (`git push -vo ci.skip origin`), and quoted pair arguments (`git push -o "a b" origin`).
  Deliberate-evasion class (no cooperating agent types these accidentally), present at base
  (base had no M-10 rule at all); closing them needs abbreviation-aware pair matching,
  bundling-aware short-option lexing and quote-aware argument lexing — a further slice if
  the human wants M-10 to hold against deliberate evasion. Also recorded in
  docs/runtime-environments.md (quoted-option-arguments bullet) and the Guard-Git-Commit
  template comment.
- **Info — `rm -rf //server/share` ALLOW is pre-existing and was deliberately un-pinned**
  in the slice-10 test after the auditor noted that on Git Bash `//server/share` is a UNC
  root (network share), not a subdirectory; no canary remains. Human may want a decision on
  UNC forms.
- **Proposed L-21 extension (measured, auditor round 1):** the trailing-token mechanism now
  also defeats the new slice-10 M-11 targets — `rm -rf ./ extra`, `rm -rf ./*;echo hi`,
  `rm -rf ../.. # comment` ALLOW (base-identical). Prioritize L-21 in the future rm-rule
  slice.
- **Environment change during the slice-10 session (recorded for verification
  reproducibility):** jq 1.8.2 was installed on this Windows host via WinGet at 2026-12-22
  19:14 local, mid-suite-run — the host previously had jq absent (handoff note). One full
  suite run failed 3 jq-path-conditional tests (L-1/L-2 review rounds) because the
  jq-presence flag was computed before the install and the probes ran after it — a
  mid-run environment transition, not a code regression; re-runs with jq stably present
  (and with jq hidden from PATH) are the verification of record. Hook behavior claims in
  this doc remain conditional on the jq path as documented in lib.sh.

## Fix status — slice 10 (M-9, M-10, M-11), 2026-12-22, branch fix/bash-surface-audit-findings

- **M-9: fixed (measured).** Guard-Shell force-push rule gap bounded to one command
  segment (`[^|;&]*`, was `.*`): separator compounds mentioning --force now ALLOW
  (`git push origin feature-x && echo --force`, `; echo --force`, `| grep --force` —
  all measured DENY pre-fix); every real force-push form still DENYs (slice-4
  quote-concatenation and global-option forms, `-f`, second-segment force pushes, tab
  separation, case variants — security-auditor verified ~20 forms). Newline does NOT
  bound the gap (line-based $rules storage makes a literal newline inexpressible;
  [[:cntrl:]] exclusion would open a tab bypass) — documented jq-absent-only over-deny
  residual, fail-closed direction (lib.sh json_get_str_top truncates at line 1 on the
  jq path, head -n 1; the awk path preserves embedded newlines — verified against
  lib.sh:92,283).
- **M-10: fixed (measured; v2 after security-auditor round 1).** New Guard-Git-Commit
  rule denies refspec-less pushes per the recorded scope decision (bare `git push` AND
  `git push <remote>` with no refspec): a push segment bounded by | ; & # or newline
  carrying at most one operand word denies. Matches against cmd + newline sentinel
  (MSYS2/newlib: a \> word boundary at end-of-string cannot be followed by a $
  assertion — measured on this host; the sentinel makes the bound match a real byte,
  avoiding EOS assertions entirely). v2 (round-1 HIGH fix): the word count excludes
  mandatory-argument pairs of the argument-taking push options
  (-o/--push-option/--receive-pack/--exec/--recurse-submodules), redirection tokens
  and #-comments — the round-1 vectors (`git push -o ci.skip origin`,
  `git push origin # note`, `git push origin 2>/dev/null`, `2>&1 | tee log`) were
  proven by the auditor to execute REAL refspec-less pushes while every guard
  allowed; all now DENY (round-2 re-verified), legit forms still ALLOW. Accepted
  consequences (fail-closed, documented in hook comment + runtime-environments.md):
  single-operand `git push <branch>`; flag-only forms (--tags/--all/--mirror);
  `--repo=<remote> <refspec>` (space form allows correctly); the mention class —
  commands mentioning `git push` deny whenever the text after `push` forms at most
  one operand word up to the next bound, INCLUDING most quoted mentions
  (`git commit -m "fix git push docs"` denies — new over-deny vs base, accepted by
  human decision 2026-12-22 as fail-closed mention class, same class as the existing
  push-to-default rule; only a quote immediately adjacent after `push` blocks the
  match, so `echo "git push"` allows; the operand class must absorb quotes or the
  real `git push "origin"` bypass re-opens). Deliberate-evasion residuals recorded
  as proposed L-25.
- **M-11: fixed (measured; root-glob widening after code-reviewer round 1).** rm
  root-delete target alternation consumes whole target words: bare . and .., all ./-
  and ../-prefixed targets, dot-globs (.* ..*), root-contents globs (/* and
  slash-run variants like //* — `/+\*` alternative, widening approved by human
  decision 2026-12-22 after the code-reviewer measured `rm -rf /*` ALLOW while the
  docs claimed it covered), ~ plus ~/ and ~/*, multi-slash roots (//+). All recorded
  vectors DENY post-fix (./, ./*, ./.git, .., ../, ../.. measured ALLOW pre-fix);
  benign controls ALLOW (build/, .gitignore, ..foo, ..., ~/build, /tmp, /tmp/*,
  rm without -rf). Approved consequence: `rm -rf ./build` DENIES (workaround: drop
  the prefix). `rm -rf / *` (extra operand before the target) measures ALLOW — same
  L-21 trailing-token mechanism (comment-hunter-verified), recorded with L-21.
- **Red-green (measured, three rounds).** Round 1 red on HEAD c60524b: repo suite
  exit 1 — 3 new Test-Cases failed (M-9: 'git push origin feature-x && echo --force'
  denied "force push is not allowed"; M-10: 'git push' allowed; M-11: 'rm -rf ./'
  allowed) + rendered-sample assertions (deny_shell 16 expected/6 got; allow_shell
  11/8; deny_push 11/5). Round 2 red on M-10 v1 (security-auditor HIGH vectors):
  'git push -o ci.skip origin' ALLOW, deny_push samples 14 expected/11 got. Round 3
  red for the rm root-glob widening: 'rm -rf /*' ALLOW, deny_shell samples 17
  expected/16 got. Green on final code: templates suite 114/0 exit 0; full repo
  suite 121/0 exit 0 (118 baseline + 3 new Test-Cases) on BOTH JSON paths.
- **Gates at final green (exact final tree):** repo suite
  `pwsh -NoProfile -File test/run-tests.ps1` exit 0, 121 passed / 0 failed with jq
  present AND 121/0 exit 0 with jq hidden from PATH (awk path) — both JSON paths
  verified on this host; fresh default render exit 0 (138 files) + rendered guard
  suite 24/0 exit 0; protected-values render (PROTECTED_DIR_LIST='references/')
  exit 0 + rendered suite 30/0 exit 0; project-local `bash test/vibe-config.tests.sh`
  15/0 exit 0 (stale live .vibe/ untouched — re-render deferred per human decision).
  No stack/ edits → no manifest regen.
- **Human decisions (second batch, 2026-12-22, code-reviewer Required items):**
  (1) quoted-mention over-deny (`git commit -m "fix git push docs"` DENY, new vs
  base) ACCEPTED as fail-closed mention class — docs corrected to the actual rule,
  vectors pinned; (2) rm root-glob widening APPROVED — `/+\*` alternative added
  (denies `rm -rf /*` and `//*`; `/tmp/*` stays ALLOW), red-green round 3 above;
  (3) the mid-session WinGet jq 1.8.2 install (19:14 local) confirmed INTENTIONAL —
  stale 'jq absent on this host' comments updated (3 sites in
  test/templates.tests.ps1), both-path verification recorded above.
- **Review rounds:** security-auditor round 1 — REQUEST CHANGES (HIGH: M-10 v1
  bypassed by flag-argument forms, trailing comments, redirections — each proven
  with real pushes against a live remote; LOWs: unrecorded rm gaps, mention-class
  doc overstated, //server/share pin) → v2 fix + recordings → round 2 APPROVE (all
  ordinary-form vectors DENY, allow controls ALLOW, zero regressions; remaining
  abbreviation/bundling/quoted-arg bypasses recorded as proposed L-25).
  Code-reviewer round 1 — REQUEST CHANGES (Required: 'quoted mentions allow' claim
  measurably false + new over-deny vs base; `rm -rf /*` mis-documented as covered;
  Optional: allow-probe exit-code checks, engine-claim softening, stale jq comments,
  vacuous-pin label) → human decisions above → all addressed (exit-code assertions
  added to the three new allow loops; 'git push origin main' labeled as
  pre-existing-rule pin; engine claim softened; 3 stale jq comments updated).
  Comment-hunter — 1 required (M-10 Test-Case comment still carried the false
  quoted-mention claim; reworded) + recommended trims (v1→v2 narration deleted from
  the template comment; provenance/status parentheticals trimmed; redirection-class
  wording nit; `/ *` mechanism reworded to the L-21 trailing-token anchor;
  duplicate decision-provenance clause collapsed) + 1 additional stale jq comment
  found and fixed; no MUST-KILL refactors issued; all comment blocks
  paren-balance-verified programmatically. All findings addressed.
- **Rollout note:** unchanged from slice 8 — rendered hooks are project-owned;
  already-rendered projects keep legacy rules until re-rendered or hand-edited.
  This repo's live .vibe/ re-render remains deferred (human decision, session-start
  batch). "Merged" ≠ "deployed everywhere"; lib.sh is stack-generic (refreshed by
  vibe-stack-update) while rendered hooks are project-owned.
- **Open items after slice 10 (each needs its own go-ahead):** L-17 TAB rejection
  (go-ahead given at session start — next slice); L-18 document-only (decided);
  L-19 document-only (decided); proposed L-20..L-25 recorded for future slices
  (L-21 prioritized — it now also defeats the new M-11 targets); glibc ReDoS probe
  blocked-on-Debian; degradation-mix coverage deferred (decided); live .vibe/
  re-render deferred (decided); UNC `//server/share` forms — human may want a
  decision (info note in the recordings section).

## Audit status — consolidated (as of slice 10, HEAD `a06ab7b`, 2026-12-22)

Single-view ground truth for the next session. Per-slice detail lives in the
"Fix status — slice N" sections above; this table maps every finding ID to its
current status. Statuses: **fixed** (slice reference), **no-finding** (disproven),
**accepted residual** (human decision recorded), **scheduled** (slice assigned),
**recorded-proposed** (future slice, needs go-ahead).

| ID | Finding (short) | Status | Reference |
|----|-----------------|--------|-----------|
| H-1 | placeholder injection via rendered values | fixed | slice 3, ADR-005 (context-restricted values + lossless escaping) |
| H-2 | `\uXXXX` mangling in awk JSON fallback | fixed (ASCII < 0x80) | slice 2 (lib.sh index-based hexval); non-ASCII stays literal — documented residual, project-added non-ASCII rules re-open it |
| H-3 | manifest hashes CRLF worktree bytes | fixed | slice 1, ADR-004 D1/D2 (LF-normalized hashing) |
| H-4 | `\r\r\n` corruption of non-.sh rendered targets | fixed | slice 1 |
| M-1 | git global options hide push/commit from patterns | fixed | slice 4 (GIT_GLOBAL_OPTS, mandatory args) |
| M-2 | quotePath mangles non-ASCII staged names | fixed | slice 4 (NUL-separated -z listing) |
| M-3 | signal traps kill cleanup / misreport | fixed | slice 5 (EXIT-only traps) |
| M-4 | mawk compatibility concern | no-finding | slice 7 — Debian measured mawk 1.3.4 + gawk 5.2.1 both pass 117/0, jq present and absent |
| M-5 | stale install instructions in branch-rewritten doc | fixed | slice 6a |
| M-6 | `json_escape` emits invalid JSON for C0 controls | fixed | slice 6a (\u00XX escaping) |
| M-7 | Find-Bash can resolve WSL System32 bash.exe | fixed | slice 6c (curated Git candidates first) |
| M-8 | engine `hexval` b-f digits wrong | fixed | slice 9 (index-based, mirrors lib.sh) |
| M-9 | force-push `.*` crosses command separators | fixed | slice 10, commit `a06ab7b` (`[^|;&]*` gap) |
| M-10 | bare `git push` bypasses push-to-default rule | fixed | slice 10, commit `a06ab7b` (new refspec-less rule, v2 after review) |
| M-11 | rm root-delete misses multi-char dot targets | fixed | slice 10, commit `a06ab7b` (+ root-glob widening `/*` `//*`) |
| L-1 | spawn hook fails closed on malformed payload | fixed | slice 6b |
| L-2 | `json_get_str` reads keys anywhere in payload | fixed | slice 6b (scoped extraction); legacy anywhere-semantics remains for post_agent hooks / old-lib degradation — documented |
| L-3 | rule line without TAB silently no-ops | fixed | slice 6b (render validation + loop skip) |
| L-4 | `.gitattributes` pin gaps | fixed | slice 1 |
| L-5 | CHANGELOG released headings under Unreleased | fixed | slice 6a |
| L-6 | stale hook-writing rules in runtime-environments.md | fixed | slice 6a |
| L-7 | vacuous-pass sample assertions | fixed | slice 6b (non-empty guards) |
| L-8 | repo-suite coverage gaps | fixed | slice 6c |
| L-9 | "parsed strictly" header overstated | fixed | slice 6c |
| L-10 | `json_esc` escapes only `\` and `"` | fixed | slice 6a |
| L-11 | analyze-agents-md `set -e` abort on corrupt HEAD | fixed | slice 6a |
| L-12 | symlinks / copy-tree semantics in stack/ | accepted residual | slice 6a fixed the copy-tree aspect; symlinks ACCEPTED as residual (human decision, Debian session 2026-12-22) |
| L-13 | hashjoin fixed-width parse breaks on escaped filenames | fixed | slice 6a |
| L-14 | `set -u` + empty arrays on bash ≤ 4.3 | idiom fixed; concern accepted out of scope | slice 6c applied the `${arr[@]+...}` idiom; bash ≤ 4.3 itself OUT OF SCOPE (human direction 2026-12-22, ADR-002 targets ship ≥ 4.4) |
| L-15 | Session-Context swallows git errors outside a repo | fixed | slice 6a |
| L-16 | plan prescribes rewrite its own header records as done | fixed | slice 6a |
| — | slice-1 residual: protected-`references/` rule text-matches any path (false positives on reads/mentions) | fixed | slice 8, ADR-007 (write-target-per-verb-class rules) |
| residual (a) | `\u0000` wire form | accepted residual | bash variables cannot hold NUL; documented in lib.sh |
| residual (b) | `\uXXXX` in key names | accepted residual | human decision 2026-12-22; live-wire reachability documented unreachable; bites hand-crafted payloads on jq-absent machines only |
| residual (c) | duplicate-key first-wins vs last-wins | accepted contract | human decision 2026-12-22; Vibe parses tool_input before hooks see it |
| — | 3 items in "Judged acceptable (no action)" | no action | historical `sh` references; TEST_COMMAND trust tradeoff (worth an ADR-002 note) |
| L-17 | TAB in PROTECTED_DIR_LIST passes render validation | fixed | slice 11 (commit `6e16dc6`): TAB rejected class-wide in `sqsafe` (render-templates.sh:525), message names tab; red-green + gates in the slice-11 status section below |
| L-18 | protected dirs starting with non-word char never match | documented (known limitation) | slice 11: note in docs/runtime-environments.md protected-dir section; measured no-op rules + Part 2b canary (rendered suite rc=1); no code change per human decision |
| L-19 | protected-dir verb coverage gaps | documented (accepted residual) | slice 11: entries in docs/runtime-environments.md "What the matrix cannot see" list (ADR-006 D4 class); all vectors re-measured ALLOW; no code change per human decision |
| L-20 | rm flag group matches short-option clusters only | recorded-proposed | future rm-rule slice, needs go-ahead |
| L-21 | rm `$` tail anchor admits trailing tokens | recorded-proposed | future rm-rule slice, **prioritized** — also defeats the slice-10 M-11 targets (`rm -rf ./ extra`, `rm -rf / *`) |
| L-22 | rm flag group cannot consume `--` | recorded-proposed | future rm-rule slice (with L-20) |
| L-23 | rm misses `~user` home forms | recorded-proposed | future rm-rule slice |
| L-24 | rm misses dot-globs beyond `.*`/`..*` (`.??*`) | recorded-proposed | future rm-rule slice |
| L-25 | M-10 deliberate-evasion residuals (abbreviations, bundling, quoted pair args) | recorded-proposed | future slice if M-10 should hold against deliberate evasion; auditor-proven live, present at base |
| L-26 | sqsafe accepts C0 controls beyond ' \n \r TAB via \u00XX escapes | recorded-proposed | slice-11 security-auditor (pre-existing at HEAD, measured); future slice rejecting all C0 in sqsafe, or ADR-005 acceptance — needs go-ahead |
| L-27 | fail() interpolates the values.json key unescaped into the error JSON | recorded-proposed | slice-11 security-auditor (pre-existing at HEAD, measured); future slice json-escaping the name — needs go-ahead |

**Open non-finding items (not audit findings):** glibc ReDoS probe for the slice-8
widened cp tail anchor — blocked-on-Debian (owned by the Debian verification session);
degradation-mix coverage (old lib.sh + new hooks and vice versa) — deferred by human
decision; live `.vibe/` re-render — deferred, needs explicit human authorization; UNC
`//server/share` rm forms — possible human decision (info note in the recordings
section); PR rollout note — lib.sh is stack-generic while rendered hooks are
project-owned, "merged" ≠ "deployed everywhere".

**Verification of record at HEAD `6e16dc6` (slice 11):** repo suite 124 passed / 0
failed exit 0 on BOTH JSON paths (jq 1.8.2 present via WinGet, and hidden from PATH
via the WinGet filter — filter verified to hide jq); fresh default render exit 0
(138 files) + rendered guard suite 24/0; protected-values render exit 0 + rendered
suite 30/0; project-local guard suite 15/0 (stale live `.vibe/`, re-render deferred).
Supersedes the slice-10 record at HEAD `a06ab7b` (121/0, including its mid-session
jq-install transition note); earlier slice sections retain their own records.

## Fix status — slice 11 (L-17 TAB-in-sqsafe render validation; L-18/L-19 documentation), 2026-12-22, branch fix/bash-surface-audit-findings

- **L-17: fixed-in-slice-11 (measured).** Re-verified pre-fix on HEAD `174f0bb`: a values.json entry whose DECODED value contains a TAB via the JSON escape form (`{"PROTECTED_DIR_LIST": "a\tb/"}`) rendered rc=0 / ok:true (138 files written) — the raw-TAB-byte form is already rejected at parse time (L-9 hardening: `PARSE_ERROR: raw control char in string`, rc=1), so the escape form was the gap. The decoded TAB landed in the rendered hook (line 87: `IFS=', ' read -ra protectedDirs <<< 'a<TAB>b/'` — real TAB byte per `od -c`) and at runtime the rules loop (`while IFS="$VIBE_TAB" read -r pat reason`, templates/hooks/Guard-Shell-Command.sh.template:129; `VIBE_TAB=$'\t'` stack/hooks/lib.sh:26; `regex_escape` lib.sh:299 passes TAB through) split pattern/reason early, truncating the pattern: probe `cp /tmp/x apple/y` → false DENY whose reason is the post-TAB pattern remainder; sanity controls (`git status`, `cp /tmp/x /tmp/y`) ALLOW. Fix per the recorded direction: `validate.awk`'s `sqsafe` check (skills/vibe-stack-init/scripts/render-templates.sh:525, comment :522-524) now also rejects TAB (`index(val, "\t") > 0`); the fail message now reads "single quote, tab or newline not allowed in this value". Class-wide per `classof` (:492) — FIXTURE_DIR_LIST, PROTECTED_DIR_LIST, PERSONA_NAME_LIST, EPHEMERAL_DIRS, FORBIDDEN_STAGED_FILE, FORBIDDEN_STAGED_FILE_NONASCII — so previously-accepted TAB values in all six now abort the render (render-behavior change pre-authorized in "Human decisions — slice 10 session start"). Post-fix measured: TAB form → rc=1, `{"ok":false,"error":"invalid value for PROTECTED_DIR_LIST: single quote, tab or newline not allowed in this value"}`, 0 files written; well-formed six-name values → rc=0 (138 files). `skills/` files are not manifest entries → no manifest regen.
- **Red-green (measured).** Three new Test-Cases in test/templates.tests.ps1 (inserted after the L-3 block): (1) `L-17: a TAB in PROTECTED_DIR_LIST aborts the render (exit 1, ok:false, names the value, nothing written)` and (2) `L-17 pin: a TAB in any other sqsafe-class value also aborts the render (FIXTURE_DIR_LIST)` both FAILED on unfixed HEAD `174f0bb` (the render succeeded: ok:true, written:3 — evidence log /c/tmp/slice11/red-suite.log; that run was stopped at 49/124 tests after the evidence was captured, the remaining tests being baseline paths re-run green in the slice-11 gates append below) and PASS post-fix; (3) `L-17 pin: well-formed sqsafe values still render (no over-rejection)` PASSES pre- and post-fix by design. The runtime symptom itself was pinned pre-fix by direct probe (above); post-fix the render aborts, so the repo tests pin the abort.
- **Adjacent validation paths checked — no scope expansion, no new findings.** (a) FORBIDDEN_COMMAND_RULES multi-TAB rule lines (L-3 path): measured harmless — a value `git status<TAB>reason one<TAB>extra tab here` renders rc=0 and the deny reason round-trips as `reason one<TAB>extra tab here` (interior TAB preserved in the reason by the two-variable `read`, json_escape'd on output per M-6); the pattern side cannot contain a TAB by construction (first-TAB split). (b) dqsafe class: measured inert — `MERGE_POLICY="a\tb"` renders rc=0, the TAB lands inside a double-quoted `emit_deny` string (rendered hook passes `bash -n`), no TAB-separated transport is involved.
- **L-18: documented-in-slice-11 (known limitation; no code change — human decision "document-only now").** Known-limitation note written into docs/runtime-environments.md (protected-dir section): a PROTECTED_DIR_LIST entry starting with a non-word char (`/abs/path`, `./rel`) renders fine but every generated rule is a no-op (the `\<` anchor immediately before a non-word char can never match). Every claim re-verified measured on fresh renders at HEAD `174f0bb`: `PROTECTED_DIR_LIST='/tmp/x/'` renders rc=0 while `cp /tmp/y /tmp/x/z` and `rm /tmp/x/z` both ALLOW; the rendered-suite Part 2b canary fires loudly (rendered suite rc=1, 26 passed / 4 failed — all four per-dir write samples FAIL naming `/tmp/x`, the read sample PASSes).
- **L-19: documented-in-slice-11 (residual list; no code change — human decision "document-only").** Entries added to the "What the matrix cannot see" protected-dir bullet in docs/runtime-environments.md (ADR-006 D4 deliberate-evasion/coverage class; `cpi` already noted in ADR-007 D3). Every listed vector re-measured ALLOW on a fresh render at HEAD `174f0bb` (PROTECTED_DIR_LIST='references/') while the `cp`/`rm`/`echo >` controls DENY: `install`, `dd of=`, `printf >`, `find -delete`, `find -exec rm`, `xargs rm`, `cpi`, backslash splitting (`cp /tmp/y referen\ces/z`), variable indirection (`d=references; cp /tmp/y $d/z`), echo `&>` / `>|` redirect forms.
- **Gates and persona passes: recorded in the slice-11 gates append below.**

- **Correction to the red-green bullet above (append-only record, same slice):** the first version of pin (2) had a value typo — `"te`st/"` (backtick before 's', which PowerShell collapses, so the values file contained `test/` with NO TAB; measured bytes 74-65-73-74-2F). Its pre-fix FAIL therefore did not exercise the TAB path and was invalid red-green evidence; a post-fix gate run (stopped at 118/124 tests, exactly one failure — this pin) caught it. The pin was corrected to `"a`tb/"` (real TAB, measured bytes 61-09-62-2F) and re-verified red-green at behavior level: unfixed engine (HEAD, extracted via `git show`) + the corrected PowerShell-built values file → render ok:true written:138 (the test's abort assertion fails pre-fix = valid RED); fixed engine → ok:false abort naming FIXTURE_DIR_LIST and tab (GREEN). Pin (1) was unaffected (its value always carried a real TAB; its full-suite RED evidence above stands). All gates were re-run on the corrected diff — see the slice-11 gates append below.

## Proposed findings recorded — slice 11 review rounds (2026-12-22, security-auditor; both LOWs measured pre-existing at HEAD 174f0bb, byte-identical on the HEAD engine — NOT introduced by the slice-11 diff; recorded for human triage, no code changed)

- **Proposed L-26 — sqsafe accepts C0 controls other than ' \n \r TAB via \u00XX escapes.** `unescape()` decodes any `\u00XX` < 0x80 via `sprintf("%c", v)` (render-templates.sh:172-176); the sqsafe check (:525) rejects only `'`, `\n`, `\r`, `\t`. Measured by the auditor: `{"PROTECTED_DIR_LIST": "a\u0000b/"}` renders rc=0 with a real NUL byte in the rendered hook (line 87); at runtime bash drops the NUL, so the validated value ≠ the executed value (probe `cp /tmp/x ab/y` → DENY naming 'ab'). Impact limited (the values.json author already controls the whole string; not an injection vector) — a validation-completeness gap adjacent to L-17. Auditor recommendation: a future slice rejecting all C0 controls in sqsafe, or recording the acceptance in ADR-005. Needs human go-ahead.
- **Proposed L-27 — fail() interpolates the untrusted values.json key into the error JSON unescaped.** render-templates.sh:496-498 printf's `name` raw into the ok:false error string. Measured by the auditor: a key like `EVIL","ok":true,"x":"` with value `{{}}` produces stdout carrying a duplicate-key `ok:true` while the exit code is 1 and 0 files are written (byte-identical on the HEAD engine — pre-existing; the slice-11 diff only lengthened the reason string). Error-contract forgery only; requires a caller that trusts the `ok` field over the exit code. Auditor recommendation: a future slice json-escaping `name` in `fail()`. Needs human go-ahead.
- **INFO (no new ID; pre-existing, ADR-005-accepted):** `ref:defaults.json#…` entries in values.json resolve through `lookup()` while validate.awk sees only the pre-resolution string (render-templates.sh:419-425) — laundering is mechanically live, but every shipped defaults.json value carrying class-rejected characters aborts fail-closed at the `bash -n` guard (auditor-measured, identical on HEAD), and shipped defaults.json contains no TAB anywhere (measured), so the slice-11 TAB check cannot be bypassed via this path within the threat model. ADR-005 Consequences already records this residual as accepted (engine-invocation trust, out of threat model).
- **ADR-005 D1 addendum written this slice** (docs/adr/ADR-005-render-time-value-validation.md, Consequences section): records the TAB rejection + the six-name sqsafe class, per the security-auditor's recommendation (the D1 bullet text itself was left untouched as the historical decision record).
- **Security-auditor verdict: APPROVE** (0 Critical/High/Medium; the two LOWs above are pre-existing follow-ups). Bypass probes all measured closed: `\t`, `\u0009`, raw TAB byte (L-9 parse error), `\U0009`/`\x09` (invalid escape), all six sqsafe names, duplicate keys, nested/case-variant names (inert — comment default renders), forged values.tsv transport (unreachable from values.json post-L-9). No over-rejection found; no new paths opened.
- **Code-reviewer verdict: APPROVE** (0 Critical/Required). Optional notes: awk portability of `index(val, "\t")` measured on gawk 5.4.2 only, inferred for mawk/BWK/busybox (same construct class as the already-shipped `\n`/`\r` disjuncts; a mawk smoke run on a Linux runner would close it — consistent with the slice-7/M-4 residual); style suggestion to split the L-19 residual bullet into sub-bullets (declined — minimal diff); pre-existing nit that the fail message says "newline" while also rejecting `\r` (no action).

## Slice 11 gates + review summary (append, 2026-12-22; run on the final diff — engine fix + 3 tests + all docs)

- **Repo suite** (`pwsh -NoProfile -File test/run-tests.ps1`): exit 0, **124 passed / 0 failed** on BOTH JSON paths — jq 1.8.2 present (log /c/tmp/slice11/final-suite-jq.log) and with jq hidden from PATH via the WinGet filter (log /c/tmp/slice11/final-suite-nojq.log; filter verified to hide jq: `command -v jq` empty under the filter, present without). 121 baseline + 3 new L-17 Test-Cases.
- **Fresh default render:** exit 0, 138 files + rendered guard suite **24/0** exit 0 (log /c/tmp/slice11/final-gates-3-4-5.log).
- **Protected-values render** (`PROTECTED_DIR_LIST='references/'` via a -Values file): exit 0 + rendered suite **30/0** exit 0 (same log).
- **Project-local `bash test/vibe-config.tests.sh`:** **15/0** exit 0 (tests the stale live `.vibe/` copy; re-render still deferred).
- **Personas:** security-auditor **APPROVE** (all bypass probes measured closed — `\t`, `\u0009`, raw byte, case variants, all six names, duplicate keys, forged transport; 2 pre-existing LOWs recorded as proposed L-26/L-27 above; ADR-005 D1 addendum written per its recommendation); code-reviewer **APPROVE** (0 Critical/Required; optionals recorded above); comment-hunter — 1 contradiction found and **fixed** (the L-17 comment at render-templates.sh:522 overclaimed the TAB-truncation mechanism for all six sqsafe names; corrected to name PROTECTED_DIR_LIST + class-wide defense-in-depth), 0 deletable comments, 0 MUST-KILL refactor targets.
- **Red-green record:** pin (1) full-suite RED pre-fix (/c/tmp/slice11/red-suite.log); pin (2) corrected mid-slice after the value-typo incident (correction append above) and re-verified RED via the unfixed HEAD engine (extracted with `git show`) + GREEN via the fixed engine; pin (3) passes pre/post by design. Post-fix behavior measured directly: TAB forms abort rc=1, ok:false, naming the value and tab, 0 files written; well-formed six-name values render rc=0 (138 files).

## Documentation currency follow-up (append, 2026-12-22, human direction)

- Human directed an in-place refresh of three doc spots after slice 11 (commit `6e16dc6`): (1) the plan doc's Status header (docs/plans/bash-project-surface/bash-surface-audit-fix/bash-project-surface-audit-fix-prompt.md) — was "Slice 7 is the next task", now records slices 0–11 done + the post-slice-11 queue; (2) the consolidated status table above — L-17/L-18/L-19 rows updated to their slice-11 outcomes, L-26/L-27 rows added, verification-of-record updated to HEAD `6e16dc6` (the append-only rule is waived for this table by this direction; all earlier appends remain untouched); (3) ADR-005 D1's `sqsafe` bullet amended inline (TAB + six names) with the Consequences addendum reworded to match. This supersedes the slice-11 status line above that said the D1 bullet was "left untouched as the historical decision record".
- The delta is docs-only (docs/plans/, docs/analyses/, docs/adr/); no test reads these files' content (verified by grep over test/ — docs appear only in comments and string literals), and rendering does not read docs/ (the install map covers templates/ + stack/ only), so the slice-11 gate set stands.
