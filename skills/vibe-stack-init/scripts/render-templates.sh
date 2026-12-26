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
# Dependencies: bash, jq, awk (render.awk + hashjoin.awk + jsonlib.awk remain until
# Phase 2 of the jq-only plan), sed, grep, coreutils; sha256 via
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
StackManifest=$StackRoot/stack/manifest.json

# The parse driver transports the input paths through a TAB/newline-delimited
# SPEC file; reject control characters in those paths at the boundary so a path
# cannot forge SPEC records (security-auditor phase-3 finding).
for p in "$Map" "$Defaults" "$StackManifest" ${Values:+"$Values"}; do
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

# ---- shipped awk programs ---------------------------------------------------
# Phase 1 of the jq-only render engine plan replaced the JSON parse path
# (json.awk / plan.awk / validate.awk / parse-inputs.awk) with jq + bash.
# jsonlib.awk remains: render.awk still loads it for unescape() (Phase 2 inlines
# the decode into the bash renderer). hashjoin.awk remains until Phase 2. A
# missing file exits 2 naming the path. The L-13 pins read hashjoin.awk from
# this directory.
AWKDIR=$ScriptDir/awk
for af in jsonlib.awk render.awk hashjoin.awk; do
    [[ -f $AWKDIR/$af ]] || { echo "engine file missing: $AWKDIR/$af (reinstall or re-clone vibe-stack)" >&2; exit 2; }
done
command -v jq >/dev/null 2>&1 || { echo "jq is required by the render engine (ADR-008) but is not on PATH" >&2; exit 2; }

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
# Raw NUL bytes in JSON input are rejected by jq's own parser (measured: NUL
# inside a string and between tokens both fail with a jq parse error, rc=5) —
# the old bash-side tr/cmp pre-check (json_no_nul) was mawk-specific defense
# for the awk parser and is redundant now that jq is the only parser. The
# wire-form \u0000 escape (valid JSON) is rejected fail-closed inside
# json_to_tsv (decoded NUL check, plan section 10 answer 6).

# decode_token <token> <out-varname> — decode one TSV token column into the named
# variable (nameref), IN PROCESS: no command substitution, so trailing newlines
# survive natively and no fork is paid (MSYS fork ≈ 9 ms; decoding via $(...)
# measured +74% on the full render — phase-1 review Required finding on the
# original branch). Quoted JSON string tokens decode per the old jsonlib.awk
# unescape (short escapes, \\, and \uXXXX to a raw byte for code points < 0x80);
# anything else (numbers, booleans, null, empty) passes through raw — the
# quoted-token check of the old render.awk lookup() and validate.awk. With the
# jq @json transport (json_to_tsv) the old >= 0x80 literal passthrough branch is
# unreachable (jq emits raw UTF-8 for non-ASCII — accepted behavior change, plan
# section 10 answer 1), and a decoded NUL never reaches here (json_to_tsv rejects
# it fail-closed, plan section 10 answer 6). Returns 1 on a malformed escape or
# decoded NUL — unreachable via jq parse, defense in depth only. Reserved names:
# the out-var must not collide with this function's locals (tok, s, i, c, e, h,
# v, hex, __out).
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
                        return 1  # decoded NUL — fail closed (plan section 10 answer 6)
                    elif [[ $v -lt 128 ]]; then
                        printf -v hex '%02x' "$v"
                        printf -v c '%b' "\\x$hex"
                        __out+=$c
                    else
                        __out+="\\u$h"  # unreachable via @json; mirrors old unescape
                    fi
                else
                    __out+="\\u$h"  # unreachable via jq parse; mirrors old hexval -1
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
# "path<TAB>raw-token" per scalar, the transport the old json.awk produced. The
# token column is the @json re-encoding of the decoded value, which reproduces the
# old raw-token column byte-for-byte on every real input (verified against
# defaults.json, install-map.json and stack/manifest.json) while jq natively
# provides the L-9 strictness (invalid escapes, raw control chars in strings) and
# whole-file coverage (unreferenced entries). Two checks jq does not provide
# natively:
#   - control chars in DECODED object keys (phantom-entry injection, L-9);
#   - decoded NUL bytes in string values (wire-form \u0000) — fail-closed per plan
#     section 10 answer 6 (bash cannot carry NUL; resolves the deferred H-2a
#     residual in the safe direction).
# paths(scalars) is deliberately NOT used: jq's paths(f) drops values that are
# themselves false or null (the filter output acts as the select condition);
# unfiltered paths plus an explicit type select keeps null/false/number parity
# with the old parser. Windows MSYS jq writes \r\n line terminators (text-mode
# stdout, documented in stack/hooks/lib.sh json_load). The \r is stripped in the
# bash consumers' read loops (validate_values, the plan builder: ${line%$'\r'});
# the awk consumers (render.awk loadinto/loadd, the filesArray program) read
# through gawk's text-mode getline, which translates \r\n natively (measured on
# Git Bash: gawk getline on a CRLF file returns lines without \r; bash read
# keeps it). No raw \r can occur inside a field (@json escapes \r in values;
# keys are control-char-checked above). Parser detail goes to stderr with the
# PARSE_ERROR prefix; the return code is jq's (non-zero on any rejection).
# Root-shape divergence from the old parser (no consumer-visible effect — all four
# inputs are objects at root): a scalar root emits nothing (old: one empty-path
# line) and root-array element paths are 0/1 (old: .0/.1).
# The output redirection creates $output when the command starts, before jq
# reads the input — the M-3 SIGTERM anchor (defaults.tsv appears when the
# defaults parse starts) is preserved.
# Slurp mode (-s) wraps the input's JSON texts in an array; the length check
# restores the old parser's strictness for input classes jq would otherwise
# silently accept (code-review Critical, Phase 1): an empty or whitespace-only
# file (old: PARSE_ERROR, new without this check: rc=0 zero output) and
# multiple concatenated documents (old: PARSE_ERROR at the second document,
# new without this check: both merged last-wins into the TSV). Invalid JSON
# syntax still fails in jq's own parser regardless of slurp mode.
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

