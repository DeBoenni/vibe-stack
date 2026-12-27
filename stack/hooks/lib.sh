#!/usr/bin/env bash
# lib.sh — shared helpers for the vibe-stack hooks. Every hook in .vibe/hooks/ sources this
# file:  . "${BASH_SOURCE[0]%/*}/lib.sh"  (fail open: if it is missing, the hook exits 0 silently).
#
# bash >= 5.2 (ADR-008 D3). Hook wire protocol (Vibe): JSON payload on stdin,
# answer via exit code + stdout JSON, fail open on error. JSON parsing is jq-ONLY
# (ADR-008 D1, superseding ADR-002 D5's jq-optional invariant): jq is a required
# prerequisite checked at init; at runtime a missing jq makes json_load emit ONE
# system_message warning and return 1, so the hook fails open (ADR-008 D2).
#
# Keep this API stable: hook scripts rendered at init are project-owned and never overwritten
# by vibe-stack-update, while lib.sh is class generic and may be refreshed by an update.

# set -u for every sourcing hook: catches unset-variable bugs at the source. set -e is
# deliberately NOT set — the fail-open contract (exit 0 on any error) means an aborting
# command must not take the hook down with a non-zero exit.
# bash >= 5.2 is required (ADR-008 D3; vibe-stack-init's check-prerequisites.sh aborts
# below 5.2): on bash >= 4.4 a plain array expansion over an EMPTY array is safe under
# set -u, so no empty-array guard is needed anywhere. macOS stock bash 3.2 remains out
# of scope per ADR-002.
set -u

VIBE_TAB=$'\t'

# json_escape <string> — print the string as a JSON string body (without surrounding quotes)
json_escape() {
    local s=$1 i hex ch
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}
    # M-6: any remaining byte < 0x20 would make the output invalid JSON — strict parsers
    # reject it, the hook answer is lost and the guard fails open. Escape each as \u00XX.
    # After the substitutions above no raw \n \r \t remains, so the loop covers exactly
    # \x01-\x08 \x0b \x0c \x0e-\x1f (NUL cannot occur in a bash variable). DEL (0x7f) and
    # multibyte UTF-8 pass through raw — both are valid unescaped in JSON. The replacement
    # text introduces no raw control bytes, so the substitutions cannot interact.
    for i in 1 2 3 4 5 6 7 8 11 12 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31; do
        printf -v hex '%02x' "$i"
        printf -v ch "\\x$hex"
        s=${s//"$ch"/"\\u00$hex"}
    done
    printf '%s' "$s"
}

# emit helpers — the structured responses of the hook wire protocol
emit_deny()     { printf '{"decision":"deny","reason":"%s"}\n' "$(json_escape "$1")"; }
emit_sysmsg()   { printf '{"system_message":"%s"}\n' "$(json_escape "$1")"; }
emit_context()  { printf '{"hook_specific_output":{"additional_context":"%s"}}\n' "$(json_escape "$1")"; }

