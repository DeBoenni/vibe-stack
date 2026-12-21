#!/usr/bin/env bash
# pre_tool hook on agents_spawn: validate every subagent spawn before it runs.
#
# Rules (see .vibe/references/delegation-workflow.md):
#   - a spawn with config_name must name a defined subagent (explore or one of the
#     persona profiles in .vibe/agents/*.toml) — a typo must not silently spawn an
#     unconfigured agent;
#   - every spawn (persona or generic) must state the task and the expected report in
#     its message, so delegation is deliberate, not a reflex for small edits.
#
# Placeholders (filled by vibe-stack-init; defaults documented here):
# Persona config names (comma-separated list).
# Minimum spawn-message length (task + expected report); a one-sentence floor, not a size limit.
#
# Payload: JSON on stdin with tool_input.config_name / tool_input.message;
# deny = exit 0 + {"decision":"deny","reason":"..."} on stdout, otherwise silent pass.
# Runs under bash (see docs/adr/ADR-002).
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" 2>/dev/null || exit 0

payload=$(cat)
configName=$(json_get_str "$payload" config_name)
message=$(json_get_str "$payload" message)
[[ -n $message ]] || message=$(json_get_str "$payload" prompt)
# trim leading/trailing whitespace using bash parameter expansion
message="${message#"${message%%[![:space:]]*}"}"
message="${message%"${message##*[![:space:]]}"}"

IFS=', ' read -ra personaList <<< 'code-reviewer, security-auditor, test-engineer, delegate-worker, comment-hunter, interrogator'
allowed=(explore "${personaList[@]}")

deny=''
if [[ -n $configName ]]; then
    ok=0
    for a in "${allowed[@]}"; do
        if [[ $a == "$configName" ]]; then ok=1; break; fi
    done
    if [[ $ok -eq 0 ]]; then
        printf -v personasCsv '%s, ' "${personaList[@]}"
        personasCsv=${personasCsv%, }
        deny="unknown subagent type '$configName'; use explore, one of the persona subagents ($personasCsv), or a generic spawn without config_name"
    fi
fi
if [[ -z $deny ]]; then
    if [[ ${#message} -lt 40 ]]; then
        deny="every delegation must state the task and the expected report in the spawn message (min. 40 characters); small edits stay in the main session"
    fi
fi
[[ -n $deny ]] && emit_deny "$deny"
exit 0
