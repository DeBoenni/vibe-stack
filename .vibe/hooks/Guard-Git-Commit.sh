#!/usr/bin/env bash
# pre_tool hook on the shell tools (bash, git_bash, process_start) for git commands.
#
# Rules (AGENTS.md "Git" + Definition of Done):
#   - git commit: refuse when COMMIT_POLICY is 'human-commits-only' (the human commits), or
#     when the staged file list contains a forbidden pattern
#     (FORBIDDEN_PATTERN_LIST, rendered into the heredoc below) — files under the fixture dirs
#     (test/) stay allowed;
#   - git push: refuse pushes whose refspec targets the default branch main
#     (pull request + human approval before merge; the PR is the only path to main (dev is denied by the guard-shell project rule)) — always, under every COMMIT_POLICY — and refuse refspec-less
#     pushes (bare `git push`, `git push <remote>` with no refspec: they push to the
#     upstream, which on the default branch is the default branch; M-10, slice 10).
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
#
# Scope: defense-in-depth, not a security boundary (docs/runtime-environments.md).
# The rules text-match the JSON-decoded command string after empty quote
# concatenations are stripped and git global options (-C/-c/--git-dir/...) between
# `git` and the subcommand are seen through (M-1 class). Still invisible to them:
# non-empty quote fragmentation ('git', "ma"in), backslash word-splitting
# (\-\-force), variable indirection, aliases and encoded payloads. Staged files are
# listed NUL-separated (git -c core.quotePath=false diff --cached --name-only -z)
# so non-ASCII names reach the patterns unquoted (M-2 class).
. "${BASH_SOURCE[0]%/*}/lib.sh" 2>/dev/null || exit 0

# L-2: one json_load call reads tool_input.command; the parsing contract (strict
# parser, fail-open paths, warning behavior) is documented at json_load in lib.sh.
json_load tool_input command || exit 0
cmd=$JSON_command
# strip empty quote concatenations ('' and "") so the patterns see the word bash
# executes (M-1 class); on an older lib.sh without normalize_cmd the raw string is
# kept and the patterns run in their pre-M-1 shape (fail-open contract)
if declare -F normalize_cmd >/dev/null; then cmd=$(normalize_cmd "$cmd"); fi
defaultBranch='main'
commitPolicy='pr-human-approval'
branchEsc=$(regex_escape "$defaultBranch")

