#!/usr/bin/env bash
# render-templates.sh — the vibe-stack placeholder engine (bash).
#
# Simple {{NAME}} substitution over the templates, driven by an install map:
#   bash render-templates.sh -ProjectRoot <project> [-StackRoot <vibe-stack>] [-Map <install-map.json>] [-Values <values.json>] [-Defaults <defaults.json>] [-DryRun] [-Force] [-Adopt]
#   -StackRoot defaults to $VIBE_STACK_ROOT, else the nearest ancestor of this script that
#   contains stack/manifest.json — so the engine works unchanged from a plain clone and from
#   a user-level plugin install (~/.vibe/plugins/vibe-stack).
#
# Runs wherever Vibe runs hook commands: Git Bash on native Windows, bash on Linux/macOS.
# Dependencies: bash, awk, sed, grep, coreutils; sha256 via
# sha256sum (Linux, Git Bash), shasum -a 256 (macOS) or openssl as fallback.
#
# Placeholder resolution order (highest wins):
#   1. -Values file (init interview + repo analysis)
#   2. comment defaults in the template itself:   # default: NAME = value
#      or in markdown:                            <!-- default: NAME = value -->
#   3. defaults.json, by dotted key path
# A default value of the form  ref:defaults.json#key.path  pulls a (multi-line) value from
# defaults.json by dotted path.
#
# Substitution runs to a fixpoint, so default values may themselves contain {{OTHER}}
# placeholders. After rendering, no {{NAME}} may remain: if any placeholder is unresolved the
# engine prints them, exits 1 and writes NOTHING.
#
# Modes per install-map entry:
#   render     — substitute placeholders, write text (*.sh targets are written with LF endings)
#   copy       — byte-identical copy of one file
#   copy-tree  — recursive copy via one cp -r (semantics — empty dirs and symlinks are
#                copied but not manifest-listed, see the copy-tree staging comment
#                below; stack/ has neither today, measured 2026-12-21)
#   manifest   — render the project manifest last; {{GENERATED_FILES}}, {{STACK_NAME}},
#                {{STACK_VERSION}} are supplied by the engine
#   keep       — do not write anything; record the EXISTING project file in the manifest with
#                its current sha256 (class from the entry). Never overwrites; used by -Adopt.
#
# -Adopt (adopt mode for projects with a hand-written AGENTS.md): the AGENTS.md render entry
#   becomes a keep entry — the existing AGENTS.md is recorded in the manifest (class template,
#   so vibe-stack-update never overwrites it) and left byte-identical — and the template is
#   additionally rendered to .vibe/references/agents-md.stack-rendered.md as a merge reference.
#
# Output: JSON summary on stdout (files with sha256), exit 0; validation failure: JSON with
# "unresolved", exit 1, no files written.
#
# Safety guards (both abort before anything is written):
#   - without -Force the engine refuses to render into a project that already has AGENTS.md or
#     .vibe (re-init protection; -Force = explicit user-confirmed overwrite)
#   - every rendered *.sh target must pass `bash -n`, so a template/value combination that
#     produces broken shell (e.g. a multi-line value spilling out of a comment line) aborts
#   - JSON inputs are parsed strictly: an invalid escape (e.g. "\<"), a raw control
#     char inside a string (raw NUL is rejected bash-side before parsing), or a
#     control char in a decoded object key is a parse error (L-9: enforced for every
#     input — -Map/-Values/-Defaults and the stack manifest — so unreferenced
#     entries are covered too)

set -euo pipefail

