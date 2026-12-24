# Tests for the test runner itself (test/run-tests.ps1, test/run-one.ps1). Each test
# copies the REAL runner files into a GUID temp dir together with synthetic fixture
# *.tests.ps1 files and runs them as nested pwsh processes, so the full suite never
# re-runs inside itself. Fixtures stay synthetic — no real project data.

function New-RunnerFixture {
    param([hashtable]$Files)
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-runner-test-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $dir | Out-Null
    # the runner needs its framework (helpers.ps1) and its per-group child (run-one.ps1)
    foreach ($f in @('run-tests.ps1', 'helpers.ps1', 'run-one.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $dir
    }
    foreach ($name in $Files.Keys) {
        Set-Content -LiteralPath (Join-Path $dir $name) -Value $Files[$name] -NoNewline
    }
    return $dir
}

function Invoke-RunnerFixture {
    param([string]$Dir, [string[]]$Arguments = @())
    $runner = Join-Path $Dir 'run-tests.ps1'
    $out = & pwsh -NoProfile -File $runner @Arguments 2>&1 | Out-String
    $code = $LASTEXITCODE
    return @{ Output = ($out -replace "`r`n", "`n"); ExitCode = $code }
}

function Invoke-RunnerFixtureBytes {
    # Byte-exact capture via file redirection (pipeline capture decodes with the
    # capturing process's legacy codepage and would mojibake non-ASCII output).
    param([string]$Dir, [string[]]$Arguments = @())
    $runner = Join-Path $Dir 'run-tests.ps1'
    $outFile = Join-Path $Dir 'capture.out'
    $errFile = Join-Path $Dir 'capture.err'
    $argString = ((@('-NoProfile', '-File', $runner) + $Arguments) | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
    $proc = Start-Process -FilePath 'pwsh' -ArgumentList $argString `
        -RedirectStandardOutput $outFile -RedirectStandardError $errFile -WindowStyle Hidden -PassThru
    $proc.WaitForExit()
    $bytes = [System.IO.File]::ReadAllBytes($outFile)
    return @{
        Bytes = $bytes
        Text = [System.Text.Encoding]::UTF8.GetString($bytes)
        ExitCode = $proc.ExitCode
    }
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

Test-Case 'runner: parallel default output is byte-identical to -Serial (non-ASCII and multi-line failures included)' {
    # Interrogator-probed invariant (round-2 plan phase 2): machine data travels in
    # meta files, child stdout passes through as raw bytes, so the printed output
    # must not differ between modes — including UTF-8 names and multi-line messages.
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = @'
Test-Case 'fixture dáta ✓' { Assert-True $true 'x' }
Test-Case 'fixture multi' { throw "line1`nline2" }
'@
        'b.tests.ps1' = @'
Test-Case 'fixture beta' { Assert-True $true 'x' }
'@
    }
    try {
        $par = Invoke-RunnerFixtureBytes $dir
        $ser = Invoke-RunnerFixtureBytes $dir @('-Serial')
        Assert-Equal 1 $par.ExitCode 'parallel exit code on failure'
        Assert-Equal 1 $ser.ExitCode 'serial exit code on failure'
        Assert-True ($par.Bytes.Length -gt 0) 'parallel produced no output'
        $parB64 = [Convert]::ToBase64String($par.Bytes)
        $serB64 = [Convert]::ToBase64String($ser.Bytes)
        Assert-Equal $serB64 $parB64 'parallel and serial output bytes differ'
        Assert-True ($par.Text -match 'dáta ✓') 'non-ASCII test name did not round-trip as UTF-8'
        Assert-True ($par.Text -match 'line1\r?\nline2') 'multi-line failure message lost its embedded newline'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: a group file that crashes at top level fails the run loudly, never silently' {
    # Interrogator finding: a child that exits without a result record must count as
    # a failed group — a missing framework must never read as a green run.
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = "throw 'fixture crash'`n"
        'b.tests.ps1' = "Test-Case 'fixture ok' { Assert-True `$true 'x' }`n"
    }
    try {
        $r = Invoke-RunnerFixture $dir
        Assert-Equal 1 $r.ExitCode 'exit code must be 1 when a group crashes'
        Assert-True ($r.Output -match 'no result record') 'crash must be reported as a failed group'
        Assert-True ($r.Output -match '(?m)^passed: 1  failed: 1$') 'crash must count as one failure, not drop the group silently'
        Assert-True ($r.Output -match '(?m)^PASS  fixture ok$') 'the healthy group must still run and pass'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: parallel results print in fixed file order regardless of completion order' {
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = "Test-Case 'fixture slow-a' { Start-Sleep -Seconds 2; Assert-True `$true 'x' }`n"
        'b.tests.ps1' = "Test-Case 'fixture fast-b' { Assert-True `$true 'x' }`n"
    }
    try {
        $r = Invoke-RunnerFixture $dir
        Assert-Equal 0 $r.ExitCode 'exit code'
        $ia = $r.Output.IndexOf('== a.tests.ps1 ==')
        $ib = $r.Output.IndexOf('== b.tests.ps1 ==')
        Assert-True ($ia -ge 0 -and $ib -ge 0) 'both headers missing'
        Assert-True ($ia -lt $ib) 'headers must print in fixed file order (a before b) even though b finishes first'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: default mode runs group files in parallel processes (throttle 4)' {
    # Red-first pin for the parallel default: against the pre-parallel runner the
    # default mode was serial and this fails. Four 2.5 s sleeping groups: serial
    # takes ~4x the wall of parallel; the relative assertion scales with machine load.
    $mk = { param($n) "Test-Case 'fixture sleep-$n' { Start-Sleep -Milliseconds 2500; Assert-True `$true 'x' }`n" }
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = & $mk 'a'
        'b.tests.ps1' = & $mk 'b'
        'c.tests.ps1' = & $mk 'c'
        'd.tests.ps1' = & $mk 'd'
    }
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $par = Invoke-RunnerFixture $dir
        $parMs = $sw.ElapsedMilliseconds
        Assert-Equal 0 $par.ExitCode 'parallel exit code'
        $sw.Restart()
        $ser = Invoke-RunnerFixture $dir @('-Serial')
        $serMs = $sw.ElapsedMilliseconds
        Assert-Equal 0 $ser.ExitCode 'serial exit code'
        Assert-True ($parMs * 2 -lt $serMs) "parallel ($parMs ms) must be at least 2x faster than serial ($serMs ms) on four sleeping groups"
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}

Test-Case 'runner: run-one.ps1 runs one group file and writes meta records with counts, failures and timings' {
    $dir = New-RunnerFixture @{
        'a.tests.ps1' = @'
Test-Case 'fixture good' { Assert-True $true 'x' }
Test-Case 'fixture bad' { throw 'boom' }
'@
    }
    try {
        $meta = Join-Path $dir 'one.meta'
        $out = (& pwsh -NoProfile -File (Join-Path $dir 'run-one.ps1') 'a.tests.ps1' -MetaFile $meta -Timing 2>&1 | Out-String) -replace "`r`n", "`n"
        $code = $LASTEXITCODE
        Assert-Equal 1 $code 'run-one exit code on failure'
        Assert-True ($out -match '(?m)^PASS  fixture good$') 'PASS line missing from run-one stdout'
        Assert-True ($out -match '(?m)^FAIL  fixture bad :: boom$') 'FAIL line missing from run-one stdout'
        Assert-True (Test-Path -LiteralPath $meta) 'meta file missing'
        $metaText = Get-Content -LiteralPath $meta -Raw
        Assert-True ($metaText -match '"t":"result"') 'result record missing from meta'
        Assert-True ($metaText -match '"pass":1') 'pass count wrong in meta'
        Assert-True ($metaText -match '"fail":1') 'fail count wrong in meta'
        Assert-True ($metaText -match 'fixture bad :: boom') 'failure record missing from meta'
        Assert-True ($metaText -match '"t":"timing"') 'timing records missing from meta'
    } finally { Remove-Item -Recurse -Force -LiteralPath $dir }
}
