# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'
$reducedMapGit = Join-Path $tmp2 'reduced-map-git.json'
$reducedMapFileWrite = Join-Path $tmp2 'reduced-map-filewrite.json'

try {
    Test-Case 'multi-line FORBIDDEN_COMMAND_RULES render an enforcing shell hook; trailing-slash READONLY_DIR_LIST renders an enforcing file-write hook' {
        # Plan Phase 3 Task 3.1 moved the trailing-slash list check from the shell
        # hook to the file-write hook; the option E stage (Phase 4) temporarily
        # re-added READONLY_DIR_LIST consumption to the shell hook and was removed
        # again (ADR-014) — the shell guard consumes FORBIDDEN_COMMAND_RULES only.
        # The same values file feeds both renders; the engine ignores values keys
        # a template does not consume.
        $mproj = Join-Path $tmp2 'multiline'
        New-Item -ItemType Directory -Path $mproj -Force | Out-Null
        $vals = Join-Path $tmp2 'ml-values.json'
        @{
            FORBIDDEN_COMMAND_RULES = "\<sudo[[:space:]]+`tno sudo here`n\<shutdown[[:space:]]+`tno shutdown here"
            READONLY_DIR_LIST = 'docs/adr/'
        } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $mproj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render with multi-line rules must pass the engine's bash -n guard. output: $out"
        $hook = Join-Path $mproj '.vibe/hooks/Guard-Shell-Command.sh'
        $null = Invoke-BashArgs @('-n', $hook) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE 'rendered hook must pass bash -n'
        foreach ($cmd in @('sudo apt update', 'shutdown now')) {
            $o = ('{"tool_input":{"command":"' + $cmd + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        # Trailing-slash READONLY_DIR_LIST retargeted at the file-write hook (the
        # shell guard no longer consumes the placeholder): the same values file
        # renders Guard-File-Write, and a write into the trailing-slash dir denies.
        $fwproj = Join-Path $tmp2 'ml-filewrite'
        New-Item -ItemType Directory -Path $fwproj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $fwproj, '-Map', $reducedMapFileWrite, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "file-write render with trailing-slash READONLY_DIR_LIST must pass. output: $out"
        $fwHook = Join-Path $fwproj '.vibe/hooks/Guard-File-Write.sh'
        Assert-FileExists $fwHook
        $null = Invoke-BashArgs @('-n', $fwHook) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE 'rendered file-write hook must pass bash -n'
        Push-Location $fwproj
        try {
            $o = '{"tool_input":{"file_path":"docs/adr/probe.md"}}' | & $script:Bash (ConvertTo-BashPath $fwHook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "a write into the trailing-slash protected dir must deny, got: $o"
            $o = '{"tool_input":{"file_path":"docs/other/probe.md"}}' | & $script:Bash (ConvertTo-BashPath $fwHook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "a write outside the protected dir must allow, got: $o"
        } finally { Pop-Location }
    }

    Test-Case 'L-3: the guard-shell rules loop skips a TAB-less rule line instead of breaking (later rules still fire)' {
        # L-3, runtime half (pre-fix: the rules loop breaks on the first matching line even
        # when its reason is empty, so a TAB-less line that matches masks every later rule
        # behind an empty deny that emits nothing);
        # see docs/analyses/bash-project-surface-audit.md. The fix under test: a line
        # without a TAB is skipped, not treated as a match with an empty reason. The test
        # hand-edits the RENDERED hook in the temp project (never the template): a TAB-less
        # .* line plus a later well-formed 'git status<TAB>later rule fires' line are
        # inserted immediately before the heredoc delimiter line that is exactly EOF.
        $proj = Join-Path $tmp2 'l3-loop'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $raw = [System.IO.File]::ReadAllText($hook)
        $eofLines = [regex]::Matches($raw, '(?m)^EOF\r?$')
        Assert-Equal 1 $eofLines.Count 'exactly one heredoc delimiter line (exactly EOF) must exist in the rendered hook'
        $insert = '.*' + "`n" + ('git status' + "`t" + 'later rule fires') + "`n" + 'EOF'
        $edited = [regex]::Replace($raw, '(?m)^EOF\r?$', $insert)
        Assert-True ($edited.Contains('later rule fires')) 'the hand-edit must have inserted the two rule lines before the EOF delimiter'
        [System.IO.File]::WriteAllText($hook, $edited, [System.Text.UTF8Encoding]::new($false))
        $o = '{"tool_input":{"command":"git status"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "the TAB-less .* line must be skipped instead of breaking the loop — the later rule must fire, got: $o"
        Assert-True ($o -match 'later rule fires') "the deny reason must come from the later well-formed rule, got: $o"
    }

    Test-Case 'FORBIDDEN_PATTERN_LIST accepts comma-separated patterns and denies a staged match' {
        $rproj = Join-Path $tmp2 'patterns'
        New-Item -ItemType Directory -Path $rproj -Force | Out-Null
        $vals = Join-Path $tmp2 'patterns-values.json'
        @{ FORBIDDEN_PATTERN_LIST = '^out/, \.pdf$, \.xlsx?$'; FIXTURE_DIR_LIST = 'test/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $rproj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $rproj '.vibe/hooks/Guard-Git-Commit.sh'
        $null = Invoke-BashArgs @('-n', $hook) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE 'rendered hook must pass bash -n with a comma-separated pattern list'
        & git -C $rproj init -q .
        & git -C $rproj config user.email t@e.c
        & git -C $rproj config user.name t
        Set-Content -LiteralPath (Join-Path $rproj 'x.pdf') -Value 'x' -NoNewline
        & git -C $rproj add -- x.pdf
        Push-Location $rproj
        try {
            $o = ('{"tool_input":{"command":"git commit -m x"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "comma-separated .pdf$ pattern must deny staged x.pdf, got: $o"
        } finally { Pop-Location }
    }

    Test-Case 'rendered guard-shell denies M-1 force-push bypasses (quote concatenation, git global options)' {
        # M-1 deny-matrix bypass class: pre-fix, the force-push rule matched the literal
        # command string, so bash quote concatenation (--''force / --""force, which bash
        # joins into --force) and git global options (-C / --git-dir / -c before push)
        # hid the force push from it.
        $proj = Join-Path $tmp2 'm1-shell-bypass'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        # single-quoted pwsh strings keep "" literal; the double-quoted one keeps '' literal
        $denyCmds = @(
            "git push --''force origin main",
            'git push --""force origin main',
            'git -C sub push --force origin main',
            'git --git-dir=x push --force origin main',
            'git -c x=y push --force origin main',
            'git -P push --force origin main',
            'git -p push --force origin main',
            'git --no-optional-locks push --force origin main',
            'git --no-lazy-fetch push --force origin main',
            'git --no-advice push --force origin main'
        )
        foreach ($cmd in $denyCmds) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        # allow controls; 'git -C push --force status' pins the mandatory-argument
        # design: git consumes 'push' as the -C argument, so no push executes and the
        # pattern must not read it as one (ERE-backtracking false-positive guard)
        foreach ($cmd in @('git status', 'git push origin feature-x', 'git -C sub status', 'git -C push --force status')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'rendered guard-git-commit denies M-1 push-to-default-branch bypasses (git global options)' {
        # M-1: pre-fix, the push rule anchored on 'git push', so git global options
        # (-C / --git-dir / -c) between git and push hid a push to the default branch
        # (main) from it.
        $proj = Join-Path $tmp2 'm1-git-bypass'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        foreach ($cmd in @('git -C sub push origin main', 'git --git-dir=x push origin main', 'git -c x=y push origin main', 'git -P push origin main', 'git -p push origin main', 'git --no-optional-locks push origin main', 'git --no-lazy-fetch push origin main', 'git --no-advice push origin main')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        # allow controls; the 'git -C push ...' pair pins the mandatory-argument
        # design: git consumes 'push' as the -C argument (no push executes), so the
        # pattern must not read it as the subcommand (backtracking false-positive guard)
        foreach ($cmd in @('git push origin feature-x', 'git -C sub push origin feature-x', 'git -C sub status', 'git -C push status', 'git -C push origin main')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'rendered guard-git-commit denies a staged non-ASCII forbidden file (M-2 quotePath bypass)' {
        # M-2: git diff --cached --name-only quotePath-mangles a non-ASCII name into
        # "d\303\241ta.log" -- the surrounding quotes defeat the $ anchors, so the always-on
        # \.log$ pattern never sees the raw name. The hook lists staged files
        # NUL-separated (-z) so the patterns match the real path. core.quotePath is pinned
        # to its default true so the fixture is deterministic. Control: the same name with
        # a non-forbidden extension must stay allowed (over-denial guard).
        $proj = Join-Path $tmp2 'm2-quotepath'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        & git -C $proj init -q .
        & git -C $proj config user.email t@e.c
        & git -C $proj config user.name t
        & git -C $proj config core.quotePath true
        # construct the non-ASCII name from a char code to keep this file pure ASCII
        $forbiddenName = 'd' + [char]0xE1 + 'ta.log'
        $allowedName = 'd' + [char]0xE1 + 'ta.txt'
        Set-Content -LiteralPath (Join-Path $proj $forbiddenName) -Value 'x' -NoNewline
        & git -C $proj add -- $forbiddenName
        Push-Location $proj
        try {
            $o = ('{"tool_input":{"command":"git commit -m test"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "staged non-ASCII .log file must be denied (quotePath must not hide it), got: $o"
        } finally { Pop-Location }
        & git -C $proj rm --cached -q -- $forbiddenName
        Remove-Item -LiteralPath (Join-Path $proj $forbiddenName) -Force
        Set-Content -LiteralPath (Join-Path $proj $allowedName) -Value 'x' -NoNewline
        & git -C $proj add -- $allowedName
        Push-Location $proj
        try {
            $o = ('{"tool_input":{"command":"git commit -m test"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "non-forbidden staged file must stay allowed (over-denial guard), got: $o"
        } finally { Pop-Location }
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