# json_load <scope> <key>... — the ONLY JSON extraction in the hooks: ONE jq call reads
# the payload on stdin and sets one global per key. <scope> is a dotted path below the
# root (e.g. tool_input) or . for the root itself; keys must be valid shell identifiers
# (enforced — both are interpolated into the jq program text, so a violation fails open
# here instead of injecting jq program text). Per key it sets JSON_<key> (the string
# value, "" when absent or not a string) and JSON_<key>_PRESENT (1 when the key is
# present in the scope object, 0 when absent — the L-1 present-vs-absent distinction).
# Returns 1 — the caller fails open — when: jq is missing (ONE system_message warning
# per hook run, ADR-008 D2); jq is present but environmentally broken (same warning
# shape; an unparseable payload with a working jq stays silent, L-1); the payload is
# unparseable; the scope object is absent or not an object; a scope/key argument
# violates the identifier contract; or a decoded NUL inside a value splits a record
# (the record-count invariant catches any split — otherwise every subsequent
# value/PRESENT assignment misaligns). Because jq is a real parser, a shadow key
# elsewhere in the payload or nested inside the scope object cannot be inspected
# instead of the direct key (L-2 is structural now, not scanner-based); duplicate keys
# are last-wins (strict JSON, same as the old jq path). Values are truncated at the
# first line — the pre-ADR-008 jq-path behavior (head -n 1), kept so the deny-matrix
# strength is unchanged. On Windows jq writes stdout in text mode (\n -> \r\n) and the
# old path's $( ) capture stripped the trailing \r\n, so one trailing \r is stripped
# here as well — without it a multi-line command keeps a stray \r that changes rule
# matching (measured: the M-10 refspec-less push rule stopped matching 'git push\r').
# The strip is unconditional: on binary-stdout platforms a value genuinely ending in
# \r loses it too — fail-closed, never a bypass. Records travel NUL-separated
# (mapfile -d '') so embedded newlines survive the transfer.
json_load() {
    local __scope=$1; shift
    if ! command -v jq >/dev/null 2>&1; then
        emit_sysmsg "jq is required by vibe-stack hooks (ADR-008) but is not on PATH — this hook fails open WITHOUT its JSON-based rules. Install jq: winget install jqlang.jq (Windows), apt install jq (Debian/Ubuntu), dnf install jq (Fedora), brew install jq (macOS)."
        return 1
    fi
    if [[ $__scope != . && ! $__scope =~ ^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$ ]]; then
        return 1
    fi
    local __k
    for __k in "$@"; do
        [[ $__k =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
    done
    local __path='' __prog
    [[ $__scope == . ]] || __path=.$__scope
    __prog=". as \$root | (\$root$__path) as \$s | ["
    __prog+='($s | type == "object" | if . then "1" else "0" end)'
    for __k in "$@"; do
        __prog+=", ((\$s // {}) | .$__k | if type == \"string\" then . else \"\" end)"
        __prog+=", ((\$s // {}) | has(\"$__k\") | if . then \"1\" else \"0\" end)"
    done
    __prog+='] | .[] + "\u0000"'
    local -a __rec=()
    mapfile -d '' -t __rec < <(jq -j "$__prog" 2>/dev/null)
    if [[ ${__rec[0]-} != 1 ]]; then
        # only the scope flag "0" (scope absent or not an object) is a demonstrated
        # working jq that stays silent (decided); any other first record — empty or
        # garbage — probes jq's health, asserting the probe OUTPUT so a no-op or
        # stdout-noisy broken jq warns instead of failing open silently
        if [[ ${__rec[0]-} != 0 && $(printf '{}' | jq -e -j '1' 2>/dev/null) != 1 ]]; then
            emit_sysmsg "jq is required by vibe-stack hooks (ADR-008) but the jq on PATH is not working (hook JSON parsing needs a functional jq >= 1.6) — this hook fails open WITHOUT its JSON-based rules. Install jq: winget install jqlang.jq (Windows), apt install jq (Debian/Ubuntu), dnf install jq (Fedora), brew install jq (macOS)."
        fi
        return 1
    fi
    [[ ${#__rec[@]} -eq $((1 + 2*$#)) ]] || return 1
    local __i=1 __name __val
    for __name in "$@"; do
        __val=${__rec[$__i]-}
        # Size cap (D6): a value over 262144 chars fails open LOUDLY before any
        # scan — bounds both the scan cost and the wire answer size (security-
        # auditor MEDIUM 3, 2026-12-27: a late-newline 600 KB value cost 6.11 s,
        # ~3x per doubling, breaking the pinned D6 latency for that shape).
        if [[ ${#__val} -gt 262144 ]]; then
            emit_sysmsg "json_load: value for '$__name' exceeds the 262144-char cap — hook fails open WITHOUT its rules (size cap)"
            return 1
        fi
        # Bash removes backslash-newline pairs during tokenization, so a
        # continuation line executes as part of the first logical line; join
        # them before the first-line cut or a token on line 2 is invisible to
        # every rule (security-auditor MEDIUM 1, 2026-12-27, probe-proven:
        # 'git push origin \' + LF + 'dev' executed as one command while every
        # rule saw only line 1 and allowed).
        __val=${__val//$'\\\n'/}
        # First-line cut and one trailing-CR strip, both linear now (the old
        # %% / % glob scans were quadratic on a late-match huge value — CP1 M-2
        # guarded only the no-match shape; read and a last-char check are O(n)).
        if [[ $__val == *$'\n'* ]]; then IFS= read -r __val <<< "$__val"; fi
        [[ ${__val: -1} == $'\r' ]] && __val=${__val:0:-1}
        printf -v "JSON_$__name" '%s' "$__val"
        printf -v "JSON_${__name}_PRESENT" '%s' "${__rec[$((__i+1))]-0}"
        __i=$((__i+2))
    done
    return 0
}

# re_match <ERE-pattern> <string> / re_match_i — case-insensitive; exit 0 on match.
# Uses bash [[ =~ ]] (ERE dialect, same as grep -E). Word boundaries in patterns: \< and \>
# (portable across GNU and BSD grep; \b and [[:<:]] are not).
re_match()   { [[ $2 =~ $1 ]]; }
re_match_i() { ( shopt -s nocasematch; [[ $2 =~ $1 ]] ); }

# regex_escape <literal> — escape for embedding in an ERE pattern (/ is not special in ERE).
# Backslash first, so the backslashes the later substitutions introduce are not re-escaped
# (parameter expansion does not rescan introduced text).
regex_escape() {
    local s=$1 c
    s=${s//\\/\\\\}
    for c in ']' '[' '.' '*' '^' '$' '(' ')' '{' '}' '?' '+' '|' '&'; do
        s=${s//"$c"/"\\$c"}
    done
    printf '%s' "$s"
}

# normalize_cmd <string> — print the command string with empty quote concatenations
# ('' and "") removed. Bash joins adjacent quoted fragments, so `--''force` executes
# as `--force`; deny patterns must see the executed word, not the raw text (M-1
# class). Stripping never changes how bash joins adjacent fragments, but it is not
# semantics-preserving in general (measured): a standalone empty pair (git '' status)
# drops a real empty argument from the inspected text, and a pair inside the opposite
# quote type is literal text whose removal can add matches — over-denial, e.g.
# `git push origin "ma''in"` normalizes to `git push origin "main"` and hits the
# default-branch rule while bash executes the branch as ma''in. Execution is never
# affected — the string is only matched, and the deny direction is fail-closed.
# Quotes with content inside are left untouched: non-empty quote fragmentation
# ('git', "ma"in) and backslash word-splitting (\-\-force) still bypass text
# matching — documented residuals, see docs/runtime-environments.md. Variable
# indirection ($f, $HOME) is NOT resolved either — the deny matrix is
# defense-in-depth, not a security boundary.
normalize_cmd() {
    local s=$1 sq="''" dq='""'
    s=${s//"$sq"/}
    s=${s//"$dq"/}
    printf '%s' "$s"
}

# normalize_path <path> — print the canonical form of <path>; return 1 with no
# output when the input is un-normalizable (callers fail toward ALLOW, ADR-011 D1/D5).
# Builtin-only (D6): parameter expansion and [[ ]] only, no spawns, no herestrings.
# Canonical form: absolute against the hook cwd ($PWD), lexicographically collapsed
# ('.' segments dropped, '..' pops one segment; '..' past the root is
# un-normalizable), backslashes converted to slashes and the result case-folded on
# Windows (OSTYPE msys/cygwin/mingw/win32), drive-absolute X:/... canonicalized to
# the hook cwd's own form: converted to /x/... under a physical MSYS cwd, kept in
# Windows form under a Windows-form cwd (C:/... — measured 2026-12-26: the local
# runtime spawns hooks that way; plan section 7, Checkpoint 2 anomaly), skipped
# under a logical mount like /tmp (the forms could never compare equal there — fail
# toward ALLOW). Trailing slashes stripped. Un-normalizable (ADR-011 D1):
# empty, over 4096 chars, contains $ ` * ? [ ] ~ (globs, expansions, home, 8.3
# names all carry these), starts with // or \\ (UNC / \\?\ forms), drive-relative
# (X:foo). Symlink targets are NOT resolved (lexical only) — accepted residual per
# ADR-011 D1. The /x/ drive form matches Git Bash; Cygwin's /cygdrive/x prefix is
# a documented residual.
normalize_path() {
    local p=$1
    if [[ -z $p ]]; then return 1; fi
    if (( ${#p} > 4096 )); then return 1; fi
    case $p in
        *\$*|*\`*|*\**|*\?*|*\[*|*\]*|*~*) return 1 ;;
        //*) return 1 ;;        # UNC / implementation-defined double-slash forms
        \\\\*) return 1 ;;      # \\?\ and \\server UNC forms
    esac
    local iswin=0
    case $OSTYPE in msys*|cygwin*|mingw*|win32*) iswin=1 ;; esac
    if (( iswin )); then
        p=${p//\\//}
        case $p in
            [A-Za-z]:/*)
                # Drive-absolute: the hook cwd form decides the canonical form.
                # Physical MSYS cwd (/x/...): convert the input to /x/ form.
                # Windows-form cwd (C:/...): keep the input in Windows form — PWD-
                # derived paths canonicalize to the same /x:/... shape (drive letter
                # + colon as the first segment), so both sides compare lexically
                # with no mount-namespace assumption. Logical mount (e.g. /tmp):
                # the forms could never compare equal there — skip (fail toward ALLOW).
                case $PWD in
                    /[A-Za-z]/*) p="/${p:0:1}${p:2}" ;;
                    [A-Za-z]:/*) : ;;
                    *) return 1 ;;
                esac
                ;;
            [A-Za-z]:*) return 1 ;;                # drive-relative X:foo
        esac
    else
        case $p in
            [A-Za-z]:*) return 1 ;;                # drive forms are un-normalizable everywhere
        esac
    fi
    case $p in
        /*) ;;              # already absolute (POSIX form, incl. converted drives)
        [A-Za-z]:/*) ;;     # Windows-form absolute, kept under a Windows-form cwd
        *) p=$PWD/$p ;;     # relative -> against the hook cwd
    esac
    # lexical collapse over the segments (p is absolute here)
    local rest=${p#/} seg result=
    local -a stack=()
    while :; do
        case $rest in
            */*) seg=${rest%%/*}; rest=${rest#*/} ;;
            *)   seg=$rest; rest= ;;
        esac
        case $seg in
            ''|.) ;;
            ..)
                if (( ${#stack[@]} == 0 )); then return 1; fi
                unset "stack[$((${#stack[@]} - 1))]"
                stack=("${stack[@]}")
                ;;
            *) stack+=("$seg") ;;
        esac
        if [[ -z $rest ]]; then break; fi
    done
    for seg in "${stack[@]}"; do result+="/$seg"; done
    if [[ -z $result ]]; then result=/; fi
    if (( iswin )); then result=${result,,}; fi
    while [[ $result == */ && $result != / ]]; do result=${result%/}; done
    printf '%s' "$result"
    return 0
}

# path_under_dir <path> <dir> — 0 when <path> is <dir> or inside it (path identity,
# ADR-011 D1), 1 when not, 2 when either side is un-normalizable (skip — callers
# fail toward ALLOW). Both sides canonicalize with normalize_path against the same
# hook cwd, so relative inputs and relative configured dirs compare consistently.
path_under_dir() {
    local canonP canonD
    canonP=$(normalize_path "$1") || return 2
    canonD=$(normalize_path "$2") || return 2
    if [[ $canonD == / ]]; then return 0; fi   # the root dir contains every absolute path
    if [[ $canonP == "$canonD" || $canonP == "$canonD/"* ]]; then return 0; fi
    return 1
}

# GIT_GLOBAL_OPTS — ERE fragment matching ONE git global option (with its argument)
# between `git` and the subcommand, so deny patterns see through `git -C sub push ...`
# (M-1 class). Interpolate as: git([[:space:]]+${GIT_GLOBAL_OPTS})*[[:space:]]+...
# The argument is MANDATORY for the option forms that require one (-C/-c/--git-dir/
# --work-tree/--exec-path/--namespace/--config-env): this mirrors git semantics and
# stops ERE backtracking from reading the subcommand as an option argument (with
# optional args, `git -C push status` matched a push pattern). The option list tracks
# the global options in git's usage line (verified on git 2.56.1); print-and-exit
# options (--html-path/--man-path/--info-path/-v/-h, bare --exec-path) are
# deliberately excluded because no subcommand executes after them (measured). Options
# a future git adds are residual until the list is extended. Further documented
# residuals (quoted option arguments, variable indirection, quote fragmentation,
# backslash splitting): docs/runtime-environments.md.
GIT_GLOBAL_OPTS='(-[Cc]([^[:space:];&|]+|[[:space:]]+[^[:space:];&|]+)|-[pP]|--(git-dir|work-tree|exec-path|namespace|config-env)(=[^[:space:];&|]+|[[:space:]]+[^[:space:];&|]+)|--(bare|no-pager|paginate|no-replace-objects|no-lazy-fetch|no-optional-locks|no-advice|literal-pathspecs|glob-pathspecs|noglob-pathspecs|icase-pathspecs))'
