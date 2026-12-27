# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'
$reducedMapGit = Join-Path $tmp2 'reduced-map-git.json'

try {
    Test-Case 'L-15: Session-Context hook reports not-inside-a-work-tree outside a git repo' {
        # Regression test for audit finding L-15 (pre-fix: outside a git repo the hook swallowed
        # git's "not a git repository" error and emitted "Session context — branch: \n(clean
        # working tree)", claiming a clean tree that was never checked); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: check
        # git rev-parse --is-inside-work-tree OUTPUT (not just its exit code — a bare repo or
        # a .git dir exits 0 printing "false", measured in the slice-6a review round) first
        # and, outside a work tree, emit an honest "not inside a git work tree" context
        # instead of a clean-tree claim.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l15-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $hook = Join-Path $stackRoot 'stack/hooks/Session-Context.sh'
            Push-Location $t
            try {
                $out = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
            } finally { Pop-Location }
            $null = [System.Text.Json.JsonDocument]::Parse($out.Trim()) # output must be valid JSON
            Assert-True ($out.Contains('not inside a git work tree')) "outside a repo the hook must say branch/status are unavailable. output: $out"
            Assert-False ($out.Contains('(clean working tree)')) "outside a repo the hook must not claim a clean working tree. output: $out"
            # bare repo: rev-parse --is-inside-work-tree exits 0 printing "false" (measured) —
            # an exit-code-only guard passes here and re-emits the dishonest clean-tree claim
            $bare = Join-Path $t 'bare.git'
            & git init --bare -q $bare
            Assert-Equal 0 $LASTEXITCODE 'git init --bare'
            Push-Location $bare
            try {
                $outBare = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
            } finally { Pop-Location }
            Assert-True ($outBare.Contains('not inside a git work tree')) "in a bare repo the hook must say branch/status are unavailable. output: $outBare"
            Assert-False ($outBare.Contains('(clean working tree)')) "in a bare repo the hook must not claim a clean working tree. output: $outBare"
            # control: from the repo root the output still carries the current branch name
            # (skipped on a detached HEAD, where no branch name exists — CI checkouts are
            # detached; string interpolation turns git's empty output into "" instead of
            # $null, whose .Trim() would throw "method on a null-valued expression")
            $branch = ("$(& git -C $stackRoot branch --show-current)").Trim()
            if ($branch.Length -gt 0) {
                Push-Location $stackRoot
                try {
                    $outRepo = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
                } finally { Pop-Location }
                Assert-True ($outRepo.Contains($branch)) "inside the repo the hook must still report the current branch ($branch). output: $outRepo"
            }
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'L-2: guard-shell denies a force push hidden behind a decoy top-level command key' {
        # Regression test for audit finding L-2 (pre-fix: lib.sh json_get_str reads the
        # FIRST key occurrence anywhere in the payload, so a decoy top-level "command"
        # shadowed tool_input.command and the guard matched the benign decoy — measured
        # allow-bypass); see docs/analyses/bash-project-surface-audit.md. The fix under
        # test: the hooks scope extraction to the tool_input object (json_get_str itself
        # stays unchanged). Tested at hook-behavior level via the rendered hook.
        $proj = Join-Path $tmp2 'l2-shell-shadow'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"command":"git status","tool_input":{"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a decoy top-level command key must not shadow tool_input.command — the force push must deny, got: $o"
    }

    Test-Case 'L-2 pins: guard-shell denies a direct force push and allows git status' {
        # Pins (pass pre- and post-fix): without a decoy key the extraction is unambiguous,
        # so the direct force push denies and the benign command stays allowed.
        $proj = Join-Path $tmp2 'l2-shell-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "direct force push must deny (pin), got: $o"
        $o = '{"tool_input":{"command":"git status"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "git status must stay allowed (pin), got: $o"
    }

    Test-Case 'L-2: guard-git-commit denies a push to the default branch hidden behind a decoy top-level command key' {
        # L-2 on the git hook (pre-fix: the decoy top-level "command" shadowed
        # tool_input.command, so 'git push origin main' — default branch main — was seen as
        # the benign 'git status' and allowed); see
        # docs/analyses/bash-project-surface-audit.md.
        $proj = Join-Path $tmp2 'l2-git-shadow'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $o = '{"command":"git status","tool_input":{"command":"git push origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a decoy top-level command key must not shadow tool_input.command — the push to main must deny, got: $o"
    }

    Test-Case 'L-2 pins: guard-git-commit denies a push to main and allows a push to a feature branch' {
        # Pins (pass pre- and post-fix): the push-to-default-branch rule fires on the real
        # tool_input.command and stays silent for a feature-branch push.
        $proj = Join-Path $tmp2 'l2-git-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"command":"git push origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "push to the default branch must deny (pin), got: $o"
        $o = '{"tool_input":{"command":"git push origin feature-x"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "push to a feature branch must stay allowed (pin), got: $o"
    }

    Test-Case 'L-2 review round: guard-shell denies a force push hidden behind a NESTED decoy key inside tool_input' {
        # Review-round regression (security-auditor MEDIUM): the legacy anywhere-
        # extraction still took the first TEXTUAL occurrence inside the scoped text,
        # so a decoy key NESTED in tool_input that appears before the real depth-1
        # key was inspected instead of it (under-deny, measured). The fix under
        # test: depth-1 reads after scoping — since ADR-008 D1 json_load reads
        # .tool_input.command directly with one strict-parser jq call, so only the
        # direct key is inspected (structural, not scanner-based).
        $proj = Join-Path $tmp2 'l2r-shell-nested'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"aaa":{"command":"git status"},"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "an object-nested decoy command must not shadow the depth-1 tool_input.command — the force push must deny, got: $o"
        $o = '{"tool_input":{"list":[{"command":"git status"}],"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "an array-nested decoy command must not shadow the depth-1 tool_input.command — the force push must deny, got: $o"
    }

    Test-Case 'L-2 review round: guard-git-commit denies a push to main hidden behind a nested decoy inside tool_input' {
        # Same review-round class on the git hook (nested decoy inspected instead of
        # the depth-1 tool_input.command pre-fix, measured allow-bypass).
        $proj = Join-Path $tmp2 'l2r-git-nested'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"aaa":{"command":"git status"},"command":"git push origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a nested decoy command must not shadow the depth-1 tool_input.command — the push to main must deny, got: $o"
    }

    Test-Case 'L-2 review round: no tool_input object means silent allow for the guard hooks (fail-open relaxation vs HEAD)' {
        # Behavior change vs HEAD, verified at HEAD (comment-hunter round): at HEAD the
        # hook inspected a top-level command key and could DENY; post-fix the scoped
        # extraction is empty when no tool_input object exists and the guards stay
        # silent — a top-level command key alone must NOT be inspected. Must stay green.
        foreach ($mapName in @('reducedMapShell', 'reducedMapGit')) {
            $proj = Join-Path $tmp2 "l2r-noti-$mapName"
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', (Get-Variable -Name $mapName -ValueOnly)) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "render exit ($mapName). output: $out"
            $hookName = if ($mapName -eq 'reducedMapShell') { 'Guard-Shell-Command.sh' } else { 'Guard-Git-Commit.sh' }
            $hook = Join-Path $proj ".vibe/hooks/$hookName"
            Assert-FileExists $hook
            $o = '{"command":"git push --force origin main"}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "no tool_input object must mean silent allow, not a top-level-key inspection ($hookName), got: $o"
        }
    }

    Test-Case 'L-1 review round: garbage-wrapped payload with a brace-matched tool_input fails open silent (guard-shell)' {
        # The pin is the shared json_load strict-parser contract: jq rejects the
        # garbage-wrapped payload, json_load returns 1 and the hook fails open silent.
        # The wrapped command is DENY-worthy on purpose: a lenient brace-matching
        # parser would extract it and deny, so the test discriminates strict jq
        # parsing from lenient parsing (an allow-listed command would make it
        # vacuous). Measured on the jq path on Debian 12 (jq 1.6, 2026-12-22) and
        # on this host (jq 1.8.2).
        $proj = Join-Path $tmp2 'l1r-garbage-wrap'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = 'xxx{"tool_input":{"command":"git push --force origin main"}}yyy' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a garbage-wrapped payload is unparseable and must fail open silent, got: $o"
    }

    Test-Case 'L-1: malformed payload and empty stdin fail open silently on guard-shell (exit 0, empty stdout)' {
        # Regression pin for audit finding L-1 — payloads that cannot be parsed as a
        # tool_input object exit 0 with EMPTY stdout (silent pass); see
        # docs/analyses/bash-project-surface-audit.md. Empty stdin traverses the same
        # json_load return-1 path and is pinned here too.
        $proj = Join-Path $tmp2 'l1-malformed'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = 'this is not json {{{' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "the hook must exit 0 on an unparseable payload. output: $o"
        Assert-Equal '' $o.Trim() "an unparseable payload must fail open silently (empty stdout), got: $o"
        $o = '' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "the hook must exit 0 on empty stdin. output: $o"
        Assert-Equal '' $o.Trim() "empty stdin must fail open silently (empty stdout), got: $o"
    }

    Test-Case 'L-1 review round: json_load PRESENT flag requires real key position (no false present on malformed input)' {
        # Review-round unit test (security-auditor LOW), rewritten for the jq-only
        # lib.sh (ADR-008 D1): the old awk scanner matched a VALUE string followed by
        # a colon as a key on malformed input (fail-closed false-positive); jq is a
        # strict parser, so malformed input makes json_load return 1 (fail open), and
        # a present-but-empty key is distinguished from an absent one via
        # JSON_<key>_PRESENT (the L-1 contract the parsing hooks rely on). Direct
        # lib.sh function test via a probe script.
        $probe = Join-Path $tmp2 'l1r-haskey-probe.sh'
        @'
#!/usr/bin/env bash
set -u
. "$1"
printf '%s' '{"a":"config_name" : "x"}' | { json_load . config_name; echo "malformed-value-colon=$?"; }
printf '%s' '{"config_name":""}' | { json_load . config_name; echo "present-empty=$? value=[$JSON_config_name] present=$JSON_config_name_PRESENT"; }
printf '%s' '{"a":{"config_name":1}}' | { json_load . config_name; echo "nested-only=$? present=$JSON_config_name_PRESENT"; }
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((Join-Path $stackRoot 'stack/hooks/lib.sh')) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "probe exit. output: $o"
        Assert-True ($o -match 'malformed-value-colon=[1-9]') "malformed input must make json_load return non-zero (fail open), got: $o"
        Assert-True ($o -match 'present-empty=0 value=\[\] present=1') "a present empty-string key must count as present with an empty value (L-1 pin), got: $o"
        Assert-True ($o -match 'nested-only=0 present=0') "a nested-only key must not count as present at the requested scope (pin), got: $o"
    }

    Test-Case 'L-2 residual pins: escaped keys, duplicate keys, non-string values on guard-shell' {
        # Pins the parser-behavior contract so a change that alters these behaviors
        # goes red deliberately instead of silently. Since ADR-008 D1 the only parser
        # is jq (strict: decoded keys, last-wins duplicates), so the old awk-path
        # residuals (b: escaped key names invisible to the scanner needle search;
        # c: first-wins duplicates masking a malignant second) are DELETED with the
        # fallback — a jq-less runtime fails open before parsing at all (ADR-008 D2).
        # The pins below are the jq-path behaviors, measured on Debian 12 (jq 1.6,
        # 2026-12-22) and on this host (jq 1.8.2):
        #  - an escaped key name (comm\u0061nd) decodes to command -> the force push
        #    denies (on the live wire Vibe's parsed tool_input decodes ASCII key
        #    escapes before the hook sees them anyway — wire protocol);
        #  - duplicate keys are last-wins -> the malignant second occurrence denies
        #    (reachability: tool_input is a parsed object, so duplicates cannot reach
        #    a hook on the live wire — documented contract, human decision 2026-12-22);
        #  - a non-string command value is not a command (json_load maps non-strings
        #    to "") — unconditional pin.
        $proj = Join-Path $tmp2 'l2-residual-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"comm\u0061nd":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "the escaped key decodes to command — the force push must deny, got: $o"
        $o = '{"tool_input":{"command":"git status","command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "duplicate keys are last-wins — the malignant second occurrence must deny, got: $o"
        $o = '{"tool_input":{"command":42}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a non-string command value must not be treated as a command (pin), got: $o"
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
