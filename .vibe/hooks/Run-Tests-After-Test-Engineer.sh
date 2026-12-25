#!/usr/bin/env bash
# post_agent hook (match = "test-engineer"): run the project's fast checks after every
# test-engineer subagent turn and surface the outcome as a system message.
# The hook process is spawned fresh per event, so the checks run in a fresh process.
# This repo's TEST_COMMAND is the guard suite's --structural tier (the full pwsh
# suite stays the pre-PR gate per the Definition of Done).
# Exit 0 with empty stdout (no output) = silent pass-through.
# Runs under bash (see docs/adr/ADR-002).
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# The command that runs the project's fast checks (detected from the repo during init;
# the default is a visible stub until configured). Must not contain single quotes —
# it is rendered into a single-quoted bash assignment below.
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

IFS= read -r -d '' payload || true   # read the stdin payload (the harness writes it); the payload itself is unused here
TEST_COMMAND='bash test/vibe-config.tests.sh --structural'

out=$(bash -c "$TEST_COMMAND" 2>&1)
emit_sysmsg "Fast checks (guard suite --structural) after test-engineer turn:
$out"
exit 0
