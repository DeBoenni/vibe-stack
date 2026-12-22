#!/usr/bin/env bash
# lib.sh — shared helpers for the vibe-stack hooks. Every hook in .vibe/hooks/ sources this
# file:  . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"  (fail open: if it is missing, the hook exits 0 silently).
#
# bash (see docs/adr/ADR-002). Hook wire protocol (Vibe): JSON payload on stdin,
# answer via exit code + stdout JSON, fail open on error. jq is used for payload parsing when
# present; otherwise an awk fallback decodes the JSON string fields we need.
#
# Keep this API stable: hook scripts rendered at init are project-owned and never overwritten
# by vibe-stack-update, while lib.sh is class generic and may be refreshed by an update.

# set -u for every sourcing hook: catches unset-variable bugs at the source. set -e is
# deliberately NOT set — the fail-open contract (exit 0 on any error) means an aborting
# command must not take the hook down with a non-zero exit.
# L-14: set -u + "${arr[@]}" on an EMPTY array errors on bash <= 4.3 (hook exit 1 =
# fail-open allow — documented: Vibe's wire protocol has failures pass through (fail
# open), docs/runtime-environments.md documents the UI warning; L-14 itself accepted
# out of scope per human decision 2026-12-22, audit doc "Human decisions — residual
# scope"). ADR-002's target platforms ship bash >= 4.4 in practice (Git Bash on
# Windows, current Linux
# distros); macOS stock bash 3.2 is explicitly out of scope per ADR-002. Arrays that
# can render empty use the "${arr[@]+"${arr[@]}"}" idiom instead (see the hook
# templates), which is identical on bash >= 4.4 and degrades gracefully on older bash.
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

# json_get_str <payload> <key> — print the string value of a (unique) key anywhere in the
# payload, "" when absent or not a string. jq fast path when available, awk fallback.
# The awk fallback decodes the standard escapes and \uXXXX for ASCII code points (< 0x80);
# non-ASCII \uXXXX stays literal (awk cannot emit UTF-8 bytes locale-independently) and
# invalid escapes stay undecoded, backslash dropped (fail open). This closes the
# value-decoding bypass for printable ASCII (H-2). The non-ASCII bound holds for the
# shipped ASCII-only deny patterns; project-added non-ASCII rules re-open it.
# Pre-existing residuals, triaged in slice 6b (documented, not fixed — see the audit
# doc; live-wire reachability of (b) and (c) is documented unreachable — Vibe's wire
# protocol sends tool_input as a parsed JSON object, so neither duplicate keys nor
# ASCII-escaped keys reach a hook in escaped form (human decisions 2026-12-22; both
# residuals bite only on
# hand-crafted payloads piped directly to the hooks): (a) \u0000 — bash variables
# cannot hold NUL and $(...) drops
# it, unfixable here; (b) \uXXXX in KEY names — the needle searches do not decode
# keys: on the guard hooks an escaped tool_input key fails OPEN (no object found ->
# silent pass), but on the spawn hook an escaped config_name key skips the empty-name
# deny and reads as a generic spawn (under-deny vs the parsed policy), and combined
# with an unescaped duplicate decoy key the scanner can inspect the wrong object
# (residual (c) class) — on the live wire Vibe parses tool_input before the hook sees
# it (wire protocol), so an ASCII-escaped key arrives decoded and the needle matches;
# accepted as a documented residual (human decision 2026-12-22), biting only on
# hand-crafted payloads on jq-absent machines; (c) duplicate keys — the fallback and
# the scanner take the FIRST
# occurrence while strict JSON is last-wins (kept as the documented contract;
# measured at hook level in the slice-6b review round), but Vibe parses and
# re-serializes tool calls, so duplicates cannot reach a hook on the live wire
# (documented wire protocol: tool_input is a parsed object; confirmed as the contract
# by human decision 2026-12-22, audit doc "Fix status — duplicate-key contract
# (residual c) DECIDED"). Hooks that read tool_input.<key> scope first via
# json_extract_obj and
# read depth-1 keys via json_get_str_top (L-2), which closes shadow keys outside
# tool_input and nested inside it on the scoped path; the legacy anywhere-semantics
# remains for post_agent hooks (Review-Verdict-Notice) and old-lib.sh degradation.
# jq/awk divergence: the jq fast paths are real parsers (root-first, last-wins
# duplicates, decoded keys); the awk fallback is approximate — residuals (b) and (c)
# above bite only on hand-crafted payloads on jq-absent machines (on the live wire
# Vibe's parsed tool_input carries neither duplicates nor ASCII-escaped keys); (a) NUL
# applies on both paths (bash $(...) drops it regardless of the parser).
json_get_str() {
    local _payload=$1 _key=$2
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$_payload" | jq -r --arg k "$_key" '.. | objects | .[$k]? // empty | strings' 2>/dev/null | head -n 1
        return
    fi
    JSON_IN=$_payload JSON_KEY=$_key awk '
    function hexval(h,   i, c, v) {
        # 4 hex digits -> code point, -1 on invalid; index-based so a-f map to 10-15.
        v = 0
        for (i = 1; i <= 4; i++) {
            c = tolower(substr(h, i, 1))
            if (length(c) != 1 || index("0123456789abcdef", c) == 0) return -1
            v = v * 16 + index("0123456789abcdef", c) - 1
        }
        return v
    }
    BEGIN {
        s = ENVIRON["JSON_IN"]; key = ENVIRON["JSON_KEY"]
        needle = "\"" key "\""
        i = index(s, needle)
        if (i == 0) exit
        j = i + length(needle)
        while (j <= length(s) && substr(s, j, 1) ~ /[ \t\n\r]/) j++
        if (substr(s, j, 1) != ":") exit
        j++
        while (j <= length(s) && substr(s, j, 1) ~ /[ \t\n\r]/) j++
        if (substr(s, j, 1) != "\"") exit
        j++
        out = ""
        while (j <= length(s)) {
            c = substr(s, j, 1)
            if (c == "\"") break
            if (c == "\\") {
                e = substr(s, j + 1, 1); j += 2
                if (e == "n") out = out "\n"
                else if (e == "t") out = out "\t"
                else if (e == "r") out = out "\r"
                else if (e == "b") out = out "\b"
                else if (e == "f") out = out "\f"
                else if (e == "u") {
                    h = substr(s, j, 4); v = hexval(h)
                    if (v >= 0 && v < 128) { out = out sprintf("%c", v); j += 4 }
                    else if (v >= 128) { out = out "\\u" h; j += 4 }
                    else out = out "u"
                }
                else out = out e
            } else { out = out c; j++ }
        }
        printf "%s", out
    }'
}

