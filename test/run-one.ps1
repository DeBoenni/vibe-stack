#Requires -Version 7.0
# test/run-one.ps1 — runs ONE test group file in its own process (parallel mode).
# Usage: pwsh -NoProfile -File test/run-one.ps1 <groupFileName> [-Timing] -MetaFile <path>
#
# stdout carries only the human test output (PASS/FAIL lines from Test-Case) — the
# parent prints it verbatim, so it stays byte-faithful. Machine data (per-test
# timings, pass/fail counts, failure records) goes to the -MetaFile as JSON lines
# (UTF-8), so it can never collide with human output or leaked stderr.
# Exit 0 = all tests in this group passed; 1 = any failure. A group file that
# fails to load (parse error, top-level throw, missing helpers) terminates via
# $ErrorActionPreference='Stop' with exit 1 and NO meta file — the parent treats
# a missing result record as a failed group, never as a silent pass.
param(
    [Parameter(Position = 0, Mandatory = $true)][string]$GroupFile,
    [switch]$Timing,
    [Parameter(Mandatory = $true)][string]$MetaFile
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'helpers.ps1')
$script:TimingEnabled = $Timing.IsPresent

. (Join-Path $PSScriptRoot $GroupFile)

$meta = [System.Collections.Generic.List[string]]::new()
if ($script:TimingEnabled) {
    foreach ($t in $script:timings) {
        $meta.Add((@{ t = 'timing'; s = [math]::Round($t.Seconds, 3); n = $t.Name } | ConvertTo-Json -Compress))
    }
}
$meta.Add((@{ t = 'result'; pass = $script:pass; fail = $script:fail; failures = $script:failures.ToArray() } | ConvertTo-Json -Compress))
[System.IO.File]::WriteAllLines($MetaFile, $meta, [System.Text.UTF8Encoding]::new($false))

if ($script:fail -gt 0) { exit 1 }
exit 0
