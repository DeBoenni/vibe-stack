#!/usr/bin/env bash
# check-prerequisites.sh — vibe-stack-init prerequisite gate (ADR-008).
#
#   bash check-prerequisites.sh [major minor]
#
# With no arguments the running bash's own BASH_VERSINFO is checked; the optional
# major/minor arguments simulate a different bash version so the repo test suite can
# prove the abort path without an old bash install. A single argument simulates the
# major version paired with the host's real minor version.
#
# Checks (each failure exits 1 with a message on stderr naming the fix):
#   - bash >= 5.2 (ADR-008 D3; Git Bash 5.3.20, Debian 12 5.2.15, Ubuntu 24.04 5.2.21
#     all pass; macOS stock bash 3.2 is out of scope per ADR-002)
#   - git on PATH
#   - jq on PATH (ADR-008 D1; hook JSON parsing is jq-only) AND functional: a
#     present-but-broken, pre-1.6 (no -j flag), or no-op jq must abort here, not
#     fail open silently at runtime — the probe asserts the OUTPUT, not just the
#     exit status
# Exit 0 when every check passes, 2 on usage errors. Runs wherever Vibe runs
# sessions: Git Bash on Windows, bash on Linux/macOS.

set -u

main() {
    local haveMajor=${1:-${BASH_VERSINFO[0]}} haveMinor=${2:-${BASH_VERSINFO[1]}}
    if [[ ! $haveMajor =~ ^(0|[1-9][0-9]*)$ || ! $haveMinor =~ ^(0|[1-9][0-9]*)$ ]]; then
        printf 'usage: bash check-prerequisites.sh [major minor] (numeric version to simulate)\n' >&2
        return 2
    fi
    if (( haveMajor < 5 || ( haveMajor == 5 && haveMinor < 2 ) )); then
        printf 'vibe-stack requires bash >= 5.2 (this shell is %s.%s). Install a newer bash: Git for Windows (Git Bash) on Windows, your distro package on Linux, Homebrew bash on macOS. See docs/runtime-environments.md and docs/adr/ADR-008-jq-required-bash-floor.md.\n' "$haveMajor" "$haveMinor" >&2
        return 1
    fi
    if ! command -v git >/dev/null 2>&1; then
        printf 'vibe-stack requires git on PATH (Git for Windows on Windows, your distro package on Linux, Xcode CLT or Homebrew on macOS). See docs/runtime-environments.md.\n' >&2
        return 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        printf 'vibe-stack requires jq on PATH (hook JSON parsing is jq-only, ADR-008 D1). Install jq: winget install jqlang.jq (Windows), apt install jq (Debian/Ubuntu), dnf install jq (Fedora), brew install jq (macOS). See docs/runtime-environments.md and docs/adr/ADR-008-jq-required-bash-floor.md.\n' >&2
        return 1
    fi
    if [[ $(printf '{"a":1}' | jq -e -j '.a' 2>/dev/null) != 1 ]]; then
        printf 'vibe-stack requires a WORKING jq (hook JSON parsing is jq-only, ADR-008 D1, and needs jq >= 1.6 for -j; the jq on PATH failed a functional probe). Install jq: winget install jqlang.jq (Windows), apt install jq (Debian/Ubuntu), dnf install jq (Fedora), brew install jq (macOS). See docs/runtime-environments.md and docs/adr/ADR-008-jq-required-bash-floor.md.\n' >&2
        return 1
    fi
    return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
