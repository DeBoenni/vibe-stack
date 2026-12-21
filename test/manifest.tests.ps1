# Tests for stack/manifest.json: it lists every file under stack/ (except itself)
# with a matching sha256 and class 'generic' — this is what vibe-stack-update diffs against.

function Get-LfNormalizedSha256([string]$Path) {
    # Hash the LF-normalized bytes (CRLF -> LF), via a Latin-1 round-trip that maps bytes
    # 1:1 to chars so no encoding guesswork is involved. Matches the git blob content, so
    # verification is independent of the checkout's EOL state. Keep in sync with the same
    # helper in test/regenerate-manifest.ps1, which guards that stack/ stays text-only.
    $latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')
    $text = $latin1.GetString([System.IO.File]::ReadAllBytes($Path))
    $normalized = $text -replace "`r`n", "`n"
    $stream = [System.IO.MemoryStream]::new($latin1.GetBytes($normalized))
    (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
}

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
        $hash = Get-LfNormalizedSha256 $p
        Assert-Equal $e.sha256 $hash "sha256 mismatch for $($e.path) — regenerate stack/manifest.json (hashes are of LF-normalized bytes)"
        Assert-Equal 'generic' $e.class "class for $($e.path)"
    }
}

Test-Case 'plugin.json: valid Agent Plugins 1.0 manifest, version pinned to stack/manifest.json' {
    $pj = Join-Path $script:repoRoot 'plugin.json'
    Assert-FileExists $pj
    $p = Get-Content -LiteralPath $pj -Raw | ConvertFrom-Json
    Assert-Equal 'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json' ([string]$p.'$schema') 'plugin.json $schema must be the Agent Plugins 1.0 schema'
    Assert-Equal 'vibe-stack' ([string]$p.name) 'plugin name'
    Assert-True (([string]$p.name) -match '^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$') "plugin name must match ^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$"
    Assert-True ([string]$p.version -match '^\d+\.\d+\.\d+$') 'plugin version must be semver'
    Assert-Equal 'MIT' ([string]$p.license) 'license'
    Assert-True (([string]$p.description).Length -ge 20) 'description too short'
    $m = Get-Content -LiteralPath (Join-Path $script:repoRoot 'stack/manifest.json') -Raw | ConvertFrom-Json
    Assert-Equal ([string]$m.version) ([string]$p.version) 'plugin.json version must equal stack/manifest.json version'

    # plugin layout: the meta-skills sit at skills/<name>/SKILL.md under the plugin root, so the
    # engine's upward search from skills/vibe-stack-init/scripts/ finds stack/manifest.json
    foreach ($s in @('vibe-stack-init', 'vibe-stack-update')) {
        Assert-FileExists (Join-Path $script:repoRoot "skills/$s/SKILL.md")
    }
}

Test-Case 'no CRLF working-tree files under the pinned paths (EOL pin holds in the worktree, audit H-3/L-4)' {
    # Pinned canonical sources are hashed, copied byte-identical into projects, or rendered —
    # all must be LF in the working tree on every machine, not just in the index. The pathspec
    # mirrors the .gitattributes pin lines and excludes the human-owned rendered files.
    $eol = & git -C $script:repoRoot ls-files --eol -- stack templates skills docs test README.md CHANGELOG.md plugin.json LICENSE .gitignore .gitattributes 2>&1 | Out-String
    Assert-Equal 0 $LASTEXITCODE "git ls-files --eol failed: $eol"
    $crlf = @($eol -split "`r?`n" | Where-Object { $_ -match 'w/crlf' } | ForEach-Object { ($_ -split "`t", 2)[1] })
    Assert-Equal 0 $crlf.Count "working-tree CRLF files under pinned paths: $($crlf -join ', ')"
}
