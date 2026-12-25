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
# The six large awk programs live as real files in awk/ next to this script (the
# small one-line awks stay inline, as before). jsonlib.awk is loaded via a repeated
# -f before each program that needs it (POSIX concatenation semantics for repeated
# -f; awk-version verification recorded in jsonlib.awk's header and
# docs/analyses/bash-project-surface-audit.md). A missing file exits 2 naming the
# path. The L-13 pins read hashjoin.awk from this directory.
AWKDIR=$ScriptDir/awk
for af in jsonlib.awk json.awk plan.awk render.awk validate.awk hashjoin.awk parse-inputs.awk; do
    [[ -f $AWKDIR/$af ]] || { echo "engine file missing: $AWKDIR/$af (reinstall or re-clone vibe-stack)" >&2; exit 2; }
done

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
# All JSON inputs parse in ONE awk process (the parse-inputs.awk driver over
# jsonlib/json/validate/plan). The driver creates each output TSV when its parse
# starts (M-3 anchor semantics) and records the failing input path in
# parse-failed.txt for the wrapper's per-file ok:false answer. A values validation
# failure prints its ok:false JSON from inside the driver (fail()) and marks the
# file ANSWERED, so the wrapper exits 1 without an extra message; a driver failure
# with no marker at all still gets a generic ok:false line (contract preserved).
: > "$work/parse-failed.txt"
spec=$work/parse-spec.tsv
: > "$spec"
printf '%s\t%s\tparse\n' "$work/map.tsv" "$Map" >> "$spec"
printf '%s\t%s\tparse\n' "$work/defaults.tsv" "$Defaults" >> "$spec"
printf '%s\t%s\tparse\n' "$work/stackmanifest.tsv" "$StackManifest" >> "$spec"
if [[ -n $Values ]]; then
    printf '%s\t%s\tvalues\n' "$work/values.tsv" "$Values" >> "$spec"
else
    : > "$work/values.tsv"
fi
awk -f "$AWKDIR/jsonlib.awk" -f "$AWKDIR/json.awk" -f "$AWKDIR/validate.awk" -f "$AWKDIR/plan.awk" -f "$AWKDIR/parse-inputs.awk" \
    -v DRIVER=1 -v SPEC="$spec" -v ERRFILE="$work/parse-failed.txt" \
    -v MAPTSV="$work/map.tsv" -v PLANOUT="$work/plan.tsv" \
    < /dev/null || {
    marker=$(<"$work/parse-failed.txt")
    case $marker in
        FAILED_FILE$tab*)
            failed=${marker#FAILED_FILE$tab}
            case $failed in
                "$Map")           prefix='install map is not valid JSON: ' ;;
                "$Defaults")      prefix='defaults file is not valid JSON: ' ;;
                "$StackManifest") prefix='stack manifest is not valid JSON: ' ;;
                "$Values")        prefix='values file is not valid JSON: ' ;;
                *)                prefix='JSON input is not valid JSON: ' ;;
            esac
            printf '{"ok":false,"error":"%s%s"}\n' "$prefix" "$(json_err_escape "$failed")"
            echo "$prefix$failed" >&2
            ;;
        *ANSWERED*)
            # validate.awk fail() already printed the ok:false JSON to stdout
            ;;
        *)
            # driver failure without a detail marker (awk missing, fatal error):
            # keep the ok:false stdout contract the per-file guards always emitted
            printf '{"ok":false,"error":"render engine parse phase failed"}\n'
            echo 'render engine parse phase failed (no detail marker)' >&2
            ;;
    esac
    exit 1
}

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
    awk -f "$AWKDIR/jsonlib.awk" -f "$AWKDIR/json.awk" < "$staged" > /dev/null || { printf '{"ok":false,"error":"rendered manifest is not valid JSON: %s"}\n' "$(json_err_escape "$mtgt")"; echo "rendered manifest is not valid JSON: $mtgt" >&2; exit 1; }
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
