#!/usr/bin/env bash
# pre_tool hook on the shell tools (bash, git_bash, process_start) for git commands.
#
# Rules (AGENTS.md "Git" + Definition of Done):
#   - git commit: refuse when COMMIT_POLICY is 'human-commits-only' (the human commits), or
#     when the staged file list contains a forbidden pattern
#     (FORBIDDEN_PATTERN_LIST, rendered into the heredoc below) — files under the fixture dirs
#     (test/) stay allowed;
#   - git push: refuse pushes whose refspec targets the default branch main
#     (pull request + human approval before merge; the PR is the only path to main) — always, under every COMMIT_POLICY.
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# Synthetic-test fixture dirs exempt from the data-file rules (comma- or space-separated).
# Project-specific forbidden staged-file patterns: one ERE per line, or comma-separated on a
# single line (the rendered hook splits commas into one ERE per line). Must stay a single line.
# The generic artifact rules (out/, *.log, *.nupkg|dll|zip) always apply.
#
# Payload: JSON on stdin with tool_input.command; deny = exit 0 + JSON on stdout.
# The script runs in the session cwd (the repo root) and inspects the real index.
# Runs under bash (see docs/adr/ADR-002).
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" 2>/dev/null || exit 0

payload=$(cat)
cmd=$(json_get_str "$payload" command)
defaultBranch='main'
commitPolicy='pr-human-approval'
branchEsc=$(regex_escape "$defaultBranch")

if re_match_i "git[[:space:]]+push\>[^|;&]*\<${branchEsc}\>" "$cmd"; then
    emit_deny "pushing to $defaultBranch is not allowed; pull request + human approval before merge; the PR is the only path to main"
elif [[ $commitPolicy == 'human-commits-only' ]] && re_match_i '\<git[[:space:]]+commit\>' "$cmd"; then
    emit_deny "COMMIT_POLICY is 'human-commits-only' (AGENTS.md -> Git): the agent prepares changes, the human commits"
elif re_match_i '\<git[[:space:]]+commit\>' "$cmd"; then
    forbiddenRaw=$(cat <<'EOF'
^out[/\\]
\.log$
\.(nupkg|dll|zip)$
\.(pdf|csv|xlsx|tmp|bak)$
EOF
)
    # comma-separated values are accepted too: split into one ERE per entry, trimming spaces
    forbiddenPatterns=()
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        IFS=',' read -ra parts <<< "$line"
        for pat in "${parts[@]}"; do
            pat="${pat#"${pat%%[![:space:]]*}"}"
            pat="${pat%"${pat##*[![:space:]]}"}"
            [[ -n $pat ]] && forbiddenPatterns+=("$pat")
        done
    done <<< "$forbiddenRaw"
    # fixture dirs exempt from the forbidden patterns (comma- or space-separated)
    IFS=', ' read -ra fixtureDirs <<< 'test/'

    # is_forbidden_staged_path <path> — print the deny reason and return 0 when the path
    # matches a forbidden pattern; return 1 when under a fixture dir or matching nothing.
    is_forbidden_staged_path() {
        local path=$1 d esc pat
        for d in "${fixtureDirs[@]}"; do
            [[ -n $d ]] || continue
            esc=$(regex_escape "${d%/}")   # a trailing slash would require a double separator
            re_match_i "^${esc}[/\\\\]" "$path" && return 1   # fixture: allowed
        done
        for pat in "${forbiddenPatterns[@]}"; do
            if re_match_i "$pat" "$path"; then
                printf 'staged file %s must not be committed (forbidden path patterns; only synthetic fixtures under the fixture dirs are allowed)' "'$path'"
                return 0
            fi
        done
        return 1
    }

    deny=''
    while IFS= read -r path; do
        [[ -n $path ]] || continue
        if deny=$(is_forbidden_staged_path "$path"); then
            break
        fi
    done < <(git diff --cached --name-only 2>/dev/null)
    [[ -n $deny ]] && emit_deny "$deny"
fi
exit 0
