#Requires -Version 7.0
# test/run-tests.ps1 — dependency-free test runner for vibe-stack (plain pwsh, no Pester).
# Parallel by default: one pwsh process per test/*.tests.ps1 group file (throttle
# fixed at 4, round-2 plan decision 2), results printed in fixed file order.
# -Serial dot-sources every file in this process exactly like the pre-parallel
# runner (flake replay). -Timing adds a per-test stopwatch + top-10 summary.
# Usage: pwsh -NoProfile -File test/run-tests.ps1 [-Timing] [-Serial]
# exit 0 = all pass, exit 1 = failures.
#
# Parallel-mode contract (round-2 plan phase 2, interrogator-probed):
# - children are real pwsh processes with stdout/stderr redirected to FILES
#   (never pipe+copy: an orphaned bash grandchild holds a pipe open and stalls
#   the parent — proven); machine data travels in a per-group meta FILE as JSON
#   lines, never on stdout/stderr, so it cannot collide with human output.
# - a group whose process exits without a result record (crash, parse error,
#   missing framework) counts as a FAILED group — never a silent pass.
# - printed output is byte-identical to -Serial on the same tree: child stdout
#   bytes pass through verbatim and the parent writes headers/summary as the
#   same UTF-8 + [Environment]::NewLine bytes Write-Host produces.
param([switch]$Timing, [switch]$Serial)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'helpers.ps1')
$script:TimingEnabled = $Timing.IsPresent

$files = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.tests.ps1' | Sort-Object Name)

if ($Serial) {
    foreach ($f in $files) {
        Write-Host "== $($f.Name) =="
        . $f.FullName
    }
    Write-Host ''
    Write-Host "passed: $($script:pass)  failed: $($script:fail)"
    if ($script:fail -gt 0) {
        $script:failures | ForEach-Object { Write-Host "  - $_" }
    }
    if ($script:TimingEnabled) {
        Write-Host ''
        Write-Host "-- timing (top 10 slowest of $($script:timings.Count) tests) --"
        $script:timings | Sort-Object Seconds -Descending | Select-Object -First 10 | ForEach-Object {
            $secs = $_.Seconds.ToString('F1', [Globalization.CultureInfo]::InvariantCulture)
            Write-Host ('{0,8}s  {1}' -f $secs, $_.Name)
        }
    }
    if ($script:fail -gt 0) { exit 1 }
    exit 0
}

# ---- parallel mode -------------------------------------------------------------
$throttle = 4          # fixed (plan decision 2): avoids AV thrash on Windows
$timeoutSeconds = 900  # per-group ceiling; a hung group fails loudly instead of blocking forever
$runDir = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-parallel-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $runDir | Out-Null

$queue = [System.Collections.Generic.Queue[object]]::new()
foreach ($f in $files) { $queue.Enqueue($f) }
$running = [System.Collections.Generic.List[object]]::new()
$results = @{}

foreach ($f in $files) { $results[$f.Name] = $null }

while ($queue.Count -gt 0 -or $running.Count -gt 0) {
    while ($queue.Count -gt 0 -and $running.Count -lt $throttle) {
        $f = $queue.Dequeue()
        $outPath = Join-Path $runDir ($f.Name + '.out')
        $errPath = Join-Path $runDir ($f.Name + '.err')
        $metaPath = Join-Path $runDir ($f.Name + '.meta')
        $argList = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'run-one.ps1'), $f.Name, '-MetaFile', $metaPath)
        if ($script:TimingEnabled) { $argList += '-Timing' }
        $argString = ($argList | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
        $proc = Start-Process -FilePath 'pwsh' -ArgumentList $argString `
            -RedirectStandardOutput $outPath -RedirectStandardError $errPath `
            -WindowStyle Hidden -PassThru
        $running.Add(@{ File = $f; Proc = $proc; Out = $outPath; Err = $errPath; Meta = $metaPath; Start = [DateTime]::UtcNow; TimedOut = $false })
    }
    Start-Sleep -Milliseconds 100
    for ($i = $running.Count - 1; $i -ge 0; $i--) {
        $r = $running[$i]
        $done = $r.Proc.HasExited
        if (-not $done -and (([DateTime]::UtcNow - $r.Start).TotalSeconds -gt $timeoutSeconds)) {
            try { $r.Proc.Kill() } catch { }
            $r.TimedOut = $true
            $done = $true
        }
        if ($done) {
            $r.Proc.WaitForExit()
            $r.ExitCode = $r.Proc.ExitCode
            $results[$r.File.Name] = $r
            $running.RemoveAt($i)
        }
    }
}

