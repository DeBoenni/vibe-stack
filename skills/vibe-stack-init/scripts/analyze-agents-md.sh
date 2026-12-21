#!/usr/bin/env bash
# analyze-agents-md.sh — compare an existing (hand-written) AGENTS.md against the information
# vibe-stack needs at init (the {{PLACEHOLDER}}s the interview would ask for), and report what
# is already documented vs missing. Heuristic by design: the skill uses this report to pre-fill
# interview values and to show the user the gap analysis before deciding rewrite vs extend.
#
#   bash analyze-agents-md.sh <AGENTS.md> [projectRoot]
#
# Output: JSON array on stdout, one object per required item:
#   {"item":"TEST_COMMAND","status":"present|missing|auto","evidence":"line 42: <trimmed line>"}
#   status "auto" = init derives it itself (directory name, git ls-files, git branch), not from AGENTS.md.
# Exit 0 on success, exit 2 if the AGENTS.md file is missing.
#
# Runs wherever Vibe runs hook commands: Git Bash on Windows, bash on Linux/macOS.

set -euo pipefail

AgentsFile=${1:-}
ProjectRoot=${2:-}
[[ -n $AgentsFile ]] || { echo 'usage: bash analyze-agents-md.sh <AGENTS.md> [projectRoot]' >&2; exit 2; }
[[ -f $AgentsFile ]] || { echo "AGENTS.md not found: $AgentsFile" >&2; exit 2; }

# ITEM / ERE pairs — first case-insensitive match in AGENTS.md becomes the evidence
items=(
    'PROJECT_PURPOSE' 'what this project is|project purpose|this project (is|does)'
    'RUN_COMMAND' 'run(/| | the | this )*(main |build |)*(script|app|tool|command)|pwsh -File|dotnet run|npm run|make '
    'TEST_RUNNER' 'pester|pytest|jest|vitest|go test|dotnet test|cargo test|test runner'
    'TEST_COMMAND' 'invoke-pester|run the tests|test command|npm test|pytest |go test ./|dotnet test'
    'COMMIT_STYLE' 'commit style|commit subject|imperative'
    'COMMIT_POLICY' 'commit policy|pr-human-approval|human-commits-only|agent-commits-per-slice'
    'MERGE_POLICY' 'merge policy|pull request|human approval'
    'KNOWLEDGE_MAP' 'knowledge (map|layers)|docs/adr|docs/specs|docs/plans'
    'UNTRUSTED_INPUTS' 'untrusted input'
    'PROTECTED_DIR_LIST' 'protected|read-only|never write'
    'FORBIDDEN_COMMAND_RULES' 'forbidden command|never run|denied|deny rule'
    'FORBIDDEN_PATTERN_LIST' 'staged|must not be committed|forbidden path'
    'FIXTURE_DIR_LIST' 'fixture'
    'FAST_CHECK_COMMAND' 'fast[- ]check|post-edit'
    'PERSONA_NAMES' 'persona|code-reviewer|security-auditor|test-engineer|delegate-worker|interrogator|comment-hunter'
    'CONVENTIONS' 'convention'
    'DEPENDENCY_NOTES' 'dependenc|vendored|nuget|pip install|npm install'
    'CURATED_GRAPH_DIR' 'curated graph|docs/graphs'
    'ANALYSES_DIR' 'docs/analyses|analyses/'
    'EPHEMERAL_DIRS' 'ephemeral|graphify-out'
)

json_esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
emit() { printf '{"item":"%s","status":"%s","evidence":"%s"}' "$(json_esc "$1")" "$2" "$(json_esc "$3")"; }

tmp=$(mktemp "${TMPDIR:-/tmp}/agents-md-analyze.XXXXXXXX")
# Signal traps exit with 128+signal; the EXIT trap is the single cleanup path (it
# also runs on the signal exit), so a signal mid-loop can no longer leave the
# script running with the result file deleted (M-3). The || warning keeps a failed
# cleanup (e.g. a Windows file lock) from masking the exit code under set -e.
trap 'rm -f "$tmp" || printf "warning: could not remove result file: %s\n" "$tmp" >&2' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

for ((i = 0; i < ${#items[@]}; i += 2)); do
    item=${items[i]}
    pat=${items[i + 1]}
    hit=$(grep -n -i -E -m1 -- "$pat" "$AgentsFile" 2>/dev/null || true)
    if [[ -n $hit ]]; then
        ln=${hit%%:*}
        txt=${hit#*:}
        txt="${txt#"${txt%%[![:space:]]*}"}"
        txt="${txt%"${txt##*[![:space:]]}"}"
        txt=${txt:0:120}
        printf '{"item":"%s","status":"present","evidence":"line %s: %s"}\n' "$item" "$ln" "$(json_esc "$txt")"
    else
        printf '{"item":"%s","status":"missing","evidence":""}\n' "$item"
    fi
done > "$tmp"

printf '['
emit PROJECT_NAME auto 'derived from the project directory name'
printf ','
emit LAYOUT auto 'derived via git ls-files at init'
if [[ -n $ProjectRoot ]] && command -v git >/dev/null 2>&1 && git -C "$ProjectRoot" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    b=$(git -C "$ProjectRoot" symbolic-ref --short refs/heads/HEAD 2>/dev/null || git -C "$ProjectRoot" branch --show-current 2>/dev/null)
    if [[ -n $b ]]; then printf ','; emit DEFAULT_BRANCH auto "derived from git: $b"; else printf ','; emit DEFAULT_BRANCH missing 'not a git repo; interview asks'; fi
else
    printf ','
    emit DEFAULT_BRANCH missing 'no project root / not a git repo; interview asks'
fi
printf ','
awk 'NR > 1 { printf "," } { printf "%s", $0 }' "$tmp"
printf ']\n'
exit 0
