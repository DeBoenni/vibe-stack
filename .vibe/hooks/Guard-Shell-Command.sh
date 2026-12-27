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
# Option E (ADR-011 D3/D5, plan Phase 4 Task 4.2; admitted at Task 4.1 with zero
# measured false positives; CP4 review corrected two mislabeled backslash rows and
# added the flag gate (F2) and canary routing (F3) — re-measured FP=0 on the
# corrected matrix, evidence: docs/plans/guard-shell-protection/optionE-probe-matrix.tsv):
# on the ALLOW path of the command-shaped rules below, a prove-it-or-allow stage
# denies only PROVEN literal cwd-anchored write targets into the configured
# read-only dirs (READONLY_DIR_LIST). ANY ambiguity allows the whole command.
# A word-starting '#' truncates the command at bash comment semantics before
# segmentation (pre-PR fix B): a trailing comment cannot hide a write target,
# and a comment-swallowed segment is never resurrected; a mid-word '#' is not
# a comment. Input redirect operators (<, <<, <<<) and their read sources are
# not write targets (pre-PR fix D); output redirects still are.
# Accepted residuals — all ALLOW, documented per ADR-011 D3/D8; no shell-write
# enforcement claim beyond these literal shapes (ADR-009 D5 + ADR-011 D8): quoted
# targets, $ substitution, backticks, backslash spellings (unquoted backslash is
# a bash escape, not a separator — CP4 F1), a cd-like verb (cd/pushd/popd in verb
# position, after leading assignments, '(' characters and shell keywords) makes
# the cwd ambiguous from that segment on — earlier segments still prove, later
# segments skip (pre-PR fix A; documented FN residual: 'pushd references && cp x y'
# allows a write that lands in the protected dir), path-qualified verbs,
# unknown/wrapper verbs (including the set-content/copy-item family and sudo-style
# wrappers), attached redirect forms, the &> operator, and flag tokens outside the
# per-verb no-value allowlists (flag-value confusion — CP4 F2). Degenerate list
# entries (mirroring Guard-File-Write's
# contract): an entry that fails normalize_path, or resolves to the filesystem
# root, the hook cwd, or a strict ancestor of the hook cwd (pre-PR fix C), is
# skipped with a loud system-message canary — unfiltered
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
# Reuses the ONE json_load decode above: JSON_command is the raw decoded string
# ($cmd held its normalized copy for the ERE rules) — no second decode, no second
# jq spawn (D6). Decision path is builtin-only (case / [[ ]] / parameter
# expansion / read / mapfile + lib.sh helpers). Size cap 262144 chars with
# skip-on-cap (never a fallback shape, D4/D5). Deny only PROVEN literal
# cwd-anchored write targets; ANY ambiguity allows (D5). Evidence:
# docs/plans/guard-shell-protection/optionE-probe-matrix.tsv.
cmd=$JSON_command
[[ -n $cmd ]] || exit 0   # empty command: silent allow before the config read
                          # (mirrors Guard-File-Write's empty-path exit)

