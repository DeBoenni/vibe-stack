#Requires -Version 7.0
# render-templates.ps1 — the vibe-stack placeholder engine.
#
# Simple {{NAME}} substitution over the templates, driven by an install map:
#   pwsh -NoProfile -File render-templates.ps1 -StackRoot <vibe-stack> -ProjectRoot <project> -Map <install-map.json> [-Values <values.json>] [-Defaults <defaults.json>] [-DryRun]
#
# Placeholder resolution order (highest wins):
#   1. -Values file (init interview + repo analysis)
#   2. comment defaults in the template itself:   # default: NAME = value
#      or in markdown:                            <!-- default: NAME = value -->
#   3. references/defaults.json (flat string keys)
# A default value of the form  ref:defaults.json#key.path  pulls a (multi-line)
# value from defaults.json by dotted path.
#
# Substitution runs to a fixpoint, so default values may themselves contain
# {{OTHER}} placeholders. After rendering, no {{NAME}} may remain: if any
# placeholder is unresolved the engine aborts with exit 1 and writes NOTHING.
#
# Modes per install-map entry:
#   render     — substitute placeholders, write text
#   copy       — byte-identical copy of one file
#   copy-tree  — byte-identical recursive copy
#   manifest   — render the project manifest last; {{GENERATED_FILES}},
#                {{STACK_NAME}}, {{STACK_VERSION}} are supplied by the engine
#
# Output: JSON summary on stdout (files with sha256), exit 0; validation
# failure: JSON with "unresolved", exit 1, no files written.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$StackRoot,
    [Parameter(Mandatory = $true)][string]$ProjectRoot,
    [Parameter(Mandatory = $true)][string]$Map,
    [string]$Values = '',
    [string]$Defaults = '',
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

$script:StackRoot = (Resolve-Path -LiteralPath $StackRoot).Path
$script:ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
if (-not $Defaults) { $Defaults = Join-Path $script:StackRoot 'skills/vibe-stack-init/references/defaults.json' }
$script:defaultsObj = Get-Content -LiteralPath $Defaults -Raw | ConvertFrom-Json

$stackManifestPath = Join-Path $script:StackRoot 'stack/manifest.json'
if (-not (Test-Path -LiteralPath $stackManifestPath)) {
    throw "stack manifest not found: $stackManifestPath (regenerate it in the vibe-stack repo with: pwsh -NoProfile -File test/regenerate-manifest.ps1)"
}
$script:stackManifest = Get-Content -LiteralPath $stackManifestPath -Raw | ConvertFrom-Json

# Effective value map: defaults.json (flat scalar keys), overridden by -Values.
$script:merged = @{}
foreach ($p in $script:defaultsObj.PSObject.Properties) {
    if ($null -ne $p.Value -and -not ($p.Value -is [System.Management.Automation.PSCustomObject]) -and -not ($p.Value -is [System.Collections.IList])) {
        $script:merged[$p.Name] = [string]$p.Value
    }
}
if ($Values) {
    if (-not (Test-Path -LiteralPath $Values)) { throw "values file not found: $Values" }
    $valuesObj = Get-Content -LiteralPath $Values -Raw | ConvertFrom-Json
    foreach ($p in $valuesObj.PSObject.Properties) { $script:merged[$p.Name] = [string]$p.Value }
}

$script:unresolved = [System.Collections.Generic.List[string]]::new()
$script:placeholders = [System.Collections.Generic.List[string]]::new()

function Get-JsonPath([object]$Obj, [string]$Key) {
    $cur = $Obj
    foreach ($part in $Key.Split('.')) {
        if ($null -eq $cur) { return $null }
        if ($cur -is [System.Management.Automation.PSCustomObject]) {
            $prop = $cur.PSObject.Properties[$part]
            if ($null -eq $prop) { return $null }
            $cur = $prop.Value
        } elseif ($cur -is [System.Collections.IDictionary]) {
            if (-not $cur.Contains($part)) { return $null }
            $cur = $cur[$part]
        } else {
            return $null
        }
    }
    return $cur
}

function Get-CommentDefaults([string]$Text) {
    $map = @{}
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '^\s*(?:#|<!--).*\bdefault:\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*(?:-->)?\s*$') {
            $map[$Matches[1]] = $Matches[2]
        }
    }
    return $map
}

function Resolve-Placeholder([hashtable]$Effective, [string]$Name) {
    if (-not $Effective.Contains($Name)) { return $null }
    $v = $Effective[$Name]
    if ($v -is [string] -and $v -match '^ref:defaults\.json#(.+)$') {
        return Get-JsonPath $script:defaultsObj $Matches[1]
    }
    return $v
}

function Invoke-Render([string]$Text, [hashtable]$CommentDefaults) {
    $effective = $script:merged.Clone()
    foreach ($k in $CommentDefaults.Keys) { $effective[$k] = $CommentDefaults[$k] }
    for ($i = 0; $i -lt 10; $i++) {
        $script:changedThisPass = $false
        $newText = [regex]::Replace($Text, '\{\{([A-Z0-9_]+)\}\}', [System.Text.RegularExpressions.MatchEvaluator]{
            param($m)
            $name = $m.Groups[1].Value
            if (-not $script:placeholders.Contains($name)) { $script:placeholders.Add($name) }
            $v = Resolve-Placeholder $effective $name
            if ($null -eq $v) {
                if (-not $script:unresolved.Contains($name)) { $script:unresolved.Add($name) }
                return $m.Value
            }
            $script:changedThisPass = $true
            return [string]$v
        })
        $Text = $newText
        if (-not $script:changedThisPass) { break }
    }
    foreach ($m in [regex]::Matches($Text, '\{\{([A-Z0-9_]+)\}\}')) {
        if (-not $script:unresolved.Contains($m.Groups[1].Value)) { $script:unresolved.Add($m.Groups[1].Value) }
    }
    # drop template-metadata lines (pure 'default:' directive comments) from the output
    $nl = if ($Text -match "`r`n") { "`r`n" } else { "`n" }
    $lines = [regex]::Split($Text, "`r?`n")
    if ($Text.EndsWith("`n")) { $lines = $lines + @('') }
    $kept = foreach ($line in $lines) {
        if ($line -match '^\s*(?:#|<!--)\s*default:\s*[A-Z0-9_]+\s*=.*$') { continue }
        $line
    }
    return ($kept -join $nl)
}

