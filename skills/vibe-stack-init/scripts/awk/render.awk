# render.awk: batch renderer — substitutes {{NAME}} placeholders for every job in
# one process. Jobs come from -v J=jobs.tsv (template <TAB> output <TAB> LF-flag per
# line).
#   -v D=defaults.tsv (dotted path <TAB> raw token; used for ref: lookups)
#   -v V=values.tsv   (NAME <TAB> raw token; overrides comment defaults)
#   -v E=extra.tsv    (engine-supplied values; overrides V; may not exist)
#   -v LOG=logfile    ("SEEN<TAB>name" / "UNRESOLVED<TAB>name" lines appended here)
# Per-job state (map/seen/unresolved) is reset between jobs; D/V/E are loaded once.
BEGIN {
    FS = "\t"
    loadd(D)
    loadinto(V, vmap)
    loadinto(E, emap)
    while ((getline jline < J) > 0) {
        j1 = index(jline, "\t")
        if (j1 == 0) continue
        jT = substr(jline, 1, j1 - 1)
        jrest = substr(jline, j1 + 1)
        j2 = index(jrest, "\t")
        if (j2 == 0) continue
        jO = substr(jrest, 1, j2 - 1)
        jLF = substr(jrest, j2 + 1)
        render_one(jT, jO, jLF)
    }
    close(J)
}
function loadinto(f, arr,   line, i) {
    if (f == "") return
    while ((getline line < f) > 0) {
        i = index(line, "\t")
        if (i == 0) continue
        arr[substr(line, 1, i - 1)] = substr(line, i + 1)
    }
    close(f)
}
function render_one(T, O, LF,   buf, text, p, newtext, s, u, crlf, n, L, i, line, chk, out, k) {
    split("", map); split("", seen); split("", unresolved)
    buf = slurp(T)
    extract_comment_defaults(buf)
    for (k in vmap) map[k] = vmap[k]
    for (k in emap) map[k] = emap[k]
    text = buf
    for (p = 1; p <= 10; p++) {
        newtext = pass(text)
        if (newtext == text) break
        text = newtext
    }
    for (s in seen) print "SEEN\t" s >> LOG
    for (u in unresolved) print "UNRESOLVED\t" u >> LOG
    crlf = (index(text, "\r\n") > 0)
    if (LF == 1) { gsub(/\r/, "", text); crlf = 0 }
    n = split(text, L, "\n")
    out = ""
    for (i = 1; i <= n; i++) {
        line = L[i]
        chk = line; sub(/\r$/, "", chk)
        if (chk ~ /^[ \t]*(#|<!--)[ \t]*default:[ \t]*[A-Z0-9_]+[ \t]*=/) continue
        out = out chk
        if (i < n) out = out (crlf ? "\r\n" : "\n")
    }
    printf "%s", out > O
    close(O)
}
function loadd(f,   line, i) {
    if (f == "") return
    while ((getline line < f) > 0) {
        i = index(line, "\t")
        if (i == 0) continue
        dmap[substr(line, 1, i - 1)] = substr(line, i + 1)
    }
    close(f)
}
function slurp(f,   line, b) {
    b = ""
    while ((getline line < f) > 0) b = b line "\n"
    close(f)
    return b
}
function find_default(line,   off, i, pre) {
    off = 1
    while ((i = index(substr(line, off), "default:")) > 0) {
        i += off - 1
        pre = (i == 1) ? " " : substr(line, i - 1, 1)
        if (pre !~ /[A-Za-z0-9_]/) return i
        off = i + 1
    }
    return 0
}
function extract_comment_defaults(buf,   n, L, i, line, d, rest, name, val) {
    n = split(buf, L, "\n")
    for (i = 1; i <= n; i++) {
        line = L[i]; sub(/\r$/, "", line)
        if (line !~ /^[ \t]*(#|<!--)/) continue
        d = find_default(line)
        if (d == 0) continue
        rest = substr(line, d + 8)
        sub(/^[ \t]+/, "", rest)
        if (rest !~ /^[A-Z0-9_]+/) continue
        if (match(rest, /^[A-Z0-9_]+/)) name = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, length(name) + 1)
        sub(/^[ \t]*/, "", rest)
        if (substr(rest, 1, 1) != "=") continue
        val = substr(rest, 2)
        sub(/^[ \t]+/, "", val)
        sub(/[ \t]+$/, "", val)
        if (val ~ /-->$/) sub(/[ \t]*-->$/, "", val)
        map[name] = val
    }
}
function lookup(name,   raw, val, p, r) {
    found = 0
    if (!(name in map)) return ""
    raw = map[name]
    if (length(raw) >= 2 && substr(raw, 1, 1) == "\"" && substr(raw, length(raw), 1) == "\"") val = unescape(raw)
    else val = raw
    if (val ~ /^ref:defaults\.json#/) {
        p = substr(val, 19)
        if (p in dmap) {
            r = dmap[p]
            val = (length(r) >= 2 && substr(r, 1, 1) == "\"" && substr(r, length(r), 1) == "\"") ? unescape(r) : r
        } else return ""
    }
    found = 1
    return val
}
function pass(text,   out, i, seg, k, token, name, marker, c, val) {
    out = ""
    while ((i = index(text, "{{")) > 0) {
        out = out substr(text, 1, i - 1)
        seg = substr(text, i + 2)
        k = index(seg, "}}")
        if (k == 0) { unresolved["{{"] = 1; out = out "{{"; text = seg; continue }
        token = substr(seg, 1, k - 1)
        text = substr(seg, k + 2)
        name = token; marker = ""
        c = index(token, ":")
        if (c > 0) { name = substr(token, 1, c - 1); marker = substr(token, c + 1) }
        if (name ~ /^[A-Z0-9_]+$/) {
            seen[name] = 1
            val = lookup(name)
            if (!found) { unresolved[name] = 1; out = out "{{" token "}}"; continue }
            # Escaping markers (ADR-005 D3).
            if (marker == "sq") val = escape_sq(val)
            else if (marker == "toml") val = escape_toml(val)
            else if (c > 0) { unresolved[token] = 1; out = out "{{" token "}}"; continue }
            out = out val
        } else {
            unresolved[token] = 1
            out = out "{{" token "}}"
        }
    }
    return out text
}
function escape_sq(s,   out, i, c) {
    out = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "'") out = out "'\\''"
        else out = out c
    }
    return out
}
function escape_toml(s,   out, i, c) {
    out = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\\") out = out "\\\\"
        else if (c == "\"") out = out "\\\""
        else if (c == "\n") out = out "\\n"
        else if (c == "\r") out = out "\\r"
        else if (c == "\t") out = out "\\t"
        else if (c == "\b") out = out "\\b"
        else if (c == "\f") out = out "\\f"
        else out = out c
    }
    return out
}