StackRoot='' ProjectRoot='' Map='' Values='' Defaults='' DryRun=0 Force=0 Adopt=0
while [[ $# -gt 0 ]]; do
    case $1 in
        -StackRoot)   [[ $# -ge 2 ]] || { echo 'missing value for -StackRoot' >&2; exit 2; }; StackRoot=$2; shift 2 ;;
        -ProjectRoot) [[ $# -ge 2 ]] || { echo 'missing value for -ProjectRoot' >&2; exit 2; }; ProjectRoot=$2; shift 2 ;;
        -Map)         [[ $# -ge 2 ]] || { echo 'missing value for -Map' >&2; exit 2; }; Map=$2; shift 2 ;;
        -Values)      [[ $# -ge 2 ]] || { echo 'missing value for -Values' >&2; exit 2; }; Values=$2; shift 2 ;;
        -Defaults)    [[ $# -ge 2 ]] || { echo 'missing value for -Defaults' >&2; exit 2; }; Defaults=$2; shift 2 ;;
        -DryRun)      DryRun=1; shift ;;
        -Force)       Force=1; shift ;;
        -Adopt)       Adopt=1; shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done
# Stack-root resolution, in order: explicit -StackRoot > $VIBE_STACK_ROOT > nearest ancestor of
# this script containing stack/manifest.json. The last makes the engine self-locating: it works
# unchanged from a plain clone, from a user-level plugin install (~/.vibe/plugins/vibe-stack),
# and from any layout where the script stays inside the stack. pwd -P resolves symlinks.
ScriptDir=$(CDPATH= cd "$(dirname "$0")" && pwd -P)
if [[ -z $StackRoot ]]; then
    if [[ -n ${VIBE_STACK_ROOT:-} ]]; then
        StackRoot=$VIBE_STACK_ROOT
    else
        d=$ScriptDir
        while :; do
            if [[ -f $d/stack/manifest.json ]]; then StackRoot=$d; break; fi
            if [[ $d == "/" ]]; then break; fi
            d=$(dirname "$d")
        done
        if [[ -z $StackRoot ]]; then
            echo "stack root not found: no stack/manifest.json at or above $ScriptDir — pass -StackRoot <dir> or set VIBE_STACK_ROOT (or install vibe-stack as a plugin: git clone <repo> ~/.vibe/plugins/vibe-stack)" >&2
            exit 2
        fi
    fi
fi
if [[ -z $ProjectRoot ]]; then
    echo 'usage: bash render-templates.sh -ProjectRoot <dir> [-StackRoot <dir>] [-Map <install-map.json>] [-Values <values.json>] [-Defaults <defaults.json>] [-DryRun] [-Force] [-Adopt]' >&2
    echo '  -StackRoot defaults to $VIBE_STACK_ROOT, else the nearest ancestor of this script containing stack/manifest.json' >&2
    exit 2
fi

# derive defaults from the (not yet absolutized) stack root, then absolutize every path once
if [[ -z $Map ]]; then Map=$StackRoot/skills/vibe-stack-init/references/install-map.json; fi
if [[ -z $Defaults ]]; then Defaults=$StackRoot/skills/vibe-stack-init/references/defaults.json; fi

abs() { case $1 in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "$(pwd)" "$1" ;; esac; }
StackRoot=$(abs "$StackRoot")
ProjectRoot=$(abs "$ProjectRoot")
Map=$(abs "$Map")
if [[ -n $Values ]]; then Values=$(abs "$Values"); fi
Defaults=$(abs "$Defaults")

[[ -d $ProjectRoot ]] || { echo "project root not found: $ProjectRoot" >&2; exit 1; }
[[ -f $Map ]] || { echo "install map not found: $Map" >&2; exit 1; }
[[ -f $Defaults ]] || { echo "defaults file not found: $Defaults" >&2; exit 1; }
if [[ -n $Values ]] && [[ ! -f $Values ]]; then echo "values file not found: $Values" >&2; exit 1; fi
StackManifest=$StackRoot/stack/manifest.json
if [[ ! -f $StackManifest ]]; then
    echo "stack manifest not found: $StackManifest (regenerate it in the vibe-stack repo with: pwsh -NoProfile -File test/regenerate-manifest.ps1)" >&2
    exit 1
fi

# re-init protection: never write into an initialized project without explicit -Force
if [[ $DryRun -eq 0 ]] && [[ $Force -eq 0 ]] && { [[ -e $ProjectRoot/AGENTS.md ]] || [[ -d $ProjectRoot/.vibe ]]; }; then
    printf '{"ok":false,"error":"project already initialized (AGENTS.md or .vibe exists): run vibe-stack-update instead, or re-run with -Force only after explicit user confirmation"}\n'
    exit 1
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/vibe-render.XXXXXXXX") || exit 1
# Signal traps exit with 128+signal; the EXIT trap is the single cleanup path (it
# also runs on the signal exit), so a signal mid-render can no longer leave the
# script running with the staging dir deleted (M-3). The || warning keeps a failed
# cleanup (e.g. a Windows file lock) from masking the exit code under set -e.
trap 'rm -rf "$work" || printf "warning: could not remove staging dir: %s\n" "$work" >&2' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
tab=$(printf '\t')

# ---- embedded awk programs -------------------------------------------------
# jsonlib.awk: shared awk helpers (hexval/unescape), written once and loaded via a
# repeated -f before each program below (POSIX concatenation semantics for repeated
# -f; verified on GNU awk 5.4.2 (Windows host) and, via the full suite 117/0 with jq
# present and absent, on mawk 1.3.4 (Debian 12 default) and gawk 5.2.1 (Linux),
# 2026-12-22 — see docs/analyses/bash-project-surface-audit.md, "Debian verification
# session". Older mawk (e.g. 1.3.3) untested — accepted out of scope (human decision 2026-12-22).)
cat > "$work/jsonlib.awk" <<'AWK_EOF'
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
AWK_EOF

# json.awk: minimal JSON parser — reads JSON on stdin, prints "path<TAB>raw-token" per scalar.
# String values keep their raw JSON token (quotes/escapes intact), so the TSV transport never
# breaks on embedded newlines/tabs; consumers decode with unescape().
cat > "$work/json.awk" <<'AWK_EOF'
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
AWK_EOF

# plan.awk: turn map.tsv (entries.N.field) into plan lines "mode<TAB>srcRel<TAB>tgtRel<TAB>class"
cat > "$work/plan.awk" <<'AWK_EOF'
BEGIN { FS = "\t" }
$1 ~ /^entries\.[0-9]+\.source$/ { i = $1; sub(/\.source$/, "", i); src[i] = $2 }
$1 ~ /^entries\.[0-9]+\.target$/ { i = $1; sub(/\.target$/, "", i); tgt[i] = $2 }
$1 ~ /^entries\.[0-9]+\.mode$/   { i = $1; sub(/\.mode$/, "", i);   mod[i] = $2 }
$1 ~ /^entries\.[0-9]+\.class$/  { i = $1; sub(/\.class$/, "", i);  cls[i] = $2 }
END {
    for (i in src) print unescape(mod[i]) "\t" unescape(src[i]) "\t" unescape(tgt[i]) "\t" unescape(cls[i])
}
AWK_EOF

# render.awk: batch renderer — substitutes {{NAME}} placeholders for every job in one
# process. Jobs come from -v J=jobs.tsv (template <TAB> output <TAB> LF-flag per line).
#   -v D=defaults.tsv (dotted path <TAB> raw token; used for ref: lookups)
#   -v V=values.tsv   (NAME <TAB> raw token; overrides comment defaults)
#   -v E=extra.tsv    (engine-supplied values; overrides V; may not exist)
#   -v LOG=logfile    ("SEEN<TAB>name" / "UNRESOLVED<TAB>name" lines appended here)
# Per-job state (map/seen/unresolved) is reset between jobs; D/V/E are loaded once.
cat > "$work/render.awk" <<'AWK_EOF'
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
AWK_EOF

# validate.awk: render-time validation of values.json entries (ADR-005 D1).
# Rules apply to the DECODED value (same unescape() as lookup(), so \u-encoded
# wire forms cannot bypass them).
cat > "$work/validate.awk" <<'AWK_EOF'
function classof(name) {
    if (name == "DEFAULT_BRANCH") return "refname"
    if (name == "SPAWN_MIN_MESSAGE_LENGTH") return "integer"
    if (name == "HOOK_TIMEOUTS") return "number"
    if (name == "COMMIT_POLICY") return "enum"
    if (name == "FIXTURE_DIR_LIST" || name == "PROTECTED_DIR_LIST" || name == "PERSONA_NAME_LIST" || name == "EPHEMERAL_DIRS" || name == "FORBIDDEN_STAGED_FILE" || name == "FORBIDDEN_STAGED_FILE_NONASCII") return "sqsafe"
    if (name == "MERGE_POLICY" || name == "TEST_PERSONA" || name == "REVIEW_PERSONA_MATCH" || name == "DISPLAY_NAME" || name == "INTERROGATOR_MODEL" || name == "INTERROGATOR_THINKING" || name == "ALLOWED_WRITE_PATHS") return "dqsafe"
    return "raw"
}
function fail(name, reason) {
    printf "{\"ok\":false,\"error\":\"invalid value for %s: %s\"}\n", name, reason
    exit 1
}
{
    # Split on the FIRST tab only, mirroring the renderer's loadinto(). Pre-L-9 json.awk
    # accepted raw control bytes in strings, so a values.tsv line could hold extra
    # tabs; the L-9 parser hardening (slice 6c) now rejects raw control chars in
    # strings AND in decoded keys at parse time, so this first-tab split is defense in
    # depth only — keep it mirroring loadinto so both sides always agree.
    i = index($0, "\t")
    if (i == 0) next
    name = substr($0, 1, i - 1)
    if (name == "") next
    tok = substr($0, i + 1)
    if (length(tok) >= 2 && substr(tok, 1, 1) == "\"" && substr(tok, length(tok), 1) == "\"") val = unescape(tok)
    else val = tok
    # Raw TOML config lines are stack-authored (comment defaults / defaults.json
    # refs); a values.json entry must not override them (ADR-005 D4).
    if (name == "PERSONA_SCOPE" || name == "TOOL_PERMISSIONS" || name == "ACTIVE_MODEL_LINE") fail(name, "must not be set via values.json (stack-authored config line)")
    if (index(val, "{{") > 0 || index(val, "}}") > 0) fail(name, "must not contain {{ or }} (placeholder chaining)")
    cls = classof(name)
    if (cls == "refname" && val !~ /^[A-Za-z0-9._\/-]+$/) fail(name, "refname characters only, no shell metacharacters")
    if (cls == "integer" && val !~ /^[0-9]+$/) fail(name, "integer required")
    if (cls == "number" && val !~ /^[0-9]+(\.[0-9]+)?$/) fail(name, "number required")
    if (cls == "enum" && val !~ /^(pr-human-approval|agent-commits-per-slice|human-commits-only)$/) fail(name, "unknown commit policy")
    # L-17: TAB is rejected too — a decoded TAB in PROTECTED_DIR_LIST lands in the
    # rendered hook's TAB-separated rule lines and the rules loop splits pattern/reason
    # early, truncating patterns (measured false deny, audit doc L-17). Rejected
    # class-wide (classof) as defense-in-depth: the other sqsafe names render into
    # contexts where a TAB is inert (no TAB-separated transport).
    if (cls == "sqsafe" && (index(val, "'") > 0 || index(val, "\n") > 0 || index(val, "\r") > 0 || index(val, "\t") > 0)) fail(name, "single quote, tab or newline not allowed in this value")
    if (cls == "dqsafe" && val ~ /["\\$`\n\r]/) fail(name, "double quote, backslash, $ backtick or newline not allowed in this value")
    # Raw values rendered inside quoted heredocs (delimiter EOF) must not contain a
    # line equal to the delimiter — it breaks out into live shell (ADR-005 D4).
    # .sh targets are \r-stripped after substitution (render_one), so a value line
    # "EOF\r" would become a bare EOF line after validation; rejecting \r for these
    # names is harmless (a raw rule line with CR is anomalous; they also render into
    # markdown prose where \r is preserved but meaningless).
    if (name == "FORBIDDEN_PATTERN_LIST" || name == "FORBIDDEN_COMMAND_RULES" || name == "DENY_SHELL_SAMPLES" || name == "DENY_SHELL_RAW_SAMPLES" || name == "ALLOW_SHELL_SAMPLES" || name == "DENY_SPAWN_SAMPLES" || name == "ALLOW_SPAWN_SAMPLES" || name == "DENY_PUSH_SAMPLES") {
        if (index(val, "\r") > 0) fail(name, "carriage return not allowed in this value (.sh render strips it)")
        if (val ~ /(^|\n)EOF(\n|$)/) fail(name, "must not contain a line equal to the heredoc delimiter EOF")
    }
    # L-3: every non-empty FORBIDDEN_COMMAND_RULES line must be <ERE pattern><TAB><reason>
    # — a TAB-less line silently no-ops when it does not match, and when it matches it
    # breaks the hook's rules loop with an empty deny, masking every later rule
    # (protected dirs included). values.json is the untrusted boundary here;
    # stack-authored comment defaults / defaults.json refs are trusted.
    # Multi-TAB lines are harmless: the first TAB splits pattern from reason and any
    # interior TAB lands in the reason text (json_escape'd into the rendered hook).
    if (name == "FORBIDDEN_COMMAND_RULES") {
        nlines = split(val, rlines, "\n")
        for (li = 1; li <= nlines; li++) {
            rline = rlines[li]
            if (rline == "") continue
            t = index(rline, "\t")
            if (t <= 1 || t == length(rline)) fail(name, "every rule line must be <ERE pattern><TAB><reason> (line " li " has no TAB or an empty side)")
        }
    }
}
AWK_EOF

# hashjoin.awk: join sha256sum output with write.tsv, emit files.jsonl lines.
# Usage: awk -F'\t' -f hashjoin.awk hashes.txt write.tsv
#   hashes.txt: <64 hex><space><space|*>abspath  (sha256sum/shasum output format)
#   write.tsv:  mode<TAB>src<TAB>tgtRel<TAB>class<TAB>srcRel
# Replicates the per-file sed escaping (backslash then double-quote) exactly.
# L-13: GNU sha256sum escapes filenames containing a backslash or newline — the line
# starts with a backslash and each such character is backslash-escaped (\\ and \n) —
# which the old fixed-width parse misread (wrong hash slice, wrong key, silent empty
# sha256 in the manifest). The escaped form is now parsed: strip the leading backslash,
# keep the same offsets, unescape left to right. A write.tsv source with no hash entry
# aborts non-zero naming the path — a silent empty sha256 is worse than a loud failure.
cat > "$work/hashjoin.awk" <<'AWK_EOF'
function unescape_name(s,   out, i, c, n) {
    # Left-to-right decode of the GNU sha256sum escaped-filename form: \\ -> \ and
    # \n -> newline; any other backslash sequence is kept literal rather than decoded
    # — no supported sha256 tool emits one (GNU escapes only \\ and \n; shasum and the
    # openssl fallback emit no escaping), so this branch is defensive only: if a
    # foreign producer ever emits one, the join misses and aborts instead of silently
    # dropping the backslash.
    out = ""
    n = length(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\" && i < n) {
            i++
            c = substr(s, i, 1)
            if (c == "n") out = out "\n"
            else if (c == "\\") out = out "\\"
            else out = out "\\" c
        } else {
            out = out c
        }
    }
    return out
}
FILENAME == ARGV[1] {
    line = $0
    if (substr(line, 1, 1) == "\\") {
        # escaped-filename form (L-13): the leading backslash shifts every offset by one
        line = substr(line, 2)
        hash[unescape_name(substr(line, 67))] = substr(line, 1, 64)
    } else {
        hash[substr(line, 67)] = substr(line, 1, 64)
    }
    next
}
{
    src = $2; tgtRel = $3; class = $4; srcRel = $5
    if (!(src in hash)) {
        # L-13: never emit a silent empty sha256 — abort naming the path
        printf "hashjoin: no sha256 entry for source path: %s\n", src > "/dev/stderr"
        exit 1
    }
    h = hash[src]
    ep = tgtRel; gsub(/\\/, "\\\\", ep); gsub(/"/, "\\\"", ep)
    es = srcRel; gsub(/\\/, "\\\\", es); gsub(/"/, "\\\"", es)
    printf "{\"path\":\"%s\",\"source\":\"%s\",\"sha256\":\"%s\",\"class\":\"%s\"}\n", ep, es, h, class
}
AWK_EOF

# ---- parse inputs ----------------------------------------------------------
# json_err_escape <string> — JSON-escape a string for interpolation into the ok:false
# error JSON. Backslash, quote, \n \r \t first, then every remaining C0 byte as \u00XX
# (same substitution order and loop as lib.sh json_escape, M-6; NUL cannot occur in a
# bash variable). Measured in the slice-6c review round: an unescaped quote, TAB or CR
# in the interpolated path made the stdout line invalid RFC-8259 JSON off-Windows.
json_err_escape() {
    local s=$1 i hex ch
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}
    for i in 1 2 3 4 5 6 7 8 11 12 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31; do
        printf -v hex '%02x' "$i"
        printf -v ch "\\x$hex"
        s=${s//"$ch"/"\\u00$hex"}
    done
    printf '%s' "$s"
}
# json_no_nul <file> — fail when the file contains a NUL byte. gawk 5.4.2 measurably
# carries raw NUL through substr/index (slice-6c review round), and no awk-side NUL
# needle is verified on every awk (gawk 5.4.2 only; not isolated on mawk — older
# mawk e.g. 1.3.3 untested) — accepted out of scope (human decision 2026-12-22), so
# the guarantee is enforced here in bash with POSIX tr/cmp before the parser runs —
# this backstops NUL regardless of awk. Measured: suite 117/0 on mawk 1.3.4 (Debian
# 12 default) and gawk 5.2.1, jq present and absent, 2026-12-22 (audit doc "Debian
# verification session").
json_no_nul() { tr -d '\000' < "$1" | cmp -s - "$1"; }

# Parse failures on the JSON inputs answer with the engine's ok:false JSON contract on
# stdout (the same shape the render-abort paths use) and keep the awk PARSE_ERROR
# detail on stderr (L-9/slice 6c: the parser itself now rejects invalid escapes, raw
# control chars and control chars in decoded keys, so these wrappers are reachable
# from user-supplied -Values/-Defaults input, not only stack files).
json_inputs=("$Map" "$Defaults" "$StackManifest")
if [[ -n $Values ]]; then json_inputs+=("$Values"); fi
for f in "${json_inputs[@]}"; do
    json_no_nul "$f" || { printf '{"ok":false,"error":"JSON input contains a NUL byte: %s"}\n' "$(json_err_escape "$f")"; echo "JSON input contains a NUL byte: $f" >&2; exit 1; }
done
awk -f "$work/jsonlib.awk" -f "$work/json.awk" < "$Map" > "$work/map.tsv" || { printf '{"ok":false,"error":"install map is not valid JSON: %s"}\n' "$(json_err_escape "$Map")"; echo "install map is not valid JSON: $Map" >&2; exit 1; }
awk -f "$work/jsonlib.awk" -f "$work/json.awk" < "$Defaults" > "$work/defaults.tsv" || { printf '{"ok":false,"error":"defaults file is not valid JSON: %s"}\n' "$(json_err_escape "$Defaults")"; echo "defaults file is not valid JSON: $Defaults" >&2; exit 1; }
awk -f "$work/jsonlib.awk" -f "$work/json.awk" < "$StackManifest" > "$work/stackmanifest.tsv" || { printf '{"ok":false,"error":"stack manifest is not valid JSON: %s"}\n' "$(json_err_escape "$StackManifest")"; echo "stack manifest is not valid JSON: $StackManifest" >&2; exit 1; }
if [[ -n $Values ]]; then
    awk -f "$work/jsonlib.awk" -f "$work/json.awk" < "$Values" > "$work/values.tsv" || { printf '{"ok":false,"error":"values file is not valid JSON: %s"}\n' "$(json_err_escape "$Values")"; echo "values file is not valid JSON: $Values" >&2; exit 1; }
    awk -f "$work/jsonlib.awk" -f "$work/validate.awk" "$work/values.tsv" || exit 1
else
    : > "$work/values.tsv"
fi
awk -f "$work/jsonlib.awk" -f "$work/plan.awk" "$work/map.tsv" > "$work/plan.tsv"

# ---- build the op list (copy-tree expanded per file) ------------------------
# ops.tsv: mode <TAB> contentSrc(abs) <TAB> tgtRel <TAB> class <TAB> srcRel
: > "$work/ops.tsv"
while IFS="$tab" read -r mode srcRel tgtRel class; do
    [[ -n $mode ]] || continue
    src=$StackRoot/$srcRel
    if [[ $Adopt -eq 1 ]] && [[ $mode == "render" ]] && [[ $tgtRel == "AGENTS.md" ]]; then
        # adopt mode: keep the existing AGENTS.md (recorded in the manifest, never written),
        # and render the template once more as a merge reference under .vibe/references/
        [[ -f $ProjectRoot/$tgtRel ]] || { echo "adopt mode: existing file not found: $ProjectRoot/$tgtRel" >&2; exit 1; }
        printf '%s\n' "keep$tab$ProjectRoot/$tgtRel$tab$tgtRel$tab$class$tab$srcRel" >> "$work/ops.tsv"
        printf '%s\n' "render$tab$src$tab.vibe/references/agents-md.stack-rendered.md$tab$class$tab$srcRel" >> "$work/ops.tsv"
        continue
    fi
    case $mode in
        copy)
            [[ -f $src ]] || { echo "source not found: $src" >&2; exit 1; }
            printf '%s\n' "copy$tab$src$tab$tgtRel$tab$class$tab$srcRel" >> "$work/ops.tsv"
            ;;
        copy-tree)
            [[ -d $src ]] || { echo "source dir not found: $src" >&2; exit 1; }
            # Keep copy-tree as a single op (not per-file expanded): the render
            # loop stages it with one cp -r and expands to per-file write.tsv
            # entries for the manifest. Avoids ~100 per-file cp spawns.
            # cp -r semantics (empty dirs and symlinks copied but unlisted) are
            # documented at the staging site below (audit L-12).
            printf '%s\n' "copy-tree$tab$src$tab$tgtRel$tab$class$tab$srcRel" >> "$work/ops.tsv"
            ;;
        render)
            [[ -f $src ]] || { echo "source not found: $src" >&2; exit 1; }
            printf '%s\n' "render$tab$src$tab$tgtRel$tab$class$tab$srcRel" >> "$work/ops.tsv"
            ;;
        manifest)
            [[ -f $src ]] || { echo "source not found: $src" >&2; exit 1; }
            printf '%s\n' "manifest$tab$src$tab$tgtRel$tab$class$tab$srcRel" >> "$work/ops.tsv"
            ;;
        *) echo "unknown mode '$mode' for $srcRel" >&2; exit 1 ;;
    esac
