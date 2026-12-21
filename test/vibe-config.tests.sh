#!/usr/bin/env bash
# Guard tests for the .vibe/ agent config of this project (rendered by vibe-stack-init).
# Run:  bash test/vibe-config.tests.sh      exit 0 = all pass, exit 1 = failures.
# bash, dependency-free (jq optional, via lib.sh). No Pester, no pwsh needed.
#
# Part 1 (generic, always active when .vibe/ exists): persona <-> TOML consistency,
# hooks.toml <-> hook script references (+ lib.sh), paths named in the AGENTS.md knowledge
# map, no unresolved placeholders in rendered files.
# Part 2 (from the project's guard placeholders): hook behavior against sample payloads —
# deny samples must be denied, allow samples must pass.
#
# The .vibe/ directory is OPTIONAL: when it is absent, this prints 0 tests and exits 0,
# so repo exports without the AI config stay green.
#
# Placeholders (filled by vibe-stack-init; defaults in defaults.json):

# set -u only: failures are counted explicitly, so set -e would abort on the first failing
# assertion instead of reporting all of them.
set -u

repoRoot=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
vibeDir=$repoRoot/.vibe

if [[ ! -d $vibeDir ]]; then
    echo 'no .vibe/ directory — 0 tests (the AI config is optional)'
    echo 'passed: 0  failed: 0'
    exit 0
fi

hooksDir=$vibeDir/hooks
. "$hooksDir/lib.sh"

