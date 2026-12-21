#!/usr/bin/env bash
# post_agent hook (match = the reviewer/auditor persona names, see hooks.toml): when a
# review report ends in REQUEST CHANGES or contains CRITICAL findings, surface that as a
# system message so the verdict is visible without re-reading the report.
# Exit 0 with empty stdout (no finding) = silent pass-through.
# Runs under bash (see docs/adr/ADR-002).
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" 2>/dev/null || exit 0

payload=$(cat)
text=$(json_get_str "$payload" response_text)

msg=''
if re_match_i '\<CRITICAL\>' "$text"; then
    msg='Review report contains CRITICAL findings — merge is blocked until they are resolved and a human approves (Definition of Done).'
elif re_match_i 'REQUEST CHANGES' "$text"; then
    msg='Review report verdict: REQUEST CHANGES — do not merge; human approval required (Definition of Done).'
fi
[[ -n $msg ]] && emit_sysmsg "$msg"
exit 0
