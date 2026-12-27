# test/helpers.ps1 — shared framework and helpers for the vibe-stack test suite.
# Dot-sourced by run-tests.ps1 (serial) and run-one.ps1 (parallel) before any
# *.tests.ps1 file. Group files rely on dynamic scoping: variables they set at top
# level ($tmp2, $s6c, the fixture map paths) must keep these exact names or the
# test bodies and the helpers below silently stop resolving them.
# Console output is UTF-8 in every mode so redirected output is byte-stable across
# serial and parallel runs (ASCII is byte-identical to the pre-helpers runner).
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$script:repoRoot = Split-Path -Parent $PSScriptRoot
$script:pass = 0
$script:fail = 0
$script:failures = [System.Collections.Generic.List[string]]::new()
$script:TimingEnabled = $false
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

function New-TestWorkspace {
    # Own GUID temp dir plus the five map fixtures. Returns the dir; callers assign:
    #   $tmp2 = New-TestWorkspace
    #   $miniMap = Join-Path $tmp2 'mini-map.json'   (etc. per fixture file name)
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-group-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $dir | Out-Null

    # Minimal map fixture (~3 entries covering render + copy + manifest) for the pure
    # control-flow tests. References real stack files so it works with or without
    # -StackRoot. Cuts those tests from full-map renders (~138 files) to ~3 files.
    $miniMap = Join-Path $dir 'mini-map.json'
    @{ entries = @(
        @{ source = 'templates/constraints-md.template'; target = 'AGENTS.md'; mode = 'render'; class = 'template' }
        @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $miniMap

    # Reduced maps (just the hook under test + lib.sh + manifest) for the hook-specific
    # rendering tests. The hooks source lib.sh at runtime, so it must be in the map.
    $reducedMapShell = Join-Path $dir 'reduced-map-shell.json'
    @{ entries = @(
        @{ source = 'templates/hooks/Guard-Shell-Command.sh.template'; target = '.vibe/hooks/Guard-Shell-Command.sh'; mode = 'render'; class = 'template' }
        @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapShell
    $reducedMapGit = Join-Path $dir 'reduced-map-git.json'
    @{ entries = @(
        @{ source = 'templates/hooks/Guard-Git-Commit.sh.template'; target = '.vibe/hooks/Guard-Git-Commit.sh'; mode = 'render'; class = 'template' }
        @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapGit

    $reducedMapAgentsMd = Join-Path $dir 'reduced-map-agentsmd.json'
    @{ entries = @(
        @{ source = 'templates/agents-md.template'; target = 'AGENTS.md'; mode = 'render'; class = 'template' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapAgentsMd
    $reducedMapRunTests = Join-Path $dir 'reduced-map-runtests.json'
    @{ entries = @(
        @{ source = 'templates/hooks/Run-Tests-After-Test-Engineer.sh.template'; target = '.vibe/hooks/Run-Tests-After-Test-Engineer.sh'; mode = 'render'; class = 'template' }
        @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapRunTests
    $reducedMapAudit = Join-Path $dir 'reduced-map-audit.json'
    @{ entries = @(
        @{ source = 'templates/hooks/Guard-Shell-Audit.sh.template'; target = '.vibe/hooks/Guard-Shell-Audit.sh'; mode = 'render'; class = 'template' }
        @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapAudit
    $reducedMapFileWrite = Join-Path $dir 'reduced-map-filewrite.json'
    @{ entries = @(
        @{ source = 'templates/hooks/Guard-File-Write.sh.template'; target = '.vibe/hooks/Guard-File-Write.sh'; mode = 'render'; class = 'template' }
        @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        @{ source = 'templates/manifest.json.template'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
    ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reducedMapFileWrite

    return $dir
}

# s6c helpers: they close over $s6c, $stackRoot, $engine, $map and $script:Bash via
# dynamic scoping — a group file using them sets its own $s6c (GUID dir) at top level.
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

function Invoke-S6cHook([string]$Hook, [string]$Payload, [string]$cwd) {
    # Pipe the payload straight into the native bash (stdin does not flow through a pwsh
    # function). Returns @{ Out; Exit }. The optional -cwd runs the hook from that
    # directory (Push-Location for the duration): hooks whose behavior derives from the
    # cwd (Run-Fast-Checks' clean-tree skip and debounce key) need a deterministic cwd
    # in pins — the pwsh cwd during tests is the repo root, a dirty git work tree.
    if ($cwd) { Push-Location $cwd }
    try {
        $out = $Payload | & $script:Bash (ConvertTo-BashPath $Hook) 2>$null | Out-String
        $code = $LASTEXITCODE
    } finally {
        if ($cwd) { Pop-Location }
    }
    return @{ Out = $out; Exit = $code }
}

function Limit-S6cOut([string]$Out, [int]$Max = 400) {
    # Keep failure messages readable: a full-render summary JSON is ~10 KB.
    if ($null -eq $Out -or $Out.Length -le $Max) { return $Out }
    return $Out.Substring(0, $Max) + ' ...[truncated]'
}