# ---- values validation (bash; replaces the deleted validate.awk) -------------
# Mirrors validate.awk rule-for-rule (ADR-005 D1/D4, L-17, L-3, heredoc-EOF rules):
# same first-tab split, same decoded-value rules via decode_token (rules apply to
# the DECODED value, so \u-encoded wire forms cannot bypass them), same check order,
# same first-failure-wins (values.tsv is in document order), same ok:false fail
# contract on stdout. All decoding and classification is in-process (nameref out
# params, no command substitution) — per-entry $(...) forks measured +74% on the
# full render (phase-1 review Required finding on the original branch).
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

# validate_fail <name> <reason> — print the ok:false contract line for a values
# entry. Cold path only (a validation failure aborts the render), so the
# $(json_err_escape) fork for the name is paid only on failure; the name is
# JSON-escaped because a values.json key may contain quotes/backslashes and
# interpolating it raw would emit malformed JSON on stdout (security-audit LOW,
# Phase 1 Task 1.3 on the original branch; the old validate.awk fail() shared the
# flaw).
validate_fail() {
    printf '{"ok":false,"error":"invalid value for %s: %s"}\n' "$(json_err_escape "$1")" "$2"
}

validate_values() {
    local file=$1 line name token val cls rline pat reason n
    local refname_re='^[A-Za-z0-9._/-]+$'
    local number_re='^[0-9]+(\.[0-9]+)?$'
    local enum_re='^(pr-human-approval|agent-commits-per-slice|human-commits-only)$'
    while IFS= read -r line; do
        line=${line%$'\r'}  # MSYS jq writes \r\n; bash read keeps the \r (gawk getline does not)
        # First-tab split, mirroring the old validate.awk and the renderer's
        # loadinto(): no tab -> skip; empty name -> skip.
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

# Parse failures on the JSON inputs answer with the engine's ok:false JSON contract on
# stdout (the same shape the render-abort paths use) and keep the parser detail on
# stderr with the PARSE_ERROR prefix (L-9/slice 6c; the message text is jq's now).
# These wrappers are reachable from user-supplied -Values/-Defaults input, not only
# stack files.
json_to_tsv "$Map" "$work/map.tsv" || { printf '{"ok":false,"error":"install map is not valid JSON: %s"}\n' "$(json_err_escape "$Map")"; echo "install map is not valid JSON: $Map" >&2; exit 1; }
json_to_tsv "$Defaults" "$work/defaults.tsv" || { printf '{"ok":false,"error":"defaults file is not valid JSON: %s"}\n' "$(json_err_escape "$Defaults")"; echo "defaults file is not valid JSON: $Defaults" >&2; exit 1; }
json_to_tsv "$StackManifest" "$work/stackmanifest.tsv" || { printf '{"ok":false,"error":"stack manifest is not valid JSON: %s"}\n' "$(json_err_escape "$StackManifest")"; echo "stack manifest is not valid JSON: $StackManifest" >&2; exit 1; }
if [[ -n $Values ]]; then
    json_to_tsv "$Values" "$work/values.tsv" || { printf '{"ok":false,"error":"values file is not valid JSON: %s"}\n' "$(json_err_escape "$Values")"; echo "values file is not valid JSON: $Values" >&2; exit 1; }
    validate_values "$work/values.tsv" || exit 1
else
    : > "$work/values.tsv"
fi
# Build plan.tsv from map.tsv (was plan.awk + the parse driver's run_plan). One line
# per install-map entry that has a source — mode <TAB> srcRel <TAB> tgtRel <TAB>
# class, fields decoded with decode_token. Entries emit in install-map document
# order (ascending array index; plan section 10 answer 5: the old plan.awk emitted
# gawk's unspecified hash-iteration order, unreproducible outside awk and
# platform-dependent today — document order is deterministic and the golden-diff
# gate normalizes files-array order). Entries without a source produce no line, as
# before.
declare -A planMode=() planSrc=() planTgt=() planClass=()
while IFS= read -r line; do
    line=${line%$'\r'}  # MSYS jq writes \r\n; bash read keeps the \r (gawk getline does not)
    [[ $line == *$'\t'* ]] || continue
    path=${line%%$'\t'*}
    token=${line#*$'\t'}
    [[ $path == entries.* ]] || continue
    rest=${path#entries.}
    n=${rest%.*}
    [[ $n =~ ^[0-9]+$ ]] || continue
    case ${rest##*.} in
        source) planSrc[$n]=$token ;;
        target) planTgt[$n]=$token ;;
        mode)   planMode[$n]=$token ;;
        class)  planClass[$n]=$token ;;
    esac
