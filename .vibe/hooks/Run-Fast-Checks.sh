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
FAST_CHECK_COMMAND='bash test/vibe-config.tests.sh --structural'

if out=$(bash -c "$FAST_CHECK_COMMAND" 2>&1); then rc=0; else rc=$?; fi
# the stub default prints a notice and exits 0 — stay silent about the fast check in that case
if [[ $out != *'not configured'* ]] && [[ $rc -ne 0 ]]; then
    emit_sysmsg "Fast checks failed after the last edit (fix the output, do not weaken the check):
$out"
fi

# Floor guard (CONSTRAINTS.md floor, diff-scoped), wired independently of FAST_CHECK_COMMAND
# so retargeting the fast check cannot drop it. Base is dev (this repo's integration
# branch; main is the init stub). Exit 2 warns loudly — a 2 must never read as clean.
# Fail-open: this hook always exits 0.
fgscript="${BASH_SOURCE[0]%/*}/floor-guard.mjs"
if [[ ! -f $fgscript ]]; then
    emit_sysmsg "floor-guard.mjs is missing from .vibe/hooks — the CONSTRAINTS.md floor is NOT enforced on this edit"
elif command -v node >/dev/null 2>&1; then
    if fgout=$(node "$fgscript" --base dev 2>&1); then fgrc=0; else fgrc=$?; fi
    if [[ $fgrc -eq 1 ]]; then
        emit_sysmsg "Floor guard violations after the last edit (fix the output, do not weaken the check):
$fgout"
    elif [[ $fgrc -ne 0 ]]; then
        emit_sysmsg "Floor guard could not run (exit $fgrc) — the CONSTRAINTS.md floor is NOT enforced on this edit:
$fgout"
    fi
else
    emit_sysmsg "floor-guard.mjs requires node on PATH — the CONSTRAINTS.md floor is NOT enforced on this edit"
fi
exit 0