# Configured dirs (rendered READONLY_DIR_LIST, comma/space-separated; an empty
# list protects nothing -> allow), read BEFORE the command guards so every later
# allow exit can emit the degenerate-config canary (CP4 F3). Degenerate-entry
# guard, mirroring Guard-File-Write's contract exactly: an entry that fails
# normalize_path, or that resolves to the filesystem root, the hook cwd, or a
# strict ancestor of the hook cwd (pre-PR fix C), is
# SKIPPED with a loud warning — unfiltered it would prove every target under
# cwd/root and deny broadly (fail toward ALLOW, ADR-011 D5). An all-degenerate
# list allows everything and says NO directory is protected.
dirs_raw='references/'
dirs_raw=${dirs_raw//,/ }
DIRS_ALL=()
IFS=$' \t\n' read -ra DIRS_ALL <<< "$dirs_raw"
oeWarn=''
canonCwd=$(normalize_path ".") || exit 0   # un-normalizable cwd -> silent allow
DIRS=()
oeListed=0 oeUsable=0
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
    if [[ $canonCwd == "$canonD/"* ]]; then
        # Pre-PR fix C: a strict ANCESTOR of the hook cwd would prove every
        # target under it (the whole cwd tree and everything beside it) and deny
        # broadly with no canary — degenerate, skip with the loud warning.
        oeWarn+="entry '$dir' is an ancestor of the hook cwd and would deny every write — skipped. "
        continue
    fi
    oeUsable=$((oeUsable + 1))
    DIRS+=("$dir")
done
if (( oeListed > 0 && oeUsable == 0 )); then
    oeWarn="NO directory is protected (all $oeListed list entries are degenerate). $oeWarn"
fi

# oe_allow — the single allow exit of this stage (CP4 F3): emits the pending
# degenerate-config canary when set, then exits 0. A deny never routes here (one
# JSON answer per run; the canary text says writes are ALLOWED).
oe_allow() {
    [[ -z $oeWarn ]] || emit_sysmsg "guard-shell-command: protected-dir list problem — $oeWarn writes are ALLOWED (fail toward ALLOW)"
    exit 0
}

(( ${#cmd} > 262144 )) && oe_allow    # size cap, skip-on-cap (D4/D6)

# Command-level ambiguity guards: any substitution, quoting or escape character
# allows the WHOLE command. Backslash is included (CP4 F1): unquoted backslash is
# a bash ESCAPE, not a path separator, so backslash spellings are ambiguous
# command text (quoted Windows-style paths remain a documented FN residual).
case $cmd in
    *'$'*|*'`'*|*"'"*|*'"'*|*\\*) oe_allow ;;
esac
# No-op on current lib.sh (the guard above already excluded every quote
# character); kept as the fail-open gate if normalize_cmd is ever absent.
cmd=$(normalize_cmd "$cmd") || oe_allow

is_assign() { [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; }

# oe_flag_ok <flag-token> <verb> — CP4 F2 flag-value confusion gate: 0 when the
# token is a proven no-value flag for <verb> (short clusters checked letter by
# letter, long forms matched exactly), 1 otherwise. A flag outside the allowlist
# may carry a value (cp -S references/z writes only the other operand), so the
# caller skips the segment -> allow.
oe_flag_ok() {
    local tok=$1 verb=$2 shorts='' longs=' ' letters k
    case $verb in
        cp|copy)               shorts='rRfvnapHLPdx'; longs=' --recursive --force --verbose --no-dereference --one-file-system ' ;;
        mv|move)               shorts='fnuvT';        longs=' --force --verbose --no-clobber --update --no-target-directory ' ;;
        rm|del|rd|rmdir|erase) shorts='rRfviId';     longs=' --recursive --force --verbose --dir ' ;;
        tee)                   shorts='aip';          longs=' --append --ignore-interrupts ' ;;
        echo)                  shorts='neE';          longs=' ' ;;
        *)                     return 1 ;;
    esac
    case $tok in
        --*) [[ $longs == *" $tok "* ]] ;;
        -?*)
            letters=${tok#-}
            [[ $letters == *[!A-Za-z]* ]] && return 1   # attached value -> not proven
            for (( k=0; k<${#letters}; k++ )); do
                [[ $shorts == *"${letters:k:1}"* ]] || return 1
            done
            return 0 ;;
        *) return 1 ;;
    esac
}

# Pre-PR fix B (cp trailing-comment FN): bash comment semantics — a '#' that
# STARTS a word runs to end of line and swallows everything after it, including
# segment separators ('echo hi # c; cp a references/x' executes only 'echo hi').
# Truncate the command string at the first word-boundary '#' (start of string or
# preceded by [[:space:];&|()]) BEFORE the segment split, so no per-segment view
# can resurrect a swallowed segment. A mid-word '#' (references/x#done) is NOT a
# comment and is left alone. Option E stage only — the ERE rules above keep
# their documented L-21 residuals. The match pattern travels in a variable:
# written literally inside [[ ]], the ; & | class members parse as operators.
oe_comment_pat='*[[:space:];&|()]#*'
if [[ $cmd == \#* ]]; then
    cmd=''
elif [[ $cmd == $oe_comment_pat ]]; then
    cmd=${cmd%%[[:space:];&|()]#*}
fi
[[ -n $cmd ]] || oe_allow

# Segment on [;&|]. The guards above exclude quotes, backslashes, $ and backticks
# — the shapes that can disguise a separator or a verb — so a proven segment
# corresponds to a command bash would actually run. Linear mechanism (Task 4.3
# perf finding: the old per-separator loop was quadratic in
# distance-to-first-separator): one global replace-all of the separator class
# with newline + mapfile over a herestring (builtin, no fork). The herestring's
# appended newline preserves the trailing empty segment the old loop produced.
# The cd-like verb check lives INSIDE the proof loop below (pre-PR fix A): a
# cd-like verb skips its own segment and ALL LATER segments (cwd ambiguity),
# while segments BEFORE it keep full proof with deny short-circuit. The old
# pre-loop allowed the whole command when ANY segment started with cd, which
# let 'cp x references/y && cd sub' evade a proven write.
mapfile -t segs <<< "${cmd//[;&|]/$'\n'}"

# Per segment: verb + candidate target tokens, then prove each candidate.
cwd_ambiguous=0
deny_dir=''
for seg in "${segs[@]}"; do
    (( cwd_ambiguous )) && continue   # a cd-like verb earlier makes every later cwd ambiguous
    toks=()
    IFS=$' \t\n' read -ra toks <<< "$seg"
    i=0
    while (( i < ${#toks[@]} )) && is_assign "${toks[i]}"; do i=$((i+1)); done
    (( i < ${#toks[@]} )) || continue
    # cd-like verb walk (pre-PR fix A): from the verb position, strip leading
    # '(' characters and skip shell keywords and assignments — if the resulting
    # verb is cd/pushd/popd (case-insensitive) the segment changes the cwd, so
    # this segment and ALL LATER segments skip proof. The walk is ONLY for cd
    # detection: write-verb detection below keeps the assignments-only skip, so
    # keyword-prefixed write verbs remain a documented residual.
    j=$i; wverb=''
    while (( j < ${#toks[@]} )); do
        w=${toks[j]}
        while [[ $w == \(* ]]; do w=${w#\(}; done
        [[ -n $w ]] || { j=$((j+1)); continue; }
        case ${w,,} in
            if|then|else|elif|fi|for|while|until|do|done|case|esac|time|builtin|command|exec|'!'|noglob)
                j=$((j+1)); continue ;;
        esac
        is_assign "$w" && { j=$((j+1)); continue; }
        wverb=${w,,}
        break
    done
    if [[ $wverb == cd || $wverb == pushd || $wverb == popd ]]; then
        cwd_ambiguous=1
        continue
    fi
    verb=${toks[i],,}
    [[ $verb == */* || $verb == *\\* ]] && continue   # path-qualified verb -> skip segment
    cands=()
    case $verb in
        cp|copy)
            # target = last OPERAND token (input redirect operators '<'/'<<'/'<<<'
            # and their read sources are skipped — pre-PR fix D), unless a
            # target-directory flag token is present.
            # attached -tVALUE -> ambiguity -> skip segment; a separate-arg value
            # starting with '-' or more than one target-dir flag -> ambiguity -> skip.
            # F2: any other flag token must be a proven no-value flag (oe_flag_ok),
            # else it may carry a value -> skip the segment.
            td_n=0; td_val=''; td_skip=0; last=''
            j=$((i+1))
            while (( j < ${#toks[@]} )); do
                t=${toks[j]}
                case $t in
                    '<'|'<<'|'<<<')
                        # Pre-PR fix D: an input redirect operator and its read
                        # source are not operands — the cp target is the last
                        # OPERAND token, so skip both.
                        j=$((j+2)); continue ;;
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
                    -*)
                        oe_flag_ok "$t" "$verb" || td_skip=1 ;;   # F2 flag gate
                esac
                last=$t
                j=$((j+1))
            done
            (( td_skip )) && continue
            (( td_n > 1 )) && continue
            if (( td_n == 1 )); then
                cands+=("$td_val")
            else
                [[ -n $last ]] || continue   # no operand token -> cannot prove
                [[ $last == -* ]] && continue   # last token is a flag -> cannot prove
                cands+=("$last")
            fi
            ;;
        mv|move|rm|del|rd|rmdir|erase|tee)
            # target = ANY non-flag operand token (mv: the source mention is a write too).
            # Input redirect operators and their read sources are skipped (pre-PR fix D).
            # F2: a flag token outside the verb's proven no-value allowlist may carry
            # a value -> skip the segment (allow).
            oe_skip=0
            j=$((i+1))
            while (( j < ${#toks[@]} )); do
                t=${toks[j]}
                case $t in
                    '<'|'<<'|'<<<')
                        # Pre-PR fix D: an input redirect operator and its read
                        # source are not write targets — skip both tokens.
                        j=$((j+2)); continue ;;
                esac
                if [[ $t == -* ]]; then
                    oe_flag_ok "$t" "$verb" || { oe_skip=1; break; }
                else
                    cands+=("$t")
                fi
                j=$((j+1))
            done
            (( oe_skip )) && continue
            ;;
        echo)
            # target = token following a SPACED redirection operator token; attached
            # forms (x>file) -> ambiguity -> skip segment. F2: flag tokens must be
            # proven no-value echo flags (-n -e -E), else skip the segment.
            e_skip=0
            j=$((i+1))
            while (( j < ${#toks[@]} )); do
                t=${toks[j]}
                case $t in
                    '>'|'>>'|'2>'|'2>>'|'&>'|'&>>')
                        (( j+1 < ${#toks[@]} )) && cands+=("${toks[j+1]}") ;;
                    -*)
                        oe_flag_ok "$t" "$verb" || { e_skip=1; break; } ;;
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
oe_allow
