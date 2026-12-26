#!/usr/bin/env bash
# post_tool audit hook (match = "re:bash|git_bash|process_start"): LOG-ONLY instrument
# for the project's protected read-only dirs (plan option G, ADR-011 D4). It NEVER
# denies and never blocks: when a shell command mentions a protected dir it appends
# one line to .vibe/guard-audit.log (relative to the hook cwd, which is the project
# root; keep that path gitignored) and exits 0. Every error path exits 0 as well —
# an audit hook must never break the turn it observes (fail-open contract, ADR-008).
# The log is the real bypass/false-positive data source for every future shell-rule
# admission decision (ADR-009 D2); it is data, not enforcement, and no doc may claim
# otherwise (ADR-009 D5).
#
# Matching is builtin-only and linear — a case-insensitive literal substring per dir,
# no ERE backtracking — so a long command costs O(dirs x length), not a regex blowup
# (D6 perf budget; one jq spawn per run via json_load). A mention ANYWHERE in the
# command logs — source paths and prose mentions included — because false-positive
# data is exactly what future admission decisions need.
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

# One json_load call reads tool_input.command (the post_tool shell payload); a
# missing jq warns once and returns 1, so the hook fails open (ADR-008 D2).
json_load tool_input command || exit 0
cmd=$JSON_command
[[ -n $cmd ]] || exit 0

# Protected dirs (comma- or space-separated plain paths), trailing slashes stripped.
IFS=', ' read -ra auditDirs <<< 'references/'
matched=''
shopt -s nocasematch
for dir in "${auditDirs[@]}"; do
    [[ -n $dir ]] || continue
    while [[ $dir == */ || $dir == *\\ ]]; do dir=${dir%?}; done
    [[ -n $dir ]] || continue
    [[ $cmd == *"$dir"* ]] && matched+="${matched:+,}$dir"
done
shopt -u nocasematch
[[ -n $matched ]] || exit 0

# One line per command: ISO timestamp, matched dirs, the command (json_load already
# truncated it at the first line). The command is bounded to 400 chars so concurrent
# appends from parallel tool calls stay small; a failed append (read-only .vibe,
# full disk) stays fail-open silent.
ts=$(printf '%(%Y-%m-%dT%H:%M:%S%z)T' -1)
printf '%s\t%s\t%.400s\n' "$ts" "$matched" "$cmd" >> .vibe/guard-audit.log 2>/dev/null || true
exit 0
