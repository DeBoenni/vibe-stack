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
# Dependencies: bash >= 5.2, jq >= 1.6, coreutils; sha256 via
# sha256sum (Linux, Git Bash), shasum -a 256 (macOS) or openssl as fallback.
#
# Placeholder resolution order (highest wins):
#   1. -Values file (init interview + repo analysis)
#   2. comment defaults in the template itself:   # default: NAME = value
#      or in markdown:                            <!-- default: NAME = value -->
#      (a trailing '-->' plus surrounding blanks is trimmed in BOTH forms, so the markdown
#      form needs no special case and a '#'-form value that ends in '-->' loses it)
#   3. defaults.json, by dotted key path
# A default value of the form  ref:defaults.json#key.path  pulls a (multi-line) value from
# defaults.json by dotted path.
#
# Substitution runs to a fixpoint, so default values may themselves contain {{OTHER}}
# placeholders. After rendering, no {{NAME}} may remain: if any placeholder is unresolved the
# engine prints them, exits 1 and writes NOTHING.
#
# Modes per install-map entry (the engine validates the field against exactly these four):
#   render     — substitute placeholders, write text (*.sh targets are written with LF endings)
#   copy       — byte-identical copy of one file
#   copy-tree  — recursive copy via one cp -r (semantics — empty dirs and symlinks are
#                copied but not manifest-listed, see the copy-tree staging comment
#                below; stack/ has neither today, measured 2026-12-21)
#   manifest   — render the project manifest last; {{GENERATED_FILES}}, {{STACK_NAME}},
#                {{STACK_VERSION}} are supplied by the engine
# The engine ALSO uses a keep op, which an install map cannot declare: -Adopt synthesizes it
# for the existing AGENTS.md — do not write anything, record the EXISTING project file in the
# manifest with its current sha256. Never overwrites.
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
#     char inside a string (including raw NUL — rejected by jq's parser), or a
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
StackManifest=$StackRoot/stack/manifest.json

# Reject control characters in input paths at the boundary: a path containing a
# TAB or newline would forge field/line boundaries in the TSV transports and
# error-message interpolation downstream (defense in depth; the paths reach jq
# as quoted argv and error JSON via json_err_escape, but the TSV consumers
# split on TAB/newline).
inputPaths=("$Map" "$Defaults" "$StackManifest")
if [[ -n $Values ]]; then inputPaths+=("$Values"); fi
for p in "${inputPaths[@]}"; do
    case $p in
        *$'\t'*|*$'\n'*|*$'\r'*) echo "input path contains a control character: $p" >&2; exit 2 ;;
    esac
done

[[ -d $ProjectRoot ]] || { echo "project root not found: $ProjectRoot" >&2; exit 1; }
[[ -f $Map ]] || { echo "install map not found: $Map" >&2; exit 1; }
[[ -f $Defaults ]] || { echo "defaults file not found: $Defaults" >&2; exit 1; }
if [[ -n $Values ]] && [[ ! -f $Values ]]; then echo "values file not found: $Values" >&2; exit 1; fi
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

# ---- shipped jq program ------------------------------------------------------
# hashjoin.jq (sha256 join) lives as a real file in jq/ next to this script.
# A missing file exits 2 naming the path. The L-13 pins read hashjoin.jq from
# this directory.
JQDIR=$ScriptDir/jq
[[ -f $JQDIR/hashjoin.jq ]] || { echo "engine file missing: $JQDIR/hashjoin.jq (reinstall or re-clone vibe-stack)" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq is required by the render engine (ADR-008) but is not on PATH" >&2; exit 2; }

# ---- parse inputs ----------------------------------------------------------
# json_err_escape_to <string> <out-var> — JSON-escape into the named variable (nameref
# out-param). Backslash, quote, \n \r \t first, then every remaining C0 byte as \u00XX
# (same substitution order and loop as lib.sh json_escape, M-6; NUL cannot occur in a
# bash variable). The out-var form exists because the stdout arrays escape one value per
# line: a command substitution there costs a fork per name, and the loop is fork-free by
# construction rather than by measurement (a review round measured +28% on one host and no
# measurable cost on another — see the hardening plan's Task 4 note). Reserved names: the
# out-var must not collide with this function's locals (s, i, hex, ch, __je).
json_err_escape_to() {
    local s=$1 i hex ch
    local -n __je=$2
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
    __je=$s
}
# json_err_escape <string> — the same escaping on stdout, for the one-shot ok:false error
# paths. Measured in the slice-6c review round: an unescaped quote, TAB or CR in the
# interpolated path made the stdout line invalid RFC-8259 JSON off-Windows.
json_err_escape() {
    local out
    json_err_escape_to "$1" out
    printf '%s' "$out"
}

# path_contained <rel> — true (rc 0) when rel stays inside the root it is joined to.
# Install-map targets are joined to the staging dir and the project root, sources to the
# stack root, and the result is handed to tar, cp and the shell. Refused:
#   - rooted paths and drive prefixes (absolute, or drive-relative),
#   - a backslash anywhere: MSYS/DOS resolve '\' as a separator even though this walk
#     splits on '/', so '..\..\x' would otherwise climb out,
#   - TAB, CR or LF: plan.tsv and the stderr diagnostics are line/TAB delimited, so one
#     field could forge extra ops and log lines (validate-then-transport mismatch),
#   - empty and '.' segments: the reported target name would stop matching the path
#     actually written.
# The empty and control-character arms are defence in depth: the per-entry field loop rejects
# an empty source/target and any TAB/CR/LF before this predicate runs, so those arms cannot
# fire through the map path today.
# One check per plan entry, before anything is staged, covers the tar pipe and the no-tar
# cp fallback alike.
path_contained() {
    local rel=$1 seg rest
    case $rel in
        ''|/*) return 1 ;;
        [A-Za-z]:*) return 1 ;;
        *\\*) return 1 ;;
        *$'\t'*|*$'\r'*|*$'\n'*) return 1 ;;
    esac
    rest=$rel
    while :; do
        seg=${rest%%/*}
        case $seg in ''|.|..) return 1 ;; esac
        [[ $rest == */* ]] || return 0
        rest=${rest#*/}
    done
}
# Raw NUL bytes in JSON input are rejected by jq's own parser. The wire-form
# \u0000 escape (valid JSON) is rejected fail-closed inside json_to_tsv.