# _JSON_TOPSCAN — shared awk scanner for json_extract_obj / json_has_key /
# json_get_str_top. Tracks object/array depth, string/escape state and the previous
# significant character, and finds a TOP-LEVEL key (depth 1, in key position —
# preceded by '{' or ',') named JSON_KEY followed by a colon. MODE=has: exit 0 when
# found, 1 when not. MODE=value: print the raw value text of that key (string token
# with its quotes, balanced composite, or literal) and exit 0; exit 1 with no output
# when absent. Approximate by design (a scanner, not a parser — fail open; overall
# JSON well-formedness is NOT validated): the first top-level occurrence wins
# (duplicate keys are a documented residual, see json_get_str).
_JSON_TOPSCAN='
BEGIN {
    s = ENVIRON["JSON_IN"]; key = ENVIRON["JSON_KEY"]; mode = ENVIRON["JSON_MODE"]
    needle = "\"" key "\""
    n = length(s); depth = 0; instr = 0; esc = 0; prev = ""; i = 1
    while (i <= n) {
        c = substr(s, i, 1)
        if (instr) {
            if (esc) esc = 0
            else if (c == "\\") esc = 1
            else if (c == "\"") { instr = 0; prev = "\"" }
            i++; continue
        }
        if (c ~ /[ \t\n\r]/) { i++; continue }
        if (c == "\"") {
            # key position only: a top-level key follows { or , — a value string
            # followed by a colon (malformed input) must not count (review round)
            if (depth == 1 && (prev == "{" || prev == ",") && substr(s, i, length(needle)) == needle) {
                j = i + length(needle)
                while (j <= n && substr(s, j, 1) ~ /[ \t\n\r]/) j++
                if (substr(s, j, 1) == ":") {
                    if (mode == "has") exit 0
                    j++
                    while (j <= n && substr(s, j, 1) ~ /[ \t\n\r]/) j++
                    if (j > n) exit 1
                    c = substr(s, j, 1)
                    if (c == "\"") {
                        # string value: capture the token incl. quotes, escape-aware
                        start = j; k = j + 1; esc2 = 0
                        while (k <= n) {
                            c2 = substr(s, k, 1)
                            if (esc2) esc2 = 0
                            else if (c2 == "\\") esc2 = 1
                            else if (c2 == "\"") { printf "%s", substr(s, start, k - start + 1); exit 0 }
                            k++
                        }
                        exit 1
                    }
                    if (c == "{" || c == "[") {
                        # composite value: balanced capture, string/escape aware
                        start = j; d = 0; instr2 = 0; esc2 = 0
                        for (k = j; k <= n; k++) {
                            c2 = substr(s, k, 1)
                            if (instr2) {
                                if (esc2) esc2 = 0
                                else if (c2 == "\\") esc2 = 1
                                else if (c2 == "\"") instr2 = 0
                            } else {
                                if (c2 == "\"") instr2 = 1
                                else if (c2 == "{" || c2 == "[") d++
                                else if (c2 == "}" || c2 == "]") {
                                    d--
                                    if (d == 0) { printf "%s", substr(s, start, k - start + 1); exit 0 }
                                }
                            }
                        }
                        exit 1
                    }
                    # literal value (number/true/false/null): capture to the delimiter
                    start = j
                    while (j <= n && substr(s, j, 1) !~ /[],}]/) j++
                    if (j == start) exit 1
                    printf "%s", substr(s, start, j - start)
                    exit 0
                }
            }
            instr = 1; i++; continue
        }
        prev = c
        if (c == "{" || c == "[") depth++
        else if (c == "}" || c == "]") depth--
        i++
    }
    exit 1
}'

