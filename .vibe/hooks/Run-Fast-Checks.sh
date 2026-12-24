#!/usr/bin/env bash
# post_tool hook (match = "re:write_file|edit"): after every file edit, run the project's
# fast-check command (constraint-driven-development escalation level 2: types, lint, floor
# guard) and surface a failure as a system message so the agent fixes its own output.
# Fail-open contract: exit 0 always; a broken check warns but never blocks the turn.
# Runs under bash (see docs/adr/ADR-002).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# The fast-check command for this project (detected/stubbed at init; e.g. lint + typecheck +
# the floor guard diff-scoped against the default branch). Must not contain single quotes —
# it is rendered into a single-quoted bash assignment below.
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

IFS= read -r -d '' payload || true   # read the stdin payload (the harness writes it); the payload itself is unused here
FAST_CHECK_COMMAND='bash test/vibe-config.tests.sh'

if out=$(bash -c "$FAST_CHECK_COMMAND" 2>&1); then rc=0; else rc=$?; fi
# the stub default prints a notice and exits 0 — stay silent in that case
if [[ $out == *'not configured'* ]]; then
    exit 0
fi
if [[ $rc -ne 0 ]]; then
    emit_sysmsg "Fast checks failed after the last edit (fix the output, do not weaken the check):
$out"
fi
exit 0