# decode_token <token> <out-varname> — decode one TSV token column into the named
# variable (nameref out-param, in process: no command substitution, so trailing
# newlines survive natively and no fork is paid). Quoted JSON string tokens decode
# (short escapes, \\, \uXXXX to a raw byte for code points < 0x80); anything else
# passes through raw. Returns 1 on a malformed escape or decoded NUL (defense in
# depth; unreachable via the @json transport). Reserved names: the out-var must
# not collide with this function's locals (tok, s, i, c, e, h, v, hex, __out).
decode_token() {
    local tok=$1
    local -n __out=$2
    local s i c e h v hex
    if [[ ${#tok} -ge 2 && ${tok:0:1} == '"' && ${tok: -1} == '"' ]]; then
        s=${tok:1:${#tok}-2}
    else
        __out=$tok
        return 0
    fi
    __out=''
    [[ $s == *\\* ]] || { __out=$s; return 0; }  # fast path: no escapes
    i=0
    while [[ $i -lt ${#s} ]]; do
        c=${s:i:1}
        if [[ $c != '\' ]]; then __out+=$c; i=$((i + 1)); continue; fi
        # Trailing lone backslash: keep it literal (mirrors awk unescape's
        # i < length(s) guard — a \ at the last position is not an escape).
        if [[ $((i + 1)) -ge ${#s} ]]; then __out+='\'; i=$((i + 1)); continue; fi
        e=${s:i+1:1}; i=$((i + 2))
        case $e in
            n) __out+=$'\n' ;;
            t) __out+=$'\t' ;;
            r) __out+=$'\r' ;;
            b) __out+=$'\b' ;;
            f) __out+=$'\f' ;;
            /) __out+='/' ;;
            '\') __out+='\' ;;
            '"') __out+='"' ;;
            u)
                h=${s:i:4}; i=$((i + 4))
                if [[ $h =~ ^[0-9a-fA-F]{4}$ ]]; then
                    v=$((16#$h))
                    if [[ $v -eq 0 ]]; then
                        return 1  # decoded NUL — fail closed
                    elif [[ $v -lt 128 ]]; then
                        printf -v hex '%02x' "$v"
                        printf -v c '%b' "\\x$hex"
                        __out+=$c
                    else
                        __out+="\\u$h"
                    fi
                else
                    __out+="\\u$h"
                fi
                ;;
            *) return 1 ;;
        esac
    done
}

# parse_detail <errfile> — re-emit a captured parser stderr with the PARSE_ERROR
# prefix (the L-9 stderr contract; the message text itself is jq's).
parse_detail() {
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        printf 'PARSE_ERROR: %s\n' "${line%$'\r'}" >&2
    done < "$1"
}

# json_to_tsv <input.json> <output.tsv> — parse one JSON input with jq and emit
# "path<TAB>raw-token" per scalar. The token column is the @json re-encoding of
# the decoded value. Two checks jq does not provide natively:
#   - control chars in DECODED object keys (phantom-entry injection, L-9);
#   - decoded NUL bytes in string values (wire-form \u0000) — fail-closed (bash
#     cannot carry NUL).
# paths(scalars) is deliberately NOT used: jq's paths(f) drops values that are
# themselves false or null (the filter output acts as the select condition);
# unfiltered paths plus an explicit type select keeps null/false/number parity.
# Slurp mode (-s) + the length==1 check rejects empty, whitespace-only, and
# multi-document inputs (jq would otherwise silently accept them). MSYS jq
# writes \r\n line terminators; the \r is stripped in the consumers' read
# loops (${line%$'\r'}). No raw \r can occur inside a field
# (@json escapes \r in values; keys are control-char-checked). The output
# redirection creates $output when the command starts, before jq reads the
# input — the M-3 SIGTERM anchor (defaults.tsv appears when the defaults parse
# starts) depends on this.
json_to_tsv() {
    local input=$1 output=$2 rc=0
    : > "$work/jq.err"
    jq -rs '
        if length == 0 then
            error("empty input: no JSON document")
        elif length > 1 then
            error("multiple JSON documents in one input")
        else
            .[0]
            | def keyctrl: explode | any(. < 32);
              if any(.. | objects | keys[]; keyctrl) then
                  error("control char in object key")
              else
                  paths as $p
                  | getpath($p) as $v
                  | select (($v | type) as $t | $t != "array" and $t != "object")
                  | if (($v | strings | explode | any(. == 0)) // false) then
                        error("decoded NUL byte in string value")
                    else
                        (($p | map(tostring) | join(".")) + "\t" + ($v | @json))
                    end
              end
        end
    ' "$input" > "$output" 2> "$work/jq.err" || rc=$?
    if [[ $rc -ne 0 ]]; then
        parse_detail "$work/jq.err"
        return "$rc"
    fi
}

# ---- values validation (ADR-005 D1/D4, L-17, L-3, heredoc-EOF rules) ---------
# Rules apply to the DECODED value (via decode_token), so \u-encoded wire forms
# cannot bypass them. First-failure-wins (values.tsv is in document order).
classof() {
    local -n __cls=$2
    case $1 in
        DEFAULT_BRANCH) __cls=refname ;;
        HOOK_TIMEOUTS) __cls=number ;;
        COMMIT_POLICY) __cls=enum ;;
        FIXTURE_DIR_LIST|PROTECTED_DIR_LIST|EPHEMERAL_DIRS|FORBIDDEN_STAGED_FILE|FORBIDDEN_STAGED_FILE_NONASCII) __cls=sqsafe ;;
        MERGE_POLICY|TEST_PERSONA|DISPLAY_NAME|INTERROGATOR_MODEL|INTERROGATOR_THINKING|ALLOWED_WRITE_PATHS) __cls=dqsafe ;;
        *) __cls=raw ;;
    esac
}

# validate_fail <name> <reason> — print the ok:false contract line. The name is
# JSON-escaped: a values.json key may contain quotes/backslashes, and
# interpolating it raw would emit malformed JSON on stdout.
validate_fail() {
    printf '{"ok":false,"error":"invalid value for %s: %s"}\n' "$(json_err_escape "$1")" "$2"
}

validate_values() {
    local file=$1 line name token val cls rline pat reason n
    local refname_re='^[A-Za-z0-9._/-]+$'
    local number_re='^[0-9]+(\.[0-9]+)?$'
    local enum_re='^(pr-human-approval|agent-commits-per-slice|human-commits-only)$'
    while IFS= read -r line; do
        line=${line%$'\r'}  # MSYS jq writes \r\n; bash read keeps the \r
        # First-tab split: no tab -> skip; empty name -> skip.
        [[ $line == *$'\t'* ]] || continue
        name=${line%%$'\t'*}
        token=${line#*$'\t'}
        [[ -n $name ]] || continue
        decode_token "$token" val || { printf 'PARSE_ERROR: undecodable token for %s\n' "$name" >&2; return 1; }
        # Raw TOML config lines are stack-authored (comment defaults / defaults.json
        # refs); a values.json entry must not override them (ADR-005 D4).
        case $name in
            PERSONA_SCOPE|TOOL_PERMISSIONS|ACTIVE_MODEL_LINE)
                validate_fail "$name" "must not be set via values.json (stack-authored config line)"
                return 1 ;;
        esac
        if [[ $val == *'{{'* || $val == *'}}'* ]]; then
            validate_fail "$name" "must not contain {{ or }} (placeholder chaining)"
            return 1
        fi
        classof "$name" cls
        case $cls in
            refname)
                [[ $val =~ $refname_re ]] || { validate_fail "$name" "refname characters only, no shell metacharacters"; return 1; } ;;
            number)
                [[ $val =~ $number_re ]] || { validate_fail "$name" "number required"; return 1; } ;;
            enum)
                [[ $val =~ $enum_re ]] || { validate_fail "$name" "unknown commit policy"; return 1; } ;;
            sqsafe)
                # L-17: TAB is rejected too — a decoded TAB in PROTECTED_DIR_LIST lands
                # in the rendered hook's TAB-separated rule lines and truncates patterns.
                if [[ $val == *"'"* || $val == *$'\n'* || $val == *$'\r'* || $val == *$'\t'* ]]; then
                    validate_fail "$name" "single quote, tab or newline not allowed in this value"
                    return 1
                fi ;;
            dqsafe)
                if [[ $val == *'"'* || $val == *\\* || $val == *'$'* || $val == *'`'* || $val == *$'\n'* || $val == *$'\r'* ]]; then
                    validate_fail "$name" 'double quote, backslash, $ backtick or newline not allowed in this value'
                    return 1
                fi ;;
        esac
        # Raw values rendered inside quoted heredocs (delimiter EOF) must not contain a
        # line equal to the delimiter — it breaks out into live shell (ADR-005 D4). CR is
        # rejected for these names (.sh render strips it after substitution).
        case $name in
            FORBIDDEN_PATTERN_LIST|FORBIDDEN_COMMAND_RULES|DENY_SHELL_SAMPLES|DENY_SHELL_RAW_SAMPLES|ALLOW_SHELL_SAMPLES|DENY_PUSH_SAMPLES)
                if [[ $val == *$'\r'* ]]; then
                    validate_fail "$name" "carriage return not allowed in this value (.sh render strips it)"
                    return 1
                fi
                if [[ $val == EOF || $val == *$'\n'EOF || $val == EOF$'\n'* || $val == *$'\n'EOF$'\n'* ]]; then
                    validate_fail "$name" "must not contain a line equal to the heredoc delimiter EOF"
                    return 1
                fi ;;
        esac
        # L-3: every non-empty FORBIDDEN_COMMAND_RULES line must be
        # <ERE pattern><TAB><reason> with both sides non-empty — a TAB-less line silently
        # no-ops and, when it matches, breaks the hook's rules loop with an empty deny.
        if [[ $name == FORBIDDEN_COMMAND_RULES ]]; then
            n=0
            while IFS= read -r rline; do
                n=$((n + 1))
                [[ -z $rline ]] && continue
                pat=${rline%%$'\t'*}
                reason=${rline#*$'\t'}
                if [[ $rline != *$'\t'* || -z $pat || -z $reason ]]; then
                    validate_fail "$name" "every rule line must be <ERE pattern><TAB><reason> (line $n has no TAB or an empty side)"
                    return 1
                fi
            done <<< "$val"
        fi
    done < "$file"
}

