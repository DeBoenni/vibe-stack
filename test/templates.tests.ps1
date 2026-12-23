# Tests for the template mechanism: render every template with DEFAULTS ONLY into a temp
# project via the placeholder engine, then validate the rendered output (quality criteria
# from docs/template-spec.md): syntactically valid, no unresolved placeholders, no
# project-specific (a prior private project) content, manifest consistent.

function Assert-TomlSubsetValid([string]$Path) {
    $inMultiline = $false
    $lineNo = 0
    foreach ($raw in ((Get-Content -LiteralPath $Path -Raw) -split "`r?`n")) {
        $lineNo++
        if ($inMultiline) {
            if ($raw -match '"""') { $inMultiline = $false }
            continue
        }
        $line = $raw -replace '#.*$', ''
        if ($line.Trim() -eq '') { continue }
        if ($line -match '"""') { $inMultiline = $true; continue }
        if ($line -match '^\s*\[\[[A-Za-z0-9_."-]+\]\]\s*$') { continue }
        if ($line -match '^\s*\[[A-Za-z0-9_."-]+\]\s*$') { continue }
        if ($line -match '^\s*[A-Za-z0-9_"-]+\s*=\s*\S') { continue }
        throw "invalid TOML line $lineNo in ${Path}: $raw"
    }
    if ($inMultiline) { throw "unterminated multiline string in $Path" }
}

function Assert-PsParses([string]$Path) {
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
    if ($errors.Count -gt 0) {
        throw "PowerShell parse errors in ${Path}: $($errors[0].Message) (line $($errors[0].Extent.StartLineNumber))"
    }
}

# The render engine is bash (project surface — it runs wherever Vibe runs hooks). Run it via
# the system bash: /bin/bash on Linux/macOS, Git Bash on Windows (a documented prerequisite; Vibe
# itself prefers Git Bash for its shell tools).
function Find-Bash {
    # M-7: curated Git candidates FIRST — Get-Command bash can resolve WSL's
    # C:\Windows\System32\bash.exe (it exists on WSL machines; measured), which would
    # run the engine inside WSL where C:\ paths are invalid. Get-Command is only a
    # fallback (Linux/macOS /bin/bash) and System32 results are rejected.
    $candidates = @()
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) {
        $gdir = Split-Path -Parent $git.Source
        $candidates += (Join-Path $gdir 'bash.exe')
        $candidates += (Join-Path (Split-Path -Parent $gdir) 'usr\bin\bash.exe')
        $candidates += (Join-Path (Split-Path -Parent $gdir) 'bin\bash.exe')
    }
    $pfCandidates = @($env:ProgramFiles, ${env:ProgramFiles(x86)})
    if ($env:LOCALAPPDATA) {
        $pfCandidates += (Join-Path $env:LOCALAPPDATA 'Programs')
    }
    foreach ($pf in $pfCandidates) {
        if ($pf) {
            $candidates += (Join-Path $pf 'Git\bin\bash.exe')
            $candidates += (Join-Path $pf 'Git\usr\bin\bash.exe')
        }
    }
    foreach ($p in $candidates) { if (Test-Path -LiteralPath $p) { return $p } }
    $c = Get-Command bash -ErrorAction SilentlyContinue
    if ($c -and $c.Source -notmatch '\\System32\\') { return $c.Source }
    throw 'no bash found — on Windows install Git for Windows (Git Bash); on Linux/macOS bash is built in'
}
function ConvertTo-BashPath([string]$p) {
    # Windows drive paths must become MSYS paths for bash.exe (MSYS programs get no argument
    # auto-conversion); flags and POSIX paths pass through unchanged.
    if ($p -match '^[A-Za-z]:[\\/]') {
        $bash = Find-Bash
        $dir = Split-Path -Parent $bash
        foreach ($cyp in @((Join-Path $dir 'cygpath.exe'), (Join-Path (Split-Path -Parent $dir) 'usr\bin\cygpath.exe'))) {
            if (Test-Path -LiteralPath $cyp) { return (& $cyp -u -- $p).Trim() }
        }
        if ($p -match '^([A-Za-z]):[\\/](.*)$') { return '/' + $Matches[1].ToLowerInvariant() + '/' + ($Matches[2] -replace '\\', '/') }
    }
    return $p
}
$script:Bash = Find-Bash
# jq is a REQUIRED prerequisite since ADR-008 (2026-12-22): hook JSON parsing is
# jq-only (lib.sh json_load, one jq call per hook run) and a jq-less runtime fails
# open with one system_message warning, so no test branches on jq presence anymore.
# The suite assumes jq on PATH (check-prerequisites.sh enforces it at init); the
# no-jq runtime path is pinned by its own test with jq hidden from PATH.
function Invoke-BashArgs([string[]]$bashArgs) {
    $argv = @()
    foreach ($a in $bashArgs) { $argv += ,(ConvertTo-BashPath $a) }
    return & $script:Bash @argv
}
function Invoke-Bash([string]$script, [string[]]$scriptArgs) {
    return Invoke-BashArgs (@($script) + $scriptArgs)
}

$stackRoot = $script:repoRoot
$engine = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/render-templates.sh'
$map = Join-Path $stackRoot 'skills/vibe-stack-init/references/install-map.json'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-render-$([guid]::NewGuid())"
$tmp2 = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-dryrun-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $tmp | Out-Null
New-Item -ItemType Directory -Path $tmp2 | Out-Null

