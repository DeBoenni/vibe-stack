#!/usr/bin/env bash
# post_agent hook (match = "test-engineer"): run the test suite after every
# test-engineer subagent turn and surface the outcome as a system message.
# The hook process is spawned fresh per event, so the suite runs in a fresh process.
# Exit 0 with empty stdout (no output) = silent pass-through.
# Runs under bash (see docs/adr/ADR-002).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# The command that runs the project's test suite (detected from the repo during init;
# the default is a visible stub until configured). Must not contain single quotes —
# it is rendered into a single-quoted bash assignment below.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" 2>/dev/null || exit 0

payload=$(cat)
TEST_COMMAND='pwsh -NoProfile -File test/run-tests.ps1'

out=$(bash -c "$TEST_COMMAND" 2>&1)
emit_sysmsg "Test suite after test-engineer turn:
$out"
exit 0
