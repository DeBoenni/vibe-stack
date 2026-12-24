# Tests for the test runner itself (test/run-tests.ps1). Each test copies the REAL
# runner into a GUID temp dir together with synthetic fixture *.tests.ps1 files and
# runs it as a nested pwsh process, so the full suite never re-runs inside itself.
# Fixtures stay synthetic — no real project data.

function New-RunnerFixture {
    # <Files: hashtable fileName -> content> -> fixture dir path (caller removes it)
    param([hashtable]$Files)
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-runner-test-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $dir | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'run-tests.ps1') -Destination $dir
    foreach ($name in $Files.Keys) {
        Set-Content -LiteralPath (Join-Path $dir $name) -Value $Files[$name] -NoNewline
    }
    return $dir
}

function Invoke-RunnerFixture {
    # <Dir> [-Arguments @('-Timing')] -> @{ Output; ExitCode } (Output CRLF-normalized to LF)
    param([string]$Dir, [string[]]$Arguments = @())
    $runner = Join-Path $Dir 'run-tests.ps1'
    $out = & pwsh -NoProfile -File $runner @Arguments 2>&1 | Out-String
    $code = $LASTEXITCODE
    return @{ Output = ($out -replace "`r`n", "`n"); ExitCode = $code }
}

Test-Case 'runner: default run prints file headers, PASS lines and summary, exit 0' {
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = @'
Test-Case 'fixture alpha' { Assert-True $true 'x' }
'@
        'b.tests.ps1' = @'
Test-Case 'fixture beta' { Assert-True $true 'x' }
'@
    }
    try {
        $r = Invoke-RunnerFixture $dir
        Assert-Equal 0 $r.ExitCode 'exit code'
        Assert-True ($r.Output -match '(?m)^== a\.tests\.ps1 ==$') 'file header a missing'
        Assert-True ($r.Output -match '(?m)^== b\.tests\.ps1 ==$') 'file header b missing'
        Assert-True ($r.Output -match '(?m)^PASS  fixture alpha$') 'PASS alpha missing'
        Assert-True ($r.Output -match '(?m)^PASS  fixture beta$') 'PASS beta missing'
        Assert-True ($r.Output -match '(?m)^passed: 2  failed: 0$') 'summary line missing'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: default output is byte-stable (golden) and mentions no timing' {
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = @'
Test-Case 'fixture alpha' { Assert-True $true 'x' }
'@
        'b.tests.ps1' = @'
Test-Case 'fixture beta' { Assert-True $true 'x' }
'@
    }
    try {
        $r = Invoke-RunnerFixture $dir
        Assert-Equal 0 $r.ExitCode 'exit code'
        $expected = "== a.tests.ps1 ==`nPASS  fixture alpha`n== b.tests.ps1 ==`nPASS  fixture beta`n`npassed: 2  failed: 0"
        Assert-Equal $expected $r.Output.TrimEnd() 'default output changed (hook transcripts depend on it)'
        Assert-False ($r.Output -match 'timing') 'default output must not mention timing'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: -Timing prints a slowest-first summary with per-test durations, exit 0' {
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = @'
Test-Case 'fixture fast' { Assert-True $true 'x' }
Test-Case 'fixture slow' { Start-Sleep -Milliseconds 400; Assert-True $true 'x' }
'@
    }
    try {
        $r = Invoke-RunnerFixture $dir @('-Timing')
        Assert-Equal 0 $r.ExitCode 'exit code'
        Assert-True ($r.Output -match '(?m)^-- timing') 'timing header missing'
        $idx = $r.Output.IndexOf('-- timing')
        $section = $r.Output.Substring($idx)
        $slow = $section.IndexOf('fixture slow')
        $fast = $section.IndexOf('fixture fast')
        Assert-True ($slow -ge 0 -and $fast -ge 0) 'both fixture tests appear in the timing section'
        Assert-True ($slow -lt $fast) 'timing summary must list the slowest test first'
        $m = [regex]::Match($section, '(?m)^\s+(\d+\.\d)s  fixture slow$')
        Assert-True $m.Success 'slow test line with a duration is missing'
        $secs = [double]::Parse($m.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
        Assert-True ($secs -ge 0.3) "slow test duration implausible: $secs s"
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: -Timing summary is truncated to the top 10 slowest tests' {
    $content = (1..12 | ForEach-Object { "Test-Case 'fixture t$_' { Assert-True `$true 'x' }" }) -join "`n"
    $dir = New-RunnerFixture @{ 'a.tests.ps1' = $content }
    try {
        $r = Invoke-RunnerFixture $dir @('-Timing')
        Assert-Equal 0 $r.ExitCode 'exit code'
        Assert-True ($r.Output -match '(?m)^passed: 12  failed: 0$') 'summary line missing'
        $timingLines = [regex]::Matches($r.Output, '(?m)^\s+\d+\.\ds  ').Count
        Assert-Equal 10 $timingLines 'timing summary must list exactly the top 10 slowest tests'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: -Timing with a failing fixture reports the failure, prints timing, exits 1' {
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = @'
Test-Case 'fixture good' { Assert-True $true 'x' }
Test-Case 'fixture bad' { throw 'boom' }
'@
    }
    try {
        $r = Invoke-RunnerFixture $dir @('-Timing')
        Assert-Equal 1 $r.ExitCode 'exit code must be 1 on failure'
        Assert-True ($r.Output -match '(?m)^FAIL  fixture bad :: boom$') 'FAIL line missing'
        Assert-True ($r.Output -match '(?m)^passed: 1  failed: 1$') 'summary line missing'
        Assert-True ($r.Output -match '(?m)^  - fixture bad :: boom$') 'failure list line missing'
        Assert-True ($r.Output -match '(?m)^-- timing') 'timing section missing on a failure run'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}