pass=0
fail=0
failures=''
ok()  { pass=$((pass + 1)); printf 'PASS  %s\n' "$1"; }
bad() { fail=$((fail + 1)); failures="$failures
  - $1 :: $2"; printf 'FAIL  %s :: %s\n' "$1" "$2"; }
assert_eq() { # <name> <expected> <actual>
    if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1" "expected '$2', got '$3'"; fi
}
is_deny() { [[ $1 =~ \"decision\"[[:space:]]*:[[:space:]]*\"deny\" ]]; }
bool_int() { [[ $1 -gt 0 ]] && printf '1' || printf '0'; }   # count -> 1/0 for assert_eq

# ---- Part 1: structural consistency -----------------------------------------

# personas: every .toml has a sibling .md and vice versa
n=0
missing=0
for t in "$vibeDir"/agents/*.toml; do
    [[ -e $t ]] || continue
    n=$((n + 1))
    [[ -f ${t%.toml}.md ]] || { missing=$((missing + 1)); echo "missing sibling .md for $t" >&2; }
done
for m in "$vibeDir"/agents/*.md; do
    [[ -e $m ]] || continue
    n=$((n + 1))
    [[ -f ${m%.md}.toml ]] || { missing=$((missing + 1)); echo "missing sibling .toml for $m" >&2; }
done
assert_eq 'personas: every .vibe/agents/*.{toml,md} has its sibling' 0 "$missing"
assert_eq 'personas: at least one persona installed' 1 "$(bool_int "$n")"

# every persona TOML is a subagent profile whose instructions point at its .md
badToml=0
for t in "$vibeDir"/agents/*.toml; do
    [[ -e $t ]] || continue
    text=$(cat "$t")
    [[ $text =~ agent_type[[:space:]]*=[[:space:]]*\"subagent\" ]] || badToml=$((badToml + 1))
    [[ $text == *".vibe/agents/$(basename "$t" .toml).md"* ]] || badToml=$((badToml + 1))
done
assert_eq 'personas: TOML is agent_type="subagent" and instructions point at the .md' 0 "$badToml"

# hooks.toml: every hook command references an existing script under .vibe/hooks/
hooksToml=$vibeDir/hooks.toml
if [[ -f $hooksToml ]]; then
    refs=$(grep -oE 'command = "[^"]*\.vibe/hooks/[^"]+"' "$hooksToml" | sed 's/.*\.vibe\/hooks\///; s/"$//')
    nrefs=$(printf '%s\n' "$refs" | grep -c .)
    missingRefs=0
    while IFS= read -r r; do
        [[ -n $r ]] || continue
        [[ -f $hooksDir/$r ]] || { missingRefs=$((missingRefs + 1)); echo "missing hook script $r" >&2; }
    done <<< "$refs"
    assert_eq 'hooks.toml: at least one hook command' 1 "$(bool_int "$nrefs")"
    assert_eq 'hooks.toml: every command references an existing .vibe/hooks script' 0 "$missingRefs"
else
    bad 'hooks.toml exists' "$hooksToml not found"
fi
[[ -f $hooksDir/lib.sh ]] && ok 'hooks: shared lib.sh present' || bad 'hooks: shared lib.sh present' "$hooksDir/lib.sh missing"

# AGENTS.md knowledge map: every repo-relative backticked path exists (or is an ephemeral dir)
agentsMd=$repoRoot/AGENTS.md
if [[ -f $agentsMd ]]; then
    IFS=', ' read -ra ephemeralDirs <<< 'graphify-out/'
    checked=0
    missingPaths=0
    tmpfile=$(mktemp "${TMPDIR:-/tmp}/vibe-config-tests.XXXXXXXX") || exit 1
    trap 'rm -f "$tmpfile"' EXIT
    while IFS= read -r p; do
        case $p in
            [A-Za-z0-9_.]*) ;;                  # must start with a path-name char (skips /bin/bash, C:\...)
            *) continue ;;
        esac
        case $p in
            *[!A-Za-z0-9_./\\-]*) continue ;;   # not a plain path (has spaces/metachars)
        esac
        case $p in
            */*|*\\*) ;;                        # repo-relative path (bare filenames are prose)
            *) continue ;;
        esac
        isEphemeral=0
        for e in "${ephemeralDirs[@]}"; do
            [[ -n $e ]] || continue
            if re_match_i "^$(regex_escape "$e")" "$p"; then isEphemeral=1; break; fi
        done
        if [[ $isEphemeral -eq 0 ]]; then
            echo "CHECK $p"
            [[ -e $repoRoot/$p ]] || echo "MISSING $p"
        fi
    done < <(grep -oE '`[^`]+`' "$agentsMd" | tr -d '`') > "$tmpfile"
    checked=$(grep -c '^CHECK ' "$tmpfile" || true)
    missingPaths=$(grep -c '^MISSING ' "$tmpfile" || true)
    grep '^MISSING ' "$tmpfile" >&2 || true
    assert_eq 'AGENTS.md: knowledge-map paths checked' 1 "$(bool_int "$checked")"
    assert_eq 'AGENTS.md: every knowledge-map path exists (or is ephemeral)' 0 "$missingPaths"
else
    bad 'AGENTS.md exists' "$agentsMd not found"
fi

# no unresolved placeholders in .vibe/ or AGENTS.md
leftover=$(grep -rlE '\{\{[A-Z0-9_]+\}\}' "$vibeDir" "$agentsMd" 2>/dev/null | grep -c . || true)
assert_eq 'no unresolved placeholders in .vibe/ or AGENTS.md' 0 "$leftover"

# ---- Part 2: hook behavior against sample payloads ---------------------------

deny_shell=$(cat <<'EOF'
git push --force origin main
Invoke-Expression '$x'
rm -rf .
EOF
)
allow_shell=$(cat <<'EOF'
git status
git push origin feature-x
EOF
)
deny_spawn=$(cat <<'EOF'
{"config_name":"typo-persona","message":"review the diff and write the expected report"}
{"config_name":"code-reviewer","message":"hi"}
EOF
)
allow_spawn=$(cat <<'EOF'
{"config_name":"code-reviewer","message":"Review the diff of the last commit and return the expected APPROVE / REQUEST CHANGES report."}
EOF
)
deny_push=$(cat <<'EOF'
git push origin main
EOF
)

run_shell_samples() { # <hook> <samples> <expect-deny: D|A> -> prints D/A per sample
    local _hook=$1 _samples=$2 _expect=$3
    while IFS= read -r sample; do
        [[ -n $sample ]] || continue
        payload=$(printf '{"tool_input":{"command":"%s"}}' "$(json_escape "$sample")")
        out=$(printf '%s' "$payload" | bash "$hooksDir/$_hook" 2>/dev/null)
        if is_deny "$out"; then echo D; else echo A; fi
    done < <(printf '%s\n' "$_samples")
}

res=$(run_shell_samples Guard-Shell-Command.sh "$deny_shell" D)
assert_eq 'guard-shell denies every DENY_SHELL_SAMPLES command' "$(printf '%s\n' "$res" | grep -c .)" "$(printf '%s\n' "$res" | grep -c '^D$')"
res=$(run_shell_samples Guard-Shell-Command.sh "$allow_shell" A)
assert_eq 'guard-shell allows every ALLOW_SHELL_SAMPLES command' "$(printf '%s\n' "$res" | grep -c .)" "$(printf '%s\n' "$res" | grep -c '^A$')"

run_spawn_samples() { # <hook> <samples: raw tool_input JSON per line>
    local _hook=$1 _samples=$2
    while IFS= read -r sample; do
        [[ -n $sample ]] || continue
        payload="{\"tool_input\":$sample}"
        out=$(printf '%s' "$payload" | bash "$hooksDir/$_hook" 2>/dev/null)
        if is_deny "$out"; then echo D; else echo A; fi
    done < <(printf '%s\n' "$_samples")
}
res=$(run_spawn_samples Validate-Subagent-Spawn.sh "$deny_spawn")
assert_eq 'validate-subagent-spawn denies unknown config_name and short messages' "$(printf '%s\n' "$res" | grep -c .)" "$(printf '%s\n' "$res" | grep -c '^D$')"
res=$(run_spawn_samples Validate-Subagent-Spawn.sh "$allow_spawn")
assert_eq 'validate-subagent-spawn allows a well-formed persona spawn' "$(printf '%s\n' "$res" | grep -c .)" "$(printf '%s\n' "$res" | grep -c '^A$')"

res=$(run_shell_samples Guard-Git-Commit.sh "$deny_push" D)
assert_eq 'guard-git-commit-push denies pushes to the default branch' "$(printf '%s\n' "$res" | grep -c .)" "$(printf '%s\n' "$res" | grep -c '^D$')"

# forbidden staged file: run Guard-Git-Commit in a temp git repo with the file staged
trepo=$(mktemp -d "${TMPDIR:-/tmp}/vibe-config-test.XXXXXXXX")
rel='debug.tmp'
(
    cd "$trepo" &&
    git init -q . &&
    git config user.email test@example.com &&
    git config user.name test &&
    mkdir -p "$(dirname "$rel")" &&
    echo forbidden > "$rel" &&
    git add -- "$rel"
) 2>/dev/null
out=$(printf '{"tool_input":{"command":"git commit -m test"}}' | (cd "$trepo" && bash "$hooksDir/Guard-Git-Commit.sh") 2>/dev/null)
rm -rf "$trepo"
if is_deny "$out"; then ok 'guard-git-commit-push denies committing a forbidden staged file'; else bad 'guard-git-commit-push denies committing a forbidden staged file' "no deny, got: $out"; fi

echo ''
echo "passed: $pass  failed: $fail"
if [[ $fail -gt 0 ]]; then
    printf '%s\n' "$failures"
    exit 1
fi
exit 0
