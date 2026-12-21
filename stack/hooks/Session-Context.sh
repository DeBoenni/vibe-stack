#!/usr/bin/env bash
# session_start hook: add the current branch and uncommitted work as context to every
# new session, so agents (and humans) start from `git status` without asking.
# Payload contract: JSON on stdin; exit 0 + structured JSON on stdout = act on it.
# Runs under bash (see docs/adr/ADR-002).
. "$(dirname "$0")/lib.sh" 2>/dev/null || exit 0

payload=$(cat)   # the session_start payload is not needed

branch=$(git branch --show-current 2>/dev/null)
if [[ -z $branch ]]; then
    branch=$(git rev-parse --short HEAD 2>/dev/null)
fi
status=$(git status --porcelain 2>/dev/null)
if [[ -n $status ]]; then
    count=$(printf '%s\n' "$status" | wc -l | tr -d ' ')
    if [[ $count -gt 50 ]]; then
        status=$(printf '%s\n' "$status" | head -n 50)
        status="$status
... ($count entries total)"
    fi
    body=$status
else
    body='(clean working tree)'
fi

emit_context "Session context — branch: $branch
$body"
exit 0