# Minimal map fixture (~3 entries covering render + copy + manifest) for the pure
# control-flow tests. References real stack files so it works with or without
# -StackRoot. Cuts those tests from full-map renders (~138 files) to ~3 files.
$miniMap = Join-Path $tmp2 'mini-map.json'
@{ entries = @(
    @{ source = 'templates/constraints-md.template'; target = 'AGENTS.md'; mode = 'render'; class = 'template' }
    @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
    @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $miniMap

# Reduced maps (just the hook under test + lib.sh + manifest) for the hook-specific
# rendering tests. The hooks source lib.sh at runtime, so it must be in the map.
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'
@{ entries = @(
    @{ source = 'templates/hooks/Guard-Shell-Command.sh.template'; target = '.vibe/hooks/Guard-Shell-Command.sh'; mode = 'render'; class = 'template' }
    @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
    @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapShell
$reducedMapGit = Join-Path $tmp2 'reduced-map-git.json'
@{ entries = @(
    @{ source = 'templates/hooks/Guard-Git-Commit.sh.template'; target = '.vibe/hooks/Guard-Git-Commit.sh'; mode = 'render'; class = 'template' }
    @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
    @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapGit

$reducedMapSpawn = Join-Path $tmp2 'reduced-map-spawn.json'
@{ entries = @(
    @{ source = 'templates/hooks/Validate-Subagent-Spawn.sh.template'; target = '.vibe/hooks/Validate-Subagent-Spawn.sh'; mode = 'render'; class = 'template' }
    @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
    @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapSpawn
$reducedMapAgentsMd = Join-Path $tmp2 'reduced-map-agentsmd.json'
@{ entries = @(
    @{ source = 'templates/agents-md.template'; target = 'AGENTS.md'; mode = 'render'; class = 'template' }
    @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapAgentsMd
$reducedMapRunTests = Join-Path $tmp2 'reduced-map-runtests.json'
@{ entries = @(
    @{ source = 'templates/hooks/Run-Tests-After-Test-Engineer.sh.template'; target = '.vibe/hooks/Run-Tests-After-Test-Engineer.sh'; mode = 'render'; class = 'template' }
    @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
    @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapRunTests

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

    Test-Case 'no prior-project-specific content in rendered output or in stack/skills' {
        # Quality criterion 4 (docs/template-spec.md): nothing the stack ships into a project
        # (rendered templates AND the generic stack/skills copies) may carry project-specific
        # (a prior private project) content.
        $banned = 'a prior private project', 'iText', 'Notenzeugnis', 'ImportExcel', 'AcroForm', 'vendored-NuGet'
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
        # ~/.cursor, model slugs, slash commands, /loop). Same pattern as the no-prior-project check.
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
        Assert-True ($refs.Count -ge 6) "expected >= 6 hook commands, got $($refs.Count)"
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

    Test-Case 'engine aborts (exit 1, writes nothing) when a placeholder is unresolvable' {
        # doctored minimal stack root with a scratch template containing an unknown placeholder
        $fakeStack = Join-Path $tmp2 'fakestack'
        New-Item -ItemType Directory -Path (Join-Path $fakeStack 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fakeStack 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fakeStack 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fakeStack 'stack/manifest.json')
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination (Join-Path $fakeStack 'skills/vibe-stack-init/references/defaults.json')
        Set-Content -LiteralPath (Join-Path $fakeStack 'scratch/x.template') -Value 'hello {{NO_SUCH_KEY}}'
        $badMap = Join-Path $tmp2 'bad-map.json'
        @{ entries = @(@{ source = 'scratch/x.template'; target = 'x.txt'; mode = 'render'; class = 'template' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $badMap
        $out = Invoke-Bash $engine @('-StackRoot', $fakeStack, '-ProjectRoot', $tmp2, '-Map', $badMap) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "engine must exit 1 on unresolved placeholders. output: $out"
        Assert-True ($out -match 'NO_SUCH_KEY') 'error output must name the unresolved placeholder'
        Assert-False (Test-Path -LiteralPath (Join-Path $tmp2 'x.txt')) 'nothing may be written on abort'
    }

    Test-Case 'engine precedence: -Values beats template comment defaults (documented order)' {
        $fs = Join-Path $tmp2 'precstack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination (Join-Path $fs 'skills/vibe-stack-init/references/defaults.json')
        Set-Content -LiteralPath (Join-Path $fs 'scratch/x.template') -Value "# default: NAME = template-default`nhello {{NAME}}"
        $pmap = Join-Path $tmp2 'prec-map.json'
        @{ entries = @(@{ source = 'scratch/x.template'; target = 'x.txt'; mode = 'render'; class = 'template' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $pmap
        $pproj = Join-Path $tmp2 'precproj'
        New-Item -ItemType Directory -Path $pproj -Force | Out-Null
        $vals = Join-Path $tmp2 'values.json'
        @{ NAME = 'values-win' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-ProjectRoot', $pproj, '-Map', $pmap) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit. output: $out"
        Assert-Equal 'hello template-default' (Get-Content -LiteralPath (Join-Path $pproj 'x.txt') -Raw).Trim() 'comment default applies without -Values'
        Remove-Item -LiteralPath (Join-Path $pproj 'x.txt') -Force
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-ProjectRoot', $pproj, '-Map', $pmap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit. output: $out"
        Assert-Equal 'hello values-win' (Get-Content -LiteralPath (Join-Path $pproj 'x.txt') -Raw).Trim() '-Values must win over comment defaults'
    }
    Test-Case 'engine refuses re-init without -Force (exit 1, files untouched); -Force overwrites' {
        $rproj = Join-Path $tmp2 'reinit'
        New-Item -ItemType Directory -Path $rproj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $rproj, '-Map', $miniMap) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "first render must succeed. output: $out"
        Assert-FileExists (Join-Path $rproj 'AGENTS.md')
        Add-Content -LiteralPath (Join-Path $rproj 'AGENTS.md') -Value 'HUMAN EDIT MARKER'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $rproj, '-Map', $miniMap) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "re-render without -Force must exit 1. output: $out"
        Assert-True ((Get-Content -LiteralPath (Join-Path $rproj 'AGENTS.md') -Raw) -match 'HUMAN EDIT MARKER') 'AGENTS.md must be untouched without -Force'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $rproj, '-Map', $miniMap, '-Force') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "re-render with -Force must succeed. output: $out"
        Assert-False ((Get-Content -LiteralPath (Join-Path $rproj 'AGENTS.md') -Raw) -match 'HUMAN EDIT MARKER') '-Force must overwrite'
    }

    Test-Case 'multi-line FORBIDDEN_COMMAND_RULES and trailing-slash PROTECTED_DIR_LIST render an enforcing hook' {
        $mproj = Join-Path $tmp2 'multiline'
        New-Item -ItemType Directory -Path $mproj -Force | Out-Null
        $vals = Join-Path $tmp2 'ml-values.json'
        @{
            FORBIDDEN_COMMAND_RULES = "\<sudo[[:space:]]+`tno sudo here`n\<shutdown[[:space:]]+`tno shutdown here"
            PROTECTED_DIR_LIST = 'docs/adr/'
        } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $mproj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render with multi-line rules must pass the engine's bash -n guard. output: $out"
        $hook = Join-Path $mproj '.vibe/hooks/Guard-Shell-Command.sh'
        $null = Invoke-BashArgs @('-n', $hook) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE 'rendered hook must pass bash -n'
        foreach ($cmd in @('sudo apt update', 'shutdown now', 'rm docs/adr/ADR-001.md')) {
            $o = ('{"tool_input":{"command":"' + $cmd + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
    }

    Test-Case 'slice 8: protected-dir rule matches the write target, not any path (read ALLOW, write DENY)' {
        # Audit slice-1 residual, fix slice 8 (status + measured red-green evidence:
        # docs/analyses/bash-project-surface-audit.md "Fix status — slice 8"; design
        # record: docs/adr/ADR-007-protected-dir-write-targets.md). Pre-fix the
        # protected-dir rule text-matched ANY write-verb command whose string
        # contained the protected path anywhere — source or target — denying
        # legitimate reads from skills/vibe-stack-init/references/ and commands that
        # merely mentioned the path (reproduced live on this branch: a cp read from
        # skills/vibe-stack-init/references/ into /tmp was denied). The fix under
        # test: the rule matches the write TARGET per verb class — cp/copy last
        # operand of the segment (tail anchor ignores trailing flags, redirections,
        # comments) plus target-directory flag rules split per verb family (GNU cp:
        # -t / bundled short flags ending in t / --target-directory and its
        # prefixes / literal -destination for the PS cp alias, verb cp|copy;
        # PowerShell copy family: -Destination and its prefixes, anchored \<copy\>
        # covering the copy alias and Copy-Item) — so cp's own -d (no-dereference)
        # read stays ALLOW while PowerShell alias writes DENY; mv/delete verbs and
        # tee/set-content/...: any operand; echo: redirection target only. Four
        # review rounds (security-auditor + code-reviewer) verified the vectors
        # below; the cp -D… PS-alias prefix forms are an ACCEPTED residual
        # (human decision 2026-12-22, ADR-007 D3) — reachable only via embedded
        # PowerShell and ambiguous with the pinned GNU cp -d read under
        # case-insensitive matching.
        $proj = Join-Path $tmp2 's8-protected-target'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 's8-protected-values.json'
        @{ PROTECTED_DIR_LIST = 'references/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $denyCmds = @(
            'cp /tmp/probe.json references/probe.json',
            'cp /tmp/probe.json references/probe.json && echo done',
            'cp /tmp/probe.json references/',
            'cp /tmp/probe.json references/probe.json -v',
            'cp /tmp/probe.json references/probe.json 2>&1',
            'cp /tmp/probe.json references/probe.json > /tmp/log',
            'cp /tmp/probe.json references/probe.json # comment',
            'cp -t references/ /tmp/probe.json',
            'cp --target-directory=references/ /tmp/probe.json',
            'cp -vt references/ /tmp/probe.json',
            'cp --t references/ /tmp/probe.json',
            'cp --target references/ /tmp/probe.json',
            'Copy-Item -Destination references/probe.json /tmp/probe.json',
            'Copy-Item -D references/probe.json /tmp/probe.json',
            'copy -Destination references/probe.json /tmp/probe.json',
            'copy -D references/probe.json /tmp/probe.json',
            'copy -t references/ /tmp/probe.json',
            'cp -Destination references/probe.json /tmp/probe.json',
            'powershell -Command "copy -Destination references/probe.json /tmp/probe.json"',
            'mv /tmp/probe.json references/probe.json',
            'mv references/probe.json /tmp/probe.json',
            'rm references/probe.json',
            'rm -rf references/probe.json',
            'echo probe > references/probe.md',
            'echo probe >> references/probe.md',
            'tee references/probe.md'
        )
        foreach ($cmd in $denyCmds) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        # Note the -tv/-vt pair (GNU getopt bundling, verified against real cp):
        # -tv makes -t's argument the literal "v" (references/ becomes a source →
        # read → ALLOW, pinned below); -vt lets -t consume the next argv
        # (references/ is the target → write → DENY, pinned in $denyCmds).
        $allowCmds = @(
            'cp skills/vibe-stack-init/references/defaults.json /tmp/probe.json',
            'cp references/defaults.json /tmp/probe.json',
            'cp references/a.json /tmp/b.json && echo done',
            'cp references/probe.json -v /tmp/probe.json',
            'cp references/probe.json /tmp/probe.json > /tmp/log',
            'cp /tmp/probe.json references/probe.json -v /tmp/other.json',
            'cp --verbose references/probe.json /tmp/probe.json',
            'cp -d references/probe.json /tmp/probe.json',
            'cp -tv references/ /tmp/probe.json',
            'Copy-Item references/probe.json -Destination /tmp/probe.json',
            'echo "vendored material lives in references/" > /tmp/notes.md',
            'echo references/probe.md',
            'cat references/defaults.json',
            'grep foo references/x | tee /tmp/out',
            'cp /tmp/probe.json /tmp/out.json',
            'git status'
        )
        foreach ($cmd in $allowCmds) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
        # Documented-residual pins (ADR-007 D3): these ALLOW on purpose — a future
        # "fix" must not silently change the documented contract. Bare-dir target
        # (pre-existing gap: the patterns require a slash after the dir name), attached
        # -tDIR (pre-existing word-boundary gap: \<DIR needs a non-word char before
        # DIR; the old rule had the same gap), cpi alias forms (pre-existing gap:
        # the old rule's verb list never included cpi; measured OLD=ALLOW), and the
        # cp -D… PS-alias prefix forms (residual ACCEPTED by human decision
        # 2026-12-22, ADR-007 D3: real writes only via embedded PowerShell,
        # ambiguous with the pinned GNU cp -d read under case-insensitive matching;
        # t-ending prefixes like cp -Dest accidentally DENY, fail-closed).
        foreach ($cmd in @('cp /tmp/probe.json references', 'cp -treferences/ /tmp/probe.json', 'cpi -Destination references/probe.json /tmp/probe.json', 'cpi -D references/probe.json /tmp/probe.json', 'cp -D references/probe.json /tmp/probe.json', 'cp -De references/probe.json /tmp/probe.json')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "documented residual must stay ALLOW: '$cmd', got: $o"
        }
        # Multi-line residual (ADR-007 D3): patterns are stored one per line and cannot
        # contain a literal newline. json_load truncates the decoded command at the
        # first line (the pre-ADR-008 jq-path behavior, kept for deny-matrix parity),
        # so the line-1 write still DENies; a jq-less runtime fails open before any
        # rule runs (ADR-008 D2), so the old awk-path multi-line residual is moot.
        # The payload carries a literal \n so JSON decodes it to a real newline.
        $mlCmd = 'cp /tmp/probe.json references/probe.json\necho done'
        $payload = '{"tool_input":{"command":"' + ($mlCmd -replace '"', '\"') + '"}}'
        $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "json_load truncates at line 1 — the line-1 write must DENY, got: $o"
    }

    Test-Case 'L-3: a FORBIDDEN_COMMAND_RULES line without a TAB aborts the render (exit 1, ok:false, names the value, nothing written)' {
        # Regression test for audit finding L-3 (pre-fix: render-time validation never
        # checked the rule-line shape, so a custom rule line without a TAB rendered fine
        # (exit 0) and then silently no-opped at runtime — a matching TAB-less line even
        # breaks the rule loop with an empty deny, masking every later rule); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: validate.awk
        # rejects any non-empty FORBIDDEN_COMMAND_RULES line without a TAB (or with an
        # empty pattern/reason side) before anything is written. The miniMap render is
        # enough: validation runs on the values entries before the ops.
        $proj = Join-Path $tmp2 'l3-notab'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-notab-values.json'
        @{ FORBIDDEN_COMMAND_RULES = 'git status' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a TAB-less rule line. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FORBIDDEN_COMMAND_RULES') "error must name FORBIDDEN_COMMAND_RULES. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-3: a FORBIDDEN_COMMAND_RULES line with an empty reason side aborts the render' {
        # L-3, second malformed shape: "<pattern><TAB>" with nothing after the TAB renders
        # pre-fix (exit 0) and no-ops at runtime (the deny reason would be empty).
        $proj = Join-Path $tmp2 'l3-emptyreason'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-emptyreason-values.json'
        @{ FORBIDDEN_COMMAND_RULES = "git status`t" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on an empty reason side. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FORBIDDEN_COMMAND_RULES') "error must name FORBIDDEN_COMMAND_RULES. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-3: a FORBIDDEN_COMMAND_RULES line with an empty pattern side aborts the render' {
        # L-3, third malformed shape: "<TAB><reason>" with nothing before the TAB renders
        # pre-fix (exit 0); the empty pattern can never match, so the rule is dead weight.
        $proj = Join-Path $tmp2 'l3-emptypattern'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-emptypattern-values.json'
        @{ FORBIDDEN_COMMAND_RULES = "`treason one" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on an empty pattern side. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FORBIDDEN_COMMAND_RULES') "error must name FORBIDDEN_COMMAND_RULES. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-3 pin: well-formed multi-line FORBIDDEN_COMMAND_RULES still renders (exit 0)' {
        # Pin (passes pre- and post-fix): every non-empty line carries
        # <ERE pattern><TAB><reason>, so the new render-time validation must accept it.
        $proj = Join-Path $tmp2 'l3-wellformed'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-wellformed-values.json'
        @{ FORBIDDEN_COMMAND_RULES = "git status`treason one`ngit diff`treason two" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "well-formed rules must render. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $out"
    }

    Test-Case 'L-3: the guard-shell rules loop skips a TAB-less rule line instead of breaking (later rules still fire)' {
        # L-3, runtime half (pre-fix: the rules loop breaks on the first matching line even
        # when its reason is empty, so a TAB-less line that matches masks every later rule
        # — including the protected-dirs rules — behind an empty deny that emits nothing);
        # see docs/analyses/bash-project-surface-audit.md. The fix under test: a line
        # without a TAB is skipped, not treated as a match with an empty reason. The test
        # hand-edits the RENDERED hook in the temp project (never the template): a TAB-less
        # .* line plus a later well-formed 'git status<TAB>later rule fires' line are
        # inserted immediately before the heredoc delimiter line that is exactly EOF.
        $proj = Join-Path $tmp2 'l3-loop'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $raw = [System.IO.File]::ReadAllText($hook)
        $eofLines = [regex]::Matches($raw, '(?m)^EOF\r?$')
        Assert-Equal 1 $eofLines.Count 'exactly one heredoc delimiter line (exactly EOF) must exist in the rendered hook'
        $insert = '.*' + "`n" + ('git status' + "`t" + 'later rule fires') + "`n" + 'EOF'
        $edited = [regex]::Replace($raw, '(?m)^EOF\r?$', $insert)
        Assert-True ($edited.Contains('later rule fires')) 'the hand-edit must have inserted the two rule lines before the EOF delimiter'
        [System.IO.File]::WriteAllText($hook, $edited, [System.Text.UTF8Encoding]::new($false))
        $o = '{"tool_input":{"command":"git status"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "the TAB-less .* line must be skipped instead of breaking the loop — the later rule must fire, got: $o"
        Assert-True ($o -match 'later rule fires') "the deny reason must come from the later well-formed rule, got: $o"
    }

    Test-Case 'L-17: a TAB in PROTECTED_DIR_LIST aborts the render (exit 1, ok:false, names the value, nothing written)' {
        # Regression test for audit finding L-17 (docs/analyses/bash-project-surface-audit.md).
        # Pre-fix (measured on HEAD 174f0bb): validate.awk's sqsafe class rejected ',\n,\r
        # but not TAB, so a values.json entry whose DECODED value contains a TAB — the JSON
        # escape form "a\t" (raw TAB bytes in the JSON source are already rejected at parse
        # time by the L-9 hardening, so the escape form is the gap) — rendered fine
        # (exit 0, ok:true) and the literal TAB landed in the rendered hook's TAB-separated
        # rule lines: the runtime rules loop (IFS=$VIBE_TAB read -r pat reason) split
        # pattern/reason early, truncating the pattern (probe: cp /tmp/x apple/y → false
        # DENY whose reason is the post-TAB pattern remainder; sanity controls allow).
        # The fix under test: validate.awk rejects TAB in the sqsafe class (render-templates.sh
        # classof) before anything is written.
        $proj = Join-Path $tmp2 'l17-tab'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l17-tab-values.json'
        # ConvertTo-Json writes the TAB as the JSON escape \t — the exact gap form.
        @{ PROTECTED_DIR_LIST = "a`tb/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a TAB in PROTECTED_DIR_LIST. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'PROTECTED_DIR_LIST') "error must name PROTECTED_DIR_LIST. output: $out"
        Assert-True ($out -match 'tab') "error must name TAB as the rejected character. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-17 pin: a TAB in any other sqsafe-class value also aborts the render (FIXTURE_DIR_LIST)' {
        # The fix rejects TAB in the whole sqsafe class (FIXTURE_DIR_LIST, PROTECTED_DIR_LIST,
        # PERSONA_NAME_LIST, EPHEMERAL_DIRS, FORBIDDEN_STAGED_FILE, FORBIDDEN_STAGED_FILE_NONASCII
        # — render-templates.sh classof), not just PROTECTED_DIR_LIST; this pin guards the
        # class-wide behavior against a future narrowing to one name.
        $proj = Join-Path $tmp2 'l17-tab-fixture'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l17-tab-fixture-values.json'
        @{ FIXTURE_DIR_LIST = "a`tb/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a TAB in FIXTURE_DIR_LIST. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FIXTURE_DIR_LIST') "error must name FIXTURE_DIR_LIST. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-17 pin: well-formed sqsafe values still render (no over-rejection)' {
        # Pin (passes pre- and post-fix): every sqsafe-class name with a normal, TAB-free
        # value must still render — the TAB rejection must not over-reject legitimate lists.
        $proj = Join-Path $tmp2 'l17-wellformed'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l17-wellformed-values.json'
        @{
            FIXTURE_DIR_LIST = 'test/'
            PROTECTED_DIR_LIST = 'references/'
            PERSONA_NAME_LIST = 'code-reviewer, security-auditor'
            EPHEMERAL_DIRS = 'graphify-out/'
            FORBIDDEN_STAGED_FILE = 'out/result.log'
            FORBIDDEN_STAGED_FILE_NONASCII = 'data.log'
        } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "well-formed sqsafe values must render. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $out"
    }

    Test-Case 'engine rejects invalid JSON escapes in -Values (strict unescape, nothing written)' {
        $bproj = Join-Path $tmp2 'badjson'
        New-Item -ItemType Directory -Path $bproj -Force | Out-Null
        $badVals = Join-Path $tmp2 'bad-values.json'
        Set-Content -LiteralPath $badVals -Value '{"PROJECT_PURPOSE": "a\<b"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $bproj, '-Map', $map, '-Values', $badVals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "engine must reject invalid JSON escapes. output: $out"
        Assert-False (Test-Path -LiteralPath (Join-Path $bproj 'AGENTS.md')) 'nothing may be written'
    }

    Test-Case 'engine decodes \uXXXX escapes with b-f hex digits correctly (M-8)' {
        # Wire-format \u escapes via a values file: b-f hex digits (the M-8 defect class),
        # uppercase hex, the 0x7f/0x80 decode/literal boundary, non-ASCII (literal
        # passthrough). Escaped control chars decode in render.awk after the TSV
        # transport, so \u000d -> CR renders exactly (measured). Invalid hex used to pass
        # through literally too — the L-9 parser hardening (slice 6c) now rejects it at
        # parse time, and raw control bytes in the JSON source abort there as well;
        # see the L-9 tests in the "Slice 6c tests" section at the end of this file.
        $fs = Join-Path $tmp2 'hexstack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination (Join-Path $fs 'skills/vibe-stack-init/references/defaults.json')
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), "value={{NAME}}`n", [System.Text.UTF8Encoding]::new($false))
        $hmap = Join-Path $tmp2 'hex-map.json'
        @{ entries = @(@{ source = 'scratch/x.template'; target = 'x.txt'; mode = 'render'; class = 'template' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $hmap
        $hproj = Join-Path $tmp2 'hexproj'
        New-Item -ItemType Directory -Path $hproj -Force | Out-Null
        # wire-format \u escapes: \u002d=- \u003d== \u003c=< \u003e=> \u002f=/ \u002D=- (uppercase)
        # \u000d=CR \u007f=DEL (both decode) \u0080 \u00e9 (non-ASCII: literal passthrough —
        # valid JSON, but awk cannot emit UTF-8 bytes locale-independently). Invalid hex
        # (\u00zz) is no longer passed through: the L-9 parser hardening rejects it at
        # parse time (covered by the L-9 tests in the "Slice 6c tests" section at the
        # end of this file).
        $hvals = Join-Path $tmp2 'hex-values.json'
        [System.IO.File]::WriteAllText($hvals, '{"NAME": "a\u002db\u003dc\u003cd\u003ee\u002ff\u002Dg\u000dh\u007fi\u0080j\u00e9k"}', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-ProjectRoot', $hproj, '-Map', $hmap, '-Values', $hvals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit. output: $out"
        $rendered = [System.IO.File]::ReadAllText((Join-Path $hproj 'x.txt'))
        $expected = 'value=a-b=c<d>e/f-g' + [char]13 + 'h' + [char]0x7f + 'i\u0080j\u00e9k' + "`n"
        Assert-Equal $expected $rendered 'b-f-digit \u escapes must decode to the correct chars; non-ASCII stays literal'
    }

    Test-Case 'M-6: json_escape escapes every C0 control so emit_deny output strict-parses (lib.sh)' {
        # Regression test for audit finding M-6 (pre-fix: json_escape escaped only backslash,
        # double-quote, \n \r \t, so a deny reason containing other raw C0 bytes (0x01, 0x02,
        # 0x1b, ...) produced hook output that strict JSON parsers reject — the deny answer is
        # lost, fail open); see docs/analyses/bash-project-surface-audit.md. The fix under
        # test: every byte < 0x20 becomes \u00XX except \n \r \t which keep their short forms;
        # non-control characters (multibyte UTF-8, DEL 0x7f) pass through unchanged. The probe
        # script stays pure ASCII — the reason is built inside bash via printf octal escapes.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-m6-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $probe = Join-Path $t 'm6-probe.sh'
            $probeContent = @'
#!/usr/bin/env bash
set -u
. "$1"
reason=$(printf 'bad\001reason\002byte\033end\b\f\037x\ny\rz\tw\\q\"v\303\251z\177')
emit_deny "$reason" > "$2"
'@
            [System.IO.File]::WriteAllText($probe, ($probeContent -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
            $outFile = Join-Path $t 'deny.json'
            $null = Invoke-Bash $probe @((Join-Path $stackRoot 'stack/hooks/lib.sh'), $outFile)
            Assert-Equal 0 $LASTEXITCODE 'probe exit code'
            $raw = [System.IO.File]::ReadAllBytes($outFile)
            $json = [System.Text.Encoding]::UTF8.GetString($raw)
            # (a) strict parse must succeed — pre-fix it throws on the raw 0x01 byte
            $doc = [System.Text.Json.JsonDocument]::Parse($json)
            # (b) the parsed reason round-trips byte-exact to the original string
            # vectors: 0x01 0x02 0x1b 0x08 (bs) 0x0c (ff) 0x1f, \n \r \t, backslash, double
            # quote, multibyte é (UTF-8 c3 a9), DEL 0x7f
            $reason = $doc.RootElement.GetProperty('reason').GetString()
            $expected = 'bad' + [char]1 + 'reason' + [char]2 + 'byte' + [char]0x1b + 'end' + [char]8 + [char]0x0c + [char]0x1f + "x`n" + "y`r" + "z`t" + 'w\' + 'q"v' + [char]0xe9 + 'z' + [char]0x7f
            Assert-Equal $expected $reason 'deny reason must round-trip byte-exact through the JSON'
            # (c) no raw C0 bytes remain in the output file except the single trailing
            # newline emit_deny adds — scan every byte but the last (review round: the old
            # scan exempted 0x0a anywhere, looser than this comment)
            $rawControls = @($raw[0..($raw.Length - 2)] | Where-Object { $_ -lt 0x20 })
            Assert-Equal 0 $rawControls.Count 'no raw C0 control bytes may remain except the single trailing newline'
            # NB: decimal literal — a bare 0x0a in argument mode binds as int 10 but its
            # [string] cast returns the token text "0x0a" (measured pwsh quirk), which
            # Assert-Equal's string comparison would fail spuriously
            Assert-Equal 10 $raw[$raw.Length - 1] 'output ends with the single newline emit_deny adds'
            # non-control characters pass through unescaped (not \uXXXX-escaped)
            Assert-True ($json.Contains([char]0xe9)) 'multibyte UTF-8 (é) passes through unescaped'
            Assert-True ($json.Contains([char]0x7f)) 'DEL 0x7f passes through unescaped'
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'L-15: Session-Context hook reports not-inside-a-work-tree outside a git repo' {
        # Regression test for audit finding L-15 (pre-fix: outside a git repo the hook swallowed
        # git's "not a git repository" error and emitted "Session context — branch: \n(clean
        # working tree)", claiming a clean tree that was never checked); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: check
        # git rev-parse --is-inside-work-tree OUTPUT (not just its exit code — a bare repo or
        # a .git dir exits 0 printing "false", measured in the slice-6a review round) first
        # and, outside a work tree, emit an honest "not inside a git work tree" context
        # instead of a clean-tree claim.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l15-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $hook = Join-Path $stackRoot 'stack/hooks/Session-Context.sh'
            Push-Location $t
            try {
                $out = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
            } finally { Pop-Location }
            $null = [System.Text.Json.JsonDocument]::Parse($out.Trim()) # output must be valid JSON
            Assert-True ($out.Contains('not inside a git work tree')) "outside a repo the hook must say branch/status are unavailable. output: $out"
            Assert-False ($out.Contains('(clean working tree)')) "outside a repo the hook must not claim a clean working tree. output: $out"
            # bare repo: rev-parse --is-inside-work-tree exits 0 printing "false" (measured) —
            # an exit-code-only guard passes here and re-emits the dishonest clean-tree claim
            $bare = Join-Path $t 'bare.git'
            & git init --bare -q $bare
            Assert-Equal 0 $LASTEXITCODE 'git init --bare'
            Push-Location $bare
            try {
                $outBare = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
            } finally { Pop-Location }
            Assert-True ($outBare.Contains('not inside a git work tree')) "in a bare repo the hook must say branch/status are unavailable. output: $outBare"
            Assert-False ($outBare.Contains('(clean working tree)')) "in a bare repo the hook must not claim a clean working tree. output: $outBare"
            # control: from the repo root the output still carries the current branch name
            # (skipped on a detached HEAD, where no branch name exists)
            $branch = (& git -C $stackRoot branch --show-current).Trim()
            if ($branch.Length -gt 0) {
                Push-Location $stackRoot
                try {
                    $outRepo = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
                } finally { Pop-Location }
                Assert-True ($outRepo.Contains($branch)) "inside the repo the hook must still report the current branch ($branch). output: $outRepo"
            }
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'engine auto-discovers the stack root from its own location (no -StackRoot)' {
        $aproj = Join-Path $tmp2 'autodisc'
        New-Item -ItemType Directory -Path $aproj -Force | Out-Null
        $out = Invoke-Bash $engine @('-ProjectRoot', $aproj, '-Map', $miniMap, '-DryRun') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "auto-discovery dry-run exit code. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-True $j.ok 'auto-discovery dry-run ok=true'
        Assert-Equal 0 $j.written 'dry run writes nothing'
    }

    Test-Case 'engine honors VIBE_STACK_ROOT when -StackRoot is absent' {
        $iso = Join-Path $tmp2 'iso-env'
        New-Item -ItemType Directory -Path $iso -Force | Out-Null
        Copy-Item -LiteralPath $engine -Destination (Join-Path $iso 'render-templates.sh')
        $iproj = Join-Path $iso 'proj'
        New-Item -ItemType Directory -Path $iproj | Out-Null
        $oldEnv = $env:VIBE_STACK_ROOT
        $env:VIBE_STACK_ROOT = ConvertTo-BashPath $stackRoot
        try {
            $out = Invoke-Bash (Join-Path $iso 'render-templates.sh') @('-ProjectRoot', $iproj, '-Map', $miniMap, '-DryRun') 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "VIBE_STACK_ROOT dry-run exit code. output: $out"
        } finally {
            $env:VIBE_STACK_ROOT = $oldEnv
        }
    }

    Test-Case 'engine exits 2 with a clear message when no stack root can be found' {
        $iso = Join-Path $tmp2 'iso-none'
        New-Item -ItemType Directory -Path $iso -Force | Out-Null
        Copy-Item -LiteralPath $engine -Destination (Join-Path $iso 'render-templates.sh')
        $iproj = Join-Path $iso 'proj'
        New-Item -ItemType Directory -Path $iproj | Out-Null
        $oldEnv = $env:VIBE_STACK_ROOT
        $env:VIBE_STACK_ROOT = ''
        try {
            $out = Invoke-Bash (Join-Path $iso 'render-templates.sh') @('-ProjectRoot', $iproj) 2>&1 | Out-String
            Assert-Equal 2 $LASTEXITCODE "expected exit 2 without a discoverable stack root. output: $out"
            Assert-True ($out -match 'stack root not found') "error must name the problem. output: $out"
        } finally {
            $env:VIBE_STACK_ROOT = $oldEnv
        }
    }

    Test-Case 'adopt mode (-Adopt): existing AGENTS.md is kept byte-identical and recorded in the manifest' {
        $aproj = Join-Path $tmp2 'adopt'
        New-Item -ItemType Directory -Path (Join-Path $aproj '.vibe') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $aproj 'AGENTS.md') -Value '# My hand-written AGENTS.md' -NoNewline
        $before = (Get-FileHash -LiteralPath (Join-Path $aproj 'AGENTS.md') -Algorithm SHA256).Hash.ToLowerInvariant()
        $out = Invoke-Bash $engine @('-ProjectRoot', $aproj, '-Adopt', '-Force') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "adopt render exit. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-Equal 1 $j.kept 'exactly one kept file (AGENTS.md)'
        Assert-True ($j.written -ge 100) "stack files still written, got $($j.written)"
        $after = (Get-FileHash -LiteralPath (Join-Path $aproj 'AGENTS.md') -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-Equal $before $after 'AGENTS.md byte-identical after adopt render'
        Assert-FileExists (Join-Path $aproj '.vibe/references/agents-md.stack-rendered.md')
        $m = Get-Content -LiteralPath (Join-Path $aproj '.vibe/manifest.json') -Raw | ConvertFrom-Json
        $e = @($m.files) | Where-Object { $_.path -eq 'AGENTS.md' }
        Assert-Equal 1 $e.Count 'manifest has an AGENTS.md entry'
        Assert-Equal 'template' ([string]$e[0].class) 'AGENTS.md recorded as class template'
        Assert-Equal $before ([string]$e[0].sha256) 'manifest sha256 = sha256 of the kept file'
    }

    Test-Case 'adopt dry-run writes nothing, reports kept=1, leaves AGENTS.md untouched' {
        $dproj = Join-Path $tmp2 'adopt-dry'
        New-Item -ItemType Directory -Path $dproj -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $dproj 'AGENTS.md') -Value 'hand-written' -NoNewline
        $out = Invoke-Bash $engine @('-ProjectRoot', $dproj, '-Map', $miniMap, '-Adopt', '-DryRun') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "adopt dry-run exit. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-Equal 1 $j.kept 'kept=1 in dry run too'
        Assert-Equal 0 $j.written 'dry run writes nothing'
        Assert-False (Test-Path -LiteralPath (Join-Path $dproj '.vibe')) 'no .vibe written in dry run'
        Assert-Equal 'hand-written' (Get-Content -LiteralPath (Join-Path $dproj 'AGENTS.md') -Raw) 'AGENTS.md untouched'
    }

    Test-Case 'adopt mode without an existing AGENTS.md fails clearly' {
        $nproj = Join-Path $tmp2 'adopt-none'
        New-Item -ItemType Directory -Path $nproj -Force | Out-Null
        $out = Invoke-Bash $engine @('-ProjectRoot', $nproj, '-Adopt') 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "adopt without AGENTS.md must fail. output: $out"
        Assert-True ($out -match 'adopt mode') "error must name adopt mode. output: $out"
    }

    Test-Case 'analyze-agents-md.sh reports present/missing/auto and exits 2 without a file' {
        $analyzer = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/analyze-agents-md.sh'
        $fixture = Join-Path $tmp2 'sample-AGENTS.md'
        @'
# Sample project

## What This Project Is
A demo tool.

- Run: pwsh -File tool.ps1
- Tests: Invoke-Pester -Path ./test (Pester 5.7.1)
- Default branch: master
- Protected: lib/
- Personas: code-reviewer, test-engineer
'@ | Set-Content -LiteralPath $fixture
        $out = Invoke-Bash $analyzer @($fixture, $stackRoot) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "analyzer exit. output: $out"
        $byName = @{}
        foreach ($i in ($out | ConvertFrom-Json)) { $byName[[string]$i.item] = $i }
        Assert-Equal 'present' ([string]$byName['PROJECT_PURPOSE'].status) 'purpose detected'
        Assert-Equal 'present' ([string]$byName['RUN_COMMAND'].status) 'run command detected'
        Assert-Equal 'present' ([string]$byName['TEST_COMMAND'].status) 'test command detected'
        Assert-Equal 'present' ([string]$byName['PROTECTED_DIR_LIST'].status) 'protected dirs detected'
        Assert-Equal 'present' ([string]$byName['PERSONA_NAMES'].status) 'personas detected'
        Assert-Equal 'auto' ([string]$byName['DEFAULT_BRANCH'].status) 'default branch auto-derived from git'
        Assert-Equal 'auto' ([string]$byName['LAYOUT'].status) 'layout auto'
        Assert-Equal 'missing' ([string]$byName['UNTRUSTED_INPUTS'].status) 'untrusted inputs missing'
        $out2 = Invoke-Bash $analyzer @((Join-Path $tmp2 'nope.md')) 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE 'missing AGENTS.md must exit 2'
    }

    Test-Case 'L-10: analyzer evidence containing a raw tab still strict-parses as JSON (json_esc)' {
        # Regression test for audit finding L-10 (pre-fix: json_esc escaped only backslash and
        # double-quote, so an evidence line containing a raw TAB byte made the analyzer's stdout
        # invalid JSON — strict parsers reject it at the raw 0x09); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: json_esc also escapes
        # \t \r \n and any remaining C0 control as \u00XX.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l10-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $analyzer = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/analyze-agents-md.sh'
            $fixture = Join-Path $t 'AGENTS.md'
            # one line matching the CONVENTIONS item pattern ('convention') with an interior TAB
            [System.IO.File]::WriteAllText($fixture, "convention:`tuse tabs here`n", [System.Text.UTF8Encoding]::new($false))
            $out = Invoke-Bash $analyzer @($fixture) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "analyzer exit. output: $out"
            # strict parse — pre-fix this throws on the raw 0x09 inside the evidence string
            $doc = [System.Text.Json.JsonDocument]::Parse($out)
            $arr = $doc.RootElement
            $evidence = $null
            for ($i = 0; $i -lt $arr.GetArrayLength(); $i++) {
                $el = $arr[$i]
                if ($el.GetProperty('item').GetString() -eq 'CONVENTIONS') {
                    $evidence = $el.GetProperty('evidence').GetString()
                }
            }
            Assert-True ($null -ne $evidence) 'CONVENTIONS entry must be present'
            Assert-Equal "line 1: convention:`tuse tabs here" $evidence 'CONVENTIONS evidence must round-trip with the tab intact'
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'L-11: analyzer exits 0 with complete JSON when HEAD is a symref outside refs/heads' {
        # Regression test for audit finding L-11 (pre-fix: under set -e the
        # b=$(git symbolic-ref --short refs/heads/HEAD || git branch --show-current) assignment
        # aborted the script when both git commands exit 128 — a repo whose .git/HEAD points
        # outside refs/heads still passes rev-parse --is-inside-work-tree, so the analyzer died
        # with exit 128 and truncated JSON on stdout); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: the assignment gets
        # a "|| true" so the analyzer exits 0 with complete JSON and DEFAULT_BRANCH "missing".
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l11-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $analyzer = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/analyze-agents-md.sh'
            $fixture = Join-Path $t 'AGENTS.md'
            [System.IO.File]::WriteAllText($fixture, "# demo`n", [System.Text.UTF8Encoding]::new($false))
            # broken repo: a valid work tree whose .git/HEAD is a symref outside refs/heads
            $broken = Join-Path $t 'broken-repo'
            New-Item -ItemType Directory -Path $broken | Out-Null
            & git -C $broken init -q .
            Assert-Equal 0 $LASTEXITCODE 'git init (broken repo)'
            Set-Content -LiteralPath (Join-Path $broken '.git/HEAD') -Value 'ref: refs/foo/bar'
            $out = Invoke-Bash $analyzer @($fixture, $broken) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "analyzer must exit 0 on a HEAD symref outside refs/heads. output: $out"
            $doc = [System.Text.Json.JsonDocument]::Parse($out)
            $arr = $doc.RootElement
            $status = $null
            $evidence = $null
            for ($i = 0; $i -lt $arr.GetArrayLength(); $i++) {
                $el = $arr[$i]
                if ($el.GetProperty('item').GetString() -eq 'DEFAULT_BRANCH') {
                    $status = $el.GetProperty('status').GetString()
                    $evidence = $el.GetProperty('evidence').GetString()
                }
            }
            Assert-Equal 'missing' $status 'DEFAULT_BRANCH must be "missing" when no branch can be derived'
            # review-round fix: the repo IS a git work tree here, only no branch is derivable —
            # the evidence text must not claim "not a git repo"
            Assert-Equal 'no branch derivable from git; interview asks' $evidence 'evidence text must not claim "not a git repo" on the no-branch-derivable path'
            # control: an intact repo still derives the branch automatically
            $ok = Join-Path $t 'ok-repo'
            New-Item -ItemType Directory -Path $ok | Out-Null
            & git -C $ok init -q .
            Assert-Equal 0 $LASTEXITCODE 'git init (control repo)'
            $out2 = Invoke-Bash $analyzer @($fixture, $ok) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "analyzer exit on an intact repo. output: $out2"
            $doc2 = [System.Text.Json.JsonDocument]::Parse($out2)
            $arr2 = $doc2.RootElement
            $status2 = $null
            for ($i = 0; $i -lt $arr2.GetArrayLength(); $i++) {
                $el = $arr2[$i]
                if ($el.GetProperty('item').GetString() -eq 'DEFAULT_BRANCH') {
                    $status2 = $el.GetProperty('status').GetString()
                }
            }
            Assert-Equal 'auto' $status2 'control: an intact repo still gives DEFAULT_BRANCH "auto"'
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D3: check-prerequisites.sh aborts below bash 5.2 (simulated) and passes on the host bash' {
        # Failing-first test for the bash floor (simplification plan Task 1.1): the optional
        # major/minor arguments simulate an older bash so the abort path is proven without
        # an old bash install; with no arguments the running bash's BASH_VERSINFO is checked.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        Assert-FileExists $check
        $skill = Get-Content -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/SKILL.md') -Raw
        Assert-True ($skill -match 'check-prerequisites\.sh') 'vibe-stack-init SKILL.md must run the prerequisite gate'
        $out = Invoke-Bash $check @('4', '4') 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "simulated bash 4.4 must abort. output: $out"
        Assert-True ($out -match 'bash >= 5\.2') "abort message must name the floor. output: $out"
        $out = Invoke-Bash $check @('5', '1') 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "simulated bash 5.1 must abort. output: $out"
        $out = Invoke-Bash $check @('5', '2') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "simulated bash 5.2 must pass. output: $out"
        $out = Invoke-Bash $check @('6', '0') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "simulated bash 6.0 must pass. output: $out"
        $out = Invoke-Bash $check @() 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "host bash must pass the gate. output: $out"
    }

    Test-Case 'ADR-008 D1: check-prerequisites.sh aborts when jq is absent from PATH, naming the per-OS install commands' {
        # Failing-first test for the jq gate (simplification plan Task 2.1). jq absence is
        # simulated with a restricted PATH holding only a git stub (the version check reads
        # BASH_VERSINFO internally and the script uses builtins only, so bash itself needs
        # no PATH entry). Portable: the stub is git.exe on Windows, an executable `git`
        # file elsewhere.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-jqgate-$([guid]::NewGuid())"
        $bin = Join-Path $t 'bin'
        New-Item -ItemType Directory -Path $bin | Out-Null
        try {
            $gitStub = Join-Path $bin $(if ($IsWindows) { 'git.exe' } else { 'git' })
            [System.IO.File]::WriteAllText($gitStub, '')
            if (-not $IsWindows) { & chmod +x $gitStub; Assert-Equal 0 $LASTEXITCODE 'chmod git stub' }
            $oldPath = $env:PATH
            try {
                $env:PATH = $bin
                $out = & $script:Bash $check 2>&1 | Out-String
                Assert-True ($LASTEXITCODE -ne 0) "jq-absent PATH must abort. output: $out"
                foreach ($cmd in 'winget install jqlang.jq', 'apt install jq', 'dnf install jq', 'brew install jq') {
                    Assert-True ($out.Contains($cmd)) "abort message must name '$cmd'. output: $out"
                }
            } finally {
                $env:PATH = $oldPath
            }
            # control: the REAL jq reachable on the restricted PATH passes the gate
            # (the gate runs a functional probe; see the present-but-non-functional jq
            # test below). Runs outside the restricted-PATH block and locates jq's dir
            # through bash, not pwsh Get-Command: the suite guarantees jq on PATH for
            # bash (every jq-path hook test depends on it), while pwsh's own PATH may
            # not list it depending on how the suite was launched.
            $ctl = Join-Path $t 'jqgate-control.sh'
            @'
#!/usr/bin/env bash
set -u
bin=$1; check=$2
jqdir=$(dirname "$(command -v jq)")
PATH="$bin:$jqdir" "$BASH" "$check"
printf 'rc=%s\n' "$?"
'@ | Set-Content -LiteralPath $ctl
            $o = Invoke-Bash $ctl @((ConvertTo-BashPath $bin), (ConvertTo-BashPath $check)) 2>&1 | Out-String
            Assert-True ($o -match 'rc=0') "git stub + real jq must pass the gate. output: $o"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D2: a jq-less runtime emits ONE system_message warning and fails open (no deny)' {
        # Pins the decided runtime behavior (plan section 12 decision 2): with jq
        # hidden from PATH, a guard hook emits exactly one system_message warning and
        # exits 0 WITHOUT denying — fail open per the hook contract. jq absence is
        # simulated by filtering jq's own directory out of PATH (on Windows that is
        # the WinGet Links dir, so the MSYS runtime dirs stay usable). The hook sources
        # lib.sh with builtins only, so no stub is needed on any platform.
        $proj = Join-Path $tmp2 'nojq-runtime'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $payloadFile = Join-Path $tmp2 'nojq-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"git push --force origin main"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'nojq-probe.sh'
        @'
#!/usr/bin/env bash
set -u
hook=$1; payloadFile=$2
jqdir=$(dirname "$(command -v jq)")
newpath=$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF "$jqdir" | paste -sd: -)
# precondition: the simulation is only valid when jq is actually hidden — an
# inseparable host layout must fail loud, not confusingly. The hook sources lib.sh
# with builtins only, so no dirname stub is needed on any platform.
if ( PATH="$newpath"; command -v jq >/dev/null 2>&1 ); then
  printf 'precondition-fail=jq-still-visible\n'
  exit 0
fi
printf 'precondition-ok=1\n'
out=$(PATH="$newpath" "$BASH" "$hook" < "$payloadFile" 2>/dev/null)
rc=$?
printf 'rc=%s\n%s\n' "$rc" "$out"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath $hook), (ConvertTo-BashPath $payloadFile)) 2>&1 | Out-String
        Assert-True ($o -match 'precondition-ok=1') "the no-jq simulation precondition must hold (jq hidden); an inseparable host layout fails here loudly instead of confusingly. output: $o"
        Assert-True ($o -match 'rc=0') "hook must exit 0 (fail open). output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a jq-less runtime must NOT deny (fail open), got: $o"
        Assert-Equal 1 ([regex]::Matches($o, '"system_message"')).Count "exactly ONE system_message warning expected, got: $o"
        Assert-True ($o -match 'jq is required') "the warning must name jq and the install commands, got: $o"
    }

    Test-Case 'ADR-008 D1: check-prerequisites.sh aborts when jq is present but NOT functional (functional probe)' {
        # Pins the functional jq probe (plan section 13, SA-M1): the presence-only gate
        # let a broken, too-old (jq < 1.6 has no -j flag), or no-op jq pass init, after
        # which every hook failed open SILENTLY — all JSON-based rules dead with no
        # warning. The probe asserts the OUTPUT, not just the exit status. Failing-first:
        # pre-fix the gate passed (exit 0) for both stub shapes below.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-jqprobe-$([guid]::NewGuid())"
        $bin = Join-Path $t 'bin'
        New-Item -ItemType Directory -Path $bin | Out-Null
        try {
            $gitStub = Join-Path $bin $(if ($IsWindows) { 'git.exe' } else { 'git' })
            [System.IO.File]::WriteAllText($gitStub, '')
            if (-not $IsWindows) { & chmod +x $gitStub; Assert-Equal 0 $LASTEXITCODE 'chmod git stub' }
            if ($IsWindows) {
                # a real PE that ignores its args and exits 1: present, executable, non-functional.
                # Failure-mode note: on some Windows versions the copied false.exe may fail via a
                # missing msys-2.0.dll rather than a clean exit 1 (Git's usr\bin is off the
                # restricted PATH) — the assertions hold either way; verified clean on this
                # host (no dialog, exit 1).
                $falseExe = (Get-Command false.exe -ErrorAction SilentlyContinue).Source
                if (-not $falseExe) { $falseExe = Join-Path (Split-Path $script:Bash) 'false.exe' }
                Assert-True (Test-Path $falseExe) 'false.exe must be available for the non-functional jq stub'
                Copy-Item -LiteralPath $falseExe -Destination (Join-Path $bin 'jq.exe')
            } else {
                $jqStub = Join-Path $bin 'jq'
                [System.IO.File]::WriteAllText($jqStub, "#!/bin/sh`nexit 1`n")
                & chmod +x $jqStub; Assert-Equal 0 $LASTEXITCODE 'chmod jq stub'
            }
            $oldPath = $env:PATH
            try {
                $env:PATH = $bin
                $out = & $script:Bash $check 2>&1 | Out-String
                Assert-True ($LASTEXITCODE -ne 0) "a present-but-non-functional jq must abort the gate. output: $out"
                Assert-True ($out -match 'WORKING jq') "the abort must name the functional-probe failure. output: $out"
                foreach ($cmd in 'winget install jqlang.jq', 'apt install jq', 'dnf install jq', 'brew install jq') {
                    Assert-True ($out.Contains($cmd)) "abort message must name '$cmd'. output: $out"
                }
            } finally {
                $env:PATH = $oldPath
            }
            # no-op shape: a jq that exits 0 WITHOUT output must also abort — the probe
            # asserts the output, not just the exit status (plan section 13).
            # Pre-fix the exit-status-only probe let this shape pass the gate. Runs as a
            # bash probe outside the restricted-PATH block (pwsh's PATH may not resolve
            # chmod/true.exe depending on how the suite was launched); the probe writes
            # and chmods the script stub itself and restricts PATH for the gate run.
            # Extensionless shebang scripts execute on Git Bash — proven by the
            # noisy/noop stub test below.
            $noopProbe = Join-Path $t 'noop-gate-probe.sh'
            @'
#!/usr/bin/env bash
set -u
bin=$1; check=$2
cat > "$bin/jq" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
exit 0
EOF
chmod +x "$bin/jq"
# prepend, not replace: the stub must shadow the real jq AND still execute (its
# shebang needs env to find bash) — a replaced PATH would abort for the wrong reason
out=$(PATH="$bin:$PATH" "$BASH" "$check" 2>&1)
printf 'rc=%s\n%s\n' "$?" "$out"
'@ | Set-Content -LiteralPath $noopProbe
            $o = Invoke-Bash $noopProbe @((ConvertTo-BashPath $bin), (ConvertTo-BashPath $check)) 2>&1 | Out-String
            Assert-True ($o -match 'rc=1') "a no-op jq (exit 0, no output) must abort the gate. output: $o"
            Assert-True ($o -match 'WORKING jq') "the abort must name the functional-probe failure. output: $o"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D2: a present-but-broken jq emits ONE system_message warning per hook run and fails open (no deny)' {
        # Pins the broken-jq runtime warning (plan section 13, SA-M1): pre-fix, a jq
        # that is on PATH but fails (too old for -j, corrupted install) made json_load
        # return 1 SILENTLY — every JSON-based rule dead, indistinguishable from
        # enforcement. json_load probes jq's environmental health on the failure path
        # and warns (same shape as the jq-missing warning) only when jq itself is
        # broken; an unparseable payload with a working jq stays silent (decided L-1,
        # pinned by the L-1 regression test). Failing-first: pre-fix the broken-jq run
        # emitted no system_message at all.
        $proj = Join-Path $tmp2 'brokenjq-runtime'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $payloadFile = Join-Path $tmp2 'brokenjq-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"git status"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'brokenjq-probe.sh'
        @'
#!/usr/bin/env bash
set -u
bin=$1; hook=$2; payloadFile=$3
mkdir -p "$bin"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    if ! command -v false.exe >/dev/null 2>&1; then printf 'precondition-fail=false.exe-missing\n'; exit 0; fi
    cp "$(command -v false.exe)" "$bin/jq.exe"
    ;;
  *)
    printf '#!/bin/sh\nexit 1\n' > "$bin/jq"
    chmod +x "$bin/jq"
    ;;
esac
printf 'precondition-ok=1\n'
out=$(PATH="$bin:$PATH" "$BASH" "$hook" < "$payloadFile" 2>/dev/null)
rc=$?
printf 'rc=%s\n%s\n' "$rc" "$out"
'@ | Set-Content -LiteralPath $probe
        $bin = Join-Path $proj 'bin'
        $o = Invoke-Bash $probe @($bin, (ConvertTo-BashPath $hook), (ConvertTo-BashPath $payloadFile)) 2>&1 | Out-String
        Assert-True ($o -match 'precondition-ok=1') "the broken-jq stub precondition must hold (false.exe available on Windows). output: $o"
        Assert-True ($o -match 'rc=0') "hook must exit 0 (fail open). output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a broken-jq runtime must NOT deny (fail open), got: $o"
        Assert-Equal 1 ([regex]::Matches($o, '"system_message"')).Count "exactly ONE system_message warning expected, got: $o"
        Assert-True ($o -match 'jq is required') "the warning must name jq and the install commands, got: $o"
    }

    Test-Case 'ADR-008 D1/D2: no-op and stdout-noisy broken jq stubs still warn (probes assert output, not just exit status)' {
        # Pins the probe hardening (plan section 13): the init gate and the
        # json_load health probe assert the probe OUTPUT ('1'), not only the exit
        # status, and the runtime probe runs unless the first record is the
        # demonstrated-working scope flag "0" — so a no-op jq (exit 0, no output) and
        # a stdout-noisy jq (emits garbage, then fails) both warn instead of failing
        # open silently. The noisy stub answers the gate probe correctly by design and
        # breaks only at runtime — the silent-fail-open shape from the SA-M1 finding.
        # Failing-first: pre-fix both shapes failed open with no system_message, and
        # the no-op shape passed the init gate.
        $lib = ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh')
        $check = ConvertTo-BashPath (Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh')
        $probe = Join-Path $tmp2 'jqstub-shapes-probe.sh'
        @'
#!/usr/bin/env bash
set -u
bin=$1; lib=$2; check=$3; shape=$4
mkdir -p "$bin"
if [[ $shape == noisy ]]; then
  cat > "$bin/jq" <<'EOF'
#!/usr/bin/env bash
input=$(cat)
case "$input" in
  *'"a":1'*) printf '1'; exit 0 ;;
  *) printf 'BANNER\n'; exit 1 ;;
esac
EOF
else
  cat > "$bin/jq" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
exit 0
EOF
fi
chmod +x "$bin/jq"
. "$lib"
out=$(PATH="$bin:$PATH" json_load tool_input command <<< '{"tool_input":{"command":"git status"}}')
rc=$?
warnings=$(printf '%s' "$out" | grep -c system_message)
PATH="$bin:$PATH" "$BASH" "$check" >/dev/null 2>&1
gaterc=$?
printf 'shape=%s rc=%s warnings=%s gate_rc=%s\n' "$shape" "$rc" "$warnings" "$gaterc"
'@ | Set-Content -LiteralPath $probe
        foreach ($shape in 'noisy', 'noop') {
            $bin = Join-Path $tmp2 "jqstub-$shape-bin"
            $o = Invoke-Bash $probe @((ConvertTo-BashPath $bin), $lib, $check, $shape) 2>&1 | Out-String
            Assert-True ($o -match "shape=$shape rc=1 warnings=1") "a $shape broken jq must emit exactly ONE warning and fail open (rc 1). output: $o"
            if ($shape -eq 'noop') {
                Assert-True ($o -match 'gate_rc=1') "a no-op jq must abort the init gate (output-asserting probe). output: $o"
            } else {
                Assert-True ($o -match 'gate_rc=0') "the noisy stub answers the gate probe correctly by design and passes init. output: $o"
            }
        }
    }

    Test-Case 'ADR-008 D1: json_load enforces its identifier contract for scope and keys' {
        # Pins the identifier-contract enforcement (plan section 13, CR-O1/SA-L3): the
        # documented contract "keys must be valid shell identifiers" was not enforced —
        # scope and keys are interpolated into the jq program text. json_load validates
        # both and returns 1 on violation. Failing-first: pre-fix a scope with a
        # trailing space extracted normally (rc 0) and a dotted key extracted a nested
        # value (rc 0, the printf -v identifier error being non-fatal).
        $probe = Join-Path $tmp2 'jsonload-contract-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1
. "$lib"
# herestrings, not pipelines: a pipeline would run json_load in a subshell and its
# JSON_* assignments would not propagate to this shell
json_load tool_input command <<< '{"tool_input":{"command":"git status"}}'
printf 'valid_rc=%s valid_val=%s\n' "$?" "$JSON_command"
json_load 'tool_input ' command <<< '{"tool_input":{"command":"git status"}}'
printf 'trailingscope_rc=%s\n' "$?"
json_load tool_input a.b <<< '{"tool_input":{"a":{"b":"nested"}}}'
printf 'dotkey_rc=%s\n' "$?"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh'))) 2>&1 | Out-String
        Assert-True ($o -match 'valid_rc=0 valid_val=git status') "the valid call must still work. output: $o"
        Assert-True ($o -match 'trailingscope_rc=1') "a scope violating the identifier contract must be rejected (rc 1). output: $o"
        Assert-True ($o -match 'dotkey_rc=1') "a key violating the identifier contract must be rejected (rc 1). output: $o"
    }

    Test-Case 'ADR-008 D1: json_load fails open cleanly when a decoded NUL inside a value would split a record' {
        # Pins the record-count invariant (plan section 13, CR-O2/SA-L2): a decoded
        # \u0000 inside a value acts as a record separator and misaligns every
        # subsequent value/PRESENT assignment. json_load checks the record count
        # against 1 + 2*keys and returns 1 on any mismatch. Failing-first: pre-fix the
        # NUL payload returned rc 0 with misassigned variables.
        $payloadFile = Join-Path $tmp2 'nul-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"git\u0000status"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'jsonload-nul-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1; payload=$2
. "$lib"
json_load tool_input command < "$payload"
printf 'nul_rc=%s\n' "$?"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh')), (ConvertTo-BashPath $payloadFile)) 2>&1 | Out-String
        Assert-True ($o -match 'nul_rc=1') "a NUL-split record must fail open cleanly (rc 1). output: $o"
    }

    Test-Case 'ADR-008 D3: check-prerequisites.sh rejects malformed simulated versions cleanly (usage exit 2)' {
        # Pins the simulated-version validation (plan section 13, CR-N1/N2): the numeric
        # regex allowed leading zeros ("08"), which (( )) reads as octal — an arithmetic
        # error that let the gate sail through (exit 0) instead of the clean usage exit.
        # The regex is now ^(0|[1-9][0-9]*)$; this pins the usage path (exit 2 + usage
        # message) for malformed input and the documented single-argument semantics.
        # Failing-first: pre-fix "08" passed the regex and the gate returned 0.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        $out = Invoke-Bash $check @('08', '0') 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "leading-zero major must be a usage error (exit 2). output: $out"
        Assert-True ($out -match 'usage:') "the usage message must print. output: $out"
        $out = Invoke-Bash $check @('x', '0') 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "non-numeric major must be a usage error (exit 2). output: $out"
        Assert-True ($out -match 'usage:') "the usage message must print. output: $out"
        # single-argument semantics (documented in the script header): the simulated
        # major pairs with the host's real minor version
        $out = Invoke-Bash $check @('4') 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "simulated major 4 must abort below the floor (exit 1). output: $out"
        Assert-True ($out -match 'bash >= 5\.2') "the abort must name the floor. output: $out"
    }

    Test-Case 'ADR-008 D1 pin: one jq call site in lib.sh, one json_load call per parsing hook, no deleted-helper leftovers' {
        # Structural pin for the single-pass extraction (plan D1/D3): lib.sh must
        # contain exactly one jq extraction invocation plus the one functional probe
        # (failure path only) and the one command -v jq presence gate, each parsing
        # hook template must call json_load exactly once, and no reference to the
        # deleted awk-era helpers may remain in the hook sources. Occurrence counts,
        # not line counts: two invocations on one line must not count as one.
        $libRaw = Get-Content -LiteralPath (Join-Path $stackRoot 'stack/hooks/lib.sh') -Raw
        $codeText = (@($libRaw -split "`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        Assert-Equal 1 ([regex]::Matches($codeText, [regex]::Escape('jq -j "'))).Count "exactly one jq extraction invocation expected in lib.sh"
        Assert-Equal 1 ([regex]::Matches($codeText, [regex]::Escape("jq -e -j '1'"))).Count "exactly one jq functional probe expected in lib.sh (runs on the failure path only)"
        Assert-Equal 1 ([regex]::Matches($codeText, 'command -v jq')).Count "exactly one jq presence gate expected in lib.sh"
        Assert-Equal 0 ([regex]::Matches($codeText, 'jq -(r|c)\b')).Count "no old-style jq invocation forms may remain in lib.sh"
        Assert-Equal 1 ([regex]::Matches($codeText, 'jq -e\b')).Count "the only jq -e usage may be the functional probe literal (a future jq -e extraction without -j must not evade the pins)"
        foreach ($t in 'Guard-Shell-Command', 'Guard-Git-Commit', 'Validate-Subagent-Spawn', 'Review-Verdict-Notice') {
            $lines = Get-Content -LiteralPath (Join-Path $stackRoot "templates/hooks/$t.sh.template")
            $calls = @($lines | Where-Object { $_ -notmatch '^\s*#' -and $_ -match '\bjson_load\b' })
            Assert-Equal 1 $calls.Count "$t must call json_load exactly once, got: $($calls -join ' | ')"
        }
        $leftover = @()
        foreach ($dir in 'stack/hooks', 'templates/hooks') {
            $leftover += Get-ChildItem -LiteralPath (Join-Path $stackRoot $dir) -File |
                Select-String -Pattern 'json_get_str|json_extract_obj|json_has_key|json_get_str_top|_JSON_TOPSCAN' |
                ForEach-Object { "$($_.Path):$($_.LineNumber)" }
        }
        Assert-Equal 0 $leftover.Count "deleted JSON helpers still referenced: $($leftover -join '; ')"
    }

    Test-Case 'Task 3.1 pin: no external-spawn leftovers (cat/head/sed/grep/dirname/awk/tr/cut/wc) in hook hot paths' {
        # Failing-first pin for the spawn reduction (simplification plan Task 3.1
        # acceptance): one hook run may spawn at most the jq call plus git where
        # needed — no cat/head/sed/grep/dirname (or the S2 awk/tr/cut/wc) may remain
        # in the hook sources. Code lines only (full-line comments excluded); the
        # patterns match command positions ($(), pipes, line starts, backticks,
        # command-prefixed) plus dirname anywhere (the lib.sh source line) and grep
        # as a command word.
        $hits = @()
        foreach ($dir in 'stack/hooks', 'templates/hooks') {
            foreach ($f in Get-ChildItem -LiteralPath (Join-Path $stackRoot $dir) -File) {
                $text = (@(Get-Content -LiteralPath $f.FullName | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
                foreach ($pattern in @(
                    '\$\(\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '\|\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '^\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\s',
                    '`\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '\bcommand\s+(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '\bdirname\b',
                    '\bgrep\s'
                )) {
                    foreach ($m in [regex]::Matches($text, $pattern, [System.Text.RegularExpressions.RegexOptions]::Multiline)) {
                        $hits += "$($f.Name): $($m.Value.Trim())"
                    }
                }
            }
        }
        Assert-Equal 0 $hits.Count "external-spawn leftovers in hook hot paths: $($hits -join '; ')"
    }

    Test-Case 'Task 3.1 pin: regex_escape output stays byte-identical (builtin parity guard)' {
        # Parity pin for the builtin regex_escape (plan Task 3.1): the escaped output
        # must remain byte-identical to the previous sed form so deny patterns see the
        # same text. Green before and after the rewrite — it guards the rewrite; the
        # failing-first pin for the task is the spawn audit above.
        $probe = Join-Path $tmp2 'regex-escape-parity-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1
. "$lib"
while IFS= read -r t; do
  printf '%s => %s\n' "$t" "$(regex_escape "$t")"
done <<'EOF'
main
feature-x
a.b
a*b
x[.]y
C:\path
a&b
we!rd
a/b
fix/bash-surface
^
$
(
)
{
}
?
+
|
a\.b
x[y
a|b&c
EOF
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh'))) 2>&1 | Out-String
        $o = $o -replace "`r`n", "`n" # the bash->pwsh pipeline delivers CRLF; normalize before line-anchored matching
        foreach ($pair in @(
            'main => main', 'feature-x => feature-x', 'a.b => a\.b', 'a*b => a\*b',
            'x[.]y => x\[\.\]y', 'C:\path => C:\\path', 'a&b => a\&b', 'we!rd => we!rd',
            'a/b => a/b', 'fix/bash-surface => fix/bash-surface',
            '^ => \^', '$ => \$', '( => \(', ') => \)', '{ => \{', '} => \}',
            '? => \?', '+ => \+', '| => \|',
            'a\.b => a\\\.b', 'x[y => x\[y', 'a|b&c => a\|b\&c'
        )) {
            # line-anchored: a regression that appends a suffix to the escaped output must fail
            Assert-True ($o -match "(?m)^$([regex]::Escape($pair))$") "regex_escape parity: expected line '$pair'. output: $o"
        }
    }

    Test-Case 'Task 3.1 pin: Session-Context truncates status at 50 entries with the total count' {
        # Parity pin for the builtin head/grep replacement (plan Task 3.1): with more
        # than 50 status entries the hook must emit exactly 50 status lines plus the
        # "... (N entries total)" marker. Green before and after the rewrite. File
        # names are zero-padded so alphabetical order equals numeric order.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-sctx-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            & git init -q $t
            Assert-Equal 0 $LASTEXITCODE 'git init'
            for ($i = 1; $i -le 60; $i++) {
                [System.IO.File]::WriteAllText((Join-Path $t ("file{0:00}.txt" -f $i)), 'x')
            }
            $hook = Join-Path $stackRoot 'stack/hooks/Session-Context.sh'
            Push-Location $t
            try {
                $out = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
            } finally { Pop-Location }
            $doc = [System.Text.Json.JsonDocument]::Parse($out.Trim()) # output must be valid JSON
            $ctx = $doc.RootElement.GetProperty('hook_specific_output').GetProperty('additional_context').GetString()
            Assert-True ($ctx.Contains('(60 entries total)')) "the truncation marker must carry the total count. context: $ctx"
            $statusLines = @($ctx -split "`n" | Where-Object { $_ -match '^\?\? file\d\d\.txt$' })
            Assert-Equal 50 $statusLines.Count "exactly 50 status lines expected after truncation. context: $ctx"
            Assert-True ($ctx.Contains('file50.txt')) "the 50th entry must survive truncation. context: $ctx"
            Assert-False ($ctx.Contains('file51.txt')) "the 51st entry must be cut. context: $ctx"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D3 pin: no bash <= 4.3 empty-array idiom ([@]+ form) remains in hooks, lib.sh or init scripts' {
        # Grep audit pinned as a test (simplification plan Task 1.1 acceptance): the L-14
        # compatibility idiom is dead weight under the bash >= 5.2 floor. The pattern
        # matches the idiom's "[@]+" marker in code and prose alike, so comments must not
        # quote it either.
        $hits = @()
        foreach ($dir in 'templates', 'stack', 'skills') {
            $hits += Get-ChildItem -LiteralPath (Join-Path $stackRoot $dir) -Recurse -File |
                Where-Object { $_.Extension -in '.sh', '.template', '.md' } |
                Select-String -Pattern '\[@\]\+' |
                ForEach-Object { "$($_.Path):$($_.LineNumber): $($_.Line.Trim())" }
        }
        Assert-Equal 0 $hits.Count "empty-array idiom sites remain: $($hits -join '; ')"
    }

    Test-Case 'DENY_PUSH_SAMPLES default follows DEFAULT_BRANCH — rendered guard suite passes with master' {
        $mproj = Join-Path $tmp2 'master-branch'
        New-Item -ItemType Directory -Path $mproj -Force | Out-Null
        $vals = Join-Path $tmp2 'master-values.json'
        @{ DEFAULT_BRANCH = 'master' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-ProjectRoot', $mproj, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $gt = Get-Content -LiteralPath (Join-Path $mproj 'test/vibe-config.tests.sh') -Raw
        Assert-True ($gt -match 'git push origin master') 'deny_push sample must use the default branch (master)'
        Assert-False ($gt -match 'git push origin main') 'no stale main sample may remain'
        & git -C $mproj init -q .
        Push-Location $mproj
        try {
            $suite = Invoke-BashArgs @((Join-Path $mproj 'test/vibe-config.tests.sh')) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "rendered guard suite must pass with DEFAULT_BRANCH=master. output: $suite"
        } finally { Pop-Location }
    }

    Test-Case 'L-7: an empty DENY_SHELL_SAMPLES render fails the rendered guard suite (non-zero exit, output names the empty-list guard)' {
        # Regression test for audit finding L-7 (pre-fix: the sample assertions compare
        # count-vs-count, so an empty rendered sample list passed vacuously 0==0 —
        # measured: render with DENY_SHELL_SAMPLES="" and the rendered suite exits 0 with
        # 'PASS guard-shell denies every DENY_SHELL_SAMPLES command'); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: a
        # '<list> renders at least one sample' guard (mirroring the existing
        # deny_shell_raw_samples guard) is asserted before every count-vs-count sample
        # assertion. Full render with the list emptied, then run the rendered suite.
        $proj = Join-Path $tmp2 'l7-empty-deny-shell'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l7-empty-deny-shell-values.json'
        @{ DENY_SHELL_SAMPLES = '' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $suitePath = Join-Path $proj 'test/vibe-config.tests.sh'
        Assert-FileExists $suitePath
        & git -C $proj init -q .
        Push-Location $proj
        try {
            $run = Invoke-BashArgs @($suitePath) 2>&1 | Out-String
            $code = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-True ($code -ne 0) "the rendered suite must fail on an empty DENY_SHELL_SAMPLES (pre-fix: vacuous pass, exit 0). output: $run"
        Assert-True ($run -match 'deny_shell') "suite output must name the empty deny_shell list guard. output: $run"
        Assert-True ($run -match 'renders at least one sample') "suite output must name the empty-list guard. output: $run"
    }

    Test-Case 'L-7 pin: a default render (no -Values) passes the rendered guard suite (exit 0)' {
        # Pin (passes pre- and post-fix): the default sample lists are non-empty, so the
        # new empty-list guards must not fire and the rendered suite stays green. Also
        # adds a pure-defaults (no -Values) rendered-suite run. (The audit doc marks the
        # L-8 sub-claim 'default-branch render's guard suite never executed' as stale —
        # covered since 50603bb by the DEFAULT_BRANCH=master suite test; the gap closed
        # here is the no-Values default render.)
        $proj = Join-Path $tmp2 'l7-default'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $suitePath = Join-Path $proj 'test/vibe-config.tests.sh'
        Assert-FileExists $suitePath
        & git -C $proj init -q .
        Push-Location $proj
        try {
            $run = Invoke-BashArgs @($suitePath) 2>&1 | Out-String
            $code = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-Equal 0 $code "the default rendered suite must pass. output: $run"
    }

    Test-Case 'FORBIDDEN_PATTERN_LIST accepts comma-separated patterns and denies a staged match' {
        $rproj = Join-Path $tmp2 'patterns'
        New-Item -ItemType Directory -Path $rproj -Force | Out-Null
        $vals = Join-Path $tmp2 'patterns-values.json'
        @{ FORBIDDEN_PATTERN_LIST = '^out/, \.pdf$, \.xlsx?$'; FIXTURE_DIR_LIST = 'test/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $rproj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $rproj '.vibe/hooks/Guard-Git-Commit.sh'
        $null = Invoke-BashArgs @('-n', $hook) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE 'rendered hook must pass bash -n with a comma-separated pattern list'
        & git -C $rproj init -q .
        & git -C $rproj config user.email t@e.c
        & git -C $rproj config user.name t
        Set-Content -LiteralPath (Join-Path $rproj 'x.pdf') -Value 'x' -NoNewline
        & git -C $rproj add -- x.pdf
        Push-Location $rproj
        try {
            $o = ('{"tool_input":{"command":"git commit -m x"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "comma-separated .pdf$ pattern must deny staged x.pdf, got: $o"
        } finally { Pop-Location }
    }

    Test-Case 'rendered guard-shell denies M-1 force-push bypasses (quote concatenation, git global options)' {
        # M-1 deny-matrix bypass class: pre-fix, the force-push rule matched the literal
        # command string, so bash quote concatenation (--''force / --""force, which bash
        # joins into --force) and git global options (-C / --git-dir / -c before push)
        # hid the force push from it.
        $proj = Join-Path $tmp2 'm1-shell-bypass'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        # single-quoted pwsh strings keep "" literal; the double-quoted one keeps '' literal
        $denyCmds = @(
            "git push --''force origin main",
            'git push --""force origin main',
            'git -C sub push --force origin main',
            'git --git-dir=x push --force origin main',
            'git -c x=y push --force origin main',
            'git -P push --force origin main',
            'git -p push --force origin main',
            'git --no-optional-locks push --force origin main',
            'git --no-lazy-fetch push --force origin main',
            'git --no-advice push --force origin main'
        )
        foreach ($cmd in $denyCmds) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        # allow controls; 'git -C push --force status' pins the mandatory-argument
        # design: git consumes 'push' as the -C argument, so no push executes and the
        # pattern must not read it as one (ERE-backtracking false-positive guard)
        foreach ($cmd in @('git status', 'git push origin feature-x', 'git -C sub status', 'git -C push --force status')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'rendered guard-git-commit denies M-1 push-to-default-branch bypasses (git global options)' {
        # M-1: pre-fix, the push rule anchored on 'git push', so git global options
        # (-C / --git-dir / -c) between git and push hid a push to the default branch
        # (main) from it.
        $proj = Join-Path $tmp2 'm1-git-bypass'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        foreach ($cmd in @('git -C sub push origin main', 'git --git-dir=x push origin main', 'git -c x=y push origin main', 'git -P push origin main', 'git -p push origin main', 'git --no-optional-locks push origin main', 'git --no-lazy-fetch push origin main', 'git --no-advice push origin main')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        # allow controls; the 'git -C push ...' pair pins the mandatory-argument
        # design: git consumes 'push' as the -C argument (no push executes), so the
        # pattern must not read it as the subcommand (backtracking false-positive guard)
        foreach ($cmd in @('git push origin feature-x', 'git -C sub push origin feature-x', 'git -C sub status', 'git -C push status', 'git -C push origin main')) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'slice 10 M-9: guard-shell force-push rule is separator-safe' {
        # M-9 (docs/analyses/bash-project-surface-audit.md): the force-push rule's .*
        # between push and the force flag crossed ; / && / | separators, denying benign
        # compounds whose later segment merely mentions --force (measured pre-fix:
        # 'git push origin feature-x && echo --force' -> DENY). Fix under test: the gap
        # is bounded like Guard-Git-Commit's push rule ([^|;&]*). Newline does NOT bound
        # the gap — patterns are stored one per line in the hook's $rules string, so a
        # literal newline cannot appear in a pattern, and excluding [[:cntrl:]] would
        # open a tab-separated bypass — json_load truncates the command at the first
        # line on every machine now (jq-only parsing, ADR-008 D1); a jq-less runtime
        # fails open before any rule runs (ADR-008 D2), so the old jq-absent-only
        # over-deny residual is moot.
        $proj = Join-Path $tmp2 'm9-shell-separators'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        foreach ($cmd in @(
            'git push --force origin main',
            'git push -f origin main',
            "git push --''force origin main",
            'git push --""force origin main',
            'git -C sub push --force origin main',
            'git --git-dir=x push --force origin main',
            'git push origin feature-x && git push --force origin main'
        )) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        foreach ($cmd in @(
            'git push origin feature-x && echo --force',
            'git push origin feature-x; echo --force',
            'git push origin feature-x | grep --force',
            'git push origin feature-x && echo done',
            'git -C push --force status'
        )) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-Equal 0 $LASTEXITCODE "hook must exit 0 (no crash-fail-open) on allow probe: '$cmd'"
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign compound must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'slice 10 M-10: guard-git-commit denies refspec-less pushes' {
        # M-10 (audit doc; scope decided by human 2026-12-22): bare 'git push' and
        # 'git push <remote>' with no refspec push to the upstream — on the default
        # branch with an upstream that is the default branch, bypassing the
        # push-to-default rule (measured pre-fix: 'git push' -> ALLOW). Fix under
        # test: a new rule denies a push SEGMENT (bounded by | ; & or a newline) that
        # carries at most one non-flag word. It matches against the command plus a
        # newline sentinel: on MSYS2/newlib a \> word boundary matching at
        # end-of-string cannot be followed by a $ assertion (measured on this host),
        # and the sentinel makes the segment bound match a real byte on every regex
        # engine. The word count excludes flag arguments of the argument-taking
        # push options (-o/--push-option/--receive-pack/--exec/--recurse-submodules,
        # mandatory-argument pairs), redirection tokens (2>/dev/null, 2>&1, >log)
        # and #-comments (# joins the segment bound class) — measured bypasses of
        # the first version ('git push -o ci.skip origin', 'git push origin # note',
        # 'git push origin 2>/dev/null' each executed a real refspec-less push while
        # every guard allowed). Accepted consequences (documented in the hook):
        # single-operand refspec-only pushes ('git push <branch>') and flag-only
        # forms like 'git push --tags' deny (textually indistinguishable from the
        # decided deny scope); 'git push --repo=<remote> <refspec>' denies (--repo
        # counts as a plain flag; its space form allows correctly); commands merely
        # mentioning 'git push' deny whenever the text after 'push' up to the next
        # segment bound forms at most one operand word — including most quoted
        # mentions; only a quote immediately adjacent after 'push' blocks the match
        # (mention class, fail-closed, same as the existing rules; human decision
        # 2026-12-22).
        $proj = Join-Path $tmp2 'm10-git-norefspec'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        foreach ($cmd in @(
            'git push',
            'git push origin',
            'git -C sub push',
            'git -C sub push origin',
            'git push --force',
            'git push --force origin',
            'git push --all',
            'git push -o ci.skip origin',
            'git push --receive-pack /tmp/rp origin',
            'git push --recurse-submodules check origin',
            'git push origin # note',
            'git push origin 2>/dev/null',
            'git push origin 2>&1 | tee /tmp/pushlog',
            'git push --repo origin',
            'git push "origin"',
            'git commit -m "fix git push docs"',
            'echo "git push now"',
            # regression pin for the PRE-EXISTING push-to-default rule (two operands,
            # so the M-10 rule itself allows this; the older rule denies it)
            'git push origin main'
        )) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        foreach ($cmd in @(
            'git push origin feature-x',
            'git -C sub push origin feature-x',
            'git push -u origin feature-x',
            'git push --delete origin feature-x',
            'git push origin feature-x 2>&1 | tee /tmp/log',
            'git push -o ci.skip origin feature-x',
            'git push origin feature-x # ship it',
            'git push --repo origin feature-x',
            'echo "git push"',
            'git -C push status',
            'git -C push origin main',
            'git status'
        )) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-Equal 0 $LASTEXITCODE "hook must exit 0 (no crash-fail-open) on allow probe: '$cmd'"
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
        # multi-line probes: the JSON wire form carries the newline as \n; json_load
        # truncates the value at the first line on every machine (jq-only parsing,
        # ADR-008 D1), so the line-1 segment is what every rule sees.
        foreach ($cmd in @("git push`necho hi", "git push origin`necho hi")) {
            $jsonCmd = $cmd -replace '\\', '\\' -replace '"', '\"' -replace "`n", '\n'
            $payload = '{"tool_input":{"command":"' + $jsonCmd + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for multi-line '$cmd', got: $o"
        }
        foreach ($cmd in @("git push origin feature-x`necho hi")) {
            $jsonCmd = $cmd -replace '\\', '\\' -replace '"', '\"' -replace "`n", '\n'
            $payload = '{"tool_input":{"command":"' + $jsonCmd + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign multi-line command must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'slice 10 M-11: guard-shell rm root-delete covers multi-char dot targets' {
        # M-11 (audit doc; scope confirmed by human 2026-12-22): the target
        # alternation matched a single trailing character class, so multi-char dot
        # targets slipped through (measured pre-fix: rm -rf ./, ./* , ./.git, .., ../,
        # ../.. -> ALLOW while . / ~ -> DENY; '..' deletes the parent directory).
        # Fix under test: the alternation consumes whole target words — bare . and
        # .., all ./- and ../-prefixed targets, dot-globs (.* ..*), /* , ~ plus ~/
        # and ~/*, and multi-slash roots (//+). Approved consequence: 'rm -rf ./build'
        # denies (workaround: drop the ./ prefix; 'rm -rf build/' stays allowed).
        # Out of scope, recorded as proposed L-20/L-21 in the audit doc: long-option
        # flag clusters ('rm --recursive --force .') and trailing tokens
        # ('rm -rf . # comment') still allow.
        $proj = Join-Path $tmp2 'm11-shell-rm-dots'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        foreach ($cmd in @(
            'rm -rf .',
            'rm -rf /',
            'rm -rf ~',
            'rm -rf *',
            'rm -rf ./',
            'rm -rf ./*',
            'rm -rf ./.git',
            'rm -rf ..',
            'rm -rf ../',
            'rm -rf ../..',
            'rm -rf .*',
            'rm -rf ~/',
            'rm -rf ~/*',
            'rm -rf //',
            'rm -rf /*',
            'rm -rf //*',
            'rm -rf ./build'
        )) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $o"
        }
        foreach ($cmd in @(
            'rm -rf build/',
            'rm -rf build',
            'rm -rf .gitignore',
            'rm -rf ..foo',
            'rm -rf ~/build',
            'rm -rf /tmp',
            'rm -rf /tmp/*',
            'rm file.txt',
            'rm -v file.txt'
        )) {
            $payload = '{"tool_input":{"command":"' + ($cmd -replace '"', '\"') + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-Equal 0 $LASTEXITCODE "hook must exit 0 (no crash-fail-open) on allow probe: '$cmd'"
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "benign command must pass: '$cmd', got: $o"
        }
    }

    Test-Case 'rendered guard-git-commit denies a staged non-ASCII forbidden file (M-2 quotePath bypass)' {
        # M-2: git diff --cached --name-only quotePath-mangles a non-ASCII name into
        # "d\303\241ta.log" -- the surrounding quotes defeat the $ anchors, so the always-on
        # \.log$ pattern never sees the raw name. The hook lists staged files
        # NUL-separated (-z) so the patterns match the real path. core.quotePath is pinned
        # to its default true so the fixture is deterministic. Control: the same name with
        # a non-forbidden extension must stay allowed (over-denial guard).
        $proj = Join-Path $tmp2 'm2-quotepath'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        & git -C $proj init -q .
        & git -C $proj config user.email t@e.c
        & git -C $proj config user.name t
        & git -C $proj config core.quotePath true
        # construct the non-ASCII name from a char code to keep this file pure ASCII
        $forbiddenName = 'd' + [char]0xE1 + 'ta.log'
        $allowedName = 'd' + [char]0xE1 + 'ta.txt'
        Set-Content -LiteralPath (Join-Path $proj $forbiddenName) -Value 'x' -NoNewline
        & git -C $proj add -- $forbiddenName
        Push-Location $proj
        try {
            $o = ('{"tool_input":{"command":"git commit -m test"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "staged non-ASCII .log file must be denied (quotePath must not hide it), got: $o"
        } finally { Pop-Location }
        & git -C $proj rm --cached -q -- $forbiddenName
        Remove-Item -LiteralPath (Join-Path $proj $forbiddenName) -Force
        Set-Content -LiteralPath (Join-Path $proj $allowedName) -Value 'x' -NoNewline
        & git -C $proj add -- $allowedName
        Push-Location $proj
        try {
            $o = ('{"tool_input":{"command":"git commit -m test"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "non-forbidden staged file must stay allowed (over-denial guard), got: $o"
        } finally { Pop-Location }
    }

    Test-Case 'L-2: guard-shell denies a force push hidden behind a decoy top-level command key' {
        # Regression test for audit finding L-2 (pre-fix: lib.sh json_get_str reads the
        # FIRST key occurrence anywhere in the payload, so a decoy top-level "command"
        # shadowed tool_input.command and the guard matched the benign decoy — measured
        # allow-bypass); see docs/analyses/bash-project-surface-audit.md. The fix under
        # test: the hooks scope extraction to the tool_input object (json_get_str itself
        # stays unchanged). Tested at hook-behavior level via the rendered hook.
        $proj = Join-Path $tmp2 'l2-shell-shadow'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"command":"git status","tool_input":{"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a decoy top-level command key must not shadow tool_input.command — the force push must deny, got: $o"
    }

    Test-Case 'L-2 pins: guard-shell denies a direct force push and allows git status' {
        # Pins (pass pre- and post-fix): without a decoy key the extraction is unambiguous,
        # so the direct force push denies and the benign command stays allowed.
        $proj = Join-Path $tmp2 'l2-shell-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "direct force push must deny (pin), got: $o"
        $o = '{"tool_input":{"command":"git status"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "git status must stay allowed (pin), got: $o"
    }

    Test-Case 'L-2: guard-git-commit denies a push to the default branch hidden behind a decoy top-level command key' {
        # L-2 on the git hook (pre-fix: the decoy top-level "command" shadowed
        # tool_input.command, so 'git push origin main' — default branch main — was seen as
        # the benign 'git status' and allowed); see
        # docs/analyses/bash-project-surface-audit.md.
        $proj = Join-Path $tmp2 'l2-git-shadow'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $o = '{"command":"git status","tool_input":{"command":"git push origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a decoy top-level command key must not shadow tool_input.command — the push to main must deny, got: $o"
    }

    Test-Case 'L-2 pins: guard-git-commit denies a push to main and allows a push to a feature branch' {
        # Pins (pass pre- and post-fix): the push-to-default-branch rule fires on the real
        # tool_input.command and stays silent for a feature-branch push.
        $proj = Join-Path $tmp2 'l2-git-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"command":"git push origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "push to the default branch must deny (pin), got: $o"
        $o = '{"tool_input":{"command":"git push origin feature-x"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "push to a feature branch must stay allowed (pin), got: $o"
    }

    Test-Case 'L-2 review round: guard-shell denies a force push hidden behind a NESTED decoy key inside tool_input' {
        # Review-round regression (security-auditor MEDIUM): the legacy anywhere-
        # extraction still took the first TEXTUAL occurrence inside the scoped text,
        # so a decoy key NESTED in tool_input that appears before the real depth-1
        # key was inspected instead of it (under-deny, measured). The fix under
        # test: depth-1 reads after scoping — since ADR-008 D1 json_load reads
        # .tool_input.command directly with one strict-parser jq call, so only the
        # direct key is inspected (structural, not scanner-based).
        $proj = Join-Path $tmp2 'l2r-shell-nested'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"aaa":{"command":"git status"},"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "an object-nested decoy command must not shadow the depth-1 tool_input.command — the force push must deny, got: $o"
        $o = '{"tool_input":{"list":[{"command":"git status"}],"command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "an array-nested decoy command must not shadow the depth-1 tool_input.command — the force push must deny, got: $o"
    }

    Test-Case 'L-2 review round: guard-git-commit denies a push to main hidden behind a nested decoy inside tool_input' {
        # Same review-round class on the git hook (nested decoy inspected instead of
        # the depth-1 tool_input.command pre-fix, measured allow-bypass).
        $proj = Join-Path $tmp2 'l2r-git-nested'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"aaa":{"command":"git status"},"command":"git push origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a nested decoy command must not shadow the depth-1 tool_input.command — the push to main must deny, got: $o"
    }

    Test-Case 'L-2 review round: spawn hook reads depth-1 keys, not nested decoys inside tool_input' {
        # Review-round class on Validate-Subagent-Spawn: a nested decoy config_name or
        # message textually preceding the depth-1 key was inspected instead of it
        # (measured allow-bypass for an unknown name and a short message).
        $proj = Join-Path $tmp2 'l2r-spawn-nested'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"aaa":{"config_name":"code-reviewer"},"config_name":"nosuchpersonax","message":"Review the diff of the last commit and return the expected report."}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a nested decoy config_name must not shadow the depth-1 key — the unknown name must deny, got: $o"
        $o = '{"tool_input":{"aaa":{"message":"Review the diff of the last commit and return the expected report."},"message":"hi"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a nested decoy message must not shadow the depth-1 key — the short message must deny, got: $o"
    }

    Test-Case 'L-2 review round: no tool_input object means silent allow for the guard hooks (fail-open relaxation vs HEAD)' {
        # Behavior change vs HEAD, verified at HEAD (comment-hunter round): at HEAD the
        # hook inspected a top-level command key and could DENY; post-fix the scoped
        # extraction is empty when no tool_input object exists and the guards stay
        # silent — a top-level command key alone must NOT be inspected. Must stay green.
        foreach ($mapName in @('reducedMapShell', 'reducedMapGit')) {
            $proj = Join-Path $tmp2 "l2r-noti-$mapName"
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', (Get-Variable -Name $mapName -ValueOnly)) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "render exit ($mapName). output: $out"
            $hookName = if ($mapName -eq 'reducedMapShell') { 'Guard-Shell-Command.sh' } else { 'Guard-Git-Commit.sh' }
            $hook = Join-Path $proj ".vibe/hooks/$hookName"
            Assert-FileExists $hook
            $o = '{"command":"git push --force origin main"}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "no tool_input object must mean silent allow, not a top-level-key inspection ($hookName), got: $o"
        }
    }

    Test-Case 'L-1 review round: garbage-wrapped payload with a brace-matched tool_input fails open silent' {
        # Pins the strict-parser silent class: jq (the only parser since ADR-008 D1)
        # rejects the garbage-wrapped payload, json_load returns 1 and the hook fails
        # open silent — the parsed-but-invalid rules (empty config_name -> deny) do
        # NOT apply to unparseable input. Measured on the jq path on Debian 12
        # (jq 1.6, 2026-12-22) and on this host (jq 1.8.2). The old awk-scanner
        # behavior (a brace-matched tool_input inside garbage wrapper text still
        # judged by policy) is deleted with the fallback.
        $proj = Join-Path $tmp2 'l1r-garbage-wrap'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = 'xxx{"tool_input":{"config_name":"","message":"Review the diff of the last commit and return the expected report."}}yyy' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a garbage-wrapped payload is unparseable and must fail open silent, got: $o"
    }

    Test-Case 'L-1 review round: json_load PRESENT flag requires real key position (no false present on malformed input)' {
        # Review-round unit test (security-auditor LOW), rewritten for the jq-only
        # lib.sh (ADR-008 D1): the old awk scanner matched a VALUE string followed by
        # a colon as a key on malformed input (fail-closed false-positive); jq is a
        # strict parser, so malformed input makes json_load return 1 (fail open), and
        # a present-but-empty key is distinguished from an absent one via
        # JSON_<key>_PRESENT (the L-1 contract the spawn hook relies on). Direct
        # lib.sh function test via a probe script.
        $probe = Join-Path $tmp2 'l1r-haskey-probe.sh'
        @'
#!/usr/bin/env bash
set -u
. "$1"
printf '%s' '{"a":"config_name" : "x"}' | { json_load . config_name; echo "malformed-value-colon=$?"; }
printf '%s' '{"config_name":""}' | { json_load . config_name; echo "present-empty=$? value=[$JSON_config_name] present=$JSON_config_name_PRESENT"; }
printf '%s' '{"a":{"config_name":1}}' | { json_load . config_name; echo "nested-only=$? present=$JSON_config_name_PRESENT"; }
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((Join-Path $stackRoot 'stack/hooks/lib.sh')) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "probe exit. output: $o"
        Assert-True ($o -match 'malformed-value-colon=[1-9]') "malformed input must make json_load return non-zero (fail open), got: $o"
        Assert-True ($o -match 'present-empty=0 value=\[\] present=1') "a present empty-string key must count as present with an empty value (L-1 pin), got: $o"
        Assert-True ($o -match 'nested-only=0 present=0') "a nested-only key must not count as present at the requested scope (pin), got: $o"
    }

    Test-Case 'L-2 residual pins: escaped keys, duplicate keys, non-string values on guard-shell' {
        # Pins the parser-behavior contract so a change that alters these behaviors
        # goes red deliberately instead of silently. Since ADR-008 D1 the only parser
        # is jq (strict: decoded keys, last-wins duplicates), so the old awk-path
        # residuals (b: escaped key names invisible to the scanner needle search;
        # c: first-wins duplicates masking a malignant second) are DELETED with the
        # fallback — a jq-less runtime fails open before parsing at all (ADR-008 D2).
        # The pins below are the jq-path behaviors, measured on Debian 12 (jq 1.6,
        # 2026-12-22) and on this host (jq 1.8.2):
        #  - an escaped key name (comm\u0061nd) decodes to command -> the force push
        #    denies (on the live wire Vibe's parsed tool_input decodes ASCII key
        #    escapes before the hook sees them anyway — wire protocol);
        #  - duplicate keys are last-wins -> the malignant second occurrence denies
        #    (reachability: tool_input is a parsed object, so duplicates cannot reach
        #    a hook on the live wire — documented contract, human decision 2026-12-22);
        #  - a non-string command value is not a command (json_load maps non-strings
        #    to "") — unconditional pin.
        $proj = Join-Path $tmp2 'l2-residual-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"comm\u0061nd":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "the escaped key decodes to command — the force push must deny, got: $o"
        $o = '{"tool_input":{"command":"git status","command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "duplicate keys are last-wins — the malignant second occurrence must deny, got: $o"
        $o = '{"tool_input":{"command":42}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a non-string command value must not be treated as a command (pin), got: $o"
    }

    Test-Case 'L-1: malformed spawn payload fails open silently (exit 0, empty stdout)' {
        # Regression test for audit finding L-1 (pre-fix: an unparseable payload extracted
        # an empty message and the min-message-length rule fired — a DENY, fail-closed,
        # contradicting the hook's fail-open contract); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: payloads that
        # cannot be parsed as a tool_input object exit 0 with EMPTY stdout (silent pass),
        # while parsed-but-invalid payloads still deny (pinned by the tests below).
        $proj = Join-Path $tmp2 'l1-malformed'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = 'this is not json {{{' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "the hook must exit 0 on an unparseable payload. output: $o"
        Assert-Equal '' $o.Trim() "an unparseable payload must fail open silently (empty stdout), got: $o"
    }

    Test-Case 'L-1: empty stdin fails open silently (exit 0, empty stdout)' {
        # L-1: no payload at all must not produce a deny (pre-fix: the empty extraction
        # tripped the min-message-length rule).
        $proj = Join-Path $tmp2 'l1-emptystdin'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = '' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "the hook must exit 0 on empty stdin. output: $o"
        Assert-Equal '' $o.Trim() "empty stdin must fail open silently (empty stdout), got: $o"
    }

    Test-Case 'L-1: valid JSON without a tool_input key fails open silently (exit 0, empty stdout)' {
        # L-1: a payload that parses but carries no tool_input object has nothing to
        # validate — silent pass (pre-fix: deny via the empty-message extraction).
        $proj = Join-Path $tmp2 'l1-notoolinput'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = '{"command":"git status"}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "the hook must exit 0 when tool_input is absent. output: $o"
        Assert-Equal '' $o.Trim() "a payload without tool_input must fail open silently (empty stdout), got: $o"
    }

    Test-Case 'L-1: a non-object tool_input fails open silently (exit 0, empty stdout)' {
        # L-1: tool_input present but not an object (a string here) — nothing to validate,
        # silent pass (pre-fix: deny via the empty-message extraction).
        $proj = Join-Path $tmp2 'l1-nonobject'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":"x"}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "the hook must exit 0 when tool_input is not an object. output: $o"
        Assert-Equal '' $o.Trim() "a non-object tool_input must fail open silently (empty stdout), got: $o"
    }

    Test-Case 'L-1 pin: an empty tool_input object still denies (parsed-but-invalid: message too short)' {
        # Pin (passes pre- and post-fix): {"tool_input":{}} parses fine but carries no
        # message, so the min-message-length gate must still DENY — the fail-open silence
        # is only for payloads that cannot be parsed as a tool_input object at all. Pins
        # the gate distinction against the silent cases above.
        $proj = Join-Path $tmp2 'l1-emptyobject'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "an empty tool_input object must deny (message too short), got: $o"
        Assert-True ($o -match 'message') "the deny reason must name the message rule, got: $o"
    }

    Test-Case 'L-1: a present-but-empty config_name denies with a reason naming config_name' {
        # L-1, second half (pre-fix: an empty config_name skipped the allowlist entirely —
        # [[ -n $configName ]] was false — so a long message silently ALLOWED); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: a present but
        # empty (or non-string) config_name is parsed-but-invalid and denies.
        $proj = Join-Path $tmp2 'l1-emptyconfigname'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $longMsg = 'Review the diff of the last commit and return the expected report.'
        $o = ('{"tool_input":{"config_name":"","message":"' + $longMsg + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a present-but-empty config_name must deny (the allowlist must not be skipped), got: $o"
        Assert-True ($o -match 'config_name') "the deny reason must name config_name, got: $o"
    }

    Test-Case 'L-1: a non-string config_name denies with a reason naming config_name' {
        # L-1, same class: config_name present but not a string (a number here) — pre-fix
        # the extraction returned "" and the allowlist was skipped (silent ALLOW).
        $proj = Join-Path $tmp2 'l1-nonstringconfigname'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $longMsg = 'Review the diff of the last commit and return the expected report.'
        $o = ('{"tool_input":{"config_name":5,"message":"' + $longMsg + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a non-string config_name must deny, got: $o"
        Assert-True ($o -match 'config_name') "the deny reason must name config_name, got: $o"
    }

    Test-Case 'L-1 pins: unknown config_name denies; valid persona and generic spawns allow silently; short message denies' {
        # Pins (pass pre- and post-fix): the well-formed gate behavior must not change —
        # unknown persona denies, a valid persona spawn and a generic spawn (no
        # config_name) with a long message allow silently, a short message denies.
        $proj = Join-Path $tmp2 'l1-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $longMsg = 'Review the diff of the last commit and return the expected report.'
        $o = ('{"tool_input":{"config_name":"typo-persona","message":"' + $longMsg + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "unknown config_name must deny (pin), got: $o"
        $o = ('{"tool_input":{"config_name":"code-reviewer","message":"' + $longMsg + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "a valid persona spawn must exit 0 (pin). output: $o"
        Assert-Equal '' $o.Trim() "a valid persona spawn must allow silently — empty stdout (pin), got: $o"
        $o = ('{"tool_input":{"message":"' + $longMsg + '"}}') | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        $code = $LASTEXITCODE
        Assert-Equal 0 $code "a generic spawn must exit 0 (pin). output: $o"
        Assert-Equal '' $o.Trim() "a generic spawn without config_name plus a long message must allow silently (pin), got: $o"
        $o = '{"tool_input":{"config_name":"code-reviewer","message":"hi"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-True ($o -match '"decision"\s*:\s*"deny"') "a short message must deny (pin), got: $o"
    }

    Test-Case 'CRLF template renders without \r\r corruption on a binary-reading awk (audit H-4)' {
        # Git Bash's awk reads files in text mode (strips \r), which hides the \r\r corruption
        # on Windows; Linux/WSL/macOS awks read binary and keep the \r. The gawk BINMODE=1
        # wrapper below simulates a binary-reading awk. Fixture stack files are written LF by
        # this test; only the template is CRLF — the input the engine must survive.
        $fs = Join-Path $tmp2 'crlfstack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        foreach ($f in @('stack/manifest.json', 'skills/vibe-stack-init/references/defaults.json')) {
            $lf = (Get-Content -LiteralPath (Join-Path $stackRoot $f) -Raw) -replace "`r`n", "`n"
            [System.IO.File]::WriteAllText((Join-Path $fs $f), $lf, [System.Text.UTF8Encoding]::new($false))
        }
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), "alpha`r`nbeta`r`n", [System.Text.UTF8Encoding]::new($false))
        $cmap = Join-Path $tmp2 'crlf-map.json'
        $mapJson = @{ entries = @(
            @{ source = 'scratch/x.template'; target = 'out.md'; mode = 'render'; class = 'template' }
            @{ source = 'scratch/x.template'; target = 'tool.sh'; mode = 'render'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 -Compress
        [System.IO.File]::WriteAllText($cmap, $mapJson, [System.Text.UTF8Encoding]::new($false))
        $realAwk = (Invoke-BashArgs @('-c', 'command -v awk') | Out-String).Trim()
        $wrapDir = Join-Path $tmp2 'binmode-awk'
        New-Item -ItemType Directory -Path $wrapDir -Force | Out-Null
        $wrapper = Join-Path $wrapDir 'awk'
        $wrapperContent = "#!/usr/bin/env bash`n" + ('exec "{0}" -v BINMODE=1 "$@"' -f $realAwk) + "`n"
        [System.IO.File]::WriteAllText($wrapper, $wrapperContent, [System.Text.UTF8Encoding]::new($false))
        $null = Invoke-BashArgs @('-c', "chmod +x '$(ConvertTo-BashPath $wrapper)'") 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "chmod +x on the awk wrapper failed"
        $cproj = Join-Path $tmp2 'crlfproj'
        New-Item -ItemType Directory -Path $cproj -Force | Out-Null
        $cmd = "export PATH='$(ConvertTo-BashPath $wrapDir)':`"`$PATH`"; exec bash '$(ConvertTo-BashPath $engine)' -StackRoot '$(ConvertTo-BashPath $fs)' -ProjectRoot '$(ConvertTo-BashPath $cproj)' -Map '$(ConvertTo-BashPath $cmap)'"
        $out = Invoke-BashArgs @('-c', $cmd) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit code. output: $out"
        $md = [System.IO.File]::ReadAllText((Join-Path $cproj 'out.md'))
        Assert-False ($md.Contains("`r`r")) "non-.sh target from a CRLF template contains \r\r: $($md -replace "`r", '<CR>' -replace "`n", '<LF>')"
        Assert-Equal "alpha`r`nbeta`r`n" $md 'non-.sh target keeps single-CRLF line endings'
        $sh = [System.IO.File]::ReadAllText((Join-Path $cproj 'tool.sh'))
        Assert-Equal "alpha`nbeta`n" $sh '.sh target is written with LF endings'
    }

    Test-Case 'H-1: adversarial DEFAULT_BRANCH in -Values aborts the render (exit 1, ok:false, nothing written)' {
        # DEFAULT_BRANCH is rendered into a single-quoted bash assignment in
        # Guard-Git-Commit.sh (defaultBranch='{{DEFAULT_BRANCH}}').
        $proj = Join-Path $tmp2 'h1-adv-branch'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-adv-branch-values.json'
        @{ DEFAULT_BRANCH = "main'; touch /tmp/h1-test-pwned; #" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the injected DEFAULT_BRANCH. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: \u0027-encoded DEFAULT_BRANCH is validated on the decoded value (render aborts)' {
        # The JSON wire form must not bypass validation: \u0027 decodes to a single quote,
        # so the decoded value is just as injectable as a literal one. Validation must run
        # on the decoded value (same unescape() as lookup()).
        $proj = Join-Path $tmp2 'h1-u0027-branch'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-u0027-branch-values.json'
        [System.IO.File]::WriteAllText($vals, '{"DEFAULT_BRANCH": "main\u0027; touch /tmp/h1-test-pwned2; #"}', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the \u0027-decoded injection. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: placeholder chaining via PROJECT_PURPOSE ("{{TEST_COMMAND}}") is rejected by the global rule' {
        # The fixpoint substitution re-substitutes placeholders that appear inside values,
        # so a value containing {{...}} must be rejected even in free-form markdown fields.
        $proj = Join-Path $tmp2 'h1-chaining'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-chaining-values.json'
        @{ PROJECT_PURPOSE = '{{TEST_COMMAND}}' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapAgentsMd, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the chained placeholder value. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: non-integer SPAWN_MIN_MESSAGE_LENGTH aborts the render' {
        $proj = Join-Path $tmp2 'h1-spawn-min'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-spawn-min-values.json'
        @{ SPAWN_MIN_MESSAGE_LENGTH = 'forty' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a non-integer SPAWN_MIN_MESSAGE_LENGTH. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: COMMIT_POLICY outside the enum aborts the render' {
        $proj = Join-Path $tmp2 'h1-commit-policy'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-commit-policy-values.json'
        @{ COMMIT_POLICY = 'nonsense' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a COMMIT_POLICY outside the enum. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a single quote in PROTECTED_DIR_LIST aborts the render' {
        $proj = Join-Path $tmp2 'h1-protected-sq'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-protected-sq-values.json'
        @{ PROTECTED_DIR_LIST = "src/'core', docs/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a single quote in PROTECTED_DIR_LIST. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a double quote in MERGE_POLICY aborts the render' {
        $proj = Join-Path $tmp2 'h1-merge-dq'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-merge-dq-values.json'
        @{ MERGE_POLICY = 'open a PR "and get human approval"' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a double quote in MERGE_POLICY. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a refname-shaped DEFAULT_BRANCH (feature/x-1.2) still renders' {
        # Guard against over-rejection: the refname allowlist must accept ordinary
        # branch names (slashes, dots, dashes) and render them into the hook.
        $proj = Join-Path $tmp2 'h1-refname-ok'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-refname-ok-values.json'
        @{ DEFAULT_BRANCH = 'feature/x-1.2' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render must accept a refname-shaped DEFAULT_BRANCH. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Git-Commit.sh'
        Assert-FileExists $hook
        $content = Get-Content -LiteralPath $hook -Raw
        Assert-True ($content -match "defaultBranch='feature/x-1\.2'") 'the refname value must be rendered into the hook assignment'
    }

    Test-Case 'H-1: TEST_COMMAND with single quotes round-trips byte-exact through the :sq marker (rendered hook passes bash -n)' {
        # TEST_COMMAND is free-form (no content rule) but is rendered into a single-quoted
        # bash assignment; the :sq marker must escape it losslessly (' -> '\''').
        $proj = Join-Path $tmp2 'h1-sq-roundtrip'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $testCommand = "pwsh -NoProfile -Command 'Write-Host hi'"
        $vals = Join-Path $tmp2 'h1-sq-roundtrip-values.json'
        @{ TEST_COMMAND = $testCommand } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapRunTests, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render must succeed for a free-form TEST_COMMAND. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Run-Tests-After-Test-Engineer.sh'
        Assert-FileExists $hook
        $null = Invoke-BashArgs @('-n', $hook) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE 'rendered hook must pass bash -n'
        # Evaluate the rendered assignment line in isolation and compare byte-exact.
        $line = (Get-Content -LiteralPath $hook) | Where-Object { $_ -match '^TEST_COMMAND=' } | Select-Object -First 1
        Assert-True ($null -ne $line) 'rendered hook must contain a TEST_COMMAND assignment line'
        $outFile = Join-Path $tmp2 'h1-sq-roundtrip-out.txt'
        $cmd = $line + '; printf %s "' + '$TEST_COMMAND' + '" > ' + (ConvertTo-BashPath $outFile)
        $null = Invoke-BashArgs @('-c', $cmd) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "evaluating the rendered assignment must succeed. output: $out"
        $actual = [System.IO.File]::ReadAllText($outFile)
        Assert-Equal $testCommand $actual 'the rendered assignment must reproduce TEST_COMMAND byte-exact (consumed quotes = corrupted value)'
    }

    Test-Case 'H-1 end-to-end: adversarial DEFAULT_BRANCH aborts the render and the /tmp/h1-test-pwned marker stays absent' {
        $null = Invoke-BashArgs @('-c', 'rm -f /tmp/h1-test-pwned') 2>&1 | Out-String
        $proj = Join-Path $tmp2 'h1-e2e'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-e2e-values.json'
        @{ DEFAULT_BRANCH = "main'; touch /tmp/h1-test-pwned; #" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the injected DEFAULT_BRANCH. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
        $null = Invoke-BashArgs @('-c', 'test -e /tmp/h1-test-pwned') 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE 'the injected marker /tmp/h1-test-pwned must not exist after the aborted render'
    }

    Test-Case 'H-1: a literal tab inside a values.json string cannot truncate validation (sqsafe vector)' {
        # Pre-L-9 json.awk accepted raw control bytes in strings, so values.tsv could
        # hold a token with an embedded tab; validation had to split on the FIRST tab
        # only (like the renderer's loadinto), or it would inspect a truncated token
        # while rendering used the full value — the tab vector bypassed the
        # single-quote rule. Post-L-9 (slice 6c) the parser itself rejects raw control
        # chars in strings and decoded keys, so this vector now aborts at PARSE time
        # with the ok:false contract; the validate.awk first-tab split remains as
        # defense in depth (its header comment records the layering).
        $proj = Join-Path $tmp2 'h1-tab-sqsafe'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-tab-sqsafe-values.json'
        $json = '{"PROTECTED_DIR_LIST": "src' + [char]9 + "'; touch /tmp/h1-tab-pwned; #" + '"}'
        [System.IO.File]::WriteAllText($vals, $json, [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the tab-embedded injection. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a literal tab cannot hide placeholder chaining from the global rule' {
        # Layering (comment-hunter re-measurement at HEAD): pre-slice-3 (before the
        # first-tab split) the raw tab truncated the token validation inspected and hid
        # the {{...}} chaining; at HEAD the slice-3 first-tab split already let
        # validate.awk catch it (measured: ok:false 'must not contain {{ or }}');
        # post-L-9 (slice 6c) the parser rejects the raw control char at parse time
        # (ok:false contract).
        $proj = Join-Path $tmp2 'h1-tab-chaining'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-tab-chaining-values.json'
        $json = '{"PROJECT_PURPOSE": "do' + [char]9 + '{{TEST_COMMAND}}"' + '}'
        [System.IO.File]::WriteAllText($vals, $json, [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapAgentsMd, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the tab-hidden chaining value. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a heredoc-delimiter line in a raw rule value aborts the render' {
        # FORBIDDEN_PATTERN_LIST renders inside a quoted heredoc (delimiter EOF in
        # Guard-Git-Commit.sh); a value line equal to the delimiter breaks out into
        # live shell and bash -n still passes.
        $proj = Join-Path $tmp2 'h1-heredoc'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-heredoc-values.json'
        @{ FORBIDDEN_PATTERN_LIST = "x`nEOF`ntouch /tmp/h1-eof-pwned; #" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the heredoc-delimiter collision. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a CR before the heredoc delimiter cannot bypass the delimiter rule (.sh render strips CR)' {
        # .sh targets get \r stripped after substitution (render_one); a value line
        # "EOF\r" escapes the plain EOF check but becomes a bare EOF line after the
        # strip — heredoc-rendered names must reject \r outright (they render only
        # into .sh targets, where it is stripped anyway).
        $proj = Join-Path $tmp2 'h1-heredoc-cr'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-heredoc-cr-values.json'
        @{ FORBIDDEN_PATTERN_LIST = "x`nEOF`r`ntouch /tmp/h1-eof-cr-pwned; #" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the CR-hidden heredoc delimiter. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a newline in a sqsafe value cannot break out of a bash comment line' {
        # FIXTURE_DIR_LIST also renders into a bash comment (Guard-Git-Commit.sh.template:8);
        # a newline terminates the comment and the injected text becomes top-level live
        # shell. sqsafe must reject newlines like dqsafe does.
        $proj = Join-Path $tmp2 'h1-comment-nl'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-comment-nl-values.json'
        @{ FIXTURE_DIR_LIST = "src`n touch /tmp/h1-comment-pwned; #" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the newline-in-comment vector. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: malformed placeholder tokens (empty marker, lowercase name) abort as unresolved' {
        # The "no placeholders remain" guarantee must cover every {{...}} token, not
        # only well-formed ones: an empty marker must not silently substitute raw,
        # and a non-UPPER_SNAKE token must not pass through unmarked.
        $fs = Join-Path $tmp2 'h1-malformed-stack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination (Join-Path $fs 'skills/vibe-stack-init/references/defaults.json')
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), 'empty={{FOO:}} lower={{foo}}' + "`n", [System.Text.UTF8Encoding]::new($false))
        $mmap = Join-Path $tmp2 'h1-malformed-map.json'
        @{ entries = @(@{ source = 'scratch/x.template'; target = 'x.txt'; mode = 'render'; class = 'template' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $mmap
        $mproj = Join-Path $tmp2 'h1-malformed-proj'
        New-Item -ItemType Directory -Path $mproj -Force | Out-Null
        $mvals = Join-Path $tmp2 'h1-malformed-values.json'
        @{ FOO = 'x' } | ConvertTo-Json | Set-Content -LiteralPath $mvals
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-ProjectRoot', $mproj, '-Map', $mmap, '-Values', $mvals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on malformed placeholder tokens. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $mproj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: TEST_COMMAND cannot break out of the persona TOML multi-line string (defaults.json transport)' {
        # defaults.json persona_scope.working embeds {{TEST_COMMAND:toml}} and flows into
        # the instructions = """...""" multi-line string of the persona TOMLs; the
        # embedded occurrence must carry the :toml marker (ADR-005 D3).
        $proj = Join-Path $tmp2 'h1-tomlml'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-tomlml-values.json'
        $q = [char]34; $nl = [char]10
        @{ TEST_COMMAND = 'x' + $q + $q + $q + $nl + 'hijacked = ' + $q + $q + $q } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render must succeed for a free-form TEST_COMMAND. output: $out"
        $toml = Get-Content -LiteralPath (Join-Path $proj '.vibe/agents/delegate-worker.toml') -Raw
        Assert-False ($toml -match '(?m)^hijacked') 'the TEST_COMMAND value must not inject a top-level TOML key into the persona file'
        Assert-True ($toml -match 'x\\"') 'the embedded TEST_COMMAND must be TOML-escaped in the multi-line string'
    }

    Test-Case 'H-1: raw TOML config lines (TOOL_PERMISSIONS) must not be set via values.json' {
        $proj = Join-Path $tmp2 'h1-ban-tp'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-ban-tp-values.json'
        @{ TOOL_PERMISSIONS = "disabled_tools = []" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a values.json TOOL_PERMISSIONS override. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a newline in a dqsafe value aborts the render (TOML basic-string integrity)' {
        $proj = Join-Path $tmp2 'h1-dqnl'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-dqnl-values.json'
        @{ DISPLAY_NAME = "Dev`nActor" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a newline in DISPLAY_NAME. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: :toml marker escapes control characters (multi-line TEST_COMMAND stays valid TOML)' {
        $proj = Join-Path $tmp2 'h1-tomlesc'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-tomlesc-values.json'
        @{ TEST_COMMAND = "cmd1`ncmd2" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render must succeed. output: $out"
        $toml = Get-Content -LiteralPath (Join-Path $proj '.vibe/agents/test-engineer.toml') -Raw
        Assert-True ($toml -match 'cmd1\\ncmd2') 'the newline must be rendered as a TOML escape, not a raw line break'
    }

    Test-Case 'M-3: SIGTERM mid-render exits 143 and writes no partial project (render-templates.sh)' {
        # Regression test for audit finding M-3 (pre-fix: the combined EXIT/HUP/INT/TERM
        # trap deleted the staging dir on SIGTERM and the script continued, exiting 1
        # instead of 128+signal); see docs/analyses/bash-project-surface-audit.md.
        # The fix under test: EXIT-only cleanup trap plus trap 'exit 129' HUP /
        # 'exit 130' INT / 'exit 143' TERM.
        # The huge but VALID -Defaults file passes the engine's -f check (a FIFO would not)
        # and json.awk parses it char-by-char for many seconds, giving a deterministic
        # mid-render window in the staging phase.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-m3a-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $harness = Join-Path $t 'm3a-harness.sh'
            $harnessContent = @'
set -u
STACKROOT=$1
T=$2
mkdir -p "$T/tmp" "$T/project"
{ printf '{"padding":"'; head -c 100000000 /dev/zero | tr '\0' 'a'; printf '"}\n'; } > "$T/huge-defaults.json"
TMPDIR="$T/tmp" bash "$STACKROOT/skills/vibe-stack-init/scripts/render-templates.sh" \
  -StackRoot "$STACKROOT" -ProjectRoot "$T/project" \
  -Map "$STACKROOT/skills/vibe-stack-init/references/install-map.json" \
  -Defaults "$T/huge-defaults.json" > "$T/out.json" 2> "$T/err.txt" &
pid=$!
# Portable child enumeration: GNU/BSD ps -o first; MSYS ps has no -o option (and
# there is no pgrep/setsid on this Git Bash), so it falls back to ps -ef fields
# ($2=PID, $3=PPID).
kids_of() {
  local out
  out=$(ps -ax -o pid=,ppid= 2>/dev/null | awk -v p="$1" '$2 == p { print $1 }')
  [[ -z $out ]] && out=$(ps -ef 2>/dev/null | awk -v p="$1" '$3 == p { print $2 }')
  [[ -n $out ]] && printf '%s\n' $out
  return 0
}
# Anchor: defaults.tsv is created by the output redirection when the defaults parse
# command starts; the parse itself then runs for many seconds.
w=''
for i in $(seq 1 2000); do
  w=$(ls -d "$T/tmp"/vibe-render.* 2>/dev/null | head -1)
  [[ -n $w && -e $w/defaults.tsv ]] && break
  sleep 0.02
done
echo "ANCHOR=$([[ -n $w && -e $w/defaults.tsv ]] && echo found || echo missing)"
sleep 0.2
# TERM the parent and its children ONCE, then keep TERMing the parent only.
# The single child-TERM is load-bearing post-fix: the pending TERM trap is deferred
# while the defaults-parse child runs (many seconds), so without it the bounded
# parent-only loop below would expire and the hard-kill fallback would yield 137
# instead of 143. Repeatedly TERMing the children is avoided because it can catch
# the rm inside the EXIT trap handler mid-cleanup (spurious WORK_DIR_EXISTS=yes).
# Pre-fix this choreography exits 1 (the parse command's || guard converts the
# child's 143 into the error path) — the recorded red value.
kill -TERM "$pid" 2>/dev/null
for c in $(kids_of "$pid"); do kill -TERM "$c" 2>/dev/null; done
for i in $(seq 1 100); do
  kill -TERM "$pid" 2>/dev/null
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.05
done
if kill -0 "$pid" 2>/dev/null; then
  kill -KILL "$pid" 2>/dev/null
  for c in $(kids_of "$pid"); do kill -KILL "$c" 2>/dev/null; done
fi
wait "$pid"; rc=$?
echo "SCRIPT_EXIT=$rc"
echo "PROJECT_FILES=$(find "$T/project" -type f | wc -l)"
echo "WORK_DIR_EXISTS=$([[ -n $w && -d $w ]] && echo yes || echo no)"
'@
            [System.IO.File]::WriteAllText($harness, ($harnessContent -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
            $out = Invoke-Bash $harness @($stackRoot, $t) 2>&1 | Out-String
            $props = @{}
            foreach ($line in ($out -split "`r?`n")) {
                if ($line -match '^([A-Z_]+)=(.*)$') { $props[$Matches[1]] = $Matches[2].Trim() }
            }
            Assert-True ($props.ContainsKey('SCRIPT_EXIT')) "harness did not report SCRIPT_EXIT. output: $out"
            Assert-Equal 'found' $props['ANCHOR'] "harness anchor must fire (found); a missing anchor invalidates the mid-operation window. output: $out"
            Assert-Equal 143 ([int]$props['SCRIPT_EXIT']) "SIGTERM mid-render must exit 143 (128+SIGTERM). output: $out"
            Assert-Equal 0 ([int]$props['PROJECT_FILES']) "no partial project files may be written. output: $out"
            Assert-Equal 'no' $props['WORK_DIR_EXISTS'] "staging dir must be cleaned up on the way out. output: $out"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'M-3: SIGTERM mid-analysis exits 143 with no partial JSON (analyze-agents-md.sh)' {
        # Regression test for audit finding M-3 (pre-fix: the combined EXIT/HUP/INT/TERM
        # trap deleted the result file mid-loop on SIGTERM and the script continued,
        # exiting 2 with corrupt partial JSON on stdout instead of 128+signal); see
        # docs/analyses/bash-project-surface-audit.md. The ~30MB AGENTS.md fixture
        # matches none of the analyzer's item patterns, so each of its 20 greps
        # full-scans it, giving a wide window. Post-fix nothing reaches stdout before
        # the loop ends, so a SIGTERM kill must leave stdout empty.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-m3b-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $harness = Join-Path $t 'm3b-harness.sh'
            $harnessContent = @'
set -u
STACKROOT=$1
T=$2
mkdir -p "$T/tmp"
yes 'lorem ipsum dolor sit amet' | head -c 30000000 > "$T/AGENTS.md"
TMPDIR="$T/tmp" bash "$STACKROOT/skills/vibe-stack-init/scripts/analyze-agents-md.sh" "$T/AGENTS.md" \
  > "$T/out.json" 2> "$T/err.txt" &
pid=$!
# Portable child enumeration: GNU/BSD ps -o first; MSYS ps has no -o option (and
# there is no pgrep/setsid on this Git Bash), so it falls back to ps -ef fields
# ($2=PID, $3=PPID).
kids_of() {
  local out
  out=$(ps -ax -o pid=,ppid= 2>/dev/null | awk -v p="$1" '$2 == p { print $1 }')
  [[ -z $out ]] && out=$(ps -ef 2>/dev/null | awk -v p="$1" '$3 == p { print $2 }')
  [[ -n $out ]] && printf '%s\n' $out
  return 0
}
# Wait until the loop has written its first result line, then TERM.
f=''
for i in $(seq 1 3000); do
  f=$(ls "$T/tmp"/agents-md-analyze.* 2>/dev/null | head -1)
  [[ -n $f && -s $f ]] && break
  sleep 0.01
done
echo "ANCHOR=$([[ -n $f && -s $f ]] && echo found || echo missing)"
# TERM the PARENT ONLY (proven repro choreography). TERMing the command-substitution
# children too masks the pre-fix bug via set -e: when the substitution subshell dies
# from SIGTERM, the hit=$(grep …) assignment returns 143 and set -e exits the script
# 143 before the loop ends (stdout still empty) — measured: parent+child TERM gives
# pre-fix exit 143 / 0 bytes, parent-only gives the real pre-fix behavior exit 2
# with 281 bytes of corrupt partial JSON. (Mechanism verified by probe: child-only
# TERM kills a set -e script 143 with the TERM trap never running; without set -e
# the script continues.) The parent-only loop plus the hard-kill fallback below
# guarantees the suite can never hang.
kill -TERM "$pid" 2>/dev/null
for i in $(seq 1 100); do
  kill -TERM "$pid" 2>/dev/null
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.05
done
if kill -0 "$pid" 2>/dev/null; then
  kill -KILL "$pid" 2>/dev/null
  for c in $(kids_of "$pid"); do kill -KILL "$c" 2>/dev/null; done
fi
wait "$pid"; rc=$?
echo "SCRIPT_EXIT=$rc"
echo "STDOUT_BYTES=$(wc -c < "$T/out.json")"
'@
            [System.IO.File]::WriteAllText($harness, ($harnessContent -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
            $out = Invoke-Bash $harness @($stackRoot, $t) 2>&1 | Out-String
            $props = @{}
            foreach ($line in ($out -split "`r?`n")) {
                if ($line -match '^([A-Z_]+)=(.*)$') { $props[$Matches[1]] = $Matches[2].Trim() }
            }
            Assert-True ($props.ContainsKey('SCRIPT_EXIT')) "harness did not report SCRIPT_EXIT. output: $out"
            Assert-Equal 'found' $props['ANCHOR'] "harness anchor must fire (found); a missing anchor invalidates the mid-operation window. output: $out"
            Assert-Equal 143 ([int]$props['SCRIPT_EXIT']) "SIGTERM mid-analysis must exit 143 (128+SIGTERM). output: $out"
            Assert-Equal 0 ([int]$props['STDOUT_BYTES']) "no partial JSON may reach stdout. output: $out"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'L-13: hashjoin.awk unescapes GNU sha256sum escaped filenames when joining' {
        # Regression test for audit finding L-13 (pre-fix: hashjoin parsed sha256sum output with
        # fixed-width substr($0,1,64)/substr($0,67), which breaks on GNU sha256sum's
        # escaped-filename form (line starts with \, backslashes in the name doubled) — the join
        # missed silently and the files.jsonl line carried "sha256":"" with exit 0); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: strip a leading \,
        # parse hash/name at the same offsets, unescape \\ -> \ and \n -> newline left-to-right.
        # Real backslash filenames cannot exist on Windows, so the sha256sum output is simulated
        # as text. awk is run through bash -c because Invoke-BashArgs invokes bash itself (bash
        # has no awk -F/-f flags); the awk argv is exactly -F'\t' -f <awk> <hashes> <write.tsv>
        # as the engine uses. Case (a) is a pin (passes pre- and post-fix), case (b) is red
        # pre-fix; the join-miss abort behavior is covered by the next test.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l13-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            # extract the hashjoin.awk heredoc from the engine source
            $src = [System.IO.File]::ReadAllText($engine)
            $m = [regex]::Match($src, '(?ms)^cat > "\$work/hashjoin\.awk" <<''AWK_EOF''\r?\n(.*?)^AWK_EOF\r?$')
            Assert-True $m.Success 'hashjoin.awk heredoc must be found in render-templates.sh'
            $awkFile = Join-Path $t 'hashjoin.awk'
            [System.IO.File]::WriteAllText($awkFile, ($m.Groups[1].Value -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
            # sha256 of the single byte "y" (verified with sha256sum)
            $knownHash = 'a1fce4363854ff888cff4b8e7875d600c2682390412a8cf79b37d0b11148b0fa'
            # (a) control: normal filename — joins correctly pre- and post-fix (pin)
            $absA = '/tmp/l13-control/a.txt'
            $hashesA = Join-Path $t 'hashes-a.txt'
            $writeA = Join-Path $t 'write-a.tsv'
            [System.IO.File]::WriteAllText($hashesA, "$knownHash  $absA`n", [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::WriteAllText($writeA, "copy`t$absA`tname`tstack`tstack/name`n", [System.Text.UTF8Encoding]::new($false))
            $outA = Invoke-BashArgs @('-c', 'awk -F''\t'' -f "$1" "$2" "$3"', 'hashjoin', $awkFile, $hashesA, $writeA) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "control exit. output: $outA"
            $docA = [System.Text.Json.JsonDocument]::Parse($outA.Trim())
            Assert-Equal $knownHash $docA.RootElement.GetProperty('sha256').GetString() 'control: a normal filename joins to the correct sha256'
            # (b) GNU escaped form: leading \, doubled backslash in the name; write.tsv carries
            # the true single-backslash path. Pre-fix the fixed-width parse misaligns, the join
            # misses and the emitted sha256 is empty.
            $hashesB = Join-Path $t 'hashes-b.txt'
            $writeB = Join-Path $t 'write-b.tsv'
            [System.IO.File]::WriteAllText($hashesB, ('\' + $knownHash + '  back\\slash.txt' + "`n"), [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::WriteAllText($writeB, "copy`tback\slash.txt`tname`tstack`tstack/name`n", [System.Text.UTF8Encoding]::new($false))
            $outB = Invoke-BashArgs @('-c', 'awk -F''\t'' -f "$1" "$2" "$3"', 'hashjoin', $awkFile, $hashesB, $writeB) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "escaped-form exit. output: $outB"
            $docB = [System.Text.Json.JsonDocument]::Parse($outB.Trim())
            Assert-Equal $knownHash $docB.RootElement.GetProperty('sha256').GetString() 'escaped filename must unescape and join to the correct sha256 (pre-fix: empty)'
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'L-13: hashjoin.awk aborts non-zero naming the path on a join miss' {
        # Regression test for audit finding L-13, second behavior (pre-fix: a write.tsv source
        # path with no hashes.txt entry passed silently — exit 0 and "sha256":"" in the emitted
        # files.jsonl line); see docs/analyses/bash-project-surface-audit.md. The fix under
        # test: abort non-zero with a stderr message naming the path when a source has no hash
        # entry. Same simulated-input setup as the previous test (real backslash filenames
        # cannot exist on Windows; awk runs through bash -c — see the previous test).
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l13b-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            # extract the hashjoin.awk heredoc from the engine source
            $src = [System.IO.File]::ReadAllText($engine)
            $m = [regex]::Match($src, '(?ms)^cat > "\$work/hashjoin\.awk" <<''AWK_EOF''\r?\n(.*?)^AWK_EOF\r?$')
            Assert-True $m.Success 'hashjoin.awk heredoc must be found in render-templates.sh'
            $awkFile = Join-Path $t 'hashjoin.awk'
            [System.IO.File]::WriteAllText($awkFile, ($m.Groups[1].Value -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
            # sha256 of the single byte "y" (verified with sha256sum)
            $knownHash = 'a1fce4363854ff888cff4b8e7875d600c2682390412a8cf79b37d0b11148b0fa'
            $absA = '/tmp/l13-control/a.txt'
            $hashesA = Join-Path $t 'hashes-a.txt'
            [System.IO.File]::WriteAllText($hashesA, "$knownHash  $absA`n", [System.Text.UTF8Encoding]::new($false))
            # join miss: a write.tsv source path with no hashes.txt entry must abort non-zero
            # with a stderr message naming the path (pre-fix: exit 0, silent empty sha256)
            $writeC = Join-Path $t 'write-c.tsv'
            [System.IO.File]::WriteAllText($writeC, "copy`t/tmp/l13-control/missing.txt`tname`tstack`tstack/name`n", [System.Text.UTF8Encoding]::new($false))
            $outC = Invoke-BashArgs @('-c', 'awk -F''\t'' -f "$1" "$2" "$3"', 'hashjoin', $awkFile, $hashesA, $writeC) 2>&1 | Out-String
            Assert-True ($LASTEXITCODE -ne 0) "a join miss must abort non-zero (pre-fix: exit 0). output: $outC"
            Assert-True ($outC.Contains('/tmp/l13-control/missing.txt')) "the abort message must name the missing path. output: $outC"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }


# ---- Slice 6c tests (M-7, L-9, L-14, L-8) ----------------------------------------
# Merged from test/zzz-slice6c.tests.ps1: same tests and helpers, now in this file.
# Pre-fix measurements were taken at HEAD e8fdd6e before the slice-6c source fixes
# (red evidence: 110/4, review-round 114/3 and 117/1, green 118/0). The block keeps
# its own temp root ($s6c) and try/finally cleanup, nested in this file's outer try.

$s6c = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-s6c-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $s6c | Out-Null

function Write-S6cText([string]$Path, [string]$Content) {
    # Byte-precise write: [System.IO.File]::WriteAllText performs no newline translation
    # (Set-Content would write CRLF on Windows, which would corrupt the raw-byte vectors).
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Get-S6cLfNormalizedSha256([string]$Path) {
    # Hash the LF-normalized bytes (CRLF -> LF) via a Latin-1 round-trip that maps bytes
    # 1:1 to chars, so no encoding guesswork is involved. Same pattern as
    # Get-LfNormalizedSha256 in test/manifest.tests.ps1 and test/regenerate-manifest.ps1.
    $latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')
    $text = $latin1.GetString([System.IO.File]::ReadAllBytes($Path))
    $normalized = $text -replace "`r`n", "`n"
    $stream = [System.IO.MemoryStream]::new($latin1.GetBytes($normalized))
    (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Render-S6cFull([string]$Name, [hashtable]$Values) {
    # Fresh full-map render into a new project dir (the engine requires -ProjectRoot to
    # exist BEFORE the render). Returns @{ Proj; Out; Exit }.
    $proj = Join-Path $s6c $Name
    New-Item -ItemType Directory -Path $proj -Force | Out-Null
    $engArgs = @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map)
    if ($null -ne $Values) {
        $vals = Join-Path $s6c "$Name-values.json"
        Write-S6cText $vals (($Values | ConvertTo-Json -Depth 5) -replace "`r`n", "`n")
        $engArgs += @('-Values', $vals)
    }
    $out = Invoke-Bash $engine $engArgs 2>&1 | Out-String
    $code = $LASTEXITCODE
    return @{ Proj = $proj; Out = $out; Exit = $code }
}

function Invoke-S6cHook([string]$Hook, [string]$Payload) {
    # Pipe the payload straight into the native bash (stdin does not flow through a pwsh
    # function). Returns @{ Out; Exit }.
    $out = $Payload | & $script:Bash (ConvertTo-BashPath $Hook) 2>$null | Out-String
    $code = $LASTEXITCODE
    return @{ Out = $out; Exit = $code }
}

function Limit-S6cOut([string]$Out, [int]$Max = 400) {
    # Keep failure messages readable: a full-render summary JSON is ~10 KB.
    if ($null -eq $Out -or $Out.Length -le $Max) { return $Out }
    return $Out.Substring(0, $Max) + ' ...[truncated]'
}

try {
    # ---- L-9: engine strict-JSON parse hardening (parse_string_raw) --------------------
    # Pre-fix (measured at HEAD e8fdd6e): parse_string_raw copies any escape character
    # and any raw control byte inside a string without validating. Consumers decode at
    # different points per input: validate.awk decodes every -Values entry and plan.awk
    # every -Map entry field, while -Defaults entries are decoded only on lookup; the
    # TSV transport truncates at raw newlines. Post-fix: parse_string_raw validates
    # escape chars and rejects raw control chars below 0x20 inside strings (and
    # parse_object rejects control chars in decoded keys), so the render aborts
    # non-zero with a PARSE_ERROR on stderr and 0 files written.

    Test-Case 'L-9: an invalid escape letter in an unreferenced values entry aborts the render (non-zero exit, nothing written)' {
        # Finding L-9: "JSON inputs are parsed strictly" was overstated — an invalid
        # escape in an UNREFERENCED value was never validated (slice-0 measurement:
        # render exit 0). NOTE measured at HEAD e8fdd6e: slice-3 validate.awk already
        # decodes every values entry with the strict unescape(), so this vector already
        # aborts via that path (exit 1, PARSE_ERROR: invalid escape); the parse_string_raw
        # hardening under test moves the rejection into the parser itself so it also
        # covers the -Defaults/-Map inputs validate.awk never sees.
        $proj = Join-Path $s6c 'l9-badescape'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-badescape-values.json'
        Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\<escape", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an invalid escape in an unreferenced value. output: $(Limit-S6cOut $out)"
        # Regression assertion (comment-hunter): pre-fix this vector aborted via
        # unescape() inside validate.awk with raw PARSE_ERROR on stderr and NO ok:false
        # line on stdout (measured at HEAD); post-fix the parser rejects it and the
        # wrapper emits the ok:false contract — so this line distinguishes pre/post.
        $okLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        Assert-True ($null -ne $okLine -and $okLine -match '"ok"\s*:\s*false') "the abort must carry the ok:false JSON contract on stdout (pre-fix: none). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9: an invalid \u escape with bad hex in a values entry aborts the render (non-zero exit, nothing written)' {
        # Pre-fix (measured at HEAD): unescape() passes an invalid \uXXXX through
        # literally (hexval returns -1), so a value holding "bad\u00ZZ" renders exit 0
        # with 138 files written — the parser never rejects the malformed escape.
        # Post-fix: parse_string_raw validates the \u hex digits and the render aborts
        # non-zero before anything is written.
        $proj = Join-Path $s6c 'l9-badhex'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-badhex-values.json'
        Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\u00ZZ", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an invalid \u escape with bad hex (pre-fix: exit 0, literal passthrough). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9: a raw newline byte inside a values string aborts the render (non-zero exit, PARSE_ERROR, nothing written)' {
        # Pre-fix (measured at HEAD): parse_string_raw accepts a raw LF inside a string;
        # the value then truncates silently via the TSV transport (the values.tsv line
        # splits at the raw newline) and the render exits 0 with all files written —
        # here with an UNREFERENCED key, so the truncated value is never even looked up.
        # Post-fix: parse_string_raw rejects raw control chars below 0x20 inside strings,
        # so json.awk fails with PARSE_ERROR and the render aborts before writing.
        $proj = Join-Path $s6c 'l9-rawnewline'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-rawnewline-values.json'
        # explicit LF inside the string value — NOT Set-Content (which would write CRLF)
        Write-S6cText $vals ('{"ZZ_UNREFERENCED": "bad' + "`n" + 'value", "DEFAULT_BRANCH": "main"}')
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on a raw newline inside a string (pre-fix: exit 0, silently truncated value). output: $(Limit-S6cOut $out)"
        Assert-True ($out -match 'PARSE_ERROR') "the abort must be a PARSE_ERROR from the JSON parser. output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9: an invalid escape in an unreferenced -Defaults entry aborts the render (non-zero exit, nothing written)' {
        # Same parser-level gap on the -Defaults input (measured at HEAD e8fdd6e by the
        # test-engineer: defaults entries are only decoded on lookup, so an invalid
        # escape in an UNREFERENCED defaults entry renders exit 0 — validate.awk never
        # sees defaults). The file is the real defaults.json plus one injected
        # unreferenced key holding an invalid escape (text surgery, so the backslash
        # stays a single raw byte). Post-fix: parse_string_raw validates every string
        # token of every JSON input, so the render aborts before anything is written.
        $proj = Join-Path $s6c 'l9-defaults-badescape'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $defs = Join-Path $s6c 'l9-defaults-badescape.json'
        $raw = [System.IO.File]::ReadAllText((Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json'))
        $trimmed = $raw.TrimEnd()
        Assert-True ($trimmed.EndsWith('}')) 'defaults.json must end with a root closing brace for the injection'
        $injected = $trimmed.Substring(0, $trimmed.Length - 1) + ', "zz_unreferenced": "bad\<escape"' + "`n}"
        Write-S6cText $defs $injected
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Defaults', $defs) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an invalid escape in an unreferenced -Defaults entry (pre-fix: exit 0, defaults only decoded on lookup). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: a raw NUL byte inside a values string aborts the render (non-zero exit, nothing written)' {
        # Security-auditor MEDIUM (slice 6c review round, measured): gawk 5.4.2 carries
        # a raw NUL through substr/index, so a raw NUL byte inside a string passed the
        # 0x01-0x1f control check and rendered exit 0. The vector uses a REFERENCED
        # raw-class key (FORBIDDEN_PATTERN_LIST) so the pre-fix claim is exact:
        # measured at HEAD, the NUL reached the rendered Guard-Git-Commit.sh heredoc
        # past the bash -n guard (comment-hunter re-measurement; an unreferenced key
        # renders exit 0 but writes no NUL anywhere). Post-fix: a RAW NUL byte in any
        # input file is rejected — in the parser (CTRL includes sprintf("%c",0),
        # measured on gawk) and awk-agnostically before parsing (bash tr/cmp pre-check,
        # covers mawk). Scope note: the WIRE-FORM \u0000 escape (valid JSON) still
        # decodes to a NUL in rendered values — the engine-side instance of the
        # documented H-2a residual class; rejecting valid-JSON \u0000 is a product
        # decision flagged to the human, not fixed here.
        $proj = Join-Path $s6c 'l9-rawnul'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-rawnul-values.json'
        $bytes = [System.Text.Encoding]::UTF8.GetBytes('{"FORBIDDEN_PATTERN_LIST": "a' + [char]0 + 'b"}')
        [System.IO.File]::WriteAllBytes($vals, $bytes)
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on a raw NUL byte inside a string (pre-fix: exit 0, NUL reaches the rendered hook heredoc). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: an escaped control char in a JSON KEY aborts the render (phantom-entry injection)' {
        # Security-auditor MEDIUM (slice 6c review round, measured): object keys are
        # DECODED (unescape) before entering the TSV path column, so an escaped \n or
        # \t in a key forged field/line boundaries — {"ZZ\nDEFAULT_BRANCH": "evil"}
        # rendered exit 0 with a phantom DEFAULT_BRANCH entry (defaultBranch='evil').
        # Post-fix: parse_object rejects decoded keys containing control chars.
        $proj = Join-Path $s6c 'l9-keyctrl'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-keyctrl-values.json'
        Write-S6cText $vals '{"ZZ\nDEFAULT_BRANCH": "evil", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an escaped control char in a key (pre-fix: exit 0, phantom entry injected). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: the ok:false error JSON stays valid JSON on the parse-failure path (quoted-path vector off-Windows)' {
        # Security-auditor LOW (slice 6c review round, measured): the parse-failure
        # wrappers interpolated the input path unescaped into the ok:false JSON, so a
        # path containing a double quote produced stdout that strict-parses FAIL.
        # Post-fix: the interpolated path is JSON-escaped (backslash, quote, newline).
        # A double quote is refused by the .NET/Win32 path APIs used here (New-Item),
        # though MSYS bash can create such names — the security-auditor verified the
        # full quoted-path vector end-to-end on this host via MSYS (pre-fix: invalid
        # JSON on stdout; post-fix: strict-parses). The full vector runs off-Windows
        # in this test; on Windows it exercises the same ok:false contract on the
        # reachable vector — red pre-fix, green post-fix (regression test, not a pin:
        # measured at HEAD, the pre-fix validate.awk/unescape abort emitted no ok:false
        # line on stdout for this vector shape).
        $proj = Join-Path $s6c 'l9-quotedpath-proj'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        if ($IsWindows) {
            $vals = Join-Path $s6c 'l9-badjson-values.json'
            Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\<escape"}'
        } else {
            $quoteDir = Join-Path $s6c 'quo"te'
            New-Item -ItemType Directory -Path $quoteDir -Force | Out-Null
            $vals = Join-Path $quoteDir 'bad.json'
            Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\<escape"}'
        }
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the invalid values file. output: $(Limit-S6cOut $out)"
        # Select the ok:false line, not the first non-empty line: awk's PARSE_ERROR
        # (stderr) is chronologically written BEFORE the wrapper's stdout line in the
        # merged 2>&1 capture (measured in the slice-6c review round).
        $jsonLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        $parsed = $null
        try { $parsed = $jsonLine | ConvertFrom-Json -ErrorAction Stop } catch { $parsed = $null }
        Assert-True ($null -ne $parsed) "the ok:false stdout line must strict-parse as JSON. line: $jsonLine"
        Assert-Equal 'false' ([string]$parsed.ok) 'the parsed error JSON must carry ok:false'
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: ok:false stdout strict-parses with a control-char byte in the input path (MSYS-built)' {
        # Code-reviewer round-2 REQUIRED (measured end-to-end on this host): the C0
        # loop in json_err_escape emitted \uXX (2 hex digits) instead of \u00XX (4),
        # so an input path containing e.g. byte 0x01 produced a stdout line that
        # strict JSON parsing rejects ("Invalid Unicode escape sequence"). MSYS bash
        # can create control-char filenames on Windows (the .NET APIs behind New-Item
        # cannot), so the vector is constructed via bash here; pwsh ConvertFrom-Json
        # rejects the malformed \u escape, which makes the assertion catch the bug.
        $proj = Join-Path $s6c 'l9-ctrlpath-proj'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $ctrlDir = Join-Path $s6c ("dir" + [char]1 + "x")
        $vals = Join-Path $ctrlDir 'bad.json'
        $json = '{"ZZ_UNREFERENCED": "bad\<escape"}'
        # bash single-quotes the paths (none contain a single quote); PS double quotes
        # interpolate without escaping issues since the command holds no double quotes.
        $mk = "mkdir -p -- '$ctrlDir' && printf '%s' '$json' > '$vals'"
        $null = Invoke-BashArgs @('-c', $mk) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "MSYS mkdir/printf of the control-char path must succeed. output: $mk"
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the invalid values file. output: $(Limit-S6cOut $out)"
        $jsonLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        $parsed = $null
        try { $parsed = $jsonLine | ConvertFrom-Json -ErrorAction Stop } catch { $parsed = $null }
        Assert-True ($null -ne $parsed) "the ok:false stdout line must strict-parse as JSON even with a control-char byte in the path (pre-fix: malformed \uXX escape). line: $jsonLine"
        Assert-Equal 'false' ([string]$parsed.ok) 'the parsed error JSON must carry ok:false'
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 pin: valid JSON escapes in a values file still render (exit 0)' {
        # Pin (passes pre- and post-fix): every standard escape — quote, backslash, slash,
        # b, f, n, r, t and a valid \u0041 — must keep rendering; the hardening must not
        # over-reject well-formed input.
        $proj = Join-Path $s6c 'l9-validescapes'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-validescapes-values.json'
        Write-S6cText $vals '{"ZZ_UNREFERENCED": "q\"b\\s\/b\b\f\n\r\tA\u0041", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "valid escapes must render. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $out)"
        Assert-True (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count -gt 0) 'the render must have written files (non-vacuous pin)'
    }

    Test-Case 'L-9 pin: a multi-line values file with newlines BETWEEN tokens still renders (exit 0)' {
        # Pin: newlines between JSON tokens are whitespace, not string content — ws()
        # eats them and the hardening (which rejects control chars only INSIDE strings)
        # must keep accepting them.
        $proj = Join-Path $s6c 'l9-multiline'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-multiline-values.json'
        Write-S6cText $vals ("{" + "`n" + '  "ZZ_UNREFERENCED": "ok",' + "`n" + '  "DEFAULT_BRANCH": "main"' + "`n" + "}" + "`n")
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "a multi-line values file must render. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $out)"
    }

    Test-Case 'L-9 pin: a CRLF-line-ending values file still renders (exit 0, ws eats CR between tokens)' {
        # Pin: on Windows a values file may carry CRLF line endings; the CR sits between
        # tokens (never inside a string here), ws() eats it, and the render must stay
        # green pre- and post-fix.
        $proj = Join-Path $s6c 'l9-crlf'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-crlf-values.json'
        Write-S6cText $vals ("{" + "`r`n" + '  "ZZ_UNREFERENCED": "ok",' + "`r`n" + '  "DEFAULT_BRANCH": "main"' + "`r`n" + "}" + "`r`n")
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "a CRLF-line-ending values file must render. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $out)"
    }

    # ---- L-8 coverage: the 4 hooks that previously got only bash -n --------------------

    Test-Case 'L-8 coverage: rendered Review-Verdict-Notice surfaces REQUEST CHANGES and CRITICAL verdicts and stays silent otherwise (exit 0)' {
        # Coverage for audit finding L-8 (this hook previously got only bash -n). Run the
        # RENDERED hook from a fresh full-map render with smoke payloads piped to bash.
        $r = Render-S6cFull 'l8-review'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Review-Verdict-Notice.sh'
        Assert-FileExists $hook
        $h = Invoke-S6cHook $hook '{"response_text":"verdict: REQUEST CHANGES on the diff"}'
        Assert-Equal 0 $h.Exit 'hook must exit 0 (fail-open contract)'
        Assert-True ($h.Out -match '"system_message"') "a REQUEST CHANGES verdict must surface a system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'REQUEST CHANGES') "the system_message must mention REQUEST CHANGES, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"response_text":"contains a CRITICAL finding"}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"system_message"') "a CRITICAL finding must surface a system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'CRITICAL') "the system_message must mention CRITICAL, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"response_text":"all good"}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "no finding must give EMPTY stdout, got: $($h.Out)"
    }

    Test-Case 'L-8 coverage: rendered Run-Fast-Checks is silent on the stub default, surfaces a failing check, silent on success (exit 0)' {
        # Coverage for L-8. Default render keeps the stub FAST_CHECK_COMMAND (prints a
        # 'not configured' notice and exits 0 — the hook stays silent); a failing command
        # must surface a system_message; a passing command stays silent. Exit 0 always
        # (fail-open contract).
        $r = Render-S6cFull 'l8-fastcheck-default'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "the stub default must stay silent, got: $($h.Out)"
        $r = Render-S6cFull 'l8-fastcheck-fail' @{ FAST_CHECK_COMMAND = 'exit 3' }
        Assert-Equal 0 $r.Exit "re-render with FAST_CHECK_COMMAND=exit 3 must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0 even when the check fails (fail-open)'
        Assert-True ($h.Out -match '"system_message"') "a failing fast check must surface a system_message, got: $($h.Out)"
        $r = Render-S6cFull 'l8-fastcheck-ok' @{ FAST_CHECK_COMMAND = 'echo ok' }
        Assert-Equal 0 $r.Exit "re-render with FAST_CHECK_COMMAND=echo ok must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "a passing fast check must stay silent, got: $($h.Out)"
    }

    Test-Case 'L-8 coverage: rendered Run-Tests-After-Test-Engineer always emits a system_message with the suite outcome (exit 0)' {
        # Coverage for L-8. Unlike Run-Fast-Checks this hook ALWAYS emits (there is no
        # 'not configured' silence): the default render surfaces the stub text, a
        # configured TEST_COMMAND surfaces its output. Exit 0 always.
        $r = Render-S6cFull 'l8-runtests-default'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Tests-After-Test-Engineer.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"system_message"') "the default render must emit a system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'Test suite after') "the system_message must contain 'Test suite after', got: $($h.Out)"
        $r = Render-S6cFull 'l8-runtests-cmd' @{ TEST_COMMAND = 'echo SUITE_OK' }
        Assert-Equal 0 $r.Exit "re-render with TEST_COMMAND=echo SUITE_OK must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Tests-After-Test-Engineer.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"system_message"') "the configured run must emit a system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'SUITE_OK') "the suite output must be surfaced, got: $($h.Out)"
    }

    Test-Case 'L-8 coverage: rendered Session-Context reports the branch inside a work tree and an honest not-a-repo message outside (exit 0)' {
        # Coverage for L-8 (Session-Context is copied 1:1 from stack/hooks/). Inside a git
        # work tree (the vibe-stack repo root) the output must carry additional_context
        # with the branch line; in a plain temp dir (not a repo) it must carry the L-15
        # honest 'not inside a git work tree' message instead of a clean-tree claim.
        $r = Render-S6cFull 'l8-sessionctx'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Session-Context.sh'
        Assert-FileExists $hook
        Push-Location $stackRoot
        try { $h = Invoke-S6cHook $hook '{}' } finally { Pop-Location }
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match 'additional_context') "inside a work tree the hook must emit additional_context, got: $($h.Out)"
        Assert-True ($h.Out -match 'branch:') "inside a work tree the context must contain the branch line, got: $($h.Out)"
        $plain = Join-Path $s6c 'l8-sessionctx-plain'
        New-Item -ItemType Directory -Path $plain -Force | Out-Null
        Push-Location $plain
        try { $h = Invoke-S6cHook $hook '{}' } finally { Pop-Location }
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match 'additional_context') "outside a repo the hook must still emit additional_context, got: $($h.Out)"
        Assert-True ($h.Out.Contains('not inside a git work tree')) "outside a repo the hook must say branch/status are unavailable (L-15), got: $($h.Out)"
        Assert-False ($h.Out.Contains('(clean working tree)')) "outside a repo the hook must not claim a clean working tree, got: $($h.Out)"
    }

    # ---- L-8 coverage: rendered-LF assertion (ADR-004) ---------------------------------

    Test-Case 'L-8 coverage: a fresh full render writes every *.sh file with LF endings (no CR byte, ADR-004)' {
        # Coverage for L-8 ("no LF/CRLF assertion anywhere"). ADR-004: the engine writes
        # *.sh targets with LF (render_one strips CR when the LF flag is set), so no
        # rendered .sh file — including test/vibe-config.tests.sh — may contain a CR byte.
        $r = Render-S6cFull 'l8-lf'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        Assert-FileExists (Join-Path $r.Proj 'test/vibe-config.tests.sh')
        $shFiles = @(Get-ChildItem -LiteralPath $r.Proj -Recurse -File -Force -Filter '*.sh')
        Assert-True ($shFiles.Count -ge 8) "expected at least the 8 hook scripts plus test/vibe-config.tests.sh, got $($shFiles.Count)"
        foreach ($f in $shFiles) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            Assert-False ($bytes -contains 13) "CR byte found in $($f.FullName) — .sh targets must be written with LF (ADR-004)"
        }
    }

    # ---- L-8 coverage: project-manifest / vibe-stack-update substrate ------------------

    Test-Case 'L-8 coverage: the rendered project manifest is a valid vibe-stack-update substrate (LF-normalized sha256, class domain, generic cross-ref, template-owned files, stack.version)' {
        # Coverage for L-8 ("no vibe-stack-update behavioral tests"). vibe-stack-update
        # diffs a project against .vibe/manifest.json: every files[] entry must hash the
        # installed file (LF-normalized, matching the git blob), carry class generic or
        # template, generic entries must match their stack/manifest.json source entry
        # (byte-identical copies — the only files an update may overwrite), and the
        # template-class project-owned files (AGENTS.md, the rendered hooks) must be
        # marked template so an update never touches them.
        $r = Render-S6cFull 'l8-manifest'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $mp = Join-Path $r.Proj '.vibe/manifest.json'
        Assert-FileExists $mp
        $m = Get-Content -LiteralPath $mp -Raw | ConvertFrom-Json
        Assert-Equal 'vibe-stack' ([string]$m.stack.name) 'stack name'
        $stackManifest = Get-Content -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Raw | ConvertFrom-Json
        Assert-Equal ([string]$stackManifest.version) ([string]$m.stack.version) 'stack.version must be recorded in the project manifest'
        $onDisk = @(Get-ChildItem -LiteralPath $r.Proj -Recurse -File -Force | Where-Object { $_.FullName -ne $mp })
        Assert-Equal $onDisk.Count @($m.files).Count 'manifest must list every written file except itself'
        Assert-True (@($m.files).Count -gt 100) "expected the full render's file list, got $(@($m.files).Count)"
        $generic = 0; $template = 0
        foreach ($e in @($m.files)) {
            Assert-True (@('generic', 'template') -contains ([string]$e.class)) "class must be generic or template for $($e.path), got: $($e.class)"
            $p = Join-Path $r.Proj ($e.path -replace '/', [IO.Path]::DirectorySeparatorChar)
            Assert-FileExists $p
            $hash = Get-S6cLfNormalizedSha256 $p
            Assert-Equal ([string]$e.sha256) $hash "sha256 (LF-normalized) mismatch for rendered $($e.path)"
            if ([string]$e.class -eq 'generic') {
                $generic++
                $src = @($stackManifest.files | Where-Object { $_.path -eq ([string]$e.source) })
                Assert-Equal 1 $src.Count "generic entry $($e.path) must correspond to a stack/manifest.json entry (source $($e.source))"
                Assert-Equal ([string]$src[0].sha256) ([string]$e.sha256) "generic copy $($e.path) must hash like its stack source (byte-identical copy)"
            } else {
                $template++
            }
        }
        Assert-True ($generic -gt 0) 'expected generic (stack-copied) entries'
        Assert-True ($template -gt 0) 'expected template (rendered) entries'
        foreach ($t in @('AGENTS.md', '.vibe/hooks/Guard-Shell-Command.sh')) {
            $entry = @($m.files | Where-Object { $_.path -eq $t })
            Assert-Equal 1 $entry.Count "$t must be listed in the project manifest"
            Assert-Equal 'template' ([string]$entry[0].class) "$t must be class template (project-owned, never overwritten by an update)"
        }
    }

    # ---- L-8 coverage: regenerate-manifest.ps1 (never run against the real repo) -------

    Test-Case 'L-8 coverage: regenerate-manifest.ps1 reproduces stack/manifest.json byte-identical from a temp copy (determinism)' {
        # Coverage for L-8 ("regenerate-manifest.ps1 untested"). NEVER run the script
        # against the real repo — it rewrites stack/manifest.json. The script derives
        # repoRoot as Split-Path -Parent $PSScriptRoot, so a temp layout with stack/ and
        # test/ copies works: the regenerated manifest must be byte-identical to the
        # repo's (same file set, same LF-normalized hashes, same ordering/formatting).
        $root = Join-Path $s6c 'regen-determinism'
        New-Item -ItemType Directory -Path (Join-Path $root 'test') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack') -Destination (Join-Path $root 'stack') -Recurse
        Copy-Item -LiteralPath (Join-Path $stackRoot 'test/regenerate-manifest.ps1') -Destination (Join-Path $root 'test/regenerate-manifest.ps1')
        $pwsh = (Get-Command pwsh).Source
        $out = & $pwsh -NoProfile -File (Join-Path $root 'test/regenerate-manifest.ps1') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "regenerate-manifest.ps1 must exit 0 in a temp copy. output: $(Limit-S6cOut $out)"
        $produced = Join-Path $root 'stack/manifest.json'
        Assert-FileExists $produced
        $repoManifest = Join-Path $stackRoot 'stack/manifest.json'
        Assert-Equal ((Get-Item -LiteralPath $repoManifest).Length) ((Get-Item -LiteralPath $produced).Length) 'produced manifest must match the repo manifest in length'
        Assert-Equal ((Get-FileHash -LiteralPath $repoManifest -Algorithm SHA256).Hash) ((Get-FileHash -LiteralPath $produced -Algorithm SHA256).Hash) 'produced manifest must be byte-identical to the repo stack/manifest.json (determinism)'
    }

    Test-Case 'L-8 coverage: regenerate-manifest.ps1 refuses a NUL-containing binary file under stack/ (ADR-004 D2 text-only guard)' {
        # ADR-004 D2: stack/ must stay text-only because the manifest hashes LF-normalized
        # bytes; the script must abort non-zero naming the binary file (git's NUL-in-first-
        # 8000-bytes detection rule). Runs against a temp copy only.
        $root = Join-Path $s6c 'regen-binary'
        New-Item -ItemType Directory -Path (Join-Path $root 'test') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack') -Destination (Join-Path $root 'stack') -Recurse
        Copy-Item -LiteralPath (Join-Path $stackRoot 'test/regenerate-manifest.ps1') -Destination (Join-Path $root 'test/regenerate-manifest.ps1')
        [System.IO.File]::WriteAllBytes((Join-Path $root 'stack/nul-byte.bin'), [byte[]](0, 1, 2, 3, 0))
        $pwsh = (Get-Command pwsh).Source
        $out = & $pwsh -NoProfile -File (Join-Path $root 'test/regenerate-manifest.ps1') 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "the binary guard must abort non-zero. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match 'nul-byte\.bin') "the error must name the binary file. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match 'binary') "the error must state the text-only reason. output: $(Limit-S6cOut $out)"
    }

    # ---- L-14 pins: empty-array `set -u` behavior on this bash (5.3) -------------------
    # Finding L-14 (accepted out of scope per human decision 2026-12-22; bash <= 4.3
    # untestable on this host): `set -u` + "${arr[@]}" on an EMPTY array errors on
    # bash <= 4.3, which would exit the hook 1 and fail open (documented wire
    # protocol). bash 5.3 here cannot demo that, so these are PINS: an empty list
    # value must render and the rendered hooks must keep their deny/allow behavior on
    # the bash that exists here.

    Test-Case 'L-14 pin: empty PROTECTED_DIR_LIST/FIXTURE_DIR_LIST/PERSONA_NAME_LIST values still render (exit 0)' {
        $r = Render-S6cFull 'l14-render' @{ PROTECTED_DIR_LIST = ''; FIXTURE_DIR_LIST = ''; PERSONA_NAME_LIST = '' }
        Assert-Equal 0 $r.Exit "render with empty list values must succeed. output: $(Limit-S6cOut $r.Out)"
        Assert-True ($r.Out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $r.Out)"
        Assert-FileExists (Join-Path $r.Proj '.vibe/hooks/Guard-Shell-Command.sh')
        Assert-FileExists (Join-Path $r.Proj '.vibe/hooks/Validate-Subagent-Spawn.sh')
    }

    Test-Case 'L-14 pin: with empty list values the rendered Guard-Shell still denies a force push and allows git status (exit 0)' {
        $r = Render-S6cFull 'l14-guard' @{ PROTECTED_DIR_LIST = ''; FIXTURE_DIR_LIST = ''; PERSONA_NAME_LIST = '' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Guard-Shell-Command.sh'
        $h = Invoke-S6cHook $hook '{"tool_input":{"command":"git push --force origin main"}}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "a direct force push must still deny with empty list values, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"tool_input":{"command":"git status"}}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "git status must stay allowed, got: $($h.Out)"
    }

    Test-Case 'L-14 pin: with an empty PERSONA_NAME_LIST the rendered spawn hook denies an unlisted config_name and allows a generic spawn (exit 0)' {
        $r = Render-S6cFull 'l14-spawn' @{ PROTECTED_DIR_LIST = ''; FIXTURE_DIR_LIST = ''; PERSONA_NAME_LIST = '' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        $msg = 'Review the diff for correctness and report findings with file references'
        Assert-True ($msg.Length -ge 40) 'the fixture message must clear the SPAWN_MIN_MESSAGE_LENGTH floor (40)'
        $h = Invoke-S6cHook $hook ('{"tool_input":{"config_name":"code-reviewer","message":"' + $msg + '"}}')
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "code-reviewer is not in the empty list — the spawn must deny, got: $($h.Out)"
        $h = Invoke-S6cHook $hook ('{"tool_input":{"message":"' + $msg + '"}}')
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "a generic spawn (no config_name) with a long message must be allowed, got: $($h.Out)"
    }

    # ---- M-7: Find-Bash resolution ------------------------------------------------------

    Test-Case 'M-7: Find-Bash prefers curated Git candidates over a PATH stub bash.exe and rejects the System32 WSL bash (Windows; non-Windows pin)' {
        # Finding M-7 (test/templates.tests.ps1 Find-Bash): pre-fix it tries
        # Get-Command bash FIRST, so PATH order decides — on this machine
        # C:\Windows\System32\bash.exe exists (WSL) and a stub bash.exe earlier on PATH
        # wins over the curated Git candidates. Fix direction: curated Git candidates
        # first, System32 results rejected. Scenario A puts a real PE stub (a copy of
        # cmd.exe named bash.exe) first on PATH; scenario B leaves System32 as the only
        # PATH entry. Both scenarios run and their failures are aggregated so one red
        # test carries the full evidence; PATH is restored in finally.
        if (-not $IsWindows) {
            # pin (non-Windows): Find-Bash returns a working bash
            $b = Find-Bash
            $null = & $b --version 2>$null
            Assert-Equal 0 $LASTEXITCODE "Find-Bash must return a working bash, got: $b"
            return
        }
        $origPath = $env:PATH
        $sys32 = Join-Path $env:SystemRoot 'System32'
        $stub = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-m7stub-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $stub | Out-Null
        $stubExe = Join-Path $stub 'bash.exe'
        Copy-Item -LiteralPath (Join-Path $sys32 'cmd.exe') -Destination $stubExe
        $problems = [System.Collections.Generic.List[string]]::new()
        try {
            # Scenario A (order): a stub bash.exe first on PATH must not win.
            $env:PATH = "$stub;$origPath"
            try {
                $resultA = Find-Bash
                Assert-False ($resultA -eq $stubExe) "scenario A: Find-Bash returned the PATH stub ($resultA) — curated Git candidates must win (pre-fix: Get-Command bash resolves the stub first)"
                Assert-False ($resultA -match [regex]::Escape($sys32)) "scenario A: Find-Bash returned a System32 path ($resultA)"
                $null = & $resultA --version 2>$null
                Assert-Equal 0 $LASTEXITCODE "scenario A: the resolved bash must run (--version exit 0), got: $resultA"
            } catch { $problems.Add("A: $($_.Exception.Message)") }
            # Scenario B (System32 rejection), only when the WSL bash.exe exists.
            if (Test-Path -LiteralPath (Join-Path $sys32 'bash.exe')) {
                $env:PATH = $sys32
                try {
                    $resultB = Find-Bash
                    Assert-False ($resultB -match [regex]::Escape($sys32)) "scenario B: Find-Bash returned the System32 WSL bash ($resultB) — it must be rejected (pre-fix: Get-Command bash resolves it)"
                    Assert-False ($resultB -eq $stubExe) "scenario B: Find-Bash returned the scenario-A stub ($resultB)"
                    $null = & $resultB --version 2>$null
                    Assert-Equal 0 $LASTEXITCODE "scenario B: the resolved bash must run (--version exit 0), got: $resultB"
                } catch { $problems.Add("B: $($_.Exception.Message)") }
            }
        } finally {
            $env:PATH = $origPath
            Remove-Item -LiteralPath $stub -Recurse -Force -ErrorAction SilentlyContinue
        }
        Assert-Equal 0 $problems.Count "M-7 failures: $($problems -join ' | ')"
    }
} finally {
    Remove-Item -LiteralPath $s6c -Recurse -Force -ErrorAction SilentlyContinue
}
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
