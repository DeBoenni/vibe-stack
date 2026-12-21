# Plan: bash modernization follow-up — remaining optimizations for project-surface scripts

> **Status: executed (2026-12-21).** Implemented on `feat/bash-project-surface` in commits
> 8698937–ee93296 (slices per section 6; S5 had no applicable sites — every heredoc in
> scope contains `$` or single quotes, so the plan's keep-rule keeps them all; the log.sh
> S2 item was folded into the C1/C2 slice to avoid editing the file twice). Verification
> 2026-12-21 (Windows + Git Bash): repo suite green after every slice —
> `pwsh -NoProfile -File test/run-tests.ps1`, **34 passed / 0 failed**; old-vs-new render
> engine A/B byte-identical across 8 scenarios; rendered hooks smoke-tested under
> `set -u`; analyze-agents-md.sh A/B byte-identical across 6 scenarios. Not yet done:
> the Ubuntu/WSL run (section 7 step 6: mawk two-file `-f` smoke test) — tracked in
> [ideas/linux-distro-runtime-testing](../../ideas/linux-distro-runtime-testing.md).
> Scope decisions recorded during execution: echo→printf limited to the C2 files (the
> section-7 "zero echo" audit criterion is met for those files only); version bumped
> 0.5.0 → 0.5.1 (patch, no migrations note). Findings during execution: three
> `[[ ]] &&` assignment statements in render-templates.sh would have aborted under
> `set -e` (converted to if-forms, commit 52a8ba4); the old `re_match_i` `local -` form
> leaks `nocasematch` into the sourcing shell on Git Bash 5.3.20 (fixed by the L2
> subshell form, commit 911a4aa).

## 1. Background

The bash-project-surface branch switched all project-surface scripts from POSIX sh to bash
(shebangs, `[[ ]]`, `<<<` herestrings, `re_match` via `[[ =~ ]]`). This plan covers what that
pass did not reach: two scripts missed entirely, one file has wrong line endings, six
pipe-to-while subshell patterns remain, one latent unbound-variable bug surfaced during
decision verification (C4), and a set of external-command calls can collapse
into bash builtins.

### Scripts in scope

| File | Lines | State after Phase 2 |
|---|---|---|
| `skills/vibe-stack-init/scripts/render-templates.sh` | 590 | Partially modernized |
| `skills/vibe-stack-init/scripts/analyze-agents-md.sh` | 80 | Partially modernized |
| `stack/hooks/lib.sh` | 75 | Modernized |
| `stack/hooks/Session-Context.sh` | 29 | Modernized |
| `stack/skills/idea-refine/scripts/idea-refine.sh` | 15 | **Not modernized** |
| `stack/skills/show-me-your-work/scripts/log.sh` | 42 | **Not modernized, CRLF endings** |
| `templates/hooks/Guard-Git-Commit.sh.template` | 72 | Modernized |
| `templates/hooks/Guard-Shell-Command.sh.template` | 47 | Modernized |
| `templates/hooks/Review-Verdict-Notice.sh.template` | 19 | Modernized |
| `templates/hooks/Run-Fast-Checks.sh.template` | 28 | Modernized |
| `templates/hooks/Run-Tests-After-Test-Engineer.sh.template` | 22 | Modernized |
| `templates/hooks/Validate-Subagent-Spawn.sh.template` | 49 | Modernized |
| `templates/tests/vibe-config.tests.sh.template` | 212 | Modernized |

## 2. Critical findings

### C1. CRLF line endings in `log.sh`

`stack/skills/show-me-your-work/scripts/log.sh` has CRLF line terminators. `.gitattributes`
pins `*.sh text eol=lf`. On Linux/macOS, bash aborts with `$'\r': command not found`.
Fix: `dos2unix stack/skills/show-me-your-work/scripts/log.sh` and verify with `file`.

### C2. Two scripts missed the modernization pass

`idea-refine.sh` and `log.sh` still use POSIX `[ ]` and `echo`, inconsistent with every
other script on the branch:

