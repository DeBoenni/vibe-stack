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
set -u

VIBE_TAB=$'\t'

# json_escape <string> — print the string as a JSON string body (without surrounding quotes)
json_escape() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}
    printf '%s' "$s"
}

# json_get_str <payload> <key> — print the string value of a (unique) key anywhere in the
# payload, "" when absent or not a string. jq fast path when available, awk fallback.
# The awk fallback decodes the standard escapes and \uXXXX for ASCII code points (< 0x80);
# non-ASCII \uXXXX stays literal (awk cannot emit UTF-8 bytes locale-independently) and
# invalid escapes stay undecoded, backslash dropped (fail open). This closes the
# value-decoding bypass for printable ASCII (H-2); pre-existing residuals (\u0000 NUL
# dropped by bash $(...), \uXXXX in key names, duplicate keys) are tracked in the audit
# doc. The non-ASCII bound holds for the shipped ASCII-only deny patterns; project-added
# non-ASCII rules re-open it.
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

# re_match <ERE-pattern> <string> / re_match_i — case-insensitive; exit 0 on match.
# Uses bash [[ =~ ]] (ERE dialect, same as grep -E). Word boundaries in patterns: \< and \>
# (portable across GNU and BSD grep; \b and [[:<:]] are not).
re_match()   { [[ $2 =~ $1 ]]; }
re_match_i() { ( shopt -s nocasematch; [[ $2 =~ $1 ]] ); }

# regex_escape <literal> — escape for embedding in an ERE pattern (/ is not special in ERE)
regex_escape() { printf '%s' "$1" | sed 's/[][\.*^$(){}?+|&]/\\&/g'; }

# emit helpers — the structured responses of the hook wire protocol
emit_deny()     { printf '{"decision":"deny","reason":"%s"}\n' "$(json_escape "$1")"; }
emit_sysmsg()   { printf '{"system_message":"%s"}\n' "$(json_escape "$1")"; }
emit_context()  { printf '{"hook_specific_output":{"additional_context":"%s"}}\n' "$(json_escape "$1")"; }
