#!/usr/bin/env bash
# pre_tool guard for the shell tools (bash, git_bash, process_start). pre_tool sees
# the calls of the main agent AND of every spawned subagent, so this guard applies to
# the whole session tree. Denies commands the project forbids.
#
# The deny matrix is data-driven: generic defaults below, project-specific additions
# rendered in from the FORBIDDEN_COMMAND_RULES value (one rule per line: <ERE pattern><TAB><reason>).
# Patterns are ERE, matched case-insensitively; word boundaries are \< and \>.
# (\b is not portable across GNU/BSD grep). Runs under bash (see docs/adr/ADR-002).
#
# Scope: defense-in-depth, not a security boundary (docs/runtime-environments.md).
# The matrix text-matches the JSON-decoded command string after empty quote
# concatenations ('' and "") are stripped; the force-push rule additionally sees
# through git global options (-C/-c/--git-dir/...) between `git` and `push`
# (M-1 class) and bounds the push-to-flag gap to one command segment (M-9, slice 10).
# Still invisible to it: non-empty quote fragmentation ('git', "ma"in), backslash
# word-splitting (\-\-force), variable indirection (f=--force; git push $f),
# aliases, functions and encoded payloads.
#
# Option E (ADR-011 D3/D5, plan Phase 4 Task 4.2; admitted at Task 4.1 with ZERO
# measured false positives on the 78-row probe matrix — evidence:
# docs/plans/guard-shell-protection/optionE-probe-matrix.tsv): on the ALLOW path of
# the command-shaped rules below, a prove-it-or-allow stage denies only PROVEN
# literal cwd-anchored write targets into the configured read-only dirs
# (READONLY_DIR_LIST). ANY ambiguity allows the whole command. Accepted residuals —
# all ALLOW, documented per ADR-011 D3/D8 (no shell-write enforcement claim beyond
# these literal shapes, ADR-009 D5/D8): quoted targets, $ substitution, backticks,
# cd segments, path-qualified verbs, unknown/wrapper verbs (including the
# set-content/copy-item family and sudo-style wrappers), attached redirect forms,
# and the &> operator. Degenerate list entries (mirroring Guard-File-Write's
# contract): an entry that fails normalize_path, or resolves to the filesystem
# root or the hook cwd, is skipped with a loud system-message canary — unfiltered
# it would prove every target under cwd/root and deny broadly; an all-degenerate
# list allows everything and says NO directory is protected. A deny suppresses
# the canary (one JSON answer per run; the canary text says writes are ALLOWED).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
#
# Payload: JSON on stdin with tool_input.command; deny = exit 0 + {"decision":"deny",...}.
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

# L-2: one json_load call reads tool_input.command; the parsing contract (strict
# parser, fail-open paths, warning behavior) is documented at json_load in lib.sh.
json_load tool_input command || exit 0
cmd=$JSON_command
# strip empty quote concatenations ('' and "") so the patterns see the word bash
# executes (M-1 class); on an older lib.sh without normalize_cmd the raw string is
# kept and the patterns run in their pre-M-1 shape (fail-open contract)
if declare -F normalize_cmd >/dev/null; then cmd=$(normalize_cmd "$cmd"); fi

# M-11 (slice 10; scope and root-glob widening confirmed by human decision
# 2026-12-22): the rm root-delete target alternation below
# consumes whole target words — bare . and .., all ./- and ../-prefixed targets,
# dot-globs (.* ..*), root-contents globs (/* and slash-run variants like //*),
# ~ plus ~/ and ~/*, and multi-slash roots (//+). Approved consequence: `rm -rf
# ./build` denies (workaround: drop the ./ prefix; `rm -rf build/` stays allowed;
# `rm -rf /tmp/*` stays allowed — only a bare slash-run + star is denied). Still
# ALLOW, recorded as proposed findings in the audit doc: long-option flag clusters
# (`rm --recursive --force .` — the flag group matches short-option clusters only,
# L-20), trailing tokens after a matched target (`rm -rf . # comment` — the
# [[:space:]]*$ tail anchor, L-21; `rm -rf / *` — `/` matches, the trailing ` *`
# defeats the anchor, same L-21 mechanism), the `--` end-of-options marker
# (`rm -rf -- .`, L-22), `~user` homes (L-23) and dot-globs beyond
# .* /..* (`.??*`, L-24).
IFS= read -r -d '' rules <<'EOF' || true
\<Invoke-Expression\>|(^|[;&|])[[:space:]]*iex([[:space:]]|$)|\<eval[[:space:]]+	input data is never evaluated as code (security checklist)
\<rm[[:space:]]+(-[a-z]*[rf][a-z]*[[:space:]]+)+(\.\.?([/][^[:space:]]*|[*])?|\*|/+|~([/][*]?)?|--no-preserve-root|/+\*)[[:space:]]*$	refusing recursive/force delete of the working tree root or everything
\<rm\>[^|;&]*--no-preserve-root	refusing rm --no-preserve-root
pwsh[^|;&]*-EncodedCommand	PowerShell -EncodedCommand hides the payload in base64; run scripts from files instead
(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba)?sh\>	never pipe a download straight into a shell
EOF
rules=${rules%$'\n'}
# The force-push rule is prepended outside the quoted heredoc so it can interpolate
# GIT_GLOBAL_OPTS from lib.sh: git global options (-C/-c/--git-dir/...) between
# `git` and `push` must not hide a force push from the pattern (M-1 class).
# ${GIT_GLOBAL_OPTS:-} degrades to the pre-M-1 pattern shape on an older lib.sh
# (fail-open contract). M-9 (slice 10): the gap between `push` and the force flag
# is bounded ([^|;&]*, like Guard-Git-Commit's push rule) so a later command
# segment that merely mentions --force is not denied. Newline does NOT bound the
# gap: patterns are stored one per line in $rules, so a literal newline cannot
# appear in a pattern, and excluding [[:cntrl:]] would open a tab-separated
# bypass — json_load truncates the command at the first line (lib.sh doc block), so
# a later line is invisible to every rule.
rules="git([[:space:]]+${GIT_GLOBAL_OPTS:-})*[[:space:]]+push\>[^|;&]*(--force|(^|[[:space:]])-f\>)${VIBE_TAB}force push is not allowed in this project
$rules"