| File:Line | Current | Replacement |
|---|---|---|
| `idea-refine.sh:8` | `if [ ! -d "$IDEAS_DIR" ]` | `if [[ ! -d $IDEAS_DIR ]]` |
| `idea-refine.sh:10,12,15` | `echo "..."` | `printf '%s\n' "..."` |
| `log.sh:6` | `if [ "$#" -ne 6 ]` | `if [[ $# -ne 6 ]]` |
| `log.sh:15` | `if [ -n "$logdir" ] \|\| [ ... ]` | `if [[ -n $logdir && $logdir != . && ! -d $logdir ]]` |
| `log.sh:21` | `if [ ! -s "$logfile" ]` | `if [[ ! -s $logfile ]]` |

`idea-refine.sh` also lacks the standard header comment block the other scripts carry.

### C3. Pipe-to-while subshell patterns (6 occurrences)

In bash, `command | while read ...` runs the loop in a subshell. Variable assignments inside
the loop are lost when it exits. All six sites work today only because output is captured
via `$(...)` or redirected to a file — they break silently if anyone adds a variable
assignment inside the loop later.

| File:Line | Pattern | Fix |
|---|---|---|
| `Guard-Git-Commit.sh.template:49` | `deny=$(git diff --cached --name-only \| while ...)` | `while ... done < <(git diff --cached --name-only)` |
| `vibe-config.tests.sh.template:160` | `printf \| while` in `run_shell_samples` | `while ... done < <(printf '%s\n' "$_samples")` |
| `vibe-config.tests.sh.template:175` | `printf \| while` in `run_spawn_samples` | same |
| `analyze-agents-md.sh:54` | `printf \| while` | `while ... done < <(printf '%s\n' "$items")` |
| `render-templates.sh:485` | `find \| sort \| while` | `while ... done < <(find "$src" -type f \| LC_ALL=C sort)` |
| `vibe-config.tests.sh.template:99` | `grep \| tr \| while` | `while ... done < <(grep -oE ... \| tr -d '\`')` |

Note: `Guard-Git-Commit.sh.template:49` is the trickiest. The loop body sets `found=1` and
prints the deny reason; the result is captured via `$(...)`. Converting to process
substitution requires restructuring: collect the deny reason in a variable set inside the
loop (now safe in the current shell), then emit after the loop. This restructure must also
resolve the unbound `found` variable (C4 below) before S4 adds `set -u`.

### C4. Unbound `found` variable in `Guard-Git-Commit.sh.template` (found 2026-12-21)

Line 50 reads `[[ -n $found ]]` before `found` is ever assigned (first assignment is line 63,
`found=1`). Today this works by accident: an unset variable expands to empty. Verified by
simulation on Git Bash: under `set -u` the loop aborts on the first iteration with
`found: unbound variable` (exit 1 in a script file).

Consequence if S4 landed first: the hook exits non-zero, Vibe fails open, the commit
proceeds, and the guard silently stops denying forbidden staged files, with only a UI
warning as trace.

Fix: the C3/M1 restructure of this file eliminates the `found` flag (collect the deny
reason in a variable, break on match). If C3 is applied minimally without M1, initialize
`found=''` before the loop instead. S4 (`set -u`) lands only after this is resolved. The
bug is also the strongest argument for `set -u`: it is exactly the bug class it catches.
No other use-before-assignment was found in the remaining templates by read-through; the
pwsh suite exercises rendered hooks with sample payloads and would catch any missed.

## 3. High-value simplifications

### S1. Triplicated awk functions in `render-templates.sh`

`hexval()` and `unescape()` (~30 lines each, identical) appear **three times** — at lines
201, 250, and 415 — once per embedded awk program (`json.awk`, `plan.awk`, `render.awk`).
Fix: write the shared functions once to `$work/jsonlib.awk` and invoke as
`awk -f "$work/jsonlib.awk" -f "$work/json.awk"` (likewise for the other two programs).
Saves ~60 lines and eliminates the triplicate-maintenance hazard.

