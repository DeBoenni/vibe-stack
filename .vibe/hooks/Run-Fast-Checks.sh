#!/usr/bin/env bash
# run-fast-checks — dual-trigger hook (Phase 5, D10). Default trigger: post_agent
# match "main" (once per main-agent turn — NOT after every edit; tool calls within a
# turn run concurrently, so the old post_tool trigger spawned one full check per edit
# at once). Alternative trigger: post_tool match "re:write_file|edit" (swap in
# hooks.toml; human decision 2026-12-26: both offered, post_agent default). Behavior
# keys off the payload shape: a payload carrying tool_input.file_path is a post_tool
# invocation (path filter + debounce apply); anything else is treated as a post_agent
# invocation (clean-tree skip applies). Every ambiguous input fails open toward
# RUNNING the check.
#
# Emission split — one JSON answer per run, exit 0 always (fail-open contract):
# hard failures (fast-check rc!=0 except the 'not configured' stub; floor-guard
# exit 1) accumulate into a deny (post_agent injects a deny as a retry user message,
# so the agent fixes its own output); infrastructure problems (watchdog exceed,
# floor guard unrunnable, node missing, misconfigured cap) accumulate into a
# warn-only system_message. Never both. A watchdog exceed is warn-only: a slow check
# is not a failing check.
#
# Runs under bash >= 5.2 (see docs/adr/ADR-002). Builtins + jq + git only — no
# coreutils: the watchdog timer is read -t on the check's own output pipe, the
# debounce uses noclobber-create + printf timestamps, and the post-EOF poll nap is
# read -t on a coproc pipe (the only builtins-only delay on MSYS bash, verified
# 2026-12-26).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# The fast-check command for this project (detected/stubbed at init; e.g. lint + typecheck +
# the floor guard diff-scoped against the default branch). Rendered into a single-quoted
# assignment (:sq escapes embedded quotes). It must complete in SECONDS: this hook runs
# once per turn, and a slow command lengthens every session — the watchdog kills it at
# FAST_CHECK_TIMEOUT_SECONDS.
# Watchdog cap in seconds for FAST_CHECK_COMMAND (positive integer; invalid values
# fall back to 120 with a warning).
# post_tool path filter: comma/space-separated bash case globs matched against
# tool_input.file_path; a match skips the check silently (e.g. '*.md,*.txt,docs/*').
# Empty default: no filtering. A too-broad pattern (e.g. '*') silences the post_tool
# trigger entirely — the post_agent default is unaffected.
# Floor-guard diff base (the project's default branch).
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

IFS= read -r -d '' payload || true   # read the stdin payload (the harness writes it)

FAST_CHECK_COMMAND='bash test/vibe-config.tests.sh --structural'
FAST_CHECK_TIMEOUT_SECONDS='120'
FAST_CHECK_SKIP_PATHS=''
defaultBranch='dev'

# Debounce coalesce window in seconds (fixed constant): post_tool invocations within
# this window of the last run are coalesced. Under post_agent the debounce is inert —
# the trigger itself provides once-per-turn.
FAST_CHECK_DEBOUNCE_SECONDS=60

fail=''
warn=''

# --- payload shape: post_tool vs post_agent ------------------------------------------
# Parse tool_input.file_path only when the payload could carry it (a post_agent run
# pays no jq spawn). json_load runs in a subshell so its stdout — the ADR-008 jq
# warning when jq is missing or broken — is CAPTURED instead of reaching the harness
# directly: this hook answers with exactly one JSON object, emitted at the end. The
# \001 marker separates the extracted path from any captured warning (json_escape
# never emits a raw \001, and on success no warning exists, so the split is exact).
# Parse failure or an empty path -> post_agent treatment (fail open toward running).
file_path=''
jq_warn=''
if [[ $payload == *'"tool_input"'* ]]; then
    parse_out=$(printf '%s' "$payload" | {
        json_load tool_input file_path && printf '\001%s' "$JSON_file_path"
    })
    case $parse_out in
        *$'\001'*) file_path=${parse_out#*$'\001'} ;;
        '') ;;                   # silent failure (unparseable payload, absent scope)
        *) jq_warn=$parse_out ;; # json_load's captured jq warning
    esac