# ---- print results in fixed file order, byte-faithful to -Serial -----------------
$stdout = [Console]::OpenStandardOutput()
$stderr = [Console]::OpenStandardError()
$utf8 = [System.Text.UTF8Encoding]::new($false)
$nl = [Environment]::NewLine
function Write-Line([string]$text) {
    $bytes = $utf8.GetBytes($text + $nl)
    $stdout.Write($bytes, 0, $bytes.Length)
}

$totalPass = 0
$totalFail = 0
$allFailures = [System.Collections.Generic.List[string]]::new()
$allTimings = [System.Collections.Generic.List[object]]::new()

foreach ($f in $files) {
    Write-Line ("== $($f.Name) ==")
    $r = $results[$f.Name]
    if ($null -eq $r) {
        $totalFail++
        $allFailures.Add("$($f.Name): group did not run")
        continue
    }
    if (Test-Path -LiteralPath $r.Out) {
        $bytes = [System.IO.File]::ReadAllBytes($r.Out)
        $stdout.Write($bytes, 0, $bytes.Length)
    }
    if (Test-Path -LiteralPath $r.Err) {
        $errBytes = [System.IO.File]::ReadAllBytes($r.Err)
        $stderr.Write($errBytes, 0, $errBytes.Length)
    }
    $resultRecord = $null
    if (Test-Path -LiteralPath $r.Meta) {
        foreach ($line in ((Get-Content -LiteralPath $r.Meta -Raw) -split "`r?`n")) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $rec = $line | ConvertFrom-Json
            if ($rec.t -eq 'result') { $resultRecord = $rec }
            elseif ($rec.t -eq 'timing' -and $script:TimingEnabled) {
                $allTimings.Add([pscustomobject]@{ Name = [string]$rec.n; Seconds = [double]$rec.s })
            }
        }
    }
    if ($null -eq $resultRecord) {
        # crash / parse error / missing framework: never read as a pass
        $totalFail++
        $allFailures.Add("$($f.Name): runner produced no result record (exit code $($r.ExitCode))")
    } else {
        $totalPass += [int]$resultRecord.pass
        $totalFail += [int]$resultRecord.fail
        foreach ($fl in @($resultRecord.failures)) { $allFailures.Add([string]$fl) }
    }
    if ($r.TimedOut) {
        $totalFail++
        $allFailures.Add("$($f.Name): exceeded the ${timeoutSeconds}s per-group timeout")
    }
}

Write-Line ''
Write-Line "passed: $totalPass  failed: $totalFail"
if ($totalFail -gt 0) {
    foreach ($fl in $allFailures) { Write-Line "  - $fl" }
}
if ($script:TimingEnabled) {
    Write-Line ''
    Write-Line "-- timing (top 10 slowest of $($allTimings.Count) tests) --"
    $allTimings | Sort-Object Seconds -Descending | Select-Object -First 10 | ForEach-Object {
        $secs = $_.Seconds.ToString('F1', [Globalization.CultureInfo]::InvariantCulture)
        Write-Line ('{0,8}s  {1}' -f $secs, $_.Name)
    }
}

Remove-Item -LiteralPath $runDir -Recurse -Force -ErrorAction SilentlyContinue
if ($totalFail -gt 0) { exit 1 }
exit 0
