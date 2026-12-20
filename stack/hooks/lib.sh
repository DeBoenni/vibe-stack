#!/bin/sh
# lib.sh — shared helpers for the vibe-stack hooks. Every hook in .vibe/hooks/ sources this
# file:  . "$(dirname "$0")/lib.sh"  (fail open: if it is missing, the hook exits 0 silently).
#
# POSIX sh only (dash-safe, no bashisms). Hook wire protocol (Vibe): JSON payload on stdin,
# answer via exit code + stdout JSON, fail open on error. jq is used for payload parsing when
# present; otherwise a POSIX-awk fallback decodes the JSON string fields we need.
#
# Keep this API stable: hook scripts rendered at init are project-owned and never overwritten
# by vibe-stack-update, while lib.sh is class generic and may be refreshed by an update.

VIBE_TAB=$(printf '\t')

# json_escape <string> — print the string as a JSON string body (without surrounding quotes)
json_escape() {
    JSON_IN=$1 awk 'BEGIN {
        s = ENVIRON["JSON_IN"]
        out = ""
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (c == "\\") out = out "\\\\"
            else if (c == "\"") out = out "\\\""
            else if (c == "\n") out = out "\\n"
            else if (c == "\r") out = out "\\r"
            else if (c == "\t") out = out "\\t"
            else out = out c
        }
        printf "%s", out
    }'
}

# json_get_str <payload> <key> — print the string value of a (unique) key anywhere in the
# payload, "" when absent or not a string. jq fast path when available, awk fallback.
json_get_str() {
    _payload=$1 _key=$2
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$_payload" | jq -r --arg k "$_key" '.. | objects | .[$k]? // empty | strings' 2>/dev/null | head -n 1
        return
    fi
    JSON_IN=$_payload JSON_KEY=$_key awk 'BEGIN {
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
                else out = out e
            } else { out = out c; j++ }
        }
        printf "%s", out
    }'
}

# re_match <ERE-pattern> <string> / re_match_i — case-insensitive; exit 0 on match.
# Word boundaries in patterns: \< and \> (portable across GNU and BSD grep; \b and
# [[:<:]] are not).
re_match()   { printf '%s' "$2" | grep -Eq -e "$1"; }
re_match_i() { printf '%s' "$2" | grep -Eiq -e "$1"; }

# regex_escape <literal> — escape for embedding in an ERE pattern (/ is not special in ERE)
regex_escape() { printf '%s' "$1" | sed 's/[][\.*^$(){}?+|&]/\\&/g'; }

# emit helpers — the structured responses of the hook wire protocol
emit_deny()     { printf '{"decision":"deny","reason":"%s"}\n' "$(json_escape "$1")"; }
emit_sysmsg()   { printf '{"system_message":"%s"}\n' "$(json_escape "$1")"; }
emit_context()  { printf '{"hook_specific_output":{"additional_context":"%s"}}\n' "$(json_escape "$1")"; }