Mechanism decided 2026-12-21: repeated `-f` is accepted. Verified by direct test on Git
Bash (GNU Awk 5.4.2): a function defined in one `-f` file resolves from another; POSIX
specifies concatenation semantics for repeated `-f`. macOS is not a supported target
(user decision, consistent with the bash-project-surface target list), so the BWK awk
question is dropped. One awk on supported targets remains unverified in this session:
mawk, the Debian/Ubuntu default. Cover it with a two-file `-f` smoke test in the planned
Ubuntu/WSL verification run (section 7), or sidestep entirely with runtime concatenation
(`cat jsonlib.awk json.awk > combined.awk`, single `-f`), which works on every awk.

Research note (recorded, not adopted as a decision): priority optional — the duplicated
functions are stable solved-problem code and the pwsh suite would likely catch drift; the
natural moment to dedup is the next edit to `unescape`/`hexval`.

### S2. Replace external commands with bash builtins

| Pattern | Occurrences | Bash replacement |
|---|---|---|
| `tr ',' ' '` for list parsing | 5x (Guard-Shell-Command:32, Guard-Git-Commit:48, Validate-Subagent-Spawn:30 area, vibe-config.tests:96, Session-Context area) | `IFS=',' read -ra arr <<< "$list"` then iterate `"${arr[@]}"` |
| `tr '\t\n\r' ' '` (log.sh:34) | 1x | `v=${1//[$'\t\n\r']/ }` |
| `sed 's/, */ /g'` (Validate-Subagent-Spawn:30) | 1x | `personas=${PERSONA_NAME_LIST//, / }` |
| `sed 's/^ *//; s/ *$//'` trim | 3x | `var="${var#"${var%%[![:space:]]*}"}"; var="${var%"${var##*[![:space:]]}"}"` |
| `wc -l \| tr -d ' '` (Session-Context:16) | 1x | `count=$(grep -c . <<< "$status")` |
| `cut -d: -f2-` (analyze-agents-md:59) | 1x | `txt=${hit#*:}` |
| `grep ... \| cut -f2` (render-templates:531-532, 562-563) | 4x | `awk -F'\t' '$1 == "SEEN" { print $2 }'` directly |

Each replacement removes a fork+exec per invocation. In hooks that run per tool call, this
is also a small latency win.

### S3. PID-based temp file in `vibe-config.tests.sh.template`

Lines 120–124 use `$repoRoot/.vibe-config-tests.tmp.$$` (PID-based). Every other script uses
`mktemp`. PID-based names are predictable and leave stale files on kill -9. Fix: replace
with `tmpfile=$(mktemp)` and trap cleanup.

### S4. Standardize `set` flags

Current state is inconsistent:

| Script | Flags |
|---|---|
| `render-templates.sh` | `set -u` |
| `analyze-agents-md.sh` | `set -u` |
| `idea-refine.sh` | `set -e` |
| `log.sh` | `set -euo pipefail` |
| All 6 hook templates + `Session-Context.sh` + `lib.sh` | none |
| `vibe-config.tests.sh.template` | none |

Proposal:
- **Hook scripts and hook templates:** `set -u` only. The fail-open contract (exit 0 on any
  error) means `set -e` is actively dangerous — a failing grep would abort the hook with a
  non-zero exit, which Vibe treats as a hook crash. `set -u` catches unset-variable bugs
  without changing the exit-code contract.
- **Tooling scripts** (`render-templates.sh`, `analyze-agents-md.sh`, `idea-refine.sh`,
  `log.sh`): `set -euo pipefail`. These are run by a human or by init; failing loud is correct.
- **`vibe-config.tests.sh.template`:** `set -u`. Test scripts count failures explicitly;
  `set -e` would abort on the first failing assertion instead of reporting all failures.

