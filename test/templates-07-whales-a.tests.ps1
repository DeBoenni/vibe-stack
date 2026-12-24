# Group file split from templates.tests.ps1 (round-2 plan phase 2, process-per-group
# parallelism). Test blocks are verbatim; the framework and shared helpers live in
# test/helpers.ps1 (dot-sourced by the runner before this file). Tests in this file:
#   #55, #56

$tmp2 = New-TestWorkspace

try {
    Test-Case 'DENY_PUSH_SAMPLES default follows DEFAULT_BRANCH — rendered guard suite passes with master' {
        $mproj = Join-Path $tmp2 'master-branch'
        New-Item -ItemType Directory -Path $mproj -Force | Out-Null
        $vals = Join-Path $tmp2 'master-values.json'
        @{ DEFAULT_BRANCH = 'master' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-ProjectRoot', $mproj, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $gt = Get-Content -LiteralPath (Join-Path $mproj 'test/vibe-config.tests.sh') -Raw
        Assert-True ($gt -match 'git push origin master') 'deny_push sample must use the default branch (master)'
        Assert-False ($gt -match 'git push origin main') 'no stale main sample may remain'
        & git -C $mproj init -q .
        Push-Location $mproj
        try {
            $suite = Invoke-BashArgs @((Join-Path $mproj 'test/vibe-config.tests.sh')) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "rendered guard suite must pass with DEFAULT_BRANCH=master. output: $suite"
        } finally { Pop-Location }
    }

    Test-Case 'L-7: an empty DENY_SHELL_SAMPLES render fails the rendered guard suite (non-zero exit, output names the empty-list guard)' {
        # Regression test for audit finding L-7 (pre-fix: the sample assertions compare
        # count-vs-count, so an empty rendered sample list passed vacuously 0==0 —
        # measured: render with DENY_SHELL_SAMPLES="" and the rendered suite exits 0 with
        # 'PASS guard-shell denies every DENY_SHELL_SAMPLES command'); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: a
        # '<list> renders at least one sample' guard (mirroring the existing
        # deny_shell_raw_samples guard) is asserted before every count-vs-count sample
        # assertion. Full render with the list emptied, then run the rendered suite.
        $proj = Join-Path $tmp2 'l7-empty-deny-shell'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l7-empty-deny-shell-values.json'
        @{ DENY_SHELL_SAMPLES = '' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $suitePath = Join-Path $proj 'test/vibe-config.tests.sh'
        Assert-FileExists $suitePath
        & git -C $proj init -q .
        Push-Location $proj
        try {
            $run = Invoke-BashArgs @($suitePath) 2>&1 | Out-String
            $code = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-True ($code -ne 0) "the rendered suite must fail on an empty DENY_SHELL_SAMPLES (pre-fix: vacuous pass, exit 0). output: $run"
        Assert-True ($run -match 'deny_shell') "suite output must name the empty deny_shell list guard. output: $run"
        Assert-True ($run -match 'renders at least one sample') "suite output must name the empty-list guard. output: $run"
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
