#Requires -Version 7.0
# test/regenerate-manifest.ps1 — rewrite stack/manifest.json from the files on disk.
# Keeps name/version/description (and migrations, if present) and refreshes the
# files[] list: every file under stack/ except manifest.json itself, with its
# sha256 and class "generic". Run after changing anything under stack/:
#   pwsh -NoProfile -File test/regenerate-manifest.ps1
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $repoRoot 'stack/manifest.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json

$files = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'stack') -Recurse -File |
    Where-Object { $_.Name -ne 'manifest.json' } |
    Sort-Object { $_.FullName } |
    ForEach-Object {
        $rel = 'stack/' + ($_.FullName.Substring((Resolve-Path (Join-Path $repoRoot 'stack')).Path.Length).TrimStart('\', '/') -replace '\\', '/')
        $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        [ordered]@{ path = $rel; sha256 = $hash; class = 'generic' }
    })

$out = [ordered]@{}
foreach ($p in $manifest.PSObject.Properties) {
    if ($p.Name -eq 'files') { continue }
    $out[$p.Name] = $p.Value
}
$out['files'] = $files

$json = $out | ConvertTo-Json -Depth 5
# keep the repo's CRLF line endings
$json = $json -replace "`r?`n", "`r`n"
[System.IO.File]::WriteAllText($manifestPath, $json + "`r`n", [System.Text.UTF8Encoding]::new($false))
Write-Host "regenerated $manifestPath with $($files.Count) files"