done < "$work/plan.tsv"

# ---- render every render/manifest op into the staging area ------------------
# Batch strategy: collect all render jobs into jobs.tsv, render them in ONE awk
# process, then run the bash -n guard over the staged .sh files. Everything is
# staged at its FINAL relative path under $stage/ so the write phase is a single
# tar pipe instead of ~138 per-file mkdir+cp spawns.
: > "$work/write.tsv"      # mode <TAB> contentSrc(staged or abs) <TAB> tgtRel <TAB> class <TAB> srcRel
: > "$work/seen.txt"
: > "$work/unresolved.txt"
: > "$work/jobs.tsv"       # template <TAB> staged-output <TAB> LF-flag
: > "$work/shTargets.tsv"  # staged-output <TAB> tgtRel (for the bash -n guard)
: > "$work/render.log"     # shared SEEN/UNRESOLVED log from the batch renderer
: > "$work/extra.tsv"      # empty for regular renders; filled before the manifest render
stage=$work/stage
mkdir -p "$stage"
kept=0
manifestOp=''

# Pre-create ALL staging parent directories in ONE mkdir -p call (dedup in awk).
# ops.tsv column 3 is tgtRel for every mode; the staged path is $stage/$tgtRel.
# This covers both render targets (written by the batched awk) and copy targets
# (written by cp in the loop below), eliminating ~110 per-copy mkdir spawns.
mapfile -t stageDirs < <(awk -F'\t' -v st="$stage" '
    {
        n = split($3, parts, "/")
        if (n > 1) {
            d = st
            for (i = 1; i < n; i++) d = d "/" parts[i]
            if (!seen[d]++) print d
        }
    }
' "$work/ops.tsv")
if [[ ${#stageDirs[@]} -gt 0 ]]; then
    mkdir -p "${stageDirs[@]}" || { echo "stage mkdir failed" >&2; exit 1; }
fi

while IFS="$tab" read -r mode src tgtRel class srcRel; do
    case $mode in
        copy)
            # Stage the copy at its final relative path so the write phase can tar.
            # Parent directories were pre-created above.
            cp "$src" "$stage/$tgtRel" || { echo "stage copy failed: $src" >&2; exit 1; }
            printf '%s\n' "copy$tab$stage/$tgtRel$tab$tgtRel$tab$class$tab$srcRel" >> "$work/write.tsv"
            ;;
        copy-tree)
            # One cp -r stages the whole tree; then expand to per-file write.tsv
            # entries for manifest hashing. Replaces ~100 per-file cp spawns.
            # Semantics (audit L-12; corrected in the slice-6a review round — the
            # original "cp -r dereferences symlinks" claim was an artifact of MSYS
            # ln -s degrading to a content copy, measured on Git Bash): cp -r copies
            # empty directories, and copies encountered symlinks as symlinks (GNU
            # coreutils default, measured on WSL) — both land in the project but are
            # absent from write.tsv and the manifest because find -type f lists only
            # regular files (an absolute-target symlink points outside the project
            # and breaks on relocation). stack/ currently contains no empty directories and no
            # symlinks (measured 2026-12-21), so there is no current effect; if
            # stack/ ever gains either, expand per-file here (as the pre-batch
            # engine did) or reject them explicitly.
            mkdir -p "$stage/$tgtRel"
            cp -r "$src/." "$stage/$tgtRel/" || { echo "stage copy-tree failed: $src" >&2; exit 1; }
            while IFS= read -r f; do
                rel=${f#"$src"/}
                printf '%s\n' "copy$tab$stage/$tgtRel/$rel$tab$tgtRel/$rel$tab$class$tab$srcRel/$rel" >> "$work/write.tsv"
            done < <(find "$src" -type f | LC_ALL=C sort)
            ;;
        keep)
            kept=$((kept + 1))
            printf '%s\n' "keep$tab$src$tab$tgtRel$tab$class$tab$srcRel" >> "$work/write.tsv"
            ;;
        manifest)
            manifestOp=$src$tab$tgtRel$tab$class$tab$srcRel
            ;;
        render)
            staged=$stage/$tgtRel
            case $tgtRel in *.sh) lf=1 ;; *) lf=0 ;; esac
            printf '%s\n' "$src$tab$staged$tab$lf" >> "$work/jobs.tsv"
            case $tgtRel in *.sh) printf '%s\n' "$staged$tab$tgtRel" >> "$work/shTargets.tsv" ;; esac
            printf '%s\n' "render$tab$staged$tab$tgtRel$tab$class$tab$srcRel" >> "$work/write.tsv"
            ;;
    esac