function Get-BytesSha256([byte[]]$Bytes) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([System.BitConverter]::ToString($sha.ComputeHash($Bytes)) -replace '-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}
function Get-StringSha256([string]$Text) {
    Get-BytesSha256 ([System.Text.Encoding]::UTF8.GetBytes($Text))
}
function Get-FileSha256([string]$Path) {
    Get-BytesSha256 ([System.IO.File]::ReadAllBytes($Path))
}

function Convert-ToTargetPath([string]$Target) {
    Join-Path $script:ProjectRoot ($Target -replace '/', [IO.Path]::DirectorySeparatorChar)
}

# ---- build the plan (render everything in memory first; write only if valid) ----
$script:plan = [System.Collections.Generic.List[object]]::new()   # @{ mode, target(abs), source, class, text|null, fileRecords }
$script:fileRecords = [System.Collections.Generic.List[object]]::new()  # { path, source, sha256, class }

$mapObj = Get-Content -LiteralPath $Map -Raw | ConvertFrom-Json
$manifestEntry = $null

foreach ($entry in $mapObj.entries) {
    $srcRel = $entry.source
    $src = Join-Path $script:StackRoot ($srcRel -replace '/', [IO.Path]::DirectorySeparatorChar)
    $targetRel = $entry.target
    switch ($entry.mode) {
        'copy' {
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "source not found: $src" }
            $script:plan.Add(@{ mode = 'copy'; source = $src; target = (Convert-ToTargetPath $targetRel); class = $entry.class })
            $script:fileRecords.Add(@{ path = $targetRel; source = $srcRel; sha256 = (Get-FileSha256 $src); class = $entry.class })
        }
        'copy-tree' {
            if (-not (Test-Path -LiteralPath $src -PathType Container)) { throw "source dir not found: $src" }
            $baseTarget = Convert-ToTargetPath $targetRel
            foreach ($f in (Get-ChildItem -LiteralPath $src -Recurse -File)) {
                $rel = $f.FullName.Substring($src.Length).TrimStart([IO.Path]::DirectorySeparatorChar)
                $tRel = ($targetRel.TrimEnd('/') + '/' + ($rel -replace [regex]::Escape([IO.Path]::DirectorySeparatorChar), '/'))
                $script:plan.Add(@{ mode = 'copy'; source = $f.FullName; target = (Convert-ToTargetPath $tRel); class = $entry.class })
                $script:fileRecords.Add(@{ path = $tRel; source = ($srcRel.TrimEnd('/') + '/' + ($rel -replace [regex]::Escape([IO.Path]::DirectorySeparatorChar), '/')); sha256 = (Get-FileSha256 $f.FullName); class = $entry.class })
            }
        }
        'render' {
            $text = [System.IO.File]::ReadAllText($src)
            $rendered = Invoke-Render $text (Get-CommentDefaults $text)
            $script:plan.Add(@{ mode = 'render'; target = (Convert-ToTargetPath $targetRel); class = $entry.class; text = $rendered })
            $script:fileRecords.Add(@{ path = $targetRel; source = $srcRel; sha256 = (Get-StringSha256 $rendered); class = $entry.class })
        }
        'manifest' {
            $manifestEntry = @{ source = $src; target = (Convert-ToTargetPath $targetRel); class = $entry.class }
        }
        default { throw "unknown mode '$($entry.mode)' for $srcRel" }
    }
}

# ---- manifest entry: rendered last, engine supplies STACK_NAME/STACK_VERSION/GENERATED_FILES ----
if ($manifestEntry) {
    $filesJson = ($script:fileRecords | ConvertTo-Json -Depth 5 -Compress)
    $script:merged['STACK_NAME'] = [string]$script:stackManifest.name
    $script:merged['STACK_VERSION'] = [string]$script:stackManifest.version
    $script:merged['GENERATED_FILES'] = $filesJson
    $mText = [System.IO.File]::ReadAllText($manifestEntry.source)
    $mRendered = Invoke-Render $mText (Get-CommentDefaults $mText)
    # validate the generated manifest parses as JSON
    $null = $mRendered | ConvertFrom-Json
    $script:plan.Add(@{ mode = 'render'; target = $manifestEntry.target; class = $manifestEntry.class; text = $mRendered })
}

# ---- validate: abort before writing anything if placeholders remain ----
if ($script:unresolved.Count -gt 0) {
    @{ ok = $false; unresolved = ($script:unresolved | Sort-Object -Unique) } | ConvertTo-Json -Compress
    exit 1
}

# ---- write ----
$written = [System.Collections.Generic.List[string]]::new()
if (-not $DryRun) {
    foreach ($item in $script:plan) {
        $dir = Split-Path -Parent $item.target
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        if ($item.mode -eq 'copy') {
            [System.IO.File]::Copy($item.source, $item.target, $true)
        } else {
            [System.IO.File]::WriteAllText($item.target, $item.text)
        }
        $written.Add($item.target)
    }
}

@{ ok = $true; dryRun = [bool]$DryRun; written = $written.Count; placeholders = ($script:placeholders | Sort-Object -Unique); files = $script:fileRecords } |
    ConvertTo-Json -Depth 5 -Compress
exit 0