# ---- batched renderer (in-process bash) -------------------------------------
# One pass over jobs.tsv (template <TAB> staged-output <TAB> LF-flag per line);
# no per-job or per-placeholder process spawns. D/V/E are the TSV transports
# (dotted path or NAME <TAB> raw @json token), loaded once per batch into
# associative arrays; per-job state (rMap/rSeen/rUnresolved) resets between
# jobs. Resolution order per job: comment defaults (# default: NAME = value —
# the char before 'default:' must not be [A-Za-z0-9_], so mydefault: does not
# count), then values.tsv, then extra.tsv. Substitution runs to a fixpoint (max
# 10 passes) so values may themselves contain {{OTHER}} placeholders; a placeholder
# still present after the cap is logged UNRESOLVED (the abort then fires). :sq and
# :toml escape the substituted value; any other marker, an unknown name or an
# undecodable token leaves the placeholder in place and logs UNRESOLVED. A
# value of the form ref:defaults.json#path pulls the dotted path from
# defaults.tsv (decoded too). SEEN/UNRESOLVED lines are appended to the log
# file. If the rendered text contains \r\n the output lines are rejoined with
# \r\n; a run of extra CRs collapses to one first, and LF-flag 1 strips all \r.
# Output lines matching the
# default-directive pattern are dropped. A quoted token that fails to decode
# counts as UNRESOLVED (fail-closed) rather than aborting the render.
declare -A rMap=() rSeen=() rUnresolved=() rDmap=() rVmap=() rEmap=()
# {{}} yields an empty token, which awk stores as an empty array key but bash
# rejects as a subscript; it is recorded in this flag instead and logged as an
# empty UNRESOLVED name.
rUnresolvedEmpty=0
# Blank class for the glob idioms below: awk's [ \t] as an explicit space+TAB
# ([:blank:] is locale-dependent, so the TAB is literal here).
r_blank=$' \t'

# render_load_tsv <file> <array-name> — first-TAB split, raw token stored;
# lines without a TAB are skipped, and so are empty keys (bash rejects them as
# subscripts; no lookup can produce one — placeholder names match [A-Z0-9_]+).
# Out-array name must not collide with the locals (file, line, key, __lt).
render_load_tsv() {
    local file=$1 line key
    local -n __lt=$2
    [[ -n $file && -f $file ]] || return 0
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}  # MSYS jq writes \r\n; bash read keeps the \r
        [[ $line == *$'\t'* ]] || continue
        key=${line%%$'\t'*}
        [[ -n $key ]] || continue
        __lt[$key]=${line#*$'\t'}
    done < "$file"
}