Decision 2026-12-21 (adopted as proposed, with two amendments):
- Hooks get `set -u` via **`lib.sh`**, not per-template: every hook sources lib.sh;
  templates only reach new renders (hooks are project-owned, never overwritten), while
  lib.sh reaches all projects on update. Recorded caveat: lib.sh is class generic, so
  this changes behavior of project-owned hooks at update time; the failure direction is
  safe (UI warning, not a block) and no deployed projects exist (D4).
- **Sequencing constraint:** S4 lands only after the Guard-Git-Commit restructure (C3 site
  + M1) has resolved the unbound `found` variable (C4). An unbound variable in a script
  file exits 1 (verified on Git Bash); non-zero means fail-open with UI warning per the
  hooks.toml contract, which is why the C4 bug would have disabled the guard silently
  while appearing to work.

### S5. Heredoc for simple string assignment

`var=$(cat <<'EOF' ... EOF)` appears in Guard-Shell-Command.sh.template:22,
Guard-Git-Commit.sh.template:39, and 5x in vibe-config.tests.sh.template:137-155. For
multi-line literal strings, `var=$'line1\nline2\n...'` or `printf -v var '%s\n' line1 line2`
is lighter. Keep heredocs where the content includes `$` or backticks that must not be
expanded (the quoted `<<'EOF'` delimiter already handles this; `$'...'` does not).

### S6. Factor out the `dirname "$0"` pattern

Eight files repeat `. "$(dirname "$0")/lib.sh" 2>/dev/null || exit 0`. Add to `lib.sh`:

```bash
# hook_lib_dir — absolute path of the directory containing the sourcing script
hook_lib_dir() { CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P; }
```

Hooks then use `. "$(hook_lib_dir)/lib.sh" 2>/dev/null || exit 0`. Note: `BASH_SOURCE[0]`
inside lib.sh refers to lib.sh itself, so the helper must be called from the hook before
sourcing, or lib.sh must expose the dir of the *caller*. Simplest correct form: each hook
keeps its one-liner but uses `BASH_SOURCE[0]` instead of `$0` (identical when run as
`bash script.sh`, more robust when sourced).

## 4. Medium priority

### M1. Guard-Git-Commit.sh: triple-nested loop (lines 49–68)

`while read path` inside `$(...)` inside an `elif`, with an inner `while read pat` loop.
Three levels of nesting. Extract the inner pattern-match into a function:

```bash
is_forbidden_staged_path() { # <path> — returns 0 if forbidden, prints reason
    local path=$1 d esc pat
    for d in "${fixture_dirs[@]}"; do
        [[ -n $d ]] || continue
        esc=$(regex_escape "${d%/}")
        re_match_i "^${esc}[/\\\\]" "$path" && return 1  # fixture: allowed
    done
    while IFS= read -r pat; do
        [[ -n $pat ]] || continue
        if re_match_i "$pat" "$path"; then
            printf 'staged file %s must not be committed (forbidden path patterns; only synthetic fixtures under the fixture dirs are allowed)' "'$path'"
            return 0
        fi
    done <<< "$forbidden"
    return 1
}
```

This also converts the fixture list and forbidden patterns to arrays (see S2), which
composes with the C3 fix for this file.

### M2. vibe-config.tests.sh: repeated `"$( [[ ... ]] && echo 1 || echo 0 )"`

Lines 64, 86, 125. Add a helper: `bool_int() { [[ $1 -gt 0 ]] && printf '1' || printf '0'; }`
and call `assert_eq '...' 1 "$(bool_int "$n")"`.

### M3. analyze-agents-md.sh: items list as array

Lines 26–44 define ~20 tab-separated `ITEM<TAB>ERE` pairs in a single-quoted heredoc-style
string, then parse with `while IFS="$tab" read`. A bash array of `"ITEM" "pattern"` pairs
iterated with `for ((i = 0; i < ${#items[@]}; i += 2))` is more direct and removes the
pipe-to-while (C3) at the same time.

## 5. Low priority