# json_extract_obj <payload> <key> — print the raw JSON text of the TOP-LEVEL object
# value of <key>, "" when the scanner finds no brace-matched top-level object for it
# (absent key, non-object value, unbalanced input — fail open). NOTE (awk path only):
# the scanner does not validate overall JSON well-formedness — a brace-matched object
# inside garbage wrapper text is still returned; the empty class is 'no brace-matched
# object found'. The jq path is a strict parser: unparseable input (e.g. garbage
# wrapper text) yields nothing and fails open silent there.
# Lets a hook scope key extraction to one object: pre_tool hooks extract tool_input
# first and then read depth-1 keys from that text (json_get_str_top), so a shadow key
# elsewhere in the payload — or nested inside tool_input — cannot be inspected instead
# of tool_input.<key> (L-2). The jq path re-serializes compactly, the awk path returns
# the original substring; both are only ever needle-searched. Returns non-zero when
# nothing was printed.
json_extract_obj() {
    local _payload=$1 _key=$2 _raw
    if command -v jq >/dev/null 2>&1; then
        _raw=$(printf '%s' "$_payload" | jq -c --arg k "$_key" '.[$k] | objects' 2>/dev/null)
    else
        _raw=$(JSON_IN=$_payload JSON_KEY=$_key JSON_MODE=value awk "$_JSON_TOPSCAN" 2>/dev/null)
    fi
    [[ $_raw == \{* ]] && printf '%s' "$_raw"
    return $?
}

# json_has_key <payload> <key> — exit 0 when the TOP-LEVEL key is present in key
# position (any value, including null or an empty string), non-zero when absent or no
# brace-matched structure is found (fail open; the scanner does not validate overall
# well-formedness). Distinguishes a present-but-empty key from an absent one (L-1).
json_has_key() {
    local _payload=$1 _key=$2
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$_payload" | jq -e --arg k "$_key" 'has($k)' >/dev/null 2>&1
        return $?
    fi
    JSON_IN=$_payload JSON_KEY=$_key JSON_MODE=has awk "$_JSON_TOPSCAN" 2>/dev/null
    return $?
}

# json_get_str_top <text> <key> — print the DECODED string value of the TOP-LEVEL
# key (depth 1) of the given JSON text; "" when the key is absent, its value is not a
# string, or no brace-matched structure is found (fail open). Multi-line string values
# are truncated at the first line on the jq path (head -n 1) and preserved with
# embedded newlines on the awk path. Use on text already
# scoped to the object of interest (e.g. json_extract_obj ... tool_input): the legacy
# json_get_str awk fallback takes the first TEXTUAL occurrence, which a key nested
# inside the object and appearing earlier can win — inspecting a decoy instead of the
# direct key (L-2 review-round fix, measured under-deny). Decoding reuses
# json_get_str's escape handling by re-wrapping the raw value token. jq/awk
# divergence: the jq fast paths are real parsers (root-first, last-wins duplicates,
# decoded keys); the awk fallback is approximate — residuals (b) and (c) bite only on
# hand-crafted payloads on jq-absent machines (on the live wire Vibe's parsed
# tool_input carries neither duplicates nor ASCII-escaped keys); (a) NUL applies on
# both paths (bash $(...) drops it regardless of the parser).
json_get_str_top() {
    local _payload=$1 _key=$2 _raw
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$_payload" | jq -r --arg k "$_key" '.[$k]? // empty | strings' 2>/dev/null | head -n 1
        return 0
    fi
    _raw=$(JSON_IN=$_payload JSON_KEY=$_key JSON_MODE=value awk "$_JSON_TOPSCAN" 2>/dev/null)
    [[ $_raw == \"* ]] || return 0
    json_get_str "{\"k\":$_raw}" k
    return 0
}

# re_match <ERE-pattern> <string> / re_match_i — case-insensitive; exit 0 on match.
# Uses bash [[ =~ ]] (ERE dialect, same as grep -E). Word boundaries in patterns: \< and \>
# (portable across GNU and BSD grep; \b and [[:<:]] are not).
re_match()   { [[ $2 =~ $1 ]]; }
re_match_i() { ( shopt -s nocasematch; [[ $2 =~ $1 ]] ); }

# regex_escape <literal> — escape for embedding in an ERE pattern (/ is not special in ERE)
regex_escape() { printf '%s' "$1" | sed 's/[][\.*^$(){}?+|&]/\\&/g'; }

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

# emit helpers — the structured responses of the hook wire protocol
emit_deny()     { printf '{"decision":"deny","reason":"%s"}\n' "$(json_escape "$1")"; }
emit_sysmsg()   { printf '{"system_message":"%s"}\n' "$(json_escape "$1")"; }
emit_context()  { printf '{"hook_specific_output":{"additional_context":"%s"}}\n' "$(json_escape "$1")"; }