fi

# --- post_tool only: path filter + debounce (inert under post_agent) -------------------
if [[ -n $file_path ]]; then
    # (i) path filter: skip silently when the path matches a rendered skip-list glob.
    # case patterns are bash globs and '*' matches across '/' (case is not pathname
    # expansion), so '*.md' also matches 'docs/notes.md'.
    IFS=', ' read -ra skipPats <<< "$FAST_CHECK_SKIP_PATHS"
    for pat in "${skipPats[@]}"; do
        [[ -n $pat ]] || continue
        case $file_path in
            $pat) exit 0 ;;
        esac
    done

    # (ii) debounce: timestamp coalesce, builtins only, state in the OS temp dir
    # (NEVER in .vibe/ — the manifest audit flags unlisted files — and never in the
    # project tree, where untracked state would defeat the clean-tree skip). The key
    # is the sanitized cwd (parameter expansion, no tr). Protocol: noclobber-create
    # the timestamp file records this run's start atomically when no state exists;
    # otherwise a fresh timestamp coalesces (skip), and a stale one is stolen through
    # a per-window guard file (noclobber again) so a concurrent burst has exactly one
    # winner. Every state failure fails open toward RUNNING the check. Residuals: a
    # burst straddling a window boundary can run twice; a winner that dies between
    # claiming and running costs at most one window of coalescing; guard files
    # accumulate one per active window in the temp dir (OS temp cleaners reap them).
    now=$(printf '%(%s)T' -1)
    key=${PWD//[!A-Za-z0-9._-]/_}
    tsfile=${TMPDIR:-/tmp}/vibe-fast-check-$key.ts
    if ( set -o noclobber; printf '%s\n' "$now" > "$tsfile" ) 2>/dev/null; then
        : # no prior state: this invocation holds the timestamp and runs below
    elif [[ ! -e $tsfile ]]; then
        : # state failure (unwritable temp dir): fail open toward running
    else
        ts=0
        if [[ -r $tsfile ]]; then
            ts=$(< "$tsfile")
            [[ $ts =~ ^[0-9]+$ ]] || ts=0
        fi
        if (( 10#$now - 10#$ts < FAST_CHECK_DEBOUNCE_SECONDS )); then
            exit 0 # coalesced: a check started within the window
        fi
        guard=$tsfile.steal.$(( now / FAST_CHECK_DEBOUNCE_SECONDS ))
        if ( set -o noclobber; : > "$guard" ) 2>/dev/null; then
            printf '%s\n' "$now" > "$tsfile" 2>/dev/null || :
        elif [[ ! -e $guard ]]; then
            : # state failure: fail open toward running
        else
            exit 0 # another invocation holds this window's guard: coalesced
        fi
    fi
else
    # --- post_agent only: clean-tree skip ---------------------------------------------
    # Skip turns that changed nothing: a completely clean tree (including untracked
    # files) has nothing new to check. Fail open toward running when git is unavailable
    # or this is not a work tree. Scoped to the post_agent shape: under post_tool an
    # edit just happened, so the trigger itself is the per-edit signal (and skipping
    # the git spawns keeps the per-edit path cheap).
    if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        if git diff --quiet && git diff --cached --quiet && [[ -z $(git ls-files --others --exclude-standard) ]]; then
            exit 0
        fi
    fi
fi

# --- run the fast check under the watchdog ---------------------------------------------
# Watchdog (builtins only — no timeout/sleep): the check runs via a process
# substitution that execs, so $! is the check's own PID and its output arrives on a
# pipe; the foreground reads line by line with read -t against a fixed deadline (the
# read timeout IS the timer). On exceed the check is killed and the exceed is
# remembered in a flag (warn-only). If the check closed its stdout early but keeps
# running, a poll loop with 1s coproc naps waits out the remaining cap. Residuals:
# killing the check does not kill its grandchildren; a check that exits exactly at
# the deadline may be misclassified as an exceed (fail-open direction: warn, not
# deny); a check whose background children hold the output pipe open delays the hook
# until the cap.
cap=$FAST_CHECK_TIMEOUT_SECONDS
if [[ ! $cap =~ ^[1-9][0-9]*$ ]]; then
    warn+="FAST_CHECK_TIMEOUT_SECONDS is not a positive integer ('$cap') — using the 120s default. "
    cap=120
fi
now=$(printf '%(%s)T' -1)
deadline=$(( now + cap ))
out=''
fired=0
line=''
exec {outfd}< <( exec bash -c "$FAST_CHECK_COMMAND" 2>&1 )
checkpid=$!
while :; do
    now=$(printf '%(%s)T' -1)
    remaining=$(( deadline - now ))
    if (( remaining <= 0 )); then
        if kill "$checkpid" 2>/dev/null; then fired=1; fi
        break
    fi
    line=''
    if IFS= read -r -t "$remaining" -u "$outfd" line; then
        out+="$line"$'\n'
    else
        rrc=$?
        [[ -n $line ]] && out+="$line"$'\n'
        if (( rrc > 128 )); then
            continue # read timeout: re-check the deadline at the loop top
        fi
        break # EOF: the check closed its output
    fi
done
if kill -0 "$checkpid" 2>/dev/null; then
    # still alive past EOF (closed its stdout early): poll with 1s naps until done
    # or the cap. The nap is read -t on a coproc pipe (builtins-only delay).
    nappid=''
    coproc read -t $(( cap + 60 )) 2>/dev/null
    nappid=${COPROC_PID:-}
    if [[ -n $nappid ]]; then
        napfd=${COPROC[0]}
        while kill -0 "$checkpid" 2>/dev/null; do
            now=$(printf '%(%s)T' -1)
            remaining=$(( deadline - now ))
            if (( remaining <= 0 )); then
                if kill "$checkpid" 2>/dev/null; then fired=1; fi
                break
            fi
            read -t 1 -u "$napfd" 2>/dev/null
        done
        kill "$nappid" 2>/dev/null
        wait "$nappid" 2>/dev/null
    fi
fi
wait "$checkpid" 2>/dev/null
rc=$?
exec {outfd}<&-

if (( fired )); then
    warn+="Fast checks exceeded the ${cap}s watchdog and were killed — FAST_CHECK_COMMAND must complete in seconds (fix the command, do not weaken the check). Partial output:
$out"
elif [[ $out != *'not configured'* ]] && [[ $rc -ne 0 ]]; then
    # the stub default prints a notice and exits 0 — stay silent about the fast check in that case
    fail+="Fast checks failed after the last turn (fix the output, do not weaken the check):
$out"
fi

# --- floor guard (CONSTRAINTS.md floor, diff-scoped) ------------------------------------
# Wired independently of FAST_CHECK_COMMAND so retargeting the fast check cannot drop
# it. Base is the rendered default branch. Unlike the dogfood hand-edit (c208825), an
# ABSENT floor-guard.mjs skips SILENTLY — default rendered projects have not opted in
# and a per-turn warning would be noise. Node missing -> warn; exit 1 -> fail (deny);
# any other rc -> warn (a 2 must never read as clean).
fgscript="${BASH_SOURCE[0]%/*}/floor-guard.mjs"
if [[ -f $fgscript ]]; then
    if command -v node >/dev/null 2>&1; then
        if fgout=$(node "$fgscript" --base "$defaultBranch" 2>&1); then fgrc=0; else fgrc=$?; fi
        if [[ $fgrc -eq 1 ]]; then
            fail+="Floor guard violations after the last turn (fix the output, do not weaken the check):
$fgout"
        elif [[ $fgrc -ne 0 ]]; then
            warn+="Floor guard could not run (exit $fgrc) — the CONSTRAINTS.md floor is NOT enforced on this turn:
$fgout"
        fi
    else
        warn+="floor-guard.mjs requires node on PATH — the CONSTRAINTS.md floor is NOT enforced on this turn. "
    fi
fi

# Hard failures deny, infrastructure problems warn. Never both: one structured response
# per hook run. The captured json_load warning (jq missing/broken) is emitted only when
# there is nothing more important to say — it remains the single answer of the run.
if [[ -n $fail ]]; then
    emit_deny "$fail"
elif [[ -n $warn ]]; then
    emit_sysmsg "$warn"
elif [[ -n $jq_warn ]]; then
    printf '%s\n' "$jq_warn"
fi
exit 0
