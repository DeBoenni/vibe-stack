#Requires -Version 7.0
# test/regenerate-manifest.ps1 — rewrite stack/manifest.json from the files on disk.
# Keeps name/version/description (and migrations, if present) and refreshes the
# files[] list: every file under stack/ except manifest.json itself, with its
# sha256 and class "generic". Run after changing anything under stack/:
#   pwsh -NoProfile -File test/regenerate-manifest.ps1
# Hashes are of the LF-normalized bytes (CRLF -> LF), so they match the git blob
# content and verify identically on any checkout EOL state (audit finding H-3).
$ErrorActionPreference = 'Stop'

function Get-LfNormalizedSha256([string]$Path) {
    # Latin-1 round-trip maps bytes 1:1 to chars, so the CRLF -> LF replace is
    # byte-exact. Keep in sync with the same helper in test/manifest.tests.ps1.
    # stack/ must stay text-only — the binary guard in the loop below enforces it.
    $latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')
    $text = $latin1.GetString([System.IO.File]::ReadAllBytes($Path))
    $normalized = $text -replace "`r`n", "`n"
    $stream = [System.IO.MemoryStream]::new($latin1.GetBytes($normalized))
    (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $repoRoot 'stack/manifest.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json

$files = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'stack') -Recurse -File |
    Where-Object { $_.Name -ne 'manifest.json' } |
    Sort-Object { $_.FullName } |
    ForEach-Object {
        $rel = 'stack/' + ($_.FullName.Substring((Resolve-Path (Join-Path $repoRoot 'stack')).Path.Length).TrimStart('\', '/') -replace '\\', '/')
        # LF-normalized hashing requires text files: refuse a binary that text=auto would
        # leave unconverted (NUL byte in the first 8000, git's detection rule) — ADR-004 D2.
        $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
        $window = [Math]::Min(8000, $bytes.Length)
        if ($window -gt 0 -and $bytes[0..($window - 1)] -contains 0) {
            throw "binary file under stack/: $rel — LF-normalized manifest hashing requires text files only (ADR-004 D2)"
        }
        $hash = Get-LfNormalizedSha256 $_.FullName
        [ordered]@{ path = $rel; sha256 = $hash; class = 'generic' }
    })

$out = [ordered]@{}
foreach ($p in $manifest.PSObject.Properties) {
    if ($p.Name -eq 'files') { continue }
    $out[$p.Name] = $p.Value
}
$out['files'] = $files

$json = $out | ConvertTo-Json -Depth 5
# stack/ is pinned to LF (.gitattributes), so the manifest is written with LF endings
$json = $json -replace "`r?`n", "`n"
[System.IO.File]::WriteAllText($manifestPath, $json + "`n", [System.Text.UTF8Encoding]::new($false))
Write-Host "regenerated $manifestPath with $($files.Count) files"