done < "$work/ops.tsv"

# One awk process renders all jobs; SEEN/UNRESOLVED go to the shared log.
if [[ -s $work/jobs.tsv ]]; then
    awk -f "$work/jsonlib.awk" -f "$work/render.awk" \
        -v D="$work/defaults.tsv" -v V="$work/values.tsv" -v E="$work/extra.tsv" \
        -v J="$work/jobs.tsv" -v LOG="$work/render.log" \
        || { echo "render failed" >&2; exit 1; }
fi

# bash -n guard on every rendered .sh target (abort names the failing file).
while IFS="$tab" read -r staged tgtRel; do
    [[ -n $staged ]] || continue
    bash -n "$staged" 2>"$work/shn.err" || { printf '{"ok":false,"error":"rendered sh fails bash -n: %s"}\n' "$tgtRel"; cat "$work/shn.err" >&2; exit 1; }
done < "$work/shTargets.tsv"

# Split the shared render log into seen.txt / unresolved.txt (2 spawns total).
if [[ -s $work/render.log ]]; then
    awk -F'\t' '$1 == "SEEN" { print $2 }' "$work/render.log" > "$work/seen.txt"
    awk -F'\t' '$1 == "UNRESOLVED" { print $2 }' "$work/render.log" > "$work/unresolved.txt"
