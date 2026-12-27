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
    'READONLY_DIR_LIST' 'protected|read-only|never write'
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

# FAST_CHECK_COMMAND candidate classification (Phase 5, Task 5.4) — EREs matched against
# the lowercased candidate line. FULL_SUITE shapes mean "run the whole test suite"
# (minutes per run): never selectable — the hook now runs once per main-agent turn and
# its header contract requires the command to complete in SECONDS. PREFERRED shapes are
# the lint/typecheck/floor-guard candidates the seconds budget wants. A full-suite match
# wins over a preferred match on the same line (checked first), so a mixed line is still
# rejected. Heuristic by design, like the item map above.
FAST_CHECK_FULL_SUITE_RE='npm test|pytest|invoke-pester|pester|run-tests|dotnet test|go test|cargo test|jest|vitest|make test|full (test )?suite|test suite|all tests|entire (test )?suite|run the tests'
FAST_CHECK_PREFERRED_RE='lint|typecheck|type-check|tsc|eslint|floor.?guard|quick check'

# json_esc — JSON string-body escaping for the report: backslash, double quote, tab, CR,
# LF, and every remaining C0 control as \u00XX (L-10: a raw tab/CR byte in the evidence
# text made the output invalid JSON for strict parsers). DEL (0x7f) and multibyte UTF-8
# pass through raw — both valid unescaped in JSON. Same class as lib.sh json_escape (M-6);
# the loop covers exactly \x01-\x08 \x0b \x0c \x0e-\x1f (\t \r \n are substituted above,
# NUL cannot occur in a bash variable) and its replacement text introduces no raw
# control bytes, so the substitutions cannot interact.
json_esc() {
    local s=$1 i hex ch
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\t'/\\t}
    s=${s//$'\r'/\\r}
    s=${s//$'\n'/\\n}
    for i in 1 2 3 4 5 6 7 8 11 12 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31; do
        printf -v hex '%02x' "$i"
        printf -v ch "\\x$hex"
        s=${s//"$ch"/"\\u00$hex"}
    done
    printf '%s' "$s"
}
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
    hit=''
    missing_evidence=''
    if [[ $item == FAST_CHECK_COMMAND ]]; then
        # Phase 5 (Task 5.4): run-fast-checks now fires once per main-agent turn and its
        # header contract requires FAST_CHECK_COMMAND to complete in SECONDS, so detection
        # must never pre-fill the full test suite (minutes per run). Among ALL matching
        # lines: prefer a lint/typecheck/floor-guard candidate, fall back to any candidate
        # that is not full-suite-shaped, and when every candidate looks like the full suite
        # report the item missing with a rejection note — the interview asks instead of
        # pre-filling a minutes-long command.
        hits=$(grep -n -i -E -- "$pat" "$AgentsFile" 2>/dev/null || true)
        neutral=''
        rejected=''
        while IFS= read -r h; do
            [[ -n $h ]] || continue
            low=${h#*:}
            low=${low,,}
            if [[ $low =~ $FAST_CHECK_FULL_SUITE_RE ]]; then
                [[ -n $rejected ]] || rejected=$h
            elif [[ $low =~ $FAST_CHECK_PREFERRED_RE ]]; then
                [[ -n $hit ]] || hit=$h
            else
                [[ -n $neutral ]] || neutral=$h
            fi
        done <<< "$hits"
        [[ -n $hit ]] || hit=$neutral
        if [[ -z $hit && -n $rejected ]]; then
            rln=${rejected%%:*}
            rtxt=${rejected#*:}
            rtxt="${rtxt#"${rtxt%%[![:space:]]*}"}"
            rtxt="${rtxt%"${rtxt##*[![:space:]]}"}"
            rtxt=${rtxt:0:120}
            missing_evidence="rejected line $rln: '$rtxt' looks like the full test suite (minutes per run) - FAST_CHECK_COMMAND must complete in seconds; the interview asks"
        fi
    else
        hit=$(grep -n -i -E -m1 -- "$pat" "$AgentsFile" 2>/dev/null || true)
    fi
    if [[ -n $hit ]]; then
        ln=${hit%%:*}
        txt=${hit#*:}
        txt="${txt#"${txt%%[![:space:]]*}"}"
        txt="${txt%"${txt##*[![:space:]]}"}"
        txt=${txt:0:120}
        printf '{"item":"%s","status":"present","evidence":"line %s: %s"}\n' "$item" "$ln" "$(json_esc "$txt")"
    else
        printf '{"item":"%s","status":"missing","evidence":"%s"}\n' "$item" "$(json_esc "$missing_evidence")"
    fi
done > "$tmp"

printf '['
emit PROJECT_NAME auto 'derived from the project directory name'
printf ','
emit LAYOUT auto 'derived via git ls-files at init'
if [[ -n $ProjectRoot ]] && command -v git >/dev/null 2>&1 && git -C "$ProjectRoot" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # L-11: || true — under set -e a double failure aborted the script with truncated
    # JSON (measured: HEAD a symref outside refs/heads, where rev-parse
    # --is-inside-work-tree still succeeds but both branch commands exit 128). b stays
    # empty and DEFAULT_BRANCH is reported missing instead. The inner-else evidence
    # text was corrected in the slice-6a review round: 'not a git repo' was false on
    # this path — the repo IS a work tree, only no branch is derivable (detached HEAD,
    # symref outside refs/heads).
    b=$(git -C "$ProjectRoot" symbolic-ref --short refs/heads/HEAD 2>/dev/null || git -C "$ProjectRoot" branch --show-current 2>/dev/null || true)
    if [[ -n $b ]]; then printf ','; emit DEFAULT_BRANCH auto "derived from git: $b"; else printf ','; emit DEFAULT_BRANCH missing 'no branch derivable from git; interview asks'; fi
else
    printf ','
    emit DEFAULT_BRANCH missing 'no project root / not a git repo; interview asks'
fi
printf ','
# Comma-join the JSONL result lines: ',' before every line but the first.
sep=''
while IFS= read -r line || [[ -n $line ]]; do
    printf '%s%s' "$sep" "$line"
    sep=','
done < "$tmp"
printf ']\n'
exit 0
