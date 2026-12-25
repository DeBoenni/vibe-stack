# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$miniMap = Join-Path $tmp2 'mini-map.json'

try {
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
        Copy-Item -Recurse -LiteralPath (Split-Path $engine) -Destination (Join-Path $iso 'scripts')
        $iproj = Join-Path $iso 'proj'
        New-Item -ItemType Directory -Path $iproj | Out-Null
        $oldEnv = $env:VIBE_STACK_ROOT
        $env:VIBE_STACK_ROOT = ConvertTo-BashPath $stackRoot
        try {
            $out = Invoke-Bash (Join-Path $iso 'scripts/render-templates.sh') @('-ProjectRoot', $iproj, '-Map', $miniMap, '-DryRun') 2>&1 | Out-String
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

    Test-Case 'engine exits 2 naming the missing file when a shipped awk program is absent (phase 3)' {
        $iso = Join-Path $tmp2 'iso-missing-awk'
        New-Item -ItemType Directory -Path $iso -Force | Out-Null
        Copy-Item -Recurse -LiteralPath (Split-Path $engine) -Destination (Join-Path $iso 'scripts')
        Remove-Item -LiteralPath (Join-Path $iso 'scripts/awk/jsonlib.awk') -Force -ErrorAction SilentlyContinue
        $iproj = Join-Path $iso 'proj'
        New-Item -ItemType Directory -Path $iproj | Out-Null
        $out = Invoke-Bash (Join-Path $iso 'scripts/render-templates.sh') @('-StackRoot', $stackRoot, '-ProjectRoot', $iproj) 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "expected exit 2 when a shipped awk program is missing. output: $out"
        Assert-True ($out -match 'jsonlib\.awk') "error must name the missing file. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $iproj -Recurse -File).Count 'nothing may be written'
    }

    Test-Case 'engine exits 2 when an input path contains a control character (parse-transport boundary)' {
        $iproj = Join-Path $tmp2 'ctl-proj'
        New-Item -ItemType Directory -Path $iproj | Out-Null
        $tabPath = "/tmp/va`tlues.json"
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $iproj, '-Values', $tabPath, '-DryRun') 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "expected exit 2 for a control-char input path. output: $out"
        Assert-True ($out -match 'control character') "error must name the problem. output: $out"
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

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
