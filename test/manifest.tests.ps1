# Tests for stack/manifest.json: it lists every file under stack/ (except itself)
# with a matching sha256 and class 'generic' — this is what vibe-stack-update diffs against.

Test-Case 'stack/manifest.json: name+version present, all stack files listed with matching sha256' {
    $manifestPath = Join-Path $script:repoRoot 'stack/manifest.json'
    Assert-FileExists $manifestPath
    $m = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    Assert-Equal 'vibe-stack' $m.name 'manifest name'
    Assert-True ([string]$m.version -match '^\d+\.\d+\.\d+$') "manifest version not semver: $($m.version)"

    # migrations: optional array of { version (semver), note (non-empty) } printed by vibe-stack-update
    if ($null -ne $m.migrations) {
        foreach ($note in @($m.migrations)) {
            Assert-True ([string]$note.version -match '^\d+\.\d+\.\d+$') "migration entry without semver version: $($note | ConvertTo-Json -Compress)"
            Assert-True ([string]$note.note -and [string]$note.note.Trim().Length -gt 20) "migration entry $($note.version) has no meaningful note"
        }
    }

    $onDisk = @(Get-ChildItem -LiteralPath (Join-Path $script:repoRoot 'stack') -Recurse -File |
        Where-Object { $_.Name -ne 'manifest.json' })
    Assert-Equal $onDisk.Count @($m.files).Count 'file count: every stack file except the manifest itself must be listed'

    foreach ($e in $m.files) {
        $p = Join-Path $script:repoRoot ($e.path -replace '/', [IO.Path]::DirectorySeparatorChar)
        Assert-FileExists $p
        $hash = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-Equal $e.sha256 $hash "sha256 mismatch for $($e.path) — regenerate stack/manifest.json"
        Assert-Equal 'generic' $e.class "class for $($e.path)"
    }
}
