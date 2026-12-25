# json.awk: minimal JSON parser — reads JSON on stdin, prints "path<TAB>raw-token"
# per scalar. String values keep their raw JSON token (quotes/escapes intact), so
# the TSV transport never breaks on embedded newlines/tabs; consumers decode with
# unescape(). Phase 3: also usable as a library — the parse-inputs.awk driver sets
# buf/OUT/CURFILE per input and calls parse_doc(); see the DRIVER guards and perr().
BEGIN {
    CTRL = sprintf("%c", 0); for (i = 1; i < 32; i++) CTRL = CTRL sprintf("%c", i)
    if (OUT == "") OUT = "/dev/stdout"
}
# Standalone mode (no -v DRIVER): accumulate stdin and parse it in END, exactly as
# before phase 3. Driver mode (parse-inputs.awk) slurps each input itself and calls
# parse_doc() per file, so the record pattern and the END block stay inert there.
!DRIVER { buf = buf $0 "\n" }
END { if (!DRIVER) parse_doc() }
function parse_doc() {
    pos = 1
    parse_value("")
    ws()
    if (pos <= length(buf)) perr("PARSE_ERROR at offset " pos)
}
function ws() { while (pos <= length(buf) && substr(buf, pos, 1) ~ /[ \t\n\r]/) pos++ }
# Emit one path<TAB>raw-token line. OUT defaults to /dev/stdout (standalone mode —
# byte-identical to a plain print, probed on gawk 5.4.2); the phase-3 driver points
# OUT at each input's TSV output file.
function emit(path, raw) { print path "\t" raw > OUT }
# Parse-error exit. The message reaches stderr exactly as before; in driver mode
# (CURFILE set) the failing input path is also recorded in ERRFILE so the bash
# wrapper can answer with the per-file ok:false JSON contract.
function perr(msg) {
    print msg > "/dev/stderr"
    if (CURFILE != "" && ERRFILE != "") printf "FAILED_FILE\t%s\n", CURFILE > ERRFILE
    exit 1
}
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
        if (substr(buf, pos, 1) != "\"") perr("PARSE_ERROR: object key at " pos)
        key = unescape(parse_string_raw())
        # L-9 review round: keys are DECODED before entering the TSV path column, so
        # an escaped \t / \n in a key would forge field/line boundaries in the
        # transport (phantom-entry injection, measured in the slice-6c review round:
        # {"ZZ\nDEFAULT_BRANCH": "evil"} rendered a phantom DEFAULT_BRANCH entry).
        # Reject decoded keys containing control chars at the parser boundary.
        for (ki = 1; ki <= length(key); ki++) {
            if (index(CTRL, substr(key, ki, 1)) > 0) perr("PARSE_ERROR: control char in object key at " pos)
        }
        ws()
        if (substr(buf, pos, 1) != ":") perr("PARSE_ERROR: colon at " pos)
        pos++
        parse_value(path == "" ? key : path "." key)
        ws()
        c = substr(buf, pos, 1); pos++
        if (c == "}") return
        if (c != ",") perr("PARSE_ERROR: object separator at " pos)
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
        if (c != ",") perr("PARSE_ERROR: array separator at " pos)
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
            if (pos > length(buf)) perr("PARSE_ERROR: unterminated escape at " pos)
            e = substr(buf, pos, 1)
            if (index("\"\\/bfnrtu", e) == 0) perr("PARSE_ERROR: invalid escape at " pos)
            s = s e; pos++
            if (e == "u") {
                h = substr(buf, pos, 4)
                if (length(h) < 4 || h ~ /[^0-9a-fA-F]/) perr("PARSE_ERROR: invalid \\u escape at " pos)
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
        if (index(CTRL, c) > 0) perr("PARSE_ERROR: raw control char in string at " pos)
        if (c == "\"") return s
    }
    perr("PARSE_ERROR: unterminated string")
}
function parse_number(path,   s) {
    s = ""
    while (pos <= length(buf) && substr(buf, pos, 1) ~ /[-+0-9.eE]/) { s = s substr(buf, pos, 1); pos++ }
    if (s == "") perr("PARSE_ERROR: number at " pos)
    emit(path, s)
}
