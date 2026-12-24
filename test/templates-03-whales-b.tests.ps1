# Group file split from templates.tests.ps1 (round-2 plan phase 2, process-per-group
# parallelism). Test blocks are verbatim; the framework and shared helpers live in
# test/helpers.ps1 (dot-sourced by the runner before this file). Tests in this file:
#   #57, #58

$tmp2 = New-TestWorkspace

try {
    Test-Case 'L-7 pin: a default render (no -Values) passes the rendered guard suite (exit 0)' {
        # Pin (passes pre- and post-fix): the default sample lists are non-empty, so the
        # new empty-list guards must not fire and the rendered suite stays green. Also
        # adds a pure-defaults (no -Values) rendered-suite run. (The audit doc marks the
        # L-8 sub-claim 'default-branch render's guard suite never executed' as stale —
        # covered since 50603bb by the DEFAULT_BRANCH=master suite test; the gap closed
        # here is the no-Values default render.)
        $proj = Join-Path $tmp2 'l7-default'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $suitePath = Join-Path $proj 'test/vibe-config.tests.sh'
        Assert-FileExists $suitePath
        & git -C $proj init -q .
        Push-Location $proj
        try {
            $run = Invoke-BashArgs @($suitePath) 2>&1 | Out-String
            $code = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-Equal 0 $code "the default rendered suite must pass. output: $run"
    }

    Test-Case 'rendered guard suite: --structural runs part 1 only; the full run still exercises part 2 (phase 1 tiering)' {
        # Phase 1 tiering pin — plan: docs/plans/test-suite-performance/suite-parallelism/plan.md
        $proj = Join-Path $tmp2 'structural-mode'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $suitePath = Join-Path $proj 'test/vibe-config.tests.sh'
        Assert-FileExists $suitePath
        & git -C $proj init -q .
        Push-Location $proj
        try {
            $struct = Invoke-BashArgs @($suitePath, '--structural') 2>&1 | Out-String
            $scode = $LASTEXITCODE
            $full = Invoke-BashArgs @($suitePath) 2>&1 | Out-String
            $fcode = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-Equal 0 $scode "structural run must pass. output: $struct"
        Assert-True ($struct -match 'personas: every \.vibe/agents') 'part 1 marker missing from --structural'
        Assert-True ($struct -match 'passed: \d+  failed: 0') 'summary line missing from --structural'
        Assert-False ($struct -match 'guard-shell denies every DENY_SHELL_SAMPLES') 'part 2 must not run in --structural mode'
        Assert-Equal 0 $fcode "full run must pass. output: $full"
        Assert-True ($full -match 'guard-shell denies every DENY_SHELL_SAMPLES') 'part 2 marker missing from the full run'
        Assert-True ($full -match 'guard-git-commit-push denies pushes to the default branch') 'part 2 push marker missing from the full run'
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