done < "$work/map.tsv"
: > "$work/plan.tsv"
while IFS= read -r n; do
    [[ -n $n ]] || continue
    decode_token "${planMode[$n]-}" mode || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    decode_token "${planSrc[$n]-}" src || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    decode_token "${planTgt[$n]-}" tgt || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    decode_token "${planClass[$n]-}" cls || { printf 'PARSE_ERROR: undecodable map field for entries.%s\n' "$n" >&2; exit 1; }
    printf '%s\t%s\t%s\t%s\n' "$mode" "$src" "$tgt" "$cls" >> "$work/plan.tsv"
done < <(printf '%s\n' "${!planSrc[@]}" | sort -n)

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
# tar pipe instead of one mkdir+cp spawn per file.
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
    awk -f "$AWKDIR/jsonlib.awk" -f "$AWKDIR/render.awk" \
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
        awk -F'\t' -f "$AWKDIR/hashjoin.awk" "$work/hashes.txt" "$work/write.tsv" > "$work/files.jsonl"
    fi
    # filesArray + STACK_NAME + STACK_VERSION in one awk; value files read via $(<file).
    awk -v FJ="$work/files.jsonl" -v SM="$work/stackmanifest.tsv" \
        -v FA="$work/fa.txt" -v SN="$work/sname.txt" -v SV="$work/sver.txt" '
        BEGIN {
            inner = ""; n = 0
            while ((getline line < FJ) > 0) { if (n > 0) inner = inner ","; inner = inner line; n++ }
            close(FJ)
            printf "%s", inner > FA; close(FA)
            sname = ""; sver = ""
            while ((getline line < SM) > 0) {
                i = index(line, "\t")
                if (i == 0) continue
                k = substr(line, 1, i - 1)
                rest = substr(line, i + 1)
                j = index(rest, "\t")
                v = (j > 0) ? substr(rest, 1, j - 1) : rest
                if (k == "name")    sname = (sname == "" ? v : sname "\n" v)
                if (k == "version") sver  = (sver  == "" ? v : sver  "\n" v)
            }
            close(SM)
            printf "%s", sname > SN; close(SN)
            printf "%s", sver  > SV; close(SV)
        }' < /dev/null
    filesArray="[$(<"$work/fa.txt")]"
    sname=$(<"$work/sname.txt")
    sver=$(<"$work/sver.txt")
    : > "$work/extra.tsv"
    printf 'STACK_NAME\t%s\n' "$sname" >> "$work/extra.tsv"
    printf 'STACK_VERSION\t%s\n' "$sver" >> "$work/extra.tsv"
    printf 'GENERATED_FILES\t%s\n' "$filesArray" >> "$work/extra.tsv"
    staged=$stage/$mtgt
    mkdir -p "$stage/$(dirname "$mtgt")"
    case $mtgt in *.sh) lf=1 ;; *) lf=0 ;; esac
    : > "$work/render.log"  # truncate: manifest SEEN/UNRESOLVED extracted separately below
    printf '%s\n' "$msrc$tab$staged$tab$lf" > "$work/manifest-job.tsv"
    awk -f "$AWKDIR/jsonlib.awk" -f "$AWKDIR/render.awk" \
        -v D="$work/defaults.tsv" -v V="$work/values.tsv" -v E="$work/extra.tsv" \
        -v J="$work/manifest-job.tsv" -v LOG="$work/render.log" \
        || { echo "render failed for $msrcRel" >&2; exit 1; }
    # SEEN/UNRESOLVED split in one awk (>> append semantics).
    awk -F'\t' -v SF="$work/seen.txt" -v UF="$work/unresolved.txt" '
        $1 == "SEEN"       { print $2 >> SF }
        $1 == "UNRESOLVED" { print $2 >> UF }
    ' "$work/render.log"
    jq empty "$staged" 2> "$work/jq.err" || { parse_detail "$work/jq.err"; printf '{"ok":false,"error":"rendered manifest is not valid JSON: %s"}\n' "$(json_err_escape "$mtgt")"; echo "rendered manifest is not valid JSON: $mtgt" >&2; exit 1; }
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
# under $stage/. Write the whole tree in ONE tar pipe instead of one mkdir+cp spawn
# per file (~10.4s → ~0.1s for the full map on Windows/MSYS, measured at 138 files).
# Keep entries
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
