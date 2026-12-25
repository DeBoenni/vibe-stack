# jsonlib.awk: shared awk helpers (hexval/unescape), loaded via a repeated -f
# before each program that needs them (POSIX concatenation semantics for repeated
# -f; verified on GNU awk 5.4.2 (Windows host) and, via the full suite, on mawk
# 1.3.4 (Debian 12 default) and gawk 5.2.1 (Linux), 2026-12-22 — see
# docs/analyses/bash-project-surface-audit.md, "Debian verification session".
# Older mawk (e.g. 1.3.3) untested — accepted out of scope (human decision 2026-12-22).)
function hexval(h,   i, c, v) {
    # 4 hex digits -> code point, -1 on invalid; index-based digit values (awk string
    # arithmetic coerces non-numeric strings to 0, mapping letters to 10 — M-8).
    v = 0
    for (i = 1; i <= 4; i++) {
        c = tolower(substr(h, i, 1))
        if (length(c) != 1 || index("0123456789abcdef", c) == 0) return -1
        v = v * 16 + index("0123456789abcdef", c) - 1
    }
    return v
}
function unescape(raw,   s, i, c, e, out, h, v) {
    # decode a raw JSON string token (with quotes) to its actual value
    s = substr(raw, 2, length(raw) - 2)
    out = ""; i = 1
    while (i <= length(s)) {
        c = substr(s, i, 1)
        if (c == "\\" && i < length(s)) {
            e = substr(s, i + 1, 1); i += 2
            if (e == "n") out = out "\n"
            else if (e == "t") out = out "\t"
            else if (e == "r") out = out "\r"
            else if (e == "b") out = out "\b"
            else if (e == "f") out = out "\f"
            else if (e == "/") out = out "/"
            else if (e == "\\") out = out "\\"
            else if (e == "\"") out = out "\""
            else if (e == "u") {
                h = substr(s, i, 4); i += 4; v = hexval(h)
                if (v >= 0 && v < 128) out = out sprintf("%c", v)
                else out = out "\\u" h
            }
            else { print "PARSE_ERROR: invalid escape \\" e " at offset " i > "/dev/stderr"; exit 1 }
        } else { out = out c; i++ }
    }
    return out
}
