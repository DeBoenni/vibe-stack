# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-render-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $tmp | Out-Null
$tmp2 = New-TestWorkspace
$miniMap = Join-Path $tmp2 'mini-map.json'

try {
    Test-Case 'engine renders the full install map with defaults only (exit 0, ok=true)' {
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $tmp, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit code. output: $out"
        $script:summary = $out | ConvertFrom-Json
        Assert-True $script:summary.ok 'summary.ok'
        Assert-True ($script:summary.written -ge 40) "expected >= 40 written files, got $($script:summary.written)"
    }

    Test-Case 'engine-reported placeholders match the placeholders in templates/ exactly' {
        $inTemplates = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $stackRoot 'templates') -Recurse -File -Force)) {
            foreach ($m in [regex]::Matches((Get-Content -LiteralPath $f.FullName -Raw), '\{\{([A-Z0-9_]+)(:[a-z]+)?\}\}')) {
                $null = $inTemplates.Add($m.Groups[1].Value)
            }
        }
        $reported = @($script:summary.placeholders)
        Assert-Equal $inTemplates.Count $reported.Count "placeholder count mismatch: templates have $($inTemplates.Count), engine saw $($reported.Count)"
        foreach ($p in $inTemplates) {
            Assert-True ($reported -contains $p) "engine did not see placeholder $p"
        }
    }

    Test-Case 'rendered output carries no template metadata (default: directive lines removed)' {
        foreach ($f in (Get-ChildItem -LiteralPath $tmp -Recurse -File -Force)) {
            $content = Get-Content -LiteralPath $f.FullName -Raw
            Assert-False ($content -match '(?m)^\s*(?:#|<!--)\s*default:\s*[A-Z0-9_]+\s*=') "directive line left in $($f.FullName)"
        }
    }

    Test-Case 'dry run validates but writes nothing' {
        $dryProj = Join-Path $tmp2 'dryrun-proj'
        New-Item -ItemType Directory -Path $dryProj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $dryProj, '-Map', $miniMap, '-DryRun') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "dry-run exit code. output: $out"
        $files = @(Get-ChildItem -LiteralPath $dryProj -Recurse -File -Force)
        Assert-Equal 0 $files.Count 'dry run must not write files'
    }

    Test-Case 'no unresolved {{PLACEHOLDER}} in any rendered file' {
        $files = @(Get-ChildItem -LiteralPath $tmp -Recurse -File -Force)
        Assert-True ($files.Count -gt 0) 'rendered project is empty'
        foreach ($f in $files) {
            $content = Get-Content -LiteralPath $f.FullName -Raw
            Assert-False ($content -match '\{\{[A-Z0-9_]+(:[a-z]+)?\}\}') "unresolved placeholder in $($f.FullName)"
        }
    }

    Test-Case 'no project-specific content in rendered output or in stack/skills' {
        # Quality criterion 4 (docs/template-spec.md): nothing the stack ships into a project
        # (rendered templates AND the generic stack/skills copies) may carry project-specific
        # content. The banned-terms list lives in the gitignored test/.banned-terms.txt (one
        # term per line, '#' comments allowed) because the terms themselves name the prior
        # private project; on a fresh clone without the file the check is skipped.
        $listFile = Join-Path $stackRoot 'test/.banned-terms.txt'
        $banned = @()
        if (Test-Path -LiteralPath $listFile) {
            $banned = @(Get-Content -LiteralPath $listFile | ForEach-Object { $_.Trim() } |
                Where-Object { $_ -and -not $_.StartsWith('#') })
        }
        if ($banned.Count -eq 0) {
            Write-Warning "no banned-terms list at $listFile — skipping project-specific content check"
            return
        }
        $targets = @(Get-ChildItem -LiteralPath $tmp -Recurse -File -Force) +
                   @(Get-ChildItem -LiteralPath (Join-Path $stackRoot 'stack/skills') -Recurse -File -Force)
        Assert-True ($targets.Count -gt 0) 'no files found to scan'
        foreach ($f in $targets) {
            $content = Get-Content -LiteralPath $f.FullName -Raw
            foreach ($b in $banned) {
                Assert-False ($content -match [regex]::Escape($b)) "'$b' found in $($f.FullName)"
            }
        }
    }

    Test-Case 'no Cursor/agent-skills residue in templates/ (pstack-adoption Q8)' {
        # Analogous to the stack/skills residue rule in skills.tests.ps1: templates render into
        # projects, so they must not carry Cursor harness instructions either (Task tool,
        # ~/.cursor, model slugs, slash commands, /loop). Same pattern as the no-project-specific check.
        $banned = @(
            '\bTask tool\b', 'subagent_type', 'run_in_background', 'generalPurpose',
            'cloud_base_branch', '~/\.cursor', '\.cursor-plugin', 'disable-model-invocation',
            'is_background', '\b/loop\b', '/deslop', '/poteto', '/orchestrate',
            'claude-(opus|sonnet|haiku)', 'gpt-[0-9]', 'gemini-[0-9]', 'opus-4', 'sonnet-4',
            '\bo[134]-', 'Bugbot', 'xcrun', '\bpstack\b', '\bpoteto\b'
        )
        $targets = @(Get-ChildItem -LiteralPath (Join-Path $stackRoot 'templates') -Recurse -File -Force)
        Assert-True ($targets.Count -gt 0) 'no template files found to scan'
        foreach ($f in $targets) {
            $content = Get-Content -LiteralPath $f.FullName -Raw
            foreach ($b in $banned) {
                Assert-False ($content -match $b) "Cursor/agent-skills residue pattern '$b' found in $($f.FullName)"
            }
        }
    }

    Test-Case 'rendered persona TOMLs are valid TOML, subagent profiles pointing at their .md' {
        $reportOnly = @('code-reviewer', 'security-auditor', 'comment-hunter', 'interrogator')
        $working = @('test-engineer', 'delegate-worker')
        foreach ($name in $reportOnly + $working) {
            $toml = Join-Path $tmp ".vibe/agents/$name.toml"
            Assert-FileExists $toml
            Assert-TomlSubsetValid $toml
            $text = Get-Content -LiteralPath $toml -Raw
            Assert-True ($text -match 'agent_type\s*=\s*"subagent"') "$name`: agent_type"
            Assert-True ($text -match [regex]::Escape(".vibe/agents/$name.md")) "$name`: instructions must point at its .md"
            Assert-FileExists (Join-Path $tmp ".vibe/agents/$name.md")
        }
        # report-only personas disable write tools; the working ones do not
        foreach ($name in $reportOnly) {
            $t = Get-Content -LiteralPath (Join-Path $tmp ".vibe/agents/$name.toml") -Raw
            Assert-True ($t -match 'disabled_tools\s*=\s*\[\s*"write_file"\s*,\s*"edit"\s*\]') "$name must be report-only"
        }
        foreach ($name in $working) {
            $t = Get-Content -LiteralPath (Join-Path $tmp ".vibe/agents/$name.toml") -Raw
            Assert-False ($t -match 'disabled_tools') "$name keeps the full tool set"
        }
        # the interrogator seat carries the per-seat model pin (pstack-adoption Q4/Q6)
        $iq = Get-Content -LiteralPath (Join-Path $tmp '.vibe/agents/interrogator.toml') -Raw
        Assert-True ($iq -match 'active_model\s*=\s*"[^"]+"') 'interrogator must pin active_model'
        Assert-True ($iq -match 'thinking\s*=\s*"[^"]+"') 'interrogator must pin thinking'
    }

    Test-Case 'rendered hooks.toml: every command references an existing rendered sh hook script' {
        $hooksToml = Join-Path $tmp '.vibe/hooks.toml'
        Assert-FileExists $hooksToml
        Assert-TomlSubsetValid $hooksToml
        $text = Get-Content -LiteralPath $hooksToml -Raw
        $refs = [regex]::Matches($text, 'command\s*=\s*"[^"]*\.vibe[/\\]hooks[/\\]([^"]+)"')
        Assert-True ($refs.Count -ge 5) "expected >= 5 hook commands, got $($refs.Count)"
        foreach ($m in $refs) {
            Assert-True ($m.Groups[1].Value -match '\.sh$') "hook command must reference a .sh script, got $($m.Groups[1].Value)"
            Assert-FileExists (Join-Path $tmp ('.vibe/hooks/' + $m.Groups[1].Value))
        }
        Assert-FileExists (Join-Path $tmp '.vibe/hooks/lib.sh')   # shared hook helpers
    }

    Test-Case 'all rendered hook scripts parse (bash -n; PS AST for any .ps1 left)' {
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $tmp '.vibe/hooks') -File)) {
            if ($f.Extension -eq '.sh') {
                $null = Invoke-BashArgs @('-n', $f.FullName) 2>&1 | Out-String
                Assert-Equal 0 $LASTEXITCODE "bash -n failed for $($f.Name)"
            } elseif ($f.Extension -eq '.ps1') {
                Assert-PsParses $f.FullName
            }
        }
        $gt = Join-Path $tmp 'test/vibe-config.Tests.ps1'
        if (Test-Path -LiteralPath $gt) { Assert-PsParses $gt }
        $gtsh = Join-Path $tmp 'test/vibe-config.tests.sh'
        if (Test-Path -LiteralPath $gtsh) {
            $null = Invoke-BashArgs @('-n', $gtsh) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE 'bash -n failed for vibe-config.tests.sh'
        }
    }

    Test-Case 'rendered guard-shell hook denies a force push and allows git status (smoke, via bash)' {
        $hook = Join-Path $tmp '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        # pipe straight into the native bash (stdin does not flow through a pwsh function)
        $out = '{"tool_input":{"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($out -match '"decision"\s*:\s*"deny"') "expected deny, got: $out"
        $out2 = '{"tool_input":{"command":"git status"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($out2 -match '"decision"\s*:\s*"deny"') "benign command must pass, got: $out2"
    }

    Test-Case 'rendered .vibe/manifest.json parses, lists all written files, sha256 matches' {
        $mp = Join-Path $tmp '.vibe/manifest.json'
        Assert-FileExists $mp
        $m = Get-Content -LiteralPath $mp -Raw | ConvertFrom-Json
        Assert-Equal 'vibe-stack' $m.stack.name 'stack name'
        Assert-True ([string]$m.stack.version -match '^\d+\.\d+\.\d+$') 'stack version'
        $written = @(Get-ChildItem -LiteralPath $tmp -Recurse -File -Force | Where-Object { $_.FullName -ne $mp })
        Assert-Equal $written.Count @($m.files).Count 'manifest must list every written file except itself'
        foreach ($e in $m.files) {
            $p = Join-Path $tmp ($e.path -replace '/', [IO.Path]::DirectorySeparatorChar)
            Assert-FileExists $p
            $hash = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
            Assert-Equal $e.sha256 $hash "sha256 mismatch for rendered $($e.path)"
        }
    }

    Test-Case 'generic stack files are copied byte-identical (stack/skills, stack/hooks, stack/references)' {
        $pairs = @(
            @{ src = 'stack/skills'; dst = '.vibe/skills' },
            @{ src = 'stack/hooks/Session-Context.sh'; dst = '.vibe/hooks/Session-Context.sh' },
            @{ src = 'stack/hooks/lib.sh'; dst = '.vibe/hooks/lib.sh' },
            @{ src = 'stack/references/session-handoff-template.md'; dst = '.vibe/references/session-handoff-template.md' }
        )
        foreach ($pair in $pairs) {
            $src = Join-Path $stackRoot $pair.src
            $dst = Join-Path $tmp $pair.dst
            if (Test-Path -LiteralPath $src -PathType Leaf) {
                Assert-FileExists $dst
                $a = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
                $b = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
                Assert-Equal $a $b "$($pair.dst) not byte-identical to $($pair.src)"
            } else {
                $srcFiles = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force)
                Assert-True ($srcFiles.Count -ge 20) "expected the 20+ skills under stack/skills, got $($srcFiles.Count)"
                foreach ($sf in $srcFiles) {
                    $rel = $sf.FullName.Substring((Resolve-Path $src).Path.Length).TrimStart('\', '/')
                    $df = Join-Path $dst $rel
                    Assert-FileExists $df
                    $a = (Get-FileHash -LiteralPath $sf.FullName -Algorithm SHA256).Hash
                    $b = (Get-FileHash -LiteralPath $df -Algorithm SHA256).Hash
                    Assert-Equal $a $b "$rel not byte-identical"
                }
            }
        }
    }

    Test-Case 'install map covers every file under templates/ exactly once' {
        $mapObj = Get-Content -LiteralPath $map -Raw | ConvertFrom-Json
        $sources = @($mapObj.entries | Where-Object { $_.source -like 'templates/*' } | ForEach-Object { $_.source })
        $templates = @(Get-ChildItem -LiteralPath (Join-Path $stackRoot 'templates') -Recurse -File -Force |
            ForEach-Object { $_.FullName.Substring($stackRoot.Length).TrimStart('\', '/') -replace '\\', '/' })
        Assert-Equal $templates.Count $sources.Count "map has $($sources.Count) template entries, templates/ has $($templates.Count) files"
        foreach ($t in $templates) {
            Assert-True ($sources -contains $t) "template not in install map: $t"
        }
    }

} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
