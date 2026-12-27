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

    Test-Case 'engine exits 2 naming the missing file when a shipped jq program is absent' {
        $iso = Join-Path $tmp2 'iso-missing-jq'
        New-Item -ItemType Directory -Path $iso -Force | Out-Null
        Copy-Item -Recurse -LiteralPath (Split-Path $engine) -Destination (Join-Path $iso 'scripts')
        Remove-Item -LiteralPath (Join-Path $iso 'scripts/jq/hashjoin.jq') -Force -ErrorAction SilentlyContinue
        $iproj = Join-Path $iso 'proj'
        New-Item -ItemType Directory -Path $iproj | Out-Null
        $out = Invoke-Bash (Join-Path $iso 'scripts/render-templates.sh') @('-StackRoot', $stackRoot, '-ProjectRoot', $iproj) 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "expected exit 2 when a shipped jq program is missing. output: $out"
        Assert-True ($out -match 'hashjoin\.jq') "error must name the missing file. output: $out"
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
        Assert-Equal 'present' ([string]$byName['READONLY_DIR_LIST'].status) 'protected dirs detected'
        Assert-Equal 'present' ([string]$byName['PERSONA_NAMES'].status) 'personas detected'
        Assert-Equal 'auto' ([string]$byName['DEFAULT_BRANCH'].status) 'default branch auto-derived from git'
        Assert-Equal 'auto' ([string]$byName['LAYOUT'].status) 'layout auto'
        Assert-Equal 'missing' ([string]$byName['UNTRUSTED_INPUTS'].status) 'untrusted inputs missing'
        $out2 = Invoke-Bash $analyzer @((Join-Path $tmp2 'nope.md')) 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE 'missing AGENTS.md must exit 2'
    }

    Test-Case 'Phase 5 Task 5.4: FAST_CHECK_COMMAND detection prefers a lint/typecheck candidate over an earlier full-suite line' {
        # Red-green pin for the Phase 5 detection change (plan Task 5.4): run-fast-checks now
        # fires once per main-agent turn and its header contract requires FAST_CHECK_COMMAND
        # to complete in SECONDS, so the analyzer must prefer a lint/typecheck/floor-guard
        # candidate when several lines match — the old first-match (-m1) picked whichever
        # line came first. Verified RED on the unmodified script (evidence named the
        # full-suite line).
        $analyzer = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/analyze-agents-md.sh'
        $dir = Join-Path $tmp2 'fc-prefer'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $fixture = Join-Path $dir 'AGENTS.md'
        @'
# Sample
- post-edit hook: run the full test suite (Invoke-Pester)
- fast-check command: eslint . && tsc --noEmit
'@ | Set-Content -LiteralPath $fixture
        $out = Invoke-Bash $analyzer @($fixture) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "analyzer exit. output: $out"
        $fc = $null
        foreach ($i in ($out | ConvertFrom-Json)) { if ([string]$i.item -eq 'FAST_CHECK_COMMAND') { $fc = $i } }
        Assert-Equal 'present' ([string]$fc.status) 'a lint/typecheck candidate must be detected'
        Assert-True ([string]$fc.evidence -match 'eslint') "the preferred candidate must win over the earlier full-suite line. evidence: $($fc.evidence)"
    }

    Test-Case 'Phase 5 Task 5.4: FAST_CHECK_COMMAND detection never selects the full test suite (rejection note; neutral control stays present)' {
        # Red-green pin (plan Task 5.4): when every candidate line looks like the full test
        # suite (minutes per run), the analyzer must report the item missing with a rejection
        # note stating the seconds contract, so the init interview asks instead of pre-filling
        # a minutes-long command. Verified RED on the unmodified script (status was present).
        # Control: a neutral candidate (neither fast-shaped nor full-suite) still reports
        # present — the change must not over-reject.
        $analyzer = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/analyze-agents-md.sh'
        $dir = Join-Path $tmp2 'fc-reject'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $fixture = Join-Path $dir 'AGENTS.md'
        @'
# Sample
- post-edit hook: run the full test suite
'@ | Set-Content -LiteralPath $fixture
        $out = Invoke-Bash $analyzer @($fixture) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "analyzer exit (reject). output: $out"
        $fc = $null
        foreach ($i in ($out | ConvertFrom-Json)) { if ([string]$i.item -eq 'FAST_CHECK_COMMAND') { $fc = $i } }
        Assert-Equal 'missing' ([string]$fc.status) 'a lone full-suite candidate must not be selected'
        Assert-True ([string]$fc.evidence -match 'seconds') "the rejection note must state the seconds contract. evidence: $($fc.evidence)"
        $dir2 = Join-Path $tmp2 'fc-neutral'
        New-Item -ItemType Directory -Path $dir2 -Force | Out-Null
        $fixture2 = Join-Path $dir2 'AGENTS.md'
        @'
# Sample
- the post-edit hook runs the fast checks on save
'@ | Set-Content -LiteralPath $fixture2
        $out2 = Invoke-Bash $analyzer @($fixture2) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "analyzer exit (neutral). output: $out2"
        $fc2 = $null
        foreach ($i in ($out2 | ConvertFrom-Json)) { if ([string]$i.item -eq 'FAST_CHECK_COMMAND') { $fc2 = $i } }
        Assert-Equal 'present' ([string]$fc2.status) 'a neutral candidate must still be detected (no over-rejection)'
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

    # ---- Phase 0 coverage-gap pins (jq-only render engine plan, Task 0.2) ----
    # These pin engine behaviors the rewrite depends on but no existing test covers
    # (plan section 6 gaps: mydefault: boundary, ref: isolation, HTML comment defaults,
    # fixpoint cap / cyclic placeholders, summary schema). They pass against the
    # CURRENT engine unchanged; the bash/jq rewrite must keep them green. Fixture
    # stack roots are minimal: stack/manifest.json (a parse input) plus per-test
    # templates/maps/defaults, with -Defaults passed explicitly.
    $p0 = Join-Path $tmp2 'phase0'
    New-Item -ItemType Directory -Path (Join-Path $p0 'stack') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $p0 'scratch') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $p0 'stack/manifest.json')
    $p0defaults = Join-Path $p0 'defaults.json'
    Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination $p0defaults
    function Write-P0Template([string]$name, [string]$content) {
        [System.IO.File]::WriteAllText((Join-Path $p0 "scratch/$name"), $content, [System.Text.UTF8Encoding]::new($false))
    }
    function Write-P0Map([string]$name, [string]$template) {
        $mapPath = Join-Path $p0 $name
        [System.IO.File]::WriteAllText($mapPath, '{ "entries": [ { "source": "scratch/' + $template + '", "target": "out.txt", "mode": "render", "class": "template" } ] }', [System.Text.UTF8Encoding]::new($false))
        return $mapPath
    }

    Test-Case 'Phase 0 pin: mydefault: does not match the default: directive (comment-default boundary)' {
        # Plan 6.5 gap: find_default() rejects a "default:" whose preceding character
        # is [A-Za-z0-9_], so "# mydefault: FOO = wrong" must NOT set FOO — the render
        # aborts with FOO unresolved and writes nothing.
        Write-P0Template 'mydefault.template' "# mydefault: FOO = wrong`n# default: BAR = right`nx={{FOO}}`n"
        $map = Write-P0Map 'map-mydefault.json' 'mydefault.template'
        $proj = Join-Path $p0 'proj-mydefault'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "mydefault: must not extract; FOO stays unresolved. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "abort must be ok:false. output: $out"
        Assert-True ($out -match 'FOO') "abort must name FOO. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'Phase 0 pin: a whitespace-prefixed default: later in a comment line still extracts' {
        # Same pre-char rule, positive side: in "# prefix default: BAZ = spaced" the
        # character before "default:" is a space, so the directive DOES extract.
        # Current behavior (pinned exactly): the directive line itself is NOT stripped
        # post-render — the stripping regex requires default: directly after the
        # comment opener, so the line survives into the output.
        Write-P0Template 'prefix.template' "# default: BAR = right`n# prefix default: BAZ = spaced`nx={{BAR}}|{{BAZ}}`n"
        $map = Write-P0Map 'map-prefix.json' 'prefix.template'
        $proj = Join-Path $p0 'proj-prefix'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render must succeed. output: $out"
        $rendered = [System.IO.File]::ReadAllText((Join-Path $proj 'out.txt'))
        Assert-Equal "# prefix default: BAZ = spaced`nx=right|spaced`n" $rendered 'extraction and stripping behavior'
    }

    Test-Case 'Phase 0 pin: ref:defaults.json# lookups resolve nested, number, escaped and multi-line values' {
        # Plan 6.4 gap: dotted-path traversal over nested defaults plus the raw-token
        # vs unescaped-value disambiguation (JSON string tokens decode; numbers pass
        # through as their raw digits; \n decodes to a real newline).
        $defs = Join-Path $p0 'defaults-ref.json'
        [System.IO.File]::WriteAllText($defs, '{ "probe": { "a": { "b": "deep value" }, "num": 42, "esc": "quoted \"value\" here", "ml": "line1\nline2" } }', [System.Text.UTF8Encoding]::new($false))
        Write-P0Template 'ref.template' "# default: DEEP = ref:defaults.json#probe.a.b`n# default: NUM = ref:defaults.json#probe.num`n# default: ESC = ref:defaults.json#probe.esc`n# default: ML = ref:defaults.json#probe.ml`nx={{DEEP}}|{{NUM}}|{{ESC}}|{{ML}}`n"
        $map = Write-P0Map 'map-ref.json' 'ref.template'
        $proj = Join-Path $p0 'proj-ref'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $defs, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "ref render must succeed. output: $out"
        $rendered = [System.IO.File]::ReadAllText((Join-Path $proj 'out.txt'))
        Assert-Equal "x=deep value|42|quoted `"value`" here|line1`nline2`n" $rendered 'ref: resolution across value shapes'
    }

    Test-Case 'Phase 0 pin: a ref: to a missing defaults.json path is unresolved (abort, nothing written)' {
        # Plan 6.4: lookup() returns not-found for a missing dotted path, so the
        # placeholder is UNRESOLVED and the render aborts before writing.
        Write-P0Template 'refmiss.template' "# default: MISS = ref:defaults.json#probe.nope`nx={{MISS}}`n"
        $map = Write-P0Map 'map-refmiss.json' 'refmiss.template'
        $proj = Join-Path $p0 'proj-refmiss'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "missing ref: path must abort. output: $out"
        Assert-True ($out -match 'MISS') "abort must name MISS. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'Phase 0 pin: HTML comment defaults extract and strip only the trailing -->' {
        # Plan 6.5 gap: <!-- default: NAME = value --> directives extract like # ones;
        # the value strip removes only the FINAL --> (the regex anchors at end of
        # string), so an interior --> survives; both directive lines are stripped
        # post-render.
        Write-P0Template 'html.template' "<!-- default: HNAME = html value -->`n<!-- default: HTRAIL = keep me --> trailing -->`nx={{HNAME}}|{{HTRAIL}}`n"
        $map = Write-P0Map 'map-html.json' 'html.template'
        $proj = Join-Path $p0 'proj-html'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "HTML default render must succeed. output: $out"
        $rendered = [System.IO.File]::ReadAllText((Join-Path $proj 'out.txt'))
        Assert-Equal "x=html value|keep me --> trailing`n" $rendered 'HTML comment-default extraction and stripping'
    }

    Test-Case 'Phase 0 pin: fixpoint substitution resolves a placeholder chain within the 10-pass cap' {
        # Plan 6.6: comment defaults may contain {{OTHER}} placeholders; the fixpoint
        # loop resolves a 3-link chain to its final value.
        Write-P0Template 'chain3.template' "# default: A = {{B}}`n# default: B = {{C}}`n# default: C = final`nx={{A}}`n"
        $map = Write-P0Map 'map-chain3.json' 'chain3.template'
        $proj = Join-Path $p0 'proj-chain3'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "chain render must succeed. output: $out"
        $rendered = [System.IO.File]::ReadAllText((Join-Path $proj 'out.txt'))
        Assert-Equal "x=final`n" $rendered 'fixpoint chain resolution'
    }

    Test-Case 'Phase 0 pin: a chain deeper than the 10-pass cap aborts as unresolved (strict contract)' {
        # Plan 6.6 gap, decided in hardening plan Task 5 (D1): the engine header promises
        # that no {{NAME}} may remain and that a leftover aborts with exit 1 and writes
        # NOTHING. A 12-link chain exceeds the 10-pass cap, so substitution stops with
        # {{L11}} still in the text; that leftover is now recorded as UNRESOLVED and the
        # render aborts instead of writing a file containing a live placeholder (the
        # previous pinned behavior was exit 0 with {{L11}} written). No shipped template
        # chains deeper than the cap, so no real render changes (golden-diff 9/9).
        $chainLines = @(1..12 | ForEach-Object { "# default: L$_ = {{L$($_ + 1)}}" }) + '# default: L13 = final' + 'x={{L1}}'
        Write-P0Template 'chain12.template' (($chainLines -join "`n") + "`n")
        $map = Write-P0Map 'map-chain12.json' 'chain12.template'
        $proj = Join-Path $p0 'proj-chain12'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "capped chain must abort. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-False $j.ok 'capped chain: ok:false'
        Assert-True (@($j.unresolved) -contains 'L11') "capped chain: the leftover placeholder must be named. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'Phase 0 pin: cyclic placeholders abort as unresolved instead of rendering a live {{...}}' {
        # Plan 6.6 gap, decided in hardening plan Task 5 (D1). A<->B alternates every pass,
        # so the fixpoint never settles and the cap stops the loop with {{CA}} still in the
        # text; the leftover is recorded as UNRESOLVED and the render aborts (the previous
        # pinned behavior was exit 0 with {{CA}} written — it contradicted the header).
        Write-P0Template 'cyclic.template' "# default: CA = {{CB}}`n# default: CB = {{CA}}`nx={{CA}}`n"
        $map = Write-P0Map 'map-cyclic.json' 'cyclic.template'
        $proj = Join-Path $p0 'proj-cyclic'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "cyclic placeholders must abort. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-False $j.ok 'cyclic: ok:false'
        Assert-True (@($j.unresolved) -contains 'CA') "cyclic: the leftover placeholder must be named. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'Phase 0 pin: the ok:true summary carries the complete JSON schema' {
        # Plan Task 0.2: pin the full summary contract — exact key set, value types,
        # sorted unique placeholders, and the files[] entry shape (path/source/sha256/
        # class) that vibe-stack-update consumes.
        $proj = Join-Path $tmp2 'p0-schema'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "schema render must succeed. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-True $j.ok 'summary.ok'
        Assert-Equal 'dryRun,files,kept,ok,placeholders,written' (@($j.PSObject.Properties.Name | Sort-Object) -join ',') 'summary key set'
        Assert-True ($j.dryRun -is [bool]) 'dryRun is a bool'
        Assert-False $j.dryRun 'dryRun false for a real render'
        Assert-True ($j.written -is [int] -or $j.written -is [long]) 'written is a number'
        Assert-True ($j.kept -is [int] -or $j.kept -is [long]) 'kept is a number'
        $ph = @($j.placeholders)
        Assert-True ($ph.Count -ge 1) 'placeholders non-empty'
        Assert-Equal (@($ph | Sort-Object) -join ',') ($ph -join ',') 'placeholders sorted ascending'
        Assert-Equal $ph.Count @($ph | Select-Object -Unique).Count 'placeholders unique'
        $files = @($j.files)
        Assert-True ($files.Count -ge 1) 'files non-empty (mini map has a manifest entry)'
        foreach ($f in $files) {
            Assert-Equal 'class,path,sha256,source' (@($f.PSObject.Properties.Name | Sort-Object) -join ',') "file entry key set: $($f.path)"
            Assert-True ($f.sha256 -match '^[0-9a-f]{64}$') "sha256 is 64 lowercase hex: $($f.path)"
            Assert-True ($f.class -in @('generic', 'template')) "class in domain: $($f.path)"
        }
    }

    Test-Case 'Phase 0 pin: a map without a manifest entry still emits files:[] in the ok:true summary' {
        # Code-review Phase 0 finding: the engine emits "files":[] (despite written>N)
        # when the install map has no manifest-mode entry — filesArray stays '[]' because
        # the manifest op is what populates it. Pinned here so a rewrite that always
        # emits a populated files array (or drops the key) fails loud.
        $noManifestMap = Join-Path $tmp2 'no-manifest-map.json'
        @{ entries = @(
            @{ source = 'templates/constraints-md.template'; target = 'AGENTS.md'; mode = 'render'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $noManifestMap
        $proj = Join-Path $tmp2 'p0-nomanifest'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $noManifestMap) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "no-manifest render must succeed. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-True $j.ok 'summary.ok'
        Assert-True ($j.written -ge 1) 'written >= 1 (the render entry was written)'
        Assert-Equal 0 @($j.files).Count 'files is an empty array when the map has no manifest entry'
    }

    Test-Case 'Phase 0 pin: ok:false summaries carry the error and unresolved shapes' {
        # Plan Task 0.2: the two abort contracts — {"ok":false,"error":...} (re-init
        # protection) and {"ok":false,"unresolved":[...]} (placeholder abort) — with
        # no cross-contamination of keys.
        $proj = Join-Path $tmp2 'p0-errshape'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $proj 'AGENTS.md'), '# existing', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "re-init must abort. output: $out"
        $j = $out | ConvertFrom-Json
        Assert-False $j.ok 'error shape: ok false'
        Assert-True (-not [string]::IsNullOrEmpty([string]$j.error)) 'error shape: error present'
        Assert-False (@($j.PSObject.Properties.Name) -contains 'unresolved') 'error shape has no unresolved key'
        Write-P0Template 'unresolved.template' "x={{NO_SUCH}}`n"
        $mapU = Write-P0Map 'map-unresolved.json' 'unresolved.template'
        $proj2 = Join-Path $tmp2 'p0-errshape2'
        New-Item -ItemType Directory -Path $proj2 -Force | Out-Null
        $out2 = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj2, '-Map', $mapU) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "unresolved must abort. output: $out2"
        $j2 = $out2 | ConvertFrom-Json
        Assert-False $j2.ok 'unresolved shape: ok false'
        Assert-True (@($j2.unresolved) -contains 'NO_SUCH') 'unresolved shape names NO_SUCH'
        Assert-False (@($j2.PSObject.Properties.Name) -contains 'error') 'unresolved shape has no error key'
    }

    Test-Case 'a placeholder that survives on a dropped directive line still aborts (no silent loss)' {
        # Directive-shaped lines are dropped AFTER substitution, so a value that introduces a
        # placeholder on the LAST pass lands it on a line that is then discarded — no pass ever
        # sees it, so the render reported ok:true while breaking the header's "no {{NAME}} may
        # remain" promise. Dropped lines are scanned.
        # The chain length is load-bearing: pass k resolves X(k) and does not rescan what it
        # inserted, so pass 10 must introduce {{X11}}. A 9-link chain would let pass 10 see it
        # and this pin would pass with the fix removed. If the 10-pass cap ever changes, re-check
        # that this pin still discriminates.
        $defs = Join-Path $p0 'defaults-dropped.json'
        $chain = New-Object System.Text.StringBuilder
        [void]$chain.Append('{')
        for ($i = 1; $i -le 9; $i++) { [void]$chain.Append("`"c$i`":`"{{X$($i+1)}}`",") }
        [void]$chain.Append('"c10":"MID\n# default: G = {{X11}}\nEND"}')
        [System.IO.File]::WriteAllText($defs, $chain.ToString(), [System.Text.UTF8Encoding]::new($false))
        $tpl = New-Object System.Text.StringBuilder
        for ($i = 1; $i -le 10; $i++) { [void]$tpl.Append("# default: X$i = ref:defaults.json#c$i`n") }
        [void]$tpl.Append("start {{X1}} end`n")
        Write-P0Template 'dropped.template' $tpl.ToString()
        $map = Write-P0Map 'map-dropped.json' 'dropped.template'
        $proj = Join-Path $p0 'proj-dropped'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $defs, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "a placeholder on a dropped directive line must abort. output: $out"
        Assert-True ($out -match 'X11') "the abort must name the placeholder. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'a dropped directive line carrying no placeholder still renders ok:true' {
        # Negative control for the pin above: the dropped-line sink must abort only when a
        # directive line took a placeholder with it, not on every template that has one.
        Write-P0Template 'clean.template' "# default: A = hello`nvalue {{A}}`n"
        $map = Write-P0Map 'map-clean.json' 'clean.template'
        $proj = Join-Path $p0 'proj-clean'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "a dropped directive line without a placeholder must not abort. output: $out"
        Assert-True ($out -match '"ok":true') "the summary must report ok:true. output: $out"
        Assert-Equal "value hello`n" ([System.IO.File]::ReadAllText((Join-Path $proj 'out.txt'))) 'the directive line is dropped and the value substituted'
    }

    Test-Case 'a template whose last line ends with a bare CR renders LF (no manufactured CRLF)' {
        # A bare CR at EOF must not manufacture a CRLF file: the content CR is dropped, so the
        # output stays LF. Contract choice, not old-engine parity — do not restore CRLF
        # (plan.md §6.12 F3). Scope: one trailing CR.
        $fs = Join-Path $tmp2 'trailcr-stack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/t.template'), "l1`nl2`nl3`r", [System.Text.UTF8Encoding]::new($false))
        $tmap = Join-Path $tmp2 'trailcr-map.json'
        @{ entries = @(
            @{ source = 'scratch/t.template'; target = 'out.txt'; mode = 'render'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tmap
        $tproj = Join-Path $tmp2 'trailcr-proj'
        New-Item -ItemType Directory -Path $tproj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-Defaults', $p0defaults, '-ProjectRoot', $tproj, '-Map', $tmap) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "the render must succeed. output: $out"
        $bytes = [System.IO.File]::ReadAllText((Join-Path $tproj 'out.txt'))
        Assert-Equal "l1`nl2`nl3`n" $bytes "a bare CR at EOF must not flip the file to CRLF: $($bytes -replace "`r", '<CR>' -replace "`n", '<LF>')"
    }

    Test-Case 'install-map targets and sources cannot escape their roots (path containment)' {
        # security-auditor findings (hardening plan Task 3): a target is joined to the
        # staging dir and to the project root and a source to the stack root, then handed to
        # cp, tar and the shell. The first version walked '/' segments only, which the audit
        # broke with Windows backslash separators ('..\..\x' climbs out on Git Bash and
        # wrote outside the root even under -DryRun), and TAB/newline bytes forged extra
        # plan.tsv ops. The predicate now also refuses backslashes and TAB/CR/LF, and applies
        # to sources. Every check runs before staging, so the tar pipe and the no-tar cp
        # fallback are covered alike; a '../'-free map still renders (asserted last).
        $vectors = @(
            @{ Name = 'dotdot'; Target = '../escaped.txt' }
            @{ Name = 'nested'; Target = 'a/../../escaped.txt' }
            @{ Name = 'absolute'; Target = '/tmp/escaped.txt' }
            @{ Name = 'backslash'; Target = '..\..\escaped.txt' }
            @{ Name = 'backslash-mixed'; Target = 'a\..\escaped.txt' }
            @{ Name = 'dot-segment'; Target = './escaped.txt' }
            @{ Name = 'empty-segment'; Target = 'a//escaped.txt' }
            @{ Name = 'drive-prefix'; Target = 'C:/escaped.txt' }
            @{ Name = 'tab-forge'; Target = "p`ncopy`tstack/hooks/lib.sh`t../../escaped.txt`tcls" }
            @{ Name = 'mode-forge'; Target = 'ok.md'; Mode = "copy`tstack/hooks/lib.sh`t../../escaped.txt`tcls" }
            @{ Name = 'class-forge'; Target = 'ok.md'; Class = "cls`ncopy`tstack/hooks/lib.sh`t../../escaped.txt`tcls" }
            @{ Name = 'bad-mode'; Target = 'ok.md'; Mode = 'nonsense' }
            @{ Name = 'empty'; Target = '' }
        )
        $problems = [System.Collections.Generic.List[string]]::new()
        foreach ($v in $vectors) {
            $mpath = Join-Path $tmp2 ("contain-map-" + $v.Name + ".json")
            # mode/class are engine-validated fields too: a TAB in mode or an LF in class
            # re-splits plan.tsv into an op whose paths were never containment-checked, which
            # the security-auditor proved end to end before the fields were checked.
            $entry = @{ source = 'templates/manifest.json.template'; target = $v.Target; mode = 'render'; class = 'template' }
            if ($v.ContainsKey('Mode')) { $entry.mode = $v.Mode }
            if ($v.ContainsKey('Class')) { $entry.class = $v.Class }
            @{ entries = @($entry) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $mpath
            foreach ($dryRun in @($false, $true)) {
                $label = if ($dryRun) { $v.Name + '-dryrun' } else { $v.Name }
                # The project sits one level below $outer, so a '../' escape lands in $outer and
                # a '..\..' escape lands in $tmp2: asserting only the project dir (as the first
                # version did) cannot see either.
                $outer = Join-Path $tmp2 ("contain-outer-" + $label)
                $cproj = Join-Path $outer 'proj'
                New-Item -ItemType Directory -Path $cproj -Force | Out-Null
                $extra = @()
                if ($dryRun) { $extra = @('-DryRun') }
                $out = Invoke-Bash $engine (@('-StackRoot', $stackRoot, '-ProjectRoot', $cproj, '-Map', $mpath) + $extra) 2>&1 | Out-String
                if ($LASTEXITCODE -ne 1) { $problems.Add("${label}: expected exit 1, got $LASTEXITCODE. output: $out"); continue }
                if ($out -notmatch '\{"ok":false,"error":"install map (target|source|entry|field)') {
                    $problems.Add("${label}: missing the ok:false containment error. output: $out")
                }
                if ($out -notmatch 'entries\.0') { $problems.Add("${label}: abort must name the map entry. output: $out") }
                $written = @(Get-ChildItem -LiteralPath $outer -Recurse -File -Force).Count
                if ($written -ne 0) { $problems.Add("${label}: $written file(s) written at or outside the project root on abort") }
                if (Test-Path -LiteralPath (Join-Path $tmp2 'escaped.txt')) {
                    $problems.Add("${label}: a two-level-escaping target wrote beside the temp root")
                }
            }
        }
        # A source outside the stack root must not be read into the project either.
        $srcEscape = Join-Path $tmp2 'contain-src-escape.json'
        @{ entries = @(
            @{ source = '../outside-the-stack.txt'; target = 'leak.txt'; mode = 'copy'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $srcEscape
        $sproj = Join-Path $tmp2 'contain-proj-src'
        New-Item -ItemType Directory -Path $sproj -Force | Out-Null
        $outSrc = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $sproj, '-Map', $srcEscape) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "a source escaping the stack root must abort. output: $outSrc"
        Assert-True ($outSrc -match 'install map source escapes the stack root') "the abort must name the source problem. output: $outSrc"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $sproj -Recurse -File -Force).Count 'nothing may be written on abort'
        Assert-Equal 0 $problems.Count "containment failures: $($problems -join '; ')"
        # The rejection must not be a blanket refusal: the ordinary reduced map still renders.
        $okproj = Join-Path $tmp2 'contain-ok'
        New-Item -ItemType Directory -Path $okproj -Force | Out-Null
        $outOk = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $okproj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "a '..'-free map must render unchanged. output: $outOk"
        Assert-FileExists (Join-Path $okproj '.vibe/hooks/Guard-Shell-Command.sh')
    }

    Test-Case 'ok:false stdout stays valid JSON when a placeholder token contains a quote' {
        # hardening plan Task 4: a {{...}} token is raw template text, so it may contain a
        # quote, backslash or control char and lands in the unresolved array verbatim.
        # Interpolating it unescaped emitted invalid JSON on stdout (pre-existing parity
        # with the old engine). System.Text.Json is a strict RFC-8259 parser, so a raw
        # quote inside the array fails the parse below.
        $proj = Join-Path $tmp2 'p0-quoted-token'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        Write-P0Template 'quoted.template' "x={{A`"B}}`n"
        $map = Write-P0Map 'map-quoted.json' 'quoted.template'
        $out = Invoke-Bash $engine @('-StackRoot', $p0, '-Defaults', $p0defaults, '-ProjectRoot', $proj, '-Map', $map) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "a token with a quote must be unresolved. output: $out"
        $okLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        Assert-True (-not [string]::IsNullOrEmpty($okLine)) "ok:false line missing. output: $out"
        $doc = [System.Text.Json.JsonDocument]::Parse($okLine)  # throws on invalid JSON
        $names = @($doc.RootElement.GetProperty('unresolved').EnumerateArray() | ForEach-Object { $_.GetString() })
        Assert-True ($names -contains 'A"B') "unresolved must carry the literal token, got: $($names -join ', ')"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'the no-tar write fallback refuses to write through a symlinked directory' {
        # code-review finding on the Task-3 hardening: containment is lexical, so a symlinked
        # directory that already exists inside the project is invisible to it. GNU tar unlinks
        # what is in the way, but the no-tar cp fallback follows the link and writes outside
        # the root. The fallback now aborts when a target component is a symlink.
        # The fallback is forced with a PATH that holds shims for every external tool the
        # engine needs except tar.
        $fs = Join-Path $tmp2 'symlink-stack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination (Join-Path $fs 'skills/vibe-stack-init/references/defaults.json')
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), "hello`n", [System.Text.UTF8Encoding]::new($false))
        $smap = Join-Path $tmp2 'symlink-map.json'
        @{ entries = @(
            @{ source = 'scratch/x.template'; target = 'link/pwned.txt'; mode = 'render'; class = 'template' }
            @{ source = 'stack/manifest.json'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $smap
        $outside = Join-Path $tmp2 'symlink-outside'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $sproj = Join-Path $tmp2 'symlink-proj'
        New-Item -ItemType Directory -Path $sproj -Force | Out-Null
        $harness = Join-Path $tmp2 'symlink-harness.sh'
        $harnessText = @'
set -u
bare=$1; outside=$2; proj=$3; engine=$4; stack=$5; map=$6
mkdir -p "$bare"
for t in jq mkdir cp dirname sort mktemp rm sha256sum; do
    p=$(command -v "$t") || { echo "harness: missing $t" >&2; exit 3; }
    printf '#!/bin/sh\nexec %s "$@"\n' "$p" > "$bare/$t"
    chmod +x "$bare/$t"
done
mkdir -p "$proj"
# A symlinked directory: 'ln -s' degrades to a real directory on MSYS, so use a junction
# there (Windows junction = reparse point, which test -L reports and cp follows).
case ${OSTYPE:-} in
    msys*|cygwin*)
        cmd //c "mklink /J $(cygpath -w "$proj/link") $(cygpath -w "$outside")" >/dev/null
        [ -L "$proj/link" ] || { echo "harness: junction not created"; exit 3; } ;;
    *) ln -s "$outside" "$proj/link" || { echo "harness: link not created"; exit 3; }
       [ -L "$proj/link" ] || { echo "harness: link not created"; exit 3; } ;;
esac
# $BASH is the absolute interpreter this harness runs under: the engine must start with
# the stripped PATH in effect for its own children (bash -n is only used for .sh targets).
PATH=$bare "$BASH" "$engine" -StackRoot "$stack" -ProjectRoot "$proj" -Map "$map"
echo "engine-exit=$?"
echo "outside-count=$(ls -A "$outside" | wc -l)"
'@
        [System.IO.File]::WriteAllText($harness, ($harnessText -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $harness @((Join-Path $tmp2 'bare-bin'), $outside, $sproj, $engine, $fs, $smap) 2>&1 | Out-String
        Assert-True ($out -match 'engine-exit=1') "the fallback must abort (exit 1), not write through the link. output: $out"
        Assert-True ($out -match 'refusing to write through symlink') "the abort must say why. output: $out"
        Assert-True ($out -match 'outside-count=0') "nothing may land outside the project root. output: $out"
        Assert-True (Test-Path -LiteralPath (Join-Path $sproj 'link')) 'the symlink itself stays untouched'
    }

    Test-Case 'the no-tar write fallback replaces a link at the final path component instead of writing through it' {
        # security-auditor round-3 finding: the directory-component guard skips the last
        # segment, and cp follows both a symlinked destination file and a hard link. The
        # fallback now unlinks the destination before copying, which replaces either kind of
        # link (the tar path already did). Pinned with a hard link, which needs no special
        # privileges, plus a real symlink when the host can create one ('ln -s' degrades to a
        # copy on MSYS unless winsymlinks is enabled).
        $fs = Join-Path $tmp2 'final-link-stack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), "hello`n", [System.Text.UTF8Encoding]::new($false))
        $outside = Join-Path $tmp2 'final-link-outside'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $victim = Join-Path $outside 'victim.txt'
        $harness = Join-Path $tmp2 'final-link-harness.sh'
        $harnessText = @'
set -u
bare=$1; outside=$2; proj=$3; engine=$4; stack=$5; map=$6; kind=$7; defaults=$8
mkdir -p "$bare"
for t in jq mkdir cp dirname sort mktemp rm sha256sum; do
    p=$(command -v "$t") || { echo "harness: missing $t" >&2; exit 3; }
    printf '#!/bin/sh\nexec %s "$@"\n' "$p" > "$bare/$t"
    chmod +x "$bare/$t"
done
mkdir -p "$proj"
printf 'ORIGINAL-VICTIM\n' > "$outside/victim.txt"
case $kind in
    hard) ln "$outside/victim.txt" "$proj/planted.txt" ;;
    sym)
        MSYS=winsymlinks:nativestrict ln -s "$outside/victim.txt" "$proj/planted.txt" 2>/dev/null || ln -s "$outside/victim.txt" "$proj/planted.txt"
        if [ ! -L "$proj/planted.txt" ]; then echo "skip=no-real-symlink"; exit 0; fi ;;
esac
PATH=$bare "$BASH" "$engine" -StackRoot "$stack" -Defaults "$defaults" -ProjectRoot "$proj" -Map "$map"
echo "engine-exit=$?"
echo "victim=$(cat "$outside/victim.txt")"
echo "planted-is-link=$([ -L "$proj/planted.txt" ] && echo yes || echo no)"
'@
        [System.IO.File]::WriteAllText($harness, ($harnessText -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
        $fmap = Join-Path $tmp2 'final-link-map.json'
        @{ entries = @(
            @{ source = 'scratch/x.template'; target = 'planted.txt'; mode = 'render'; class = 'template' }
            @{ source = 'stack/manifest.json'; target = '.vibe/manifest.json'; mode = 'manifest'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $fmap
        $problems = [System.Collections.Generic.List[string]]::new()
        $defaultsPath = Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json'
        foreach ($kind in @('hard', 'sym')) {
            $proj = Join-Path $tmp2 ("final-link-proj-" + $kind)
            Remove-Item -LiteralPath $proj -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $out = Invoke-Bash $harness @((Join-Path $tmp2 ("bare-bin-" + $kind)), $outside, $proj, $engine, $fs, $fmap, $kind, $defaultsPath) 2>&1 | Out-String
            if ($out -match 'skip=no-real-symlink') { continue }
            if ($out -notmatch 'engine-exit=0') { $problems.Add("${kind}: render must succeed. output: $out"); continue }
            if ($out -notmatch 'victim=ORIGINAL-VICTIM') { $problems.Add("${kind}: the file outside the project was overwritten. output: $out") }
            if ($out -notmatch 'planted-is-link=no') { $problems.Add("${kind}: the planted link must be replaced by a real file. output: $out") }
            if (-not (Test-Path -LiteralPath (Join-Path $proj 'planted.txt'))) { $problems.Add("${kind}: the target must still be written") }
        }
        Assert-Equal 0 $problems.Count "final-component link failures: $($problems -join '; ')"
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