fi

# ---- manifest entry: rendered last, engine supplies STACK_NAME/STACK_VERSION/GENERATED_FILES
filesArray='[]'
if [[ -n $manifestOp ]]; then
    msrc=${manifestOp%%$tab*}; rest=${manifestOp#*$tab}
    mtgt=${rest%%$tab*}; rest=${rest#*$tab}
    mclass=${rest%%$tab*}; msrcRel=${rest#*$tab}
    : > "$work/files.jsonl"
    if [[ -s $work/write.tsv ]]; then
        # Hash every source file in ONE sha256sum/shasum call, then join with
        # write.tsv in one awk process. Replaces ~3 spawns per file (sha256sum +
        # 2x sed) with ~2 total. openssl has no multi-file mode: fall back to a
        # per-file loop that emits the same hashes.txt format.
        if command -v sha256sum >/dev/null 2>&1; then
            mapfile -t hashSrcs < <(awk -F'\t' '{ print $2 }' "$work/write.tsv")
            sha256sum "${hashSrcs[@]}" > "$work/hashes.txt" 2>"$work/sha.err" || { cat "$work/sha.err" >&2; exit 1; }
        elif command -v shasum >/dev/null 2>&1; then
            mapfile -t hashSrcs < <(awk -F'\t' '{ print $2 }' "$work/write.tsv")
            shasum -a 256 "${hashSrcs[@]}" > "$work/hashes.txt" 2>"$work/sha.err" || { cat "$work/sha.err" >&2; exit 1; }
        elif command -v openssl >/dev/null 2>&1; then
            : > "$work/hashes.txt"
            while IFS="$tab" read -r mode src tgtRel class srcRel; do
                h=$(openssl dgst -sha256 -r -- "$src" 2>/dev/null | awk '{print $1}')
                printf '%s  %s\n' "$h" "$src" >> "$work/hashes.txt"
            done < "$work/write.tsv"
        else
            echo 'no sha256 tool found (need sha256sum, shasum or openssl)' >&2; exit 1
        fi
        awk -F'\t' -f "$work/hashjoin.awk" "$work/hashes.txt" "$work/write.tsv" > "$work/files.jsonl"
    fi
    filesArray=$(awk 'NR > 1 { printf "," } { printf "%s", $0 }' "$work/files.jsonl")
    filesArray="[$filesArray]"
    sname=$(awk -F'\t' '$1 == "name" { print $2 }' "$work/stackmanifest.tsv")
    sver=$(awk -F'\t' '$1 == "version" { print $2 }' "$work/stackmanifest.tsv")
    : > "$work/extra.tsv"
    printf 'STACK_NAME\t%s\n' "$sname" >> "$work/extra.tsv"
    printf 'STACK_VERSION\t%s\n' "$sver" >> "$work/extra.tsv"
    printf 'GENERATED_FILES\t%s\n' "$filesArray" >> "$work/extra.tsv"
    staged=$stage/$mtgt
    mkdir -p "$stage/$(dirname "$mtgt")"
    case $mtgt in *.sh) lf=1 ;; *) lf=0 ;; esac
    : > "$work/render.log"  # truncate: manifest SEEN/UNRESOLVED extracted separately below
    printf '%s\n' "$msrc$tab$staged$tab$lf" > "$work/manifest-job.tsv"
    awk -f "$work/jsonlib.awk" -f "$work/render.awk" \
        -v D="$work/defaults.tsv" -v V="$work/values.tsv" -v E="$work/extra.tsv" \
        -v J="$work/manifest-job.tsv" -v LOG="$work/render.log" \
        || { echo "render failed for $msrcRel" >&2; exit 1; }
    awk -F'\t' '$1 == "SEEN" { print $2 }' "$work/render.log" >> "$work/seen.txt"
    awk -F'\t' '$1 == "UNRESOLVED" { print $2 }' "$work/render.log" >> "$work/unresolved.txt"
    awk -f "$work/jsonlib.awk" -f "$work/json.awk" < "$staged" > /dev/null || { printf '{"ok":false,"error":"rendered manifest is not valid JSON: %s"}\n' "$(json_err_escape "$mtgt")"; echo "rendered manifest is not valid JSON: $mtgt" >&2; exit 1; }
    printf '%s\n' "render$tab$staged$tab$mtgt$tab$mclass$tab$msrcRel" >> "$work/write.tsv"
fi

# ---- validate: abort before writing anything if placeholders remain ---------
if [[ -s $work/unresolved.txt ]]; then
    u=$(sort -u "$work/unresolved.txt" | awk '{ printf "%s\"%s\"", (NR > 1 ? "," : ""), $0 }')
    printf '{"ok":false,"unresolved":[%s]}\n' "$u"
    exit 1
fi

# ---- write ------------------------------------------------------------------
# All render and copy outputs are already staged at their final relative paths
# under $stage/. Write the whole tree in ONE tar pipe instead of ~138 per-file
# mkdir+cp spawns (~10.4s → ~0.1s for 138 files on Windows/MSYS). Keep entries
# are never staged, so they are never written. Fall back to the per-file loop
# when tar is unavailable.
written=0
if [[ $DryRun -eq 0 ]]; then
    written=$(awk -F'\t' '$1 != "keep" { n++ } END { print n+0 }' "$work/write.tsv")
    if command -v tar >/dev/null 2>&1; then
        tar -C "$stage" -cf - . | tar -C "$ProjectRoot" -xf - || { echo "write failed (tar)" >&2; exit 1; }
    else
        # Fallback: per-file copy from the staging area.
        mapfile -t targetDirs < <(awk -F'\t' -v pr="$ProjectRoot" '
            $1 != "keep" {
                n = split($3, parts, "/")
                if (n > 1) {
                    d = pr
                    for (i = 1; i < n; i++) d = d "/" parts[i]
                    if (!seen[d]++) print d
                }
            }
        ' "$work/write.tsv")
        if [[ ${#targetDirs[@]} -gt 0 ]]; then
            mkdir -p "${targetDirs[@]}" || { echo "mkdir failed" >&2; exit 1; }
        fi
        while IFS="$tab" read -r mode src tgtRel class srcRel; do
            case $mode in keep) continue ;; esac
            dest=$ProjectRoot/$tgtRel
            cp "$src" "$dest" || { echo "write failed: $dest" >&2; exit 1; }
        done < "$work/write.tsv"
    fi
fi

seenJson=$(sort -u "$work/seen.txt" | awk '{ printf "%s\"%s\"", (NR > 1 ? "," : ""), $1 }')
if [[ $DryRun -eq 1 ]]; then dryJson=true; else dryJson=false; fi
printf '{"ok":true,"dryRun":%s,"written":%s,"kept":%s,"placeholders":[%s],"files":%s}\n' "$dryJson" "$written" "$kept" "$seenJson" "$filesArray"
exit 0
