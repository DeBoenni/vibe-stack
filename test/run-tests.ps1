#Requires -Version 7.0
# test/run-tests.ps1 — dependency-free test runner for vibe-stack (plain pwsh, no Pester).
# Dot-sources every test/*.tests.ps1 next to this file; each registers Test-Case blocks.
# Usage: pwsh -NoProfile -File test/run-tests.ps1     exit 0 = all pass, exit 1 = failures.
$ErrorActionPreference = 'Stop'

$script:repoRoot = Split-Path -Parent $PSScriptRoot
$script:pass = 0
$script:fail = 0
$script:failures = [System.Collections.Generic.List[string]]::new()

function Test-Case([string]$Name, [scriptblock]$Body) {
    try {
        & $Body
        $script:pass++
        Write-Host "PASS  $Name"
    } catch {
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
    exit 1
}
exit 0
