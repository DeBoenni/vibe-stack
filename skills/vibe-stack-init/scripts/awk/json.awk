BEGIN { CTRL = sprintf("%c", 0); for (i = 1; i < 32; i++) CTRL = CTRL sprintf("%c", i) }
{ buf = buf $0 "\n" }
END {
    pos = 1
    parse_value("")
    ws()
    if (pos <= length(buf)) { print "PARSE_ERROR at offset " pos > "/dev/stderr"; exit 1 }
}
function ws() { while (pos <= length(buf) && substr(buf, pos, 1) ~ /[ \t\n\r]/) pos++ }
function emit(path, raw) { print path "\t" raw }
function parse_value(path) {
    ws()
    c = substr(buf, pos, 1)
    if (c == "{") { pos++; parse_object(path); return }
    if (c == "[") { pos++; parse_array(path); return }
    if (c == "\"") { emit(path, parse_string_raw()); return }
    if (substr(buf, pos, 4) == "true")  { pos += 4; emit(path, "true");  return }
    if (substr(buf, pos, 5) == "false") { pos += 5; emit(path, "false"); return }
    if (substr(buf, pos, 4) == "null")  { pos += 4; emit(path, "null");  return }
    parse_number(path)
}
function parse_object(path,   key, c, ki) {
    ws()
    if (substr(buf, pos, 1) == "}") { pos++; return }
    while (1) {
        ws()
        if (substr(buf, pos, 1) != "\"") { print "PARSE_ERROR: object key at " pos > "/dev/stderr"; exit 1 }
        key = unescape(parse_string_raw())
        # L-9 review round: keys are DECODED before entering the TSV path column, so
        # an escaped \t / \n in a key would forge field/line boundaries in the
        # transport (phantom-entry injection, measured in the slice-6c review round:
        # {"ZZ\nDEFAULT_BRANCH": "evil"} rendered a phantom DEFAULT_BRANCH entry).
        # Reject decoded keys containing control chars at the parser boundary.
        for (ki = 1; ki <= length(key); ki++) {
            if (index(CTRL, substr(key, ki, 1)) > 0) { print "PARSE_ERROR: control char in object key at " pos > "/dev/stderr"; exit 1 }
        }
        ws()
        if (substr(buf, pos, 1) != ":") { print "PARSE_ERROR: colon at " pos > "/dev/stderr"; exit 1 }
        pos++
        parse_value(path == "" ? key : path "." key)
        ws()
        c = substr(buf, pos, 1); pos++
        if (c == "}") return
        if (c != ",") { print "PARSE_ERROR: object separator at " pos > "/dev/stderr"; exit 1 }
    }
}
function parse_array(path,   i, c) {
    i = 0
    ws()
    if (substr(buf, pos, 1) == "]") { pos++; return }
    while (1) {
        parse_value(path "." i); i++
        ws()
        c = substr(buf, pos, 1); pos++
        if (c == "]") return
        if (c != ",") { print "PARSE_ERROR: array separator at " pos > "/dev/stderr"; exit 1 }
    }
}
function parse_string_raw(   s, c, e, h) {
    s = "\""; pos++
    while (pos <= length(buf)) {
        c = substr(buf, pos, 1); s = s c; pos++
        if (c == "\\") {
            # L-9: strict JSON escapes only — " \ / b f n r t u, and u must be followed
            # by 4 hex digits. Rejected here in the parser (not only when a consumer
            # decodes the value), so UNREFERENCED entries of every JSON input
            # (-Map/-Values/-Defaults) are validated too.
            if (pos > length(buf)) { print "PARSE_ERROR: unterminated escape at " pos > "/dev/stderr"; exit 1 }
            e = substr(buf, pos, 1)
            if (index("\"\\/bfnrtu", e) == 0) { print "PARSE_ERROR: invalid escape at " pos > "/dev/stderr"; exit 1 }
            s = s e; pos++
            if (e == "u") {
                h = substr(buf, pos, 4)
                if (length(h) < 4 || h ~ /[^0-9a-fA-F]/) { print "PARSE_ERROR: invalid \\u escape at " pos > "/dev/stderr"; exit 1 }
                s = s h; pos += 4
            }
            continue
        }
        # L-9: raw control chars below 0x20 are invalid inside JSON strings and would
        # silently truncate the value via the TSV transport (emit prints one
        # path<TAB>raw line per scalar) — reject them at the parser boundary. Valid
        # multi-line JSON never has a raw newline inside a string span (newlines only
        # occur between tokens, where ws() eats them), so this cannot false-positive.
        # NUL is in CTRL as well: sprintf("%c",0) yields a NUL byte on gawk 5.4.2 and
        # index() matches it (measured, slice-6c review round — an earlier comment
        # claiming NUL cannot occur in an awk string was false on gawk). A bash-side
        # tr/cmp pre-check also rejects NUL in any JSON input before the parser runs,
        # awk-agnostically. mawk: full suite 117/0 on mawk 1.3.4 (Debian 12 default,
        # 2026-12-22 — audit doc "Debian verification session"); the parser-side
        # sprintf("%c",0) NUL needle was not isolated on mawk and older mawk (e.g.
        # 1.3.3) is untested — accepted out of scope (human decision 2026-12-22).
        if (index(CTRL, c) > 0) { print "PARSE_ERROR: raw control char in string at " pos > "/dev/stderr"; exit 1 }
        if (c == "\"") return s
    }
    print "PARSE_ERROR: unterminated string" > "/dev/stderr"; exit 1
}
function parse_number(path,   s) {
    s = ""
    while (pos <= length(buf) && substr(buf, pos, 1) ~ /[-+0-9.eE]/) { s = s substr(buf, pos, 1); pos++ }
    if (s == "") { print "PARSE_ERROR: number at " pos > "/dev/stderr"; exit 1 }
    emit(path, s)
}