[[ -n $cmd ]] || exit 0
deny=''
while IFS="$VIBE_TAB" read -r pat reason; do
    [[ -n $pat ]] || continue
    if re_match_i "$pat" "$cmd"; then
        # L-3: skip a rule line with an empty reason (no TAB or nothing after it) — render-time validation rejects both shapes; this is defense in depth for hand-edited hooks.
        [[ -n $reason ]] || continue
        deny=$reason; break
    fi
done <<< "$rules"
if [[ -n $deny ]]; then
    # Order contract (plan Phase 4 Task 4.2): the catastrophic command-shaped rules
    # take precedence — an ERE deny is emitted and the hook exits here; the option E
    # stage below runs only on the allow path.
    emit_deny "$deny"
    exit 0
fi

# ---- Option E stage (prove-it-or-allow; allow path only) ---------------------
# Ported byte-behavior-identical from the Task 4.1 measured candidate
# (.audit/optionE-candidate.sh, 156 lines; FP=0 on the 78-row matrix — evidence:
# docs/plans/guard-shell-protection/optionE-probe-matrix.tsv). Reuses the ONE
# json_load decode above: JSON_command is the raw decoded string ($cmd held its
# normalized copy for the ERE rules), so the ambiguity guards see the
# pre-normalization text exactly as measured — no second decode, no second jq
# spawn (D6). Decision path is builtin-only (case / [[ ]] / parameter expansion /
# read / mapfile + lib.sh helpers). Size cap 262144 chars with skip-on-cap (never a
# fallback shape, D4/D5). Fail open (exit 0, silent) on every error and ambiguity
# path.
cmd=$JSON_command
[[ -n $cmd ]] || exit 0
(( ${#cmd} > 262144 )) && exit 0
# Command-level ambiguity guards: any substitution/quoting character allows the
# WHOLE command (prove-it v1 does not parse quotes).
case $cmd in
    *'$'*|*'`'*|*"'"*|*'"'*) exit 0 ;;
esac
cmd=$(normalize_cmd "$cmd") || exit 0
# Configured dirs (rendered READONLY_DIR_LIST, comma/space-separated; an empty
# list protects nothing -> allow). Degenerate-entry guard, mirroring
# Guard-File-Write's contract exactly: an entry that fails normalize_path, or
# that resolves to the filesystem root or the hook cwd, is SKIPPED with a loud
# warning — unfiltered it would prove every target under cwd/root and deny
# broadly (fail toward ALLOW, ADR-011 D5). An all-degenerate list allows
# everything and says NO directory is protected.
dirs_raw='references/'
dirs_raw=${dirs_raw//,/ }
DIRS_ALL=()
IFS=$' \t\n' read -ra DIRS_ALL <<< "$dirs_raw"
canonCwd=$(normalize_path ".") || exit 0
DIRS=()
oeWarn='' oeListed=0 oeUsable=0
for dir in "${DIRS_ALL[@]}"; do
    [[ -n $dir ]] || continue
    oeListed=$((oeListed + 1))
    if ! canonD=$(normalize_path "$dir"); then
        oeWarn+="entry '$dir' is un-normalizable and protects nothing. "
        continue
    fi
    if [[ $canonD == / || $canonD == "$canonCwd" ]]; then
        oeWarn+="entry '$dir' resolves to the filesystem root or the hook cwd and would deny every write — skipped. "
        continue
    fi
    oeUsable=$((oeUsable + 1))
    DIRS+=("$dir")
done
if (( oeListed > 0 && oeUsable == 0 )); then
    oeWarn="NO directory is protected (all $oeListed list entries are degenerate). $oeWarn"
fi

is_assign() { [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; }

# Segment on unquoted [;&|]; quotes were excluded above, so splitting is safe.
# LINEAR mechanism (Task 4.3 perf finding): the old per-separator loop's
# ${rest#*$seps} shortest-prefix removal backtracks over the remaining string —
# measured quadratic (x4 per doubling, 293 s at the 262143-char cap). One global
# replace-all of the separator class with newline (single left-to-right scan;
# [;&|] is a plain character class, no backtracking — measured linear, x2 per
# doubling) + mapfile over a herestring (builtin, no fork, no temp file —
# measured 0.04 ms/op vs 19 ms/op for process substitution on this host). The
# herestring's appended newline preserves the trailing empty segment the old
# loop produced; segmentation verified byte-identical on a 19-case edge battery
# (.audit/split-mechanism-check.log). ANY segment whose command word is 'cd'
# (case-insensitive; leading VAR=value assignments skipped — same tokenization
# as the prove loop below) -> allow the whole command (cwd ambiguity).
mapfile -t segs <<< "${cmd//[;&|]/$'\n'}"

for seg in "${segs[@]}"; do
    toks=()
    IFS=$' \t\n' read -ra toks <<< "$seg"
    i=0
    while (( i < ${#toks[@]} )) && is_assign "${toks[i]}"; do i=$((i+1)); done
    (( i < ${#toks[@]} )) || continue
    [[ ${toks[i],,} == cd ]] && exit 0
done

# Per segment: verb + candidate target tokens, then prove each candidate.
deny_dir=''
for seg in "${segs[@]}"; do
    toks=()
    IFS=$' \t\n' read -ra toks <<< "$seg"
    i=0
    while (( i < ${#toks[@]} )) && is_assign "${toks[i]}"; do i=$((i+1)); done
    (( i < ${#toks[@]} )) || continue
    verb=${toks[i],,}
    [[ $verb == */* || $verb == *\\* ]] && continue   # path-qualified verb -> skip segment
    cands=()
    case $verb in
        cp|copy)
            # target = last token, unless a target-directory flag token is present.
            # attached -tVALUE -> ambiguity -> skip segment; a separate-arg value
            # starting with '-' or more than one target-dir flag -> ambiguity -> skip.
            td_n=0; td_val=''; td_skip=0
            j=$((i+1))
            while (( j < ${#toks[@]} )); do
                t=${toks[j]}
                case $t in
                    --target-directory=*)
                        td_n=$((td_n+1)); td_val=${t#--target-directory=} ;;
                    --target-directory|-t)
                        td_n=$((td_n+1))
                        if (( j+1 < ${#toks[@]} )); then
                            v=${toks[j+1]}
                            if [[ $v == -* ]]; then td_skip=1; else td_val=$v; fi
                        else td_skip=1; fi
                        j=$((j+1)) ;;
                    -t?*)
                        td_skip=1 ;;   # attached -tVALUE -> ambiguity
                esac
                j=$((j+1))
            done
            (( td_skip )) && continue
            (( td_n > 1 )) && continue
            if (( td_n == 1 )); then
                cands+=("$td_val")
            else
                last=${toks[${#toks[@]}-1]}
                [[ $last == -* ]] && continue   # last token is a flag -> cannot prove
                cands+=("$last")
            fi
            ;;
        mv|move|rm|del|rd|rmdir|erase|tee)
            # target = ANY non-flag operand token (mv: the source mention is a write too)
            j=$((i+1))
            while (( j < ${#toks[@]} )); do
                t=${toks[j]}
                [[ $t == -* ]] || cands+=("$t")
                j=$((j+1))
            done
            ;;
        echo)
            # target = token following a SPACED redirection operator token; attached
            # forms (x>file) -> ambiguity -> skip segment.
            e_skip=0
            j=$((i+1))
            while (( j < ${#toks[@]} )); do
                t=${toks[j]}
                case $t in
                    '>'|'>>'|'2>'|'2>>'|'&>'|'&>>')
                        (( j+1 < ${#toks[@]} )) && cands+=("${toks[j+1]}") ;;
                    *'>'*)
                        e_skip=1; break ;;
                esac
                j=$((j+1))
            done
            (( e_skip )) && continue
            ;;
        *)
            continue ;;   # not a write verb -> skip segment
    esac
    # Prove each candidate target against each configured dir (lib.sh normalize_path
    # + path_under_dir, both against the hook cwd $PWD). Normalize failure, skip (2)
    # or not-under (1) -> that target allows. First proven target (0) wins -> DENY.
    for t in "${cands[@]}"; do
        normalize_path "$t" >/dev/null 2>&1 || continue
        for d in "${DIRS[@]}"; do
            if path_under_dir "$t" "$d"; then deny_dir=$d; break 2; fi
        done
    done
    [[ -n $deny_dir ]] && break
done

if [[ -n $deny_dir ]]; then
    # A deny suppresses the config canary (same contract as Guard-File-Write:
    # the canary text says writes are ALLOWED, which a deny contradicts, and
    # the hook wire carries one JSON answer per run).
    emit_deny "'$deny_dir' is protected: proven literal write target (option E)"
    exit 0
fi
if [[ -n $oeWarn ]]; then
    emit_sysmsg "guard-shell-command: protected-dir list problem — $oeWarn writes are ALLOWED (fail toward ALLOW)"
fi
exit 0
