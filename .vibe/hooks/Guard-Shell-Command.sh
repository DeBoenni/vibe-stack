#!/usr/bin/env bash
# pre_tool guard for the shell tools (bash, git_bash, process_start). pre_tool sees
# the calls of the main agent AND of every spawned subagent, so this guard applies to
# the whole session tree. Denies commands the project forbids.
#
# The deny matrix is data-driven: generic defaults below, project-specific additions
# rendered in from the FORBIDDEN_COMMAND_RULES value (one rule per line: <ERE pattern><TAB><reason>)
# and read-only directories from references/ (comma- or space-separated).
# Patterns are ERE, matched case-insensitively; word boundaries are \< and \>.
# (\b is not portable across GNU/BSD grep). Runs under bash (see docs/adr/ADR-002).
#
# Scope: defense-in-depth, not a security boundary (docs/runtime-environments.md).
# The matrix text-matches the JSON-decoded command string after empty quote
# concatenations ('' and "") are stripped; the force-push rule additionally sees
# through git global options (-C/-c/--git-dir/...) between `git` and `push`
# (M-1 class) and bounds the push-to-flag gap to one command segment (M-9,
# slice 10). The protected-dir rules match the write TARGET per verb class
# (ADR-007): cp/copy deny a last-operand target (trailing flags, redirections and
# comments after the target word are ignored) and target-directory flag forms; the
# PowerShell copy family denies -Destination and its prefixes; mv/delete verbs and
# tee/set-content/out-file/add-content deny any operand; echo denies only a
# redirection target — reads from a protected dir ALLOW, writes into it DENY.
# Flag-form details and residuals: docs/adr/ADR-007-protected-dir-write-targets.md.
# Still
# invisible to it: non-empty quote fragmentation ('git', "ma"in), backslash
# word-splitting (\-\-force), variable indirection (f=--force; git push $f),
# aliases, functions and encoded payloads.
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

# read-only directories: deny writes into them (comma- or space-separated plain paths)
IFS=', ' read -ra protectedDirs <<< 'references/'
for dir in "${protectedDirs[@]}"; do
    [[ -n $dir ]] || continue
    while [[ $dir == */ ]]; do dir=${dir%/}; done
    esc=$(regex_escape "$dir")
    # Slice 8 (ADR-007): match the WRITE TARGET, not any path in the command string
    # — the old single rule denied reads from the protected dir and any command
    # merely mentioning it (measured false positives, audit doc slice-1 residual).
    # Target position differs per verb class: cp/copy write to their LAST operand
    # (a source mention is a read and must ALLOW; the tail anchor ignores trailing
    # flags, redirections and comments after the target word) and target-directory
    # flag forms, where the target is the flag argument, not the last operand — GNU
    # cp (-t, bundled short flags ending in t, --target-directory and its prefixes,
    # literal -destination for the PowerShell cp alias) under the cp|copy verb, and
    # the PowerShell copy family (-Destination and its prefixes, anchored \<copy\>
    # so the copy alias and Copy-Item both match) — split per verb family so cp's
    # own -d (no-dereference) flag is not false-matched. mv/move also remove the
    # source and the delete verbs touch every operand, as do
    # tee/set-content/out-file/add-content (path operand); echo writes only through
    # a redirection, so an echoed mention is not a write. Residuals (fail-closed
    # unless noted; the cp -D… residual was accepted by human decision 2026-12-22):
    # docs/adr/ADR-007-protected-dir-write-targets.md D3 and
    # docs/runtime-environments.md.
    rules="$rules
\<(cp|copy)\>[^|;&]*\<${esc}[/\\\\][^[:space:]|;&]*([[:space:]]+(-[^[:space:]|;&]*|&?[0-9]*>{1,2}&?[0-9]*[[:space:]]*[^[:space:]|;&]*|#.*))*[[:space:]]*([|;&]|$)${VIBE_TAB}'$dir' is protected: never write into it; replace whole artifacts instead of patching in place
\<(cp|copy)\>[^|;&]*[[:space:]]+(-[a-z]*t\>|--t[a-z-]*|-destination)[^|;&]*\<${esc}[/\\\\]${VIBE_TAB}'$dir' is protected: never write into it; replace whole artifacts instead of patching in place
\<copy\>[^|;&]*[[:space:]]+(-d[a-z]*)[^|;&]*\<${esc}[/\\\\]${VIBE_TAB}'$dir' is protected: never write into it; replace whole artifacts instead of patching in place
\<(mv|move|rm|del|rd|rmdir|erase|set-content|out-file|tee|add-content)\>[^|;&]*\<${esc}[/\\\\]${VIBE_TAB}'$dir' is protected: never write into it; replace whole artifacts instead of patching in place
\<echo\>[^|;&]*>>?[[:space:]]*[^[:space:]|;&]*\<${esc}[/\\\\]${VIBE_TAB}'$dir' is protected: never write into it; replace whole artifacts instead of patching in place"
done

[[ -n $cmd ]] || exit 0
deny=''
while IFS="$VIBE_TAB" read -r pat reason; do
    [[ -n $pat ]] || continue
    if re_match_i "$pat" "$cmd"; then
        # L-3: a rule line with an empty reason (no TAB, or nothing after the TAB) —
        # skip it instead of breaking with an empty deny (which also masked every
        # later rule, protected dirs included). Render-time validation (validate.awk)
        # rejects both shapes at init; this is defense in depth for hand-edited
        # rendered hooks.
        [[ -n $reason ]] || continue
        deny=$reason; break
    fi
done <<< "$rules"
[[ -n $deny ]] && emit_deny "$deny"
exit 0
