#!/usr/bin/env bash
# post_tool audit hook (match = "re:bash|git_bash|process_start"): LOG-ONLY instrument
# for the project's protected read-only dirs (ADR-011 D4). NEVER denies, never blocks:
# a shell command mentioning a protected dir appends one line to guard-audit.log next
# to this hook's own directory (the project's .vibe/ — keep it gitignored), and the
# hook exits 0 on every path, errors included (fail-open, ADR-008). The log is advisory
# data for future shell-rule admission decisions (ADR-009 D2), not enforcement — no doc
# may claim otherwise (ADR-009 D5). It is tamperable, and substring mentions cannot
# predict the false-positive rate of path-identity rules: do not use it alone to
# justify admitting a shell rule (ADR-014: new evidence required, not another matrix).
#
# Matching is builtin-only: one jq spawn per run (json_load), then a case-insensitive
# literal substring per dir after normalize_cmd, so quote-fragmented spellings log the
# way the deny layer sees them (M-1 class). Over-cap commands skip (no log line) — the
# cap bounds the match; json_load's truncation scans are guarded linear (lib.sh).
# Known blind spots, shared with the deny layer: backslash word-splitting, variable
# indirection, multi-line commands (json_load keeps line 1 only), 8.3 names. Dir names
# cannot contain spaces (the list is comma- or space-separated).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

json_load tool_input command || exit 0
cmd=$JSON_command
[[ -n $cmd ]] || exit 0
# Size cap in characters with skip-on-cap (ADR-011 D6, plan D6): over-cap commands are not logged.
(( ${#cmd} > 262144 )) && exit 0
# See the executed word, not the raw text (M-1 class), like the deny layer;
# fail-open on an older lib.sh without normalize_cmd.
if declare -F normalize_cmd >/dev/null; then cmd=$(normalize_cmd "$cmd"); fi

# Protected dirs (comma- or space-separated plain paths; no spaces inside a name),
# trailing slashes stripped.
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

# One TSV line per command: ISO timestamp, matched dirs, the command (json_load
# already kept only line 1; TABs flatten so the columns stay put), bounded to 400
# chars so concurrent appends stay small. The log path anchors to this hook's own
# absolute location, not the cwd; a symlinked log is refused (the append must not
# follow a link); a failed append stays fail-open silent.
hookDir=$(CDPATH= cd -- "${BASH_SOURCE[0]%/*}" 2>/dev/null && pwd) || exit 0
logfile=$hookDir/../guard-audit.log
[[ -L $logfile ]] && exit 0
ts=$(printf '%(%Y-%m-%dT%H:%M:%S%z)T' -1)
cmd=${cmd//$'\t'/ }
printf '%s\t%s\t%.400s\n' "$ts" "$matched" "$cmd" 2>/dev/null >> "$logfile" || true
exit 0