# ${GIT_GLOBAL_OPTS:-} sees through git global options (-C/-c/--git-dir/...) between
# `git` and the subcommand so they cannot hide a push/commit (M-1 class); it
# degrades to the pre-M-1 pattern shape on an older lib.sh (fail-open contract).
# M-10 (slice 10; scope decided by human 2026-12-22): deny refspec-less pushes —
# bare `git push`, `git push <remote>` with no refspec, and flag-only forms. All
# of them push to the upstream, which on the default branch is the default
# branch, bypassing the push-to-default rule above. The rule denies a push
# SEGMENT — bounded by | ; & # or a newline (bash treats a newline as a command
# separator exactly like ;, and # starts a comment that discards the rest of the
# line) — that carries at most one OPERAND word: zero words = bare push, one
# word = the remote. A single operand is textually indistinguishable from a
# refspec-only push (`git push <branch>`), which therefore denies too — accepted
# collateral of the decided scope (fail-closed). Non-operand tokens do not count:
# plain flag words, redirection tokens (2>/dev/null, 2>&1, >log — none of them
# is a push argument), and the mandatory argument of the argument-taking push
# options (-o/--push-option/--receive-pack/--exec/--recurse-submodules, consumed
# as flag+argument pairs so `git push -o ci.skip origin` still counts only
# `origin`). `--repo` is deliberately NOT pair-consumed: its documented
# space form `--repo <remote> <refspec>` then counts two operands and allows
# correctly; the `--repo=<remote> <refspec>` form denies — accepted residual
# (fail-closed, exotic form). The classes use literal TAB/NEWLINE bytes
# (variables below): unlike Guard-Shell's line-based $rules patterns, where a
# literal newline cannot appear, this rule is inline script, so the segment bound
# can treat a newline as the separator bash actually uses — without it, a later
# line's words would merge into the segment and smuggle a bare push past the
# rule (json_load truncates the command at the first line — see the json_load doc
# block in lib.sh). The match runs against the command plus a
# newline SENTINEL: on MSYS2/newlib a \> word boundary matching at end-of-string
# cannot be followed by a $ assertion, so the sentinel makes the segment bound
# match a real byte instead of asserting end-of-string after \> (matching a
# literal byte needs no engine-specific EOS semantics). Further accepted
# consequences (fail-closed; quoted-mention acceptance recorded by human
# decision 2026-12-22): flag-only forms like
# `git push --tags` deny; commands merely mentioning `git push` deny whenever the
# text after `push` up to the next segment bound forms at most one operand word —
# this includes most quoted mentions (`git commit -m "fix git push docs"` denies,
# a new over-deny vs base accepted as fail-closed mention class, same as the
# existing rules); only a quote immediately adjacent after `push` blocks the match
# (`echo "git push"` allows). The operand class must absorb quote characters —
# excluding them would re-open the real `git push "origin"` bypass (quoted remote,
# refspec-less push). Deliberate-evasion residuals (recorded as proposed L-25 in the
# audit doc): unambiguous long-option abbreviations of the pair options (`--rece`),
# bundled short options (`-vo`) and quoted pair arguments (`-o "a b"`) evade pair-
# consumption; closing them needs abbreviation/bundling/quote-aware lexing (a
# further slice if wanted).
M10_TAB=$'\t' M10_NL=$'\n'
# non-operand token: argument-taking flag + its mandatory argument, a plain flag
# word, or a redirection token (the negated classes exclude the segment bounds;
# the redirection class keeps a literal & for 2>&1 forms)
M10_NONOP="((-o|--push-option|--receive-pack|--exec|--recurse-submodules)[ ${M10_TAB}]+[^ ${M10_TAB}|;&${M10_NL}#]+|-[^ ${M10_TAB}|;&${M10_NL}#]*|([0-9]+|&)?[<>]&?[^ ${M10_TAB}|;&${M10_NL}#]*)"
M10_OPERAND="[^ ${M10_TAB}|;&${M10_NL}#-][^ ${M10_TAB}|;&${M10_NL}#]*"
pushNoRefspec="git([[:space:]]+${GIT_GLOBAL_OPTS:-})*[[:space:]]+push\>([ ${M10_TAB}]+${M10_NONOP})*([ ${M10_TAB}]+${M10_OPERAND}([ ${M10_TAB}]+${M10_NONOP})*)?[ ${M10_TAB}]*([|;&${M10_NL}#])"
if re_match_i "git([[:space:]]+${GIT_GLOBAL_OPTS:-})*[[:space:]]+push\>[^|;&]*\<${branchEsc}\>" "$cmd"; then
    emit_deny "pushing to $defaultBranch is not allowed; pull request + human approval before merge; the PR is the only path to main (dev is denied by the guard-shell project rule)"
elif re_match_i "$pushNoRefspec" "${cmd}${M10_NL}"; then
    emit_deny "refspec-less push is not allowed; name the branch explicitly (e.g. git push origin <feature-branch>): a push with no refspec targets the upstream, which on $defaultBranch is $defaultBranch (pull request + human approval before merge; the PR is the only path to main (dev is denied by the guard-shell project rule))"
elif [[ $commitPolicy == 'human-commits-only' ]] && re_match_i "\<git([[:space:]]+${GIT_GLOBAL_OPTS:-})*[[:space:]]+commit\>" "$cmd"; then
    emit_deny "COMMIT_POLICY is 'human-commits-only' (AGENTS.md -> Git): the agent prepares changes, the human commits"
elif re_match_i "\<git([[:space:]]+${GIT_GLOBAL_OPTS:-})*[[:space:]]+commit\>" "$cmd"; then
    IFS= read -r -d '' forbiddenRaw <<'EOF' || true
^out[/\\]
\.log$
\.(nupkg|dll|zip)$
\.(pdf|csv|xlsx|tmp|bak)$
EOF
    forbiddenRaw=${forbiddenRaw%$'\n'}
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
    # NUL-separated listing (-z): core.quotePath quoting ("d\303\241ta.log") used to
    # defeat the $ anchors of the forbidden patterns for non-ASCII names (M-2 class)
    while IFS= read -r -d '' path; do
        [[ -n $path ]] || continue
        if deny=$(is_forbidden_staged_path "$path"); then
            break
        fi
    done < <(git -c core.quotePath=false diff --cached --name-only -z 2>/dev/null)
    [[ -n $deny ]] && emit_deny "$deny"
fi
exit 0
