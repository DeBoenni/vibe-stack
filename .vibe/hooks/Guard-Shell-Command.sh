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
# Placeholders (filled by vibe-stack-init; defaults documented here):
#
# Payload: JSON on stdin with tool_input.command; deny = exit 0 + {"decision":"deny",...}.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" 2>/dev/null || exit 0

payload=$(cat)
cmd=$(json_get_str "$payload" command)

rules=$(cat <<'EOF'
git[[:space:]]+push\>.*(--force|(^|[[:space:]])-f\>)	force push is not allowed in this project
\<Invoke-Expression\>|(^|[;&|])[[:space:]]*iex([[:space:]]|$)|\<eval[[:space:]]+	input data is never evaluated as code (security checklist)
\<rm[[:space:]]+(-[a-z]*[rf][a-z]*[[:space:]]+)+(\.|\*|/|~|--no-preserve-root)[[:space:]]*$	refusing recursive/force delete of the working tree root or everything
\<rm\>[^|;&]*--no-preserve-root	refusing rm --no-preserve-root
pwsh[^|;&]*-EncodedCommand	PowerShell -EncodedCommand hides the payload in base64; run scripts from files instead
(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba)?sh\>	never pipe a download straight into a shell
EOF
)

# read-only directories: deny writes into them (comma- or space-separated plain paths)
IFS=', ' read -ra protectedDirs <<< 'references/'
for dir in "${protectedDirs[@]}"; do
    [[ -n $dir ]] || continue
    while [[ $dir == */ ]]; do dir=${dir%/}; done
    esc=$(regex_escape "$dir")
    rules="$rules
\<(cp|copy|move|mv|rm|del|rd|rmdir|erase|echo|set-content|out-file|tee|add-content)\>[^|;&]*\<${esc}[/\\\\]${VIBE_TAB}'$dir' is protected: never write into it; replace whole artifacts instead of patching in place"
done

[[ -n $cmd ]] || exit 0
deny=''
while IFS="$VIBE_TAB" read -r pat reason; do
    [[ -n $pat ]] || continue
    if re_match_i "$pat" "$cmd"; then deny=$reason; break; fi
done <<< "$rules"
[[ -n $deny ]] && emit_deny "$deny"
exit 0