- **L1:** `VIBE_TAB=$(printf '\t')` → `VIBE_TAB=$'\t'` (lib.sh:13).
- **L2:** `re_match_i` uses the obscure `local -` trick (lib.sh:67). A subshell is clearer:
  `re_match_i() { ( shopt -s nocasematch; [[ $2 =~ $1 ]] ); }`.
- **L3:** `idea-refine.sh` header comment — add the standard block (purpose, usage,
  payload contract, ADR-002 reference).

## 6. Implementation order

1. **C1** — `dos2unix` log.sh. One command, zero risk.
2. **C2** — Modernize `idea-refine.sh` + `log.sh`. Small, isolated, catches the two
   stragglers.
3. **S3** — mktemp fix in vibe-config.tests.sh.template. One file, five lines.
4. **C3** — Convert all six pipe-to-while sites to process substitution. Mechanical;
   run the pwsh suite after each file. The Guard-Git-Commit site must also resolve C4
   (eliminate or initialize `found`).
5. **S2** — Bash builtin replacements. Biggest readability win; do per file with tests.
6. **M1 + M3** — Restructure Guard-Git-Commit and analyze-agents-md. These compose with
   C3 and S2 in the same files; do them together to avoid conflicting diffs.
7. **S4** — Standardize `set` flags per the decided proposal (section 3). Safe only now:
   steps 4–6 have removed the C4 hazard, and the suite exercises every rendered hook.
8. **S1** — Deduplicate awk functions in render-templates.sh. Riskiest change (critical
   path engine); do last, flag for extra review. Mechanism decided (section 3); include
   the mawk two-file `-f` smoke test in the Ubuntu/WSL verification run.
9. **S5, S6, M2, L1–L3** — As time permits.

## 7. Verification

After each step: `pwsh -NoProfile -File test/run-tests.ps1` must stay green. The suite
renders every template and runs the rendered guard tests, so it covers all hook templates
and the render engine end-to-end.

Final sweep (mirrors bash-project-surface Phase 6):
1. Full pwsh suite green.
2. Render a throwaway project; run `bash test/vibe-config.tests.sh` inside it.
3. Smoke-test each rendered hook with deny/allow sample payloads.
4. Grep audit: zero `[ ` test brackets, zero `echo ` outside printf-justified cases,
   zero `| while` in project-surface scripts.
5. `file` check: all `*.sh` report LF terminators.
6. On Ubuntu/WSL (mawk is the default awk there): two-file `awk -f lib -f prog` smoke
   test for the S1 mechanism, plus one full render and guard-test run.

## 8. Open items — all decided 2026-12-21

- **S4 hook `set -u` — DECIDED.** Adopted as proposed, placed in `lib.sh`, sequenced after
  the Guard-Git-Commit restructure (C3 + M1) because of the C4 unbound-`found` bug.
  Details in sections 2 (C4) and 3 (S4).
- **S1 awk dedup — DECIDED (mechanism and scope).** Repeated `-f` accepted: proven on
  Git Bash gawk 5.4.2 by direct test; macOS is not a supported target (user decision),
  so BWK awk is out of scope. The remaining unverified awk on supported targets is mawk
  (Debian/Ubuntu default): cover with a smoke test in the Ubuntu/WSL verification run or
  use runtime cat-concatenation. Details in section 3 (S1).
- **jq / `json_get_str` awk fallback — DECIDED: no change.** Erratum: an earlier draft
  here claimed jq "is present on all target platforms per docs/runtime-environments.md".
  That was factually wrong. `docs/runtime-environments.md:43-44` states jq is optional
  ("used when present; a bash/awk fallback is built in, so jq is not required"); jq is
  not preinstalled on Git for Windows or on default Debian/Ubuntu/Fedora installs; and
  D5 of the bash-project-surface plan locked jq-optional parsing as an invariant.
  Decision: keep jq-optional and the awk fallback; do not rewrite the fallback as bash
  `[[ =~ ]]` (it is security-relevant parsing and escape handling is subtle — the
  fallback already mangles `\u` escapes). Optional follow-up: document the `\u`
  limitation in a lib.sh comment.
