#Requires -Version 7.0
# test/run-tests.ps1 — dependency-free test runner for vibe-stack (plain pwsh, no Pester).
# Dot-sources every test/*.tests.ps1 next to this file; each registers Test-Case blocks.
# Usage: pwsh -NoProfile -File test/run-tests.ps1 [-Timing]     exit 0 = all pass, exit 1 = failures.
# -Timing is opt-in: a per-test stopwatch plus a top-10 slowest summary at the end.
# Without -Timing the output is byte-identical to the pre-Timing runner, so
# hook-emitted transcripts (run-tests-after-test-engineer) stay stable.
param([switch]$Timing)
$ErrorActionPreference = 'Stop'

$script:repoRoot = Split-Path -Parent $PSScriptRoot
$script:pass = 0
$script:fail = 0
$script:failures = [System.Collections.Generic.List[string]]::new()
$script:TimingEnabled = $Timing.IsPresent
$script:timings = [System.Collections.Generic.List[object]]::new()

function Test-Case([string]$Name, [scriptblock]$Body) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        & $Body
        $sw.Stop()
        $script:pass++
        if ($script:TimingEnabled) {
            $script:timings.Add([pscustomobject]@{ Name = $Name; Seconds = $sw.Elapsed.TotalSeconds })
        }
        Write-Host "PASS  $Name"
    } catch {
        $sw.Stop()
        if ($script:TimingEnabled) {
            $script:timings.Add([pscustomobject]@{ Name = $Name; Seconds = $sw.Elapsed.TotalSeconds })
        }
        $script:fail++
        $script:failures.Add("$Name :: $($_.Exception.Message)")
        Write-Host "FAIL  $Name :: $($_.Exception.Message)"
    }
}
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Assert-False([bool]$Condition, [string]$Message) {
    if ($Condition) { throw $Message }
}
function Assert-Equal([object]$Expected, [object]$Actual, [string]$Message) {
    if ([string]$Expected -ne [string]$Actual) {
        throw "$Message (expected: '$Expected', actual: '$Actual')"
    }
}
function Assert-FileExists([string]$Path) {
    Assert-True (Test-Path -LiteralPath $Path) "expected file to exist: $Path"
}

Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.tests.ps1' | Sort-Object Name | ForEach-Object {
    Write-Host "== $($_.Name) =="
    . $_.FullName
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
if ($script:fail -gt 0) {
    exit 1
}
exit 0
