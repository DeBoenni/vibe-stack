#!/usr/bin/env bash
# post_agent hook (match = "main"): once per main-agent turn — NOT after every edit.
# The previous post_tool trigger fired after every write_file/edit, and tool calls within
# a turn run concurrently, so a burst of edits spawned one full check per edit at once
# (measured: ~1.9 s per run on a clean tree here, scaling with tree dirtiness and
# concurrency; in projects whose FAST_CHECK_COMMAND is a full test suite, minutes per
# edit). Once per turn keeps the fix-your-own-output loop (a hard failure returns as a
# deny, which post_agent injects as a retry user message) at a fraction of the runs.
# Infrastructure problems (node missing, floor guard unrunnable) only warn — they must
# not cause retry loops. Fail-open contract: exit 0 always; the decision travels in the
# stdout JSON. Runs under bash (see docs/adr/ADR-002).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# The fast-check command for this project (detected/stubbed at init; e.g. lint + typecheck +
# the floor guard diff-scoped against the default branch). Must not contain single quotes —
# it is rendered into a single-quoted bash assignment below. It must complete in SECONDS:
# this hook runs once per turn, and a slow command lengthens every session.
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

IFS= read -r -d '' payload || true   # read the stdin payload (the harness writes it); the payload itself is unused here

# Skip turns that changed nothing: a completely clean tree has nothing new to check.
# Fail open toward running when git is unavailable or this is not a work tree.
if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if git diff --quiet && git diff --cached --quiet && [[ -z $(git ls-files --others --exclude-standard) ]]; then
        exit 0
    fi
fi

FAST_CHECK_COMMAND='bash test/vibe-config.tests.sh --structural'

fail=''
warn=''
if out=$(bash -c "$FAST_CHECK_COMMAND" 2>&1); then rc=0; else rc=$?; fi
# the stub default prints a notice and exits 0 — stay silent about the fast check in that case
if [[ $out != *'not configured'* ]] && [[ $rc -ne 0 ]]; then
    fail+="Fast checks failed after the last turn (fix the output, do not weaken the check):
$out"
fi

# Floor guard (CONSTRAINTS.md floor, diff-scoped), wired independently of FAST_CHECK_COMMAND
# so retargeting the fast check cannot drop it. Base is dev (this repo's integration
# branch; main is the init stub). Exit 2 warns loudly — a 2 must never read as clean.
fgscript="${BASH_SOURCE[0]%/*}/floor-guard.mjs"
if [[ ! -f $fgscript ]]; then
    warn+="floor-guard.mjs is missing from .vibe/hooks — the CONSTRAINTS.md floor is NOT enforced on this turn"
elif command -v node >/dev/null 2>&1; then
    if fgout=$(node "$fgscript" --base dev 2>&1); then fgrc=0; else fgrc=$?; fi
    if [[ $fgrc -eq 1 ]]; then
        fail+="Floor guard violations after the last turn (fix the output, do not weaken the check):
$fgout"
    elif [[ $fgrc -ne 0 ]]; then
        warn+="Floor guard could not run (exit $fgrc) — the CONSTRAINTS.md floor is NOT enforced on this turn:
$fgout"
    fi
else
    warn+="floor-guard.mjs requires node on PATH — the CONSTRAINTS.md floor is NOT enforced on this turn"
fi

# Under post_agent a deny is injected as a retry user message (the model sees it and fixes
# its output); a bare system_message is a UI note only. Hard failures deny, infrastructure
# problems warn. Never both: one structured response per hook run.
if [[ -n $fail ]]; then
    emit_deny "$fail"
elif [[ -n $warn ]]; then
    emit_sysmsg "$warn"
fi
exit 0