# render_parse_directive <line> <anchored-var> <name-var> <value-var> — the single
# 'default: NAME = value' comment grammar. Returns 0 when the line carries a directive: the
# comment marker ('#' or '<!--') must be its first non-blank text, and the 'default:'
# keyword must not be preceded by [A-Za-z0-9_] (so 'mydefault:' does not count). The
# out-vars receive 1 when the keyword sits directly after the marker — a directive line,
# which is dropped post-render — or 0 when it appears later in the comment (the line then
# survives), the NAME, and the value with surrounding blanks and one trailing '-->'
# trimmed. Globs only, no regex compiles. Out-vars must not collide with the locals
# (line, leading, d, off, cur, hit, tail, before, blankLead, rest, pos, pre, pname, pval,
# __pd_*).
render_parse_directive() {
    local line=$1 leading d off cur hit tail before blankLead rest pname pval pre
    local pos=-1
    local -n __pd_at=$2 __pd_name=$3 __pd_val=$4
    __pd_at=0; __pd_name=''; __pd_val=''
    leading=${line#"${line%%[!$r_blank]*}"}
    case $leading in
        '#'*) d=${leading#\#} ;;
        '<'*) [[ $leading == '<!--'* ]] || return 1; d=${leading#'<!--'} ;;
        *) return 1 ;;
    esac
    # off = offset of the text after the marker; the walk starts there (the marker
    # itself cannot contain 'default:', and the blanks before it are not [A-Za-z0-9_]).
    off=$((${#line} - ${#d}))
    cur=$off
    while [[ ${line:cur} == *default:* ]]; do
        tail=${line:cur}
        before=${tail%%default:*}
        hit=$((cur + ${#before}))
        if [[ $hit -eq 0 ]]; then pre=' '; else pre=${line:hit-1:1}; fi
        if [[ $pre != [A-Za-z0-9_] ]]; then pos=$hit; break; fi
        cur=$((hit + 1))
    done
    [[ $pos -ge 0 ]] || return 1
    rest=${line:pos+8}
    rest=${rest#"${rest%%[!$r_blank]*}"}
    pname=${rest%%[!A-Z0-9_]*}
    [[ -n $pname ]] || return 1
    rest=${rest:${#pname}}
    rest=${rest#"${rest%%[!$r_blank]*}"}
    [[ ${rest:0:1} == '=' ]] || return 1
    pval=${rest:1}
    pval=${pval#"${pval%%[!$r_blank]*}"}
    pval=${pval%"${pval##*[!$r_blank]}"}
    if [[ $pval == *--'>' ]]; then
        pval=${pval%--'>'}
        pval=${pval%"${pval##*[!$r_blank]}"}
    fi
    # Anchored form: the keyword is the first text after the marker and its blanks.
    tail=${line:off}
    blankLead=${tail#"${tail%%[!$r_blank]*}"}
    if [[ $pos -eq $((off + ${#tail} - ${#blankLead})) ]]; then __pd_at=1; fi
    __pd_name=$pname
    __pd_val=$pval
}

# render_extract_defaults <lines-array-name> — scan the slurped template lines for comment
# directives and set rMap[NAME]=value (comment defaults win over nothing: they are overlaid
# by values then extra afterwards). Array name must not collide with the locals
# (line, at, name, val, __la).
render_extract_defaults() {
    local -n __la=$1
    local line at name val
    for line in "${__la[@]}"; do
        line=${line%$'\r'}
        render_parse_directive "$line" at name val || continue
        rMap[$name]=$val
    done
}

# render_lookup <name> <out-var> — resolve NAME through rMap, decoding @json
# tokens with decode_token; a ref:defaults.json#path value resolves through
# rDmap (decoded too). Returns 1 when the name is unknown, the ref path is
# absent, or a token fails to decode. Out-var must not collide with the locals
# (name, raw, decoded, p, r, __lk).
render_lookup() {
    local name=$1 raw decoded p r
    local -n __lk=$2
    [[ -v rMap[$name] ]] || return 1
    raw=${rMap[$name]}
    if [[ ${#raw} -ge 2 && ${raw:0:1} == '"' && ${raw: -1} == '"' ]]; then
        decode_token "$raw" decoded || return 1
    else
        decoded=$raw
    fi
    if [[ $decoded == 'ref:defaults.json#'* ]]; then
        p=${decoded:18}
        [[ -v rDmap[$p] ]] || return 1
        r=${rDmap[$p]}
        if [[ ${#r} -ge 2 && ${r:0:1} == '"' && ${r: -1} == '"' ]]; then
            decode_token "$r" decoded || return 1
        else
            decoded=$r
        fi
    fi
    __lk=$decoded
    return 0
}

# escape_sq <string> <out-var> — ' becomes '\'' (ADR-005 D3). Out-var must not
# collide with the locals (s, rep, __eq).
escape_sq() {
    local s=$1 rep="'\\''"
    local -n __eq=$2
    __eq=${s//\'/$rep}
}

# escape_toml <string> <out-var> — escapes \\, ", \n, \r, \t, \b, \f (ADR-005
# D3); backslash first so the escapes inserted by later rules are not
# re-escaped. Out-var must not collide with the locals (s, v, __et).
escape_toml() {
    local s=$1 v
    local -n __et=$2
    v=${s//\\/\\\\}
    v=${v//\"/\\\"}
    v=${v//$'\n'/\\n}
    v=${v//$'\r'/\\r}
    v=${v//$'\t'/\\t}
    v=${v//$'\b'/\\b}
    v=${v//$'\f'/\\f}
    __et=$v
}

# render_is_directive <line> — true (rc 0) when the line is a default-directive line, i.e.
# matches ^[ \t]*(#|<!--)[ \t]*default:[ \t]*[A-Z0-9_]+[ \t]*= and is therefore dropped from
# the rendered output. A directive that appears later inside a comment line still supplies
# a default but survives (render_parse_directive reports the difference).
render_is_directive() {
    local line=$1 at name val
    render_parse_directive "$line" at name val && [[ $at -eq 1 ]]
}

# render_pass <text> <out-var> — one substitution pass: every {{NAME}},
# {{NAME:sq}} and {{NAME:toml}} is replaced via render_lookup; unknown names,
# unknown markers and malformed tokens stay in place and are recorded in
# rUnresolved, resolved names in rSeen. Segments after a match are cut by
# prefix length (substring), never by ${var#*pattern}, which is quadratic.
# Out-var must not collide with the locals (text, out, prefix, seg, token,
# name, marker, val, c, __rp).
render_pass() {
    local text=$1 out='' prefix seg token name marker val c
    local -n __rp=$2
    while [[ $text == *"{{"* ]]; do
        prefix=${text%%"{{"*}
        out+=$prefix
        seg=${text:${#prefix}+2}
        if [[ $seg != *"}}"* ]]; then
            rUnresolved['{{']=1
            out+='{{'
            text=$seg
            continue
        fi
        token=${seg%%"}}"*}
        text=${seg:${#token}+2}
        name=$token marker='' c=0
        if [[ $token == *:* ]]; then
            name=${token%%:*}
            marker=${token#*:}
            c=1
        fi
        if [[ -n $name && $name != *[!A-Z0-9_]* ]]; then
            rSeen[$name]=1
            if ! render_lookup "$name" val; then
                rUnresolved[$name]=1
                out+="{{$token}}"
                continue
            fi
            if [[ $marker == sq ]]; then
                escape_sq "$val" val
            elif [[ $marker == toml ]]; then
                escape_toml "$val" val
            elif [[ $c -eq 1 ]]; then
                rUnresolved[$token]=1
                out+="{{$token}}"
                continue
            fi
            out+=$val
        else
            if [[ -n $token ]]; then rUnresolved[$token]=1; else rUnresolvedEmpty=1; fi
            out+="{{$token}}"
        fi
    done
    __rp=$out$text
}

# render_mark_leftovers <text> — detection only, no substitution: record every placeholder
# still in the text as UNRESOLVED, with render_pass's classification so the reported names
# match a mid-pass abort: a well-formed {{NAME}} or {{NAME:sq}}/{{NAME:toml}} records its
# name, a well-formed name with any other marker records the token (that is what
# render_pass logs for it), and any malformed token records the token itself ('{{' for an
# unclosed pair, the empty flag for '{{}}').
render_mark_leftovers() {
    local text=$1 prefix seg token name marker
    while [[ $text == *"{{"* ]]; do
        prefix=${text%%"{{"*}
        seg=${text:${#prefix}+2}
        if [[ $seg != *"}}"* ]]; then
            rUnresolved['{{']=1
            text=$seg
            continue
        fi
        token=${seg%%"}}"*}
        text=${seg:${#token}+2}
        name=$token marker=''
        if [[ $token == *:* ]]; then
            name=${token%%:*}
            marker=${token#*:}
        fi
        if [[ -n $name && $name != *[!A-Z0-9_]* ]]; then
            if [[ -z $marker || $marker == sq || $marker == toml ]]; then
                rUnresolved[$name]=1
            else
                rUnresolved[$token]=1
            fi
        elif [[ -n $token ]]; then
            rUnresolved[$token]=1
        else
            rUnresolvedEmpty=1
        fi
    done
}

# normalize_eol <lf-flag> <text> <out-var> <dropped-var> — the single end-of-line contract:
# turn the rendered text into the bytes to write. A CR that runs into a line ending collapses
# first (a stray extra CR must not double the CRLF; a CR run mid-line is content and stays),
# then every line is rejoined with the separator the file uses — CRLF when any line ends that
# way, LF otherwise — and lf-flag 1 (= a *.sh target) strips every CR instead. Default-directive
# lines are dropped on the way; a dropped line that still carries a placeholder is appended to
# dropped-var, because the caller must report it as unresolved rather than lose it with the
# line. Stripping every CR that precedes an LF equals the old engine's per-line sub(/\r$/,"")
# because the text always ends with LF. Out-vars must not collide with the locals (lf, text,
# crlf, sep, parts, rest, line, tmp, __ne, __nd). The caller must initialise dropped-var: this
# function only appends to it, and returns early on the no-directive fast path.
normalize_eol() {
    local lf=$1 text=$2 crlf=0 sep=$'\n' rest line tmp
    local -a parts=()
    local -n __ne=$3
    local -n __nd=$4
    while [[ $text == *$'\r\r\n'* ]]; do text=${text//$'\r\r\n'/$'\r\n'}; done
    if [[ $text == *$'\r\n'* ]]; then crlf=1; fi
    if [[ $lf -eq 1 ]]; then
        text=${text//$'\r'/}
        crlf=0
    fi
    if [[ $crlf -eq 1 ]]; then sep=$'\r\n'; fi
    if [[ $text == *$'\r'* ]]; then text=${text//$'\r\n'/$'\n'}; fi
    if [[ $text != *default:* ]]; then
        # No line can match the default-directive pattern: one whole-text op.
        __ne=${text//$'\n'/$sep}
        return 0
    fi
    # Drop directive lines (each takes its separator with it, like the old engine's
    # continue) and rejoin; the final empty segment after the last LF contributes nothing,
    # so the loop stops when the rest is consumed.
    parts=()
    rest=$text
    while [[ -n $rest ]]; do
        line=${rest%%$'\n'*}
        rest=${rest:${#line}+1}
        if [[ $line == *default:* ]] && render_is_directive "$line"; then
            # A placeholder can survive on a dropped directive line (it was introduced by the
            # last pass); hand the line to the caller's dropped sink so render_job can still
            # report it as UNRESOLVED.
            if [[ $line == *"{{"* ]]; then __nd+=$line$'\n'; fi
            continue
        fi
        parts+=("$line")
    done
    if [[ ${#parts[@]} -eq 0 ]]; then __ne=''; else printf -v tmp '%s'"$sep" "${parts[@]}"; __ne=$tmp; fi
}

# render_job <template> <output> <lf-flag> <logfile> — render one job: slurp,
# extract comment defaults, overlay V then E, substitute to a fixpoint, normalize the line
# endings, log SEEN/UNRESOLVED, write.
render_job() {
    local T=$1 O=$2 LF=$3 log=$4
    local text='' out newtext p s logbuf raw='' dropped=''
    local -a SL=()
    rMap=() rSeen=() rUnresolved=() rUnresolvedEmpty=0
    # Slurp: mapfile splits the file into lines in one pass and the join
    # re-appends one \n per line, so the text always ends with \n. bash read
    # keeps a CR — the binary-read semantics the H-4 CRLF contract pins.
    if [[ -f $T ]]; then
        mapfile -t SL < "$T"
        if [[ ${#SL[@]} -gt 0 ]]; then printf -v text '%s\n' "${SL[@]}"; fi
        # The join manufactures that final \n, so a template whose LAST line ends with a bare
        # CR and no LF looks like a CRLF file and would flip every line to CRLF. Any text
        # containing a CRLF is re-read here (one extra read, only for CRLF-bearing templates);
        # the CR is dropped only when the file itself has no final LF, i.e. when the CR just
        # before the fabricated \n is the last line's content. This is a contract choice, not
        # old-engine parity: the pre-rewrite engine set no BINMODE, so under a text-mode awk
        # it saw no CR at all and wrote LF, while a byte-exact awk would have seen the CR and
        # written CRLF — host-dependent bytes, which is what this rewrite removes. A line that
        # ends in a bare CR is not a CRLF file, so the output stays LF everywhere.
        # Known scope: exactly ONE trailing CR. A template ending 'abc\r\r' with no LF still
        # reads as CRLF. A template containing a NUL byte is already out of contract (a bash
        # variable cannot hold NUL, so the slurp loses it too): read stops at the NUL, and the
        # drop then fires on a truncated raw.
        if [[ $text == *$'\r\n' ]]; then
            IFS= read -r -d '' raw < "$T" || true
            if [[ $raw != *$'\n' ]]; then text=${text%$'\r\n'}$'\n'; fi
        fi
    fi
    render_extract_defaults SL
    for s in "${!rVmap[@]}"; do rMap[$s]=${rVmap[$s]}; done
    for s in "${!rEmap[@]}"; do rMap[$s]=${rEmap[$s]}; done
    for ((p = 1; p <= 10; p++)); do
        render_pass "$text" newtext
        if [[ $newtext == "$text" ]]; then break; fi
        text=$newtext
    done
    normalize_eol "$LF" "$text" out dropped
    # Strict cap: the 10-pass fixpoint can leave a placeholder behind (a chain deeper than
    # the cap, or a cycle). Anything still in the OUTPUT is recorded as UNRESOLVED, so the
    # existing abort fires — exit 1, nothing written — instead of writing a file with a live
    # {{...}} in it, which is what the header contract promises. No shipped template reaches
    # the cap. Detection runs on the written text and, separately, on any dropped directive
    # line: a placeholder introduced by the LAST pass lands on a line that is then discarded,
    # so scanning only the output would lose it and report success.
    if [[ $out == *"{{"* ]]; then render_mark_leftovers "$out"; fi
    if [[ -n $dropped ]]; then render_mark_leftovers "$dropped"; fi
    logbuf=''
    for s in "${!rSeen[@]}"; do logbuf+="SEEN"$'\t'"$s"$'\n'; done
    for s in "${!rUnresolved[@]}"; do logbuf+="UNRESOLVED"$'\t'"$s"$'\n'; done
    if [[ $rUnresolvedEmpty -eq 1 ]]; then logbuf+="UNRESOLVED"$'\t'$'\n'; fi
    if [[ -n $logbuf ]]; then printf '%s' "$logbuf" >> "$log"; fi
    printf '%s' "$out" > "$O"
}

# render_batch <jobs.tsv> <defaults.tsv> <values.tsv> <extra.tsv> <logfile> —
# load D/V/E once, then render every job line in process.
render_batch() {
    local jobs=$1 log=$5 jline jT jrest jO jLF
    rDmap=() rVmap=() rEmap=()
    render_load_tsv "$2" rDmap
    render_load_tsv "$3" rVmap
    render_load_tsv "$4" rEmap
    while IFS= read -r jline || [[ -n $jline ]]; do
        jline=${jline%$'\r'}
        [[ $jline == *$'\t'* ]] || continue
        jT=${jline%%$'\t'*}
        jrest=${jline#*$'\t'}
        [[ $jrest == *$'\t'* ]] || continue
        jO=${jrest%%$'\t'*}
        jLF=${jrest#*$'\t'}
        render_job "$jT" "$jO" "$jLF" "$log" || return 1
    done < "$jobs"
}

# render_split_log <logfile> <truncate-flag> — append the field-2 of every
# SEEN/UNRESOLVED line to seen.txt / unresolved.txt (field 2 cut at the next
# TAB, so a token containing TABs keeps only its first segment; a TAB-less
# SEEN line appends an empty line). truncate-flag 1 empties both files first
# (the batch-phase split); 0 appends (the manifest-phase split).
# Out-vars must not collide with the locals (log, trunc, line, tag, rest, f2).
render_split_log() {
    local log=$1 trunc=$2 line tag rest f2
    if [[ $trunc == 1 ]]; then
        : > "$work/seen.txt"; : > "$work/unresolved.txt"
    fi
    while IFS= read -r line || [[ -n $line ]]; do
        tag=${line%%$tab*}
        case $tag in
            SEEN|UNRESOLVED) ;;
            *) continue ;;
        esac
        if [[ $line == *$tab* ]]; then
            rest=${line#*$tab}; f2=${rest%%$tab*}
        else
            f2=''
        fi
        if [[ $tag == SEEN ]]; then
            printf '%s\n' "$f2" >> "$work/seen.txt"
        else
            printf '%s\n' "$f2" >> "$work/unresolved.txt"
        fi
    done < "$log"
}
# Parse failures answer with the ok:false JSON contract on stdout and the parser
# detail on stderr with the PARSE_ERROR prefix.
json_to_tsv "$Map" "$work/map.tsv" || { printf '{"ok":false,"error":"install map is not valid JSON: %s"}\n' "$(json_err_escape "$Map")"; echo "install map is not valid JSON: $Map" >&2; exit 1; }
json_to_tsv "$Defaults" "$work/defaults.tsv" || { printf '{"ok":false,"error":"defaults file is not valid JSON: %s"}\n' "$(json_err_escape "$Defaults")"; echo "defaults file is not valid JSON: $Defaults" >&2; exit 1; }
json_to_tsv "$StackManifest" "$work/stackmanifest.tsv" || { printf '{"ok":false,"error":"stack manifest is not valid JSON: %s"}\n' "$(json_err_escape "$StackManifest")"; echo "stack manifest is not valid JSON: $StackManifest" >&2; exit 1; }
if [[ -n $Values ]]; then
    json_to_tsv "$Values" "$work/values.tsv" || { printf '{"ok":false,"error":"values file is not valid JSON: %s"}\n' "$(json_err_escape "$Values")"; echo "values file is not valid JSON: $Values" >&2; exit 1; }
    validate_values "$work/values.tsv" || exit 1
else
    : > "$work/values.tsv"
fi
# Build plan.tsv from map.tsv: one line per install-map entry that has a source —
# mode <TAB> srcRel <TAB> tgtRel <TAB> class, fields decoded with decode_token and validated
# before they reach the transport. One jq program selects the four fields per entry and
# emits them in install-map document order (ascending array index; deterministic — the
# golden-diff gate normalizes files-array order); entries without a source produce no line.
# jq only selects and orders: the tokens stay @json-encoded (an encoded scalar cannot
# contain a raw TAB/CR/LF) and are decoded and validated in the loop below, so nothing
# unvalidated ever reaches plan.tsv. records is the same split the hash join uses
# (scripts/jq/hashjoin.jq, where the rationale for dropping the final empty record lives).
if ! jq -Rnr --rawfile map "$work/map.tsv" '
    def records: split("\n") | if .[-1] == "" then .[:-1] else . end;
    reduce (($map | records)[]) as $line ({};
        ($line | split("\t")) as $f
        | ($f[0] // "") as $p
        | if ($p | test("^entries\\.[0-9]+\\.(source|target|mode|class)$"))
          then ($p | capture("^entries\\.(?<n>[0-9]+)\\.(?<k>source|target|mode|class)$")) as $c
               | setpath([$c.n, $c.k]; ($f[1] // ""))
          else . end)
    | to_entries
    | map(select(.value | has("source")))
    | sort_by(.key | tonumber)
    | .[]
    | [.key, (.value.mode // ""), (.value.source // ""), (.value.target // ""), (.value.class // "")]
    | join("\t")
' > "$work/planfields.tsv" 2> "$work/jq.err"; then
    parse_detail "$work/jq.err"
    printf '{"ok":false,"error":"install map fields are not decodable by the plan builder"}\n'
    exit 1
fi
: > "$work/plan.tsv"
while IFS="$tab" read -r n modeToken srcToken tgtToken clsToken; do
    [[ -n $n ]] || continue
    clsToken=${clsToken%$'\r'}  # MSYS jq writes \r\n; the CR lands on the last field
    decode_token "$modeToken" mode || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    decode_token "$srcToken" src || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    decode_token "$tgtToken" tgt || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    decode_token "$clsToken" cls || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    # Containment: a source is joined to the stack root and a target to the staging dir and
    # the project root, then handed to cp, tar and the shell. Both must stay inside those
    # roots and must not carry the TAB/CR/LF that would forge extra plan.tsv ops. Every
    # check runs before anything is staged, so the tar pipe and the no-tar cp fallback are
    # covered alike, and an abort writes nothing anywhere. The separator check covers ALL
    # FOUR fields (mode and class included): plan.tsv is TAB/LF delimited, so a TAB in mode
    # or an LF in class would append a row whose paths were never checked.
    for f in mode src tgt cls; do
        case ${!f} in
            *$'\t'*|*$'\r'*|*$'\n'*)
                printf '{"ok":false,"error":"install map field %s contains a control character"}\n' "$f"
                printf 'install map field %s must not contain TAB, CR or LF: entries.%s\n' "$f" "$n" >&2
                exit 1 ;;
        esac
    done
    case $mode in
        render|copy|copy-tree|manifest) ;;
        *)
            printf '{"ok":false,"error":"install map entry has an unknown mode"}\n'
            printf 'install map mode must be render, copy, copy-tree or manifest: entries.%s mode is "%s"\n' "$n" "$(printf '%q' "$mode")" >&2
            exit 1 ;;
    esac
    if [[ -z $src ]]; then
        printf '{"ok":false,"error":"install map entry has an empty source"}\n'
        printf 'install map entry must name a source file: entries.%s\n' "$n" >&2
        exit 1
    fi
    if ! path_contained "$src"; then
        printf '{"ok":false,"error":"install map source escapes the stack root: %s"}\n' "$(json_err_escape "$src")"
        printf 'install map source must be a normalised stack-relative path: entries.%s source is %s\n' "$n" "$src" >&2
        exit 1
    fi
    if [[ -z $tgt ]]; then
        printf '{"ok":false,"error":"install map entry has an empty target"}\n'
        printf 'install map entry must name a target path: entries.%s\n' "$n" >&2
        exit 1
    fi
    if ! path_contained "$tgt"; then
        printf '{"ok":false,"error":"install map target escapes the project root: %s"}\n' "$(json_err_escape "$tgt")"
        printf 'install map target must be a normalised project-relative path: entries.%s target is %s\n' "$n" "$tgt" >&2
        exit 1
    fi
    printf '%s\t%s\t%s\t%s\n' "$mode" "$src" "$tgt" "$cls" >> "$work/plan.tsv"
done < "$work/planfields.tsv"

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
# Batch strategy: collect all render jobs into jobs.tsv, render them in ONE
# in-process bash pass, then run the bash -n guard over the staged .sh files.
# Everything is staged at its FINAL relative path under $stage/ so the write
# phase is a single tar pipe instead of one mkdir+cp spawn per file.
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

# Pre-create ALL staging parent directories in ONE mkdir -p call (dedup in process).
# ops.tsv column 3 is tgtRel for every mode; the staged path is $stage/$tgtRel.
# This covers both render targets (written by the batch renderer) and copy targets
# (written by cp in the loop below), eliminating ~110 per-copy mkdir spawns.
declare -A stageDirSeen=()
stageDirs=()
while IFS="$tab" read -r mode src tgtRel class srcRel; do
    [[ $tgtRel == */* ]] || continue
    d=$stage rest=$tgtRel
    while [[ $rest == */* ]]; do
        d=$d/${rest%%/*}
        rest=${rest#*/}
        if [[ -z ${stageDirSeen[$d]+x} ]]; then stageDirSeen[$d]=1; stageDirs+=("$d"); fi
    done
done < "$work/ops.tsv"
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

# One in-process bash pass renders all jobs; SEEN/UNRESOLVED go to the shared log.
if [[ -s $work/jobs.tsv ]]; then
    render_batch "$work/jobs.tsv" "$work/defaults.tsv" "$work/values.tsv" \
        "$work/extra.tsv" "$work/render.log" \
        || { echo "render failed" >&2; exit 1; }
fi

# bash -n guard on every rendered .sh target (abort names the failing file).
while IFS="$tab" read -r staged tgtRel; do
    [[ -n $staged ]] || continue
    bash -n "$staged" 2>"$work/shn.err" || { printf '{"ok":false,"error":"rendered sh fails bash -n: %s"}\n' "$(json_err_escape "$tgtRel")"; cat "$work/shn.err" >&2; exit 1; }
done < "$work/shTargets.tsv"

# Split the shared render log into seen.txt / unresolved.txt (in process).
if [[ -s $work/render.log ]]; then
    render_split_log "$work/render.log" 1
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
        # write.tsv in one jq process (hashjoin.jq). openssl has no multi-file
        # mode: fall back to a per-file loop that emits the same hashes.txt format.
        # hashSrcs is write.tsv column 2 (the content source) per line, cut at the
        # next TAB; a TAB-less line yields an empty entry.
        hashSrcs=()
        while IFS= read -r line || [[ -n $line ]]; do
            if [[ $line == *$tab* ]]; then
                rest=${line#*$tab}; hashSrcs+=("${rest%%$tab*}")
            else
                hashSrcs+=("")
            fi
        done < "$work/write.tsv"
        if command -v sha256sum >/dev/null 2>&1; then
            sha256sum "${hashSrcs[@]}" > "$work/hashes.txt" 2>"$work/sha.err" || { cat "$work/sha.err" >&2; exit 1; }
        elif command -v shasum >/dev/null 2>&1; then
            shasum -a 256 "${hashSrcs[@]}" > "$work/hashes.txt" 2>"$work/sha.err" || { cat "$work/sha.err" >&2; exit 1; }
        elif command -v openssl >/dev/null 2>&1; then
            : > "$work/hashes.txt"
            while IFS="$tab" read -r mode src tgtRel class srcRel; do
                read -r h _ < <(openssl dgst -sha256 -r -- "$src" 2>/dev/null) || :
                printf '%s  %s\n' "$h" "$src" >> "$work/hashes.txt"
            done < "$work/write.tsv"
        else
            echo 'no sha256 tool found (need sha256sum, shasum or openssl)' >&2; exit 1
        fi
        jq -Rnr -f "$JQDIR/hashjoin.jq" --rawfile hashes "$work/hashes.txt" \
            --rawfile writes "$work/write.tsv" > "$work/files.jsonl"
    fi
    # filesArray + STACK_NAME + STACK_VERSION in process. files.jsonl lines are
    # joined with ","; both files are jq output, so the CR of MSYS CRLF is
    # stripped per line like every other jq-output consumer. sname/sver keep the
    # RAW @json token (field 2, cut at the next TAB): extra.tsv transports tokens
    # that render_lookup decodes. Repeated name/version keys accumulate with \n
    # between values.
    filesInner=''; fjN=0
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        if [[ $fjN -gt 0 ]]; then filesInner+=","; fi
        filesInner+=$line
        fjN=$((fjN + 1))
    done < "$work/files.jsonl"
    filesArray="[$filesInner]"
    sname=''; sver=''
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        [[ $line == *$tab* ]] || continue
        k=${line%%$tab*}
        rest=${line#*$tab}
        if [[ $rest == *$tab* ]]; then v=${rest%%$tab*}; else v=$rest; fi
        case $k in
            name)    if [[ -n $sname ]]; then sname+=$'\n'; fi; sname+=$v ;;
            version) if [[ -n $sver ]]; then sver+=$'\n'; fi; sver+=$v ;;
        esac
    done < "$work/stackmanifest.tsv"
    : > "$work/extra.tsv"
    printf 'STACK_NAME\t%s\n' "$sname" >> "$work/extra.tsv"
    printf 'STACK_VERSION\t%s\n' "$sver" >> "$work/extra.tsv"
    printf 'GENERATED_FILES\t%s\n' "$filesArray" >> "$work/extra.tsv"
    staged=$stage/$mtgt
    mkdir -p "$stage/$(dirname "$mtgt")"
    case $mtgt in *.sh) lf=1 ;; *) lf=0 ;; esac
    : > "$work/render.log"  # truncate: manifest SEEN/UNRESOLVED extracted separately below
    printf '%s\n' "$msrc$tab$staged$tab$lf" > "$work/manifest-job.tsv"
    render_batch "$work/manifest-job.tsv" "$work/defaults.tsv" "$work/values.tsv" \
        "$work/extra.tsv" "$work/render.log" \
        || { echo "render failed for $msrcRel" >&2; exit 1; }
    # SEEN/UNRESOLVED split, appending to the batch-phase files.
    render_split_log "$work/render.log" 0
    jq empty "$staged" 2> "$work/jq.err" || { parse_detail "$work/jq.err"; printf '{"ok":false,"error":"rendered manifest is not valid JSON: %s"}\n' "$(json_err_escape "$mtgt")"; echo "rendered manifest is not valid JSON: $mtgt" >&2; exit 1; }
    printf '%s\n' "render$tab$staged$tab$mtgt$tab$mclass$tab$msrcRel" >> "$work/write.tsv"
fi

# ---- validate: abort before writing anything if placeholders remain ---------
# Both stdout arrays are JSON-escaped through the out-var encoder: a placeholder token is
# raw template text, so it may contain a quote, backslash or control char, and
# interpolating it raw emitted invalid JSON. The out-var form keeps the loop fork-free
# (see json_err_escape_to).
if [[ -s $work/unresolved.txt ]]; then
    u=''; uN=0 esc=''
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $uN -gt 0 ]]; then u+=","; fi
        json_err_escape_to "$line" esc
        u+="\"$esc\""
        uN=$((uN + 1))
    done < <(sort -u "$work/unresolved.txt")
    printf '{"ok":false,"unresolved":[%s]}\n' "$u"
    exit 1
fi

# ---- write ------------------------------------------------------------------
# All render and copy outputs are already staged at their final relative paths
# under $stage/. Write the whole tree in ONE tar pipe instead of one mkdir+cp spawn
# per file (~10.4s → ~0.1s for the full map on Windows/MSYS, measured at 138 files).
# Keep entries
# are never staged, so they are never written. Fall back to the per-file loop
# when tar is unavailable.
written=0
if [[ $DryRun -eq 0 ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
        [[ ${line%%$tab*} == keep ]] || written=$((written + 1))
    done < "$work/write.tsv"
    if command -v tar >/dev/null 2>&1; then
        tar -C "$stage" -cf - . | tar -C "$ProjectRoot" -xf - || { echo "write failed (tar)" >&2; exit 1; }
    else
        # Fallback: per-file copy from the staging area.
        # The containment check is lexical, so it cannot see a link that already exists
        # inside the project; cp follows a symlinked directory and writes through a
        # symlinked or hard-linked destination file (both measured; GNU tar replaces what is
        # in the way, which is why the tar path above needs no equivalent guard — the tar
        # behaviour itself is hand-measured, not pinned). Two defences here: refuse any
        # DIRECTORY component that is a symlink, and unlink the destination before copying
        # it, so a link at the final component is replaced rather than followed.
        declare -A targetDirSeen=()
        targetDirs=()
        while IFS="$tab" read -r mode src tgtRel class srcRel; do
            if [[ $mode == keep ]]; then continue; fi
            [[ $tgtRel == */* ]] || continue
            d=$ProjectRoot rest=$tgtRel
            while [[ $rest == */* ]]; do
                d=$d/${rest%%/*}
                rest=${rest#*/}
                if [[ -L $d ]]; then
                    printf '{"ok":false,"error":"write target passes through a symlink: %s"}\n' "$(json_err_escape "$tgtRel")"
                    printf 'refusing to write through symlink: %s\n' "$d" >&2
                    exit 1
                fi
                if [[ -z ${targetDirSeen[$d]+x} ]]; then targetDirSeen[$d]=1; targetDirs+=("$d"); fi
            done
        done < "$work/write.tsv"
        if [[ ${#targetDirs[@]} -gt 0 ]]; then
            mkdir -p "${targetDirs[@]}" || { echo "mkdir failed" >&2; exit 1; }
        fi
        while IFS="$tab" read -r mode src tgtRel class srcRel; do
            case $mode in keep) continue ;; esac
            dest=$ProjectRoot/$tgtRel
            rm -f -- "$dest" || { echo "write failed: $dest" >&2; exit 1; }
            cp "$src" "$dest" || { echo "write failed: $dest" >&2; exit 1; }
        done < "$work/write.tsv"
    fi
fi

seenJson=''; sjN=0 esc=''
while IFS= read -r line || [[ -n $line ]]; do
    if [[ $sjN -gt 0 ]]; then seenJson+=","; fi
    json_err_escape_to "${line%%$tab*}" esc
    seenJson+="\"$esc\""
    sjN=$((sjN + 1))
done < <(sort -u "$work/seen.txt")
if [[ $DryRun -eq 1 ]]; then dryJson=true; else dryJson=false; fi
printf '{"ok":true,"dryRun":%s,"written":%s,"kept":%s,"placeholders":[%s],"files":%s}\n' "$dryJson" "$written" "$kept" "$seenJson" "$filesArray"
exit 0
