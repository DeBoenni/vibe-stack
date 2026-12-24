#!/usr/bin/env bash
# session_start hook: add the current branch and uncommitted work as context to every
# new session, so agents (and humans) start from `git status` without asking.
# Payload contract: JSON on stdin; exit 0 + structured JSON on stdout = act on it.
# Runs under bash (see docs/adr/ADR-002).
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

IFS= read -r -d '' payload || true   # read the stdin payload (the harness writes it); the session_start payload itself is not needed

# L-15: distinguish "not a git repo" from a clean tree — outside a work tree the git
# errors were swallowed and the hook reported "branch: \n(clean working tree)".
# Check the OUTPUT, not the exit code: a bare repo or a .git dir exits 0 printing
# "false" (measured in the slice-6a review round), which an exit-code guard would
# let through to the same dishonest clean-tree claim.
if [[ $(git rev-parse --is-inside-work-tree 2>/dev/null) != true ]]; then
    emit_context "Session context — not inside a git work tree; branch and status unavailable"
    exit 0
fi

branch=$(git branch --show-current 2>/dev/null)
if [[ -z $branch ]]; then
    branch=$(git rev-parse --short HEAD 2>/dev/null)
fi
status=$(git status --porcelain 2>/dev/null)
if [[ -n $status ]]; then
    # porcelain lines always carry a 2-char XY prefix, so no line is empty and the
    # mapfile line count is exact
    mapfile -t statusLines <<< "$status"
    count=${#statusLines[@]}
    if [[ $count -gt 50 ]]; then
        status=$(printf '%s\n' "${statusLines[@]:0:50}")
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
