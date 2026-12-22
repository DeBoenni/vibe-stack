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
    foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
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
# jq presence changes hook JSON-parsing behavior (lib.sh jq fast paths are strict
# parsers; the awk fallback is the approximate scanner). Test assertions that depend
# on the parsing path branch on this flag: measured on jq-absent machines (this
# host); jq-path expectations are inferred from the strict-parser semantics and the
# lib.sh divergence comments.
& $script:Bash -c 'command -v jq >/dev/null 2>&1' 2>$null
$script:HookJsonJqPresent = ($LASTEXITCODE -eq 0)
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
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $stackRoot 'templates') -Recurse -File)) {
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
        foreach ($f in (Get-ChildItem -LiteralPath $tmp -Recurse -File)) {
            $content = Get-Content -LiteralPath $f.FullName -Raw
            Assert-False ($content -match '(?m)^\s*(?:#|<!--)\s*default:\s*[A-Z0-9_]+\s*=') "directive line left in $($f.FullName)"
        }
    }

    Test-Case 'dry run validates but writes nothing' {
        $dryProj = Join-Path $tmp2 'dryrun-proj'
        New-Item -ItemType Directory -Path $dryProj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $dryProj, '-Map', $miniMap, '-DryRun') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "dry-run exit code. output: $out"
        $files = @(Get-ChildItem -LiteralPath $dryProj -Recurse -File)
        Assert-Equal 0 $files.Count 'dry run must not write files'
    }

    Test-Case 'no unresolved {{PLACEHOLDER}} in any rendered file' {
        $files = @(Get-ChildItem -LiteralPath $tmp -Recurse -File)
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
        $targets = @(Get-ChildItem -LiteralPath $tmp -Recurse -File) +
                   @(Get-ChildItem -LiteralPath (Join-Path $stackRoot 'stack/skills') -Recurse -File)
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
        $targets = @(Get-ChildItem -LiteralPath (Join-Path $stackRoot 'templates') -Recurse -File)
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
        $written = @(Get-ChildItem -LiteralPath $tmp -Recurse -File | Where-Object { $_.FullName -ne $mp })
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
                $srcFiles = @(Get-ChildItem -LiteralPath $src -Recurse -File)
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
        $templates = @(Get-ChildItem -LiteralPath (Join-Path $stackRoot 'templates') -Recurse -File |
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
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
        # see zzz-slice6c.tests.ps1.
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
        # parse time (covered by the L-9 tests in zzz-slice6c.tests.ps1).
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
        # Review-round regression (security-auditor MEDIUM): after the round-1 scoping,
        # the legacy json_get_str awk fallback still took the first TEXTUAL occurrence
        # inside the scoped text, so a decoy key NESTED in tool_input that appears
        # before the real depth-1 key was inspected instead of it (under-deny,
        # measured). The fix under test: depth-1 reads (json_get_str_top) after
        # scoping, so only the direct tool_input.command is inspected.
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

    Test-Case 'L-1 review round: garbage-wrapped payload with a brace-matched tool_input (path-conditional)' {
        # Pins the scanner-defined silent class (reviewer reword), scoped per parsing
        # path (comment-hunter F1): on the awk fallback the scanner does not validate
        # overall JSON well-formedness — a brace-matched tool_input object inside
        # garbage wrapper text is still found, so the parsed-but-invalid rules apply
        # (empty config_name -> deny; measured on this jq-absent host). On the jq path
        # the strict parser rejects the garbage-wrapped payload, extraction yields
        # nothing and the hook fails open silent (inferred; jq absent here). The
        # silent class is only 'no brace-matched tool_input object found' (awk path).
        $proj = Join-Path $tmp2 'l1r-garbage-wrap'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        Assert-FileExists $hook
        $o = 'xxx{"tool_input":{"config_name":"","message":"Review the diff of the last commit and return the expected report."}}yyy' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        if ($script:HookJsonJqPresent) {
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "on the jq path a garbage-wrapped payload is unparseable and must fail open silent (inferred), got: $o"
        } else {
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "on the awk path a brace-matched tool_input inside garbage wrapper text is still parsed-but-invalid — the empty config_name must deny, got: $o"
        }
    }

    Test-Case 'L-1 review round: json_has_key requires key position (no false present on malformed input)' {
        # Review-round unit test (security-auditor LOW): the scanner matched a VALUE
        # string followed by a colon as a key on malformed input (fail-closed
        # false-positive). The fix under test: a depth-1 key must be preceded by '{'
        # or ',' (key position). Direct lib.sh function test via a probe script.
        $probe = Join-Path $tmp2 'l1r-haskey-probe.sh'
        @'
#!/usr/bin/env bash
set -u
. "$1"
json_has_key '{"a":"config_name" : "x"}' config_name; echo "malformed-value-colon=$?"
json_has_key '{"config_name":""}' config_name; echo "present-empty=$?"
json_has_key '{"a":{"config_name":1}}' config_name; echo "nested-only=$?"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((Join-Path $stackRoot 'stack/hooks/lib.sh')) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "probe exit. output: $o"
        Assert-True ($o -match 'malformed-value-colon=1') "a value string followed by a colon must not count as a present key, got: $o"
        Assert-True ($o -match 'present-empty=0') "a present empty-string key must still count as present (pin), got: $o"
        Assert-True ($o -match 'nested-only=1') "a nested-only key must not count as top-level present (pin), got: $o"
    }

    Test-Case 'L-2 residual pins: escaped keys, duplicate keys, non-string values on guard-shell (path-conditional)' {
        # Pins the DOCUMENTED residual contract (interrogator blind-spot suggestions;
        # security-auditor LOWs) so a scanner change that alters these behaviors goes
        # red deliberately instead of silently. The first two assertions are
        # path-conditional (comment-hunter F1 class): the awk fallback is approximate,
        # the jq fast paths are strict parsers (decoded keys, last-wins duplicates) —
        # measured on this jq-absent host; jq-path expectations inferred.
        #  - residual (b): an escaped key name (comm\u0061nd) is invisible to the awk
        #    scanner needle search -> silent allow (under-deny vs a strict parser;
        #    reachability inferred-none, UNVERIFIED); on the jq path the key decodes
        #    and the force push denies.
        #  - residual (c): duplicate keys are first-wins on the awk path, so a benign
        #    first occurrence masks a malignant second (under-deny vs strict JSON
        #    last-wins; human decision point — flip this pin only by explicit
        #    decision); on the jq path the last (malignant) occurrence wins -> deny.
        #  - value shapes: a non-string command value is not a command on both paths
        #    (consistent with the jq `strings` filter) — unconditional pin.
        $proj = Join-Path $tmp2 'l2-residual-pins'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $o = '{"tool_input":{"comm\u0061nd":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        if ($script:HookJsonJqPresent) {
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "on the jq path the escaped key decodes to command — the force push must deny (inferred), got: $o"
        } else {
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "on the awk path an escaped key name must stay invisible to the scanner (documented residual b), got: $o"
        }
        $o = '{"tool_input":{"command":"git status","command":"git push --force origin main"}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        if ($script:HookJsonJqPresent) {
            Assert-True ($o -match '"decision"\s*:\s*"deny"') "on the jq path duplicate keys are last-wins — the malignant second occurrence must deny (inferred), got: $o"
        } else {
            Assert-False ($o -match '"decision"\s*:\s*"deny"') "on the awk path duplicate keys must stay first-wins (documented residual c contract, pending human decision), got: $o"
        }
        $o = '{"tool_input":{"command":42}}' | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a non-string command value must not be treated as a command on either path (pin), got: $o"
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: non-integer SPAWN_MIN_MESSAGE_LENGTH aborts the render' {
        $proj = Join-Path $tmp2 'h1-spawn-min'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-spawn-min-values.json'
        @{ SPAWN_MIN_MESSAGE_LENGTH = 'forty' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapSpawn, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a non-integer SPAWN_MIN_MESSAGE_LENGTH. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: COMMIT_POLICY outside the enum aborts the render' {
        $proj = Join-Path $tmp2 'h1-commit-policy'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-commit-policy-values.json'
        @{ COMMIT_POLICY = 'nonsense' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a COMMIT_POLICY outside the enum. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a single quote in PROTECTED_DIR_LIST aborts the render' {
        $proj = Join-Path $tmp2 'h1-protected-sq'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-protected-sq-values.json'
        @{ PROTECTED_DIR_LIST = "src/'core', docs/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a single quote in PROTECTED_DIR_LIST. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a double quote in MERGE_POLICY aborts the render' {
        $proj = Join-Path $tmp2 'h1-merge-dq'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-merge-dq-values.json'
        @{ MERGE_POLICY = 'open a PR "and get human approval"' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapGit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a double quote in MERGE_POLICY. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $mproj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
    }

    Test-Case 'H-1: a newline in a dqsafe value aborts the render (TOML basic-string integrity)' {
        $proj = Join-Path $tmp2 'h1-dqnl'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-dqnl-values.json'
        @{ DISPLAY_NAME = "Dev`nActor" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a newline in DISPLAY_NAME. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written to the project root on abort'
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

} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
