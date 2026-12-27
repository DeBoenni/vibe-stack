# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'
$reducedMapGit = Join-Path $tmp2 'reduced-map-git.json'
$reducedMapAgentsMd = Join-Path $tmp2 'reduced-map-agentsmd.json'
$reducedMapRunTests = Join-Path $tmp2 'reduced-map-runtests.json'

try {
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
        # on the decoded value (same decode_token as the renderer's lookup).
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

    Test-Case 'H-1: a single quote in READONLY_DIR_LIST aborts the render' {
        $proj = Join-Path $tmp2 'h1-protected-sq'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-protected-sq-values.json'
        @{ READONLY_DIR_LIST = "src/'core', docs/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a single quote in READONLY_DIR_LIST. output: $out"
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

    Test-Case 'Phase 5: FAST_CHECK_TIMEOUT_SECONDS is class number and FAST_CHECK_SKIP_PATHS is class sqsafe (render-time values validation)' {
        # ADR-005 class registration for the two Phase 5 placeholders (classof in
        # render-templates.sh): the watchdog cap must validate like HOOK_TIMEOUTS
        # (number), and the post_tool skip list renders into single-quoted bash like
        # READONLY_DIR_LIST, so it must be sqsafe. Reject vectors must abort loudly
        # (exit 1, ok:false naming the placeholder, nothing written); accept vectors
        # must render the value into the hook. The empty skip list passes sqsafe (it
        # contains no quote/tab/newline) — and the template's own comment defaults are
        # stack-authored: validate_values reads only the -Values file, so comment
        # defaults are never class-validated and cannot fail a default render.
        $rejects = @(
            @{ Name = 'FAST_CHECK_TIMEOUT_SECONDS'; Value = 'abc'; Message = 'number required' },
            @{ Name = 'FAST_CHECK_SKIP_PATHS'; Value = "*.md,'*.txt'"; Message = 'single quote, tab or newline not allowed in this value' }
        )
        $problems = [System.Collections.Generic.List[string]]::new()
        foreach ($v in $rejects) {
            $proj = Join-Path $tmp2 ("p5-class-reject-" + $v.Name)
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $vals = Join-Path $tmp2 ("p5-class-reject-" + $v.Name + ".json")
            $h = @{}; $h[$v.Name] = $v.Value
            $h | ConvertTo-Json | Set-Content -LiteralPath $vals
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
            if ($LASTEXITCODE -ne 1) { $problems.Add("$($v.Name): expected exit 1, got $LASTEXITCODE. output: $out"); continue }
            $okLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
            $expectedLine = '{"ok":false,"error":"invalid value for ' + $v.Name + ': ' + $v.Message + '"}'
            if ($okLine -ne $expectedLine) { $problems.Add("$($v.Name): expected '$expectedLine', got '$okLine'") }
            if ((Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count -ne 0) { $problems.Add("$($v.Name): files were written on abort") }
        }
        $accepts = @(
            @{ Name = 'FAST_CHECK_TIMEOUT_SECONDS'; Value = '90'; Tag = 'cap'; Expect = "FAST_CHECK_TIMEOUT_SECONDS='90'" },
            @{ Name = 'FAST_CHECK_SKIP_PATHS'; Value = '*.md,*.txt'; Tag = 'list'; Expect = "FAST_CHECK_SKIP_PATHS='*.md,*.txt'" },
            @{ Name = 'FAST_CHECK_SKIP_PATHS'; Value = ''; Tag = 'empty'; Expect = "FAST_CHECK_SKIP_PATHS=''" }
        )
        foreach ($v in $accepts) {
            $proj = Join-Path $tmp2 ("p5-class-accept-" + $v.Tag)
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $vals = Join-Path $tmp2 ("p5-class-accept-" + $v.Tag + ".json")
            $h = @{}; $h[$v.Name] = $v.Value
            $h | ConvertTo-Json | Set-Content -LiteralPath $vals
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { $problems.Add("$($v.Name)='$($v.Value)': expected render exit 0, got $LASTEXITCODE. output: $out"); continue }
            $hook = Join-Path $proj '.vibe/hooks/Run-Fast-Checks.sh'
            if (-not (Test-Path -LiteralPath $hook)) { $problems.Add("$($v.Name): rendered hook missing"); continue }
            $content = Get-Content -LiteralPath $hook -Raw
            if ($content -notmatch [regex]::Escape($v.Expect)) { $problems.Add("$($v.Name)='$($v.Value)': rendered hook missing '$($v.Expect)'") }
        }
        Assert-Equal 0 $problems.Count "Phase 5 class registration failures: $($problems -join '; ')"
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
        # Pre-L-9 the old parser accepted raw control bytes in strings, so values.tsv could
        # hold a token with an embedded tab; validation had to split on the FIRST tab
        # only (like the renderer's loadinto), or it would inspect a truncated token
        # while rendering used the full value — the tab vector bypassed the
        # single-quote rule. Post-L-9 (slice 6c) the parser itself rejects raw control
        # chars in strings and decoded keys, so this vector now aborts at PARSE time
        # with the ok:false contract; the validate_values first-tab split remains as
        # defense in depth (its header comment records the layering).
        $proj = Join-Path $tmp2 'h1-tab-sqsafe'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-tab-sqsafe-values.json'
        $json = '{"READONLY_DIR_LIST": "src' + [char]9 + "'; touch /tmp/h1-tab-pwned; #" + '"}'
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
        # the validator catch it (measured: ok:false 'must not contain {{ or }}');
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

    Test-Case 'H-1: every stack-authored TOML config line (PERSONA_SCOPE, TOOL_PERMISSIONS, ACTIVE_MODEL_LINE) must not be set via values.json' {
        # ADR-005 D4: these three raw TOML config lines are stack-authored (comment
        # defaults / defaults.json refs), so a values.json entry must not override them.
        # All three are pinned: the ban is one `case` pattern in the engine, and dropping
        # any single name from it leaves that override silently working (verified by
        # mutation — the pre-hardening test covered TOOL_PERMISSIONS only, so removing
        # PERSONA_SCOPE from the pattern produced zero failures).
        $names = @(
            @{ Name = 'PERSONA_SCOPE'; Value = 'scope = "global"' },
            @{ Name = 'TOOL_PERMISSIONS'; Value = 'disabled_tools = []' },
            @{ Name = 'ACTIVE_MODEL_LINE'; Value = 'model = "glm-4.6"' }
        )
        $problems = [System.Collections.Generic.List[string]]::new()
        foreach ($n in $names) {
            $proj = Join-Path $tmp2 ("h1-ban-line-" + $n.Name)
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $vals = Join-Path $tmp2 ("h1-ban-line-" + $n.Name + ".json")
            [System.IO.File]::WriteAllText($vals, '{"' + $n.Name + '": ' + (ConvertTo-Json $n.Value -Compress) + '}', [System.Text.UTF8Encoding]::new($false))
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
            if ($LASTEXITCODE -ne 1) { $problems.Add("$($n.Name): expected exit 1, got $LASTEXITCODE. output: $out"); continue }
            $okLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
            $expectedLine = '{"ok":false,"error":"invalid value for ' + $n.Name + ': must not be set via values.json (stack-authored config line)"}'
            if ($okLine -ne $expectedLine) { $problems.Add("$($n.Name): ok:false line was '$okLine', expected '$expectedLine'") }
            $written = @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count
            if ($written -ne 0) { $problems.Add("$($n.Name): $written file(s) written on abort") }
        }
        Assert-Equal 0 $problems.Count "stack-authored-name ban failures: $($problems -join '; ')"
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

    Test-Case 'H-1: a trailing newline cannot bypass class validation (decode must preserve trailing newlines)' {
        # Security-audit HIGH (jq-only plan Phase 1 Task 1.3): bare $(...) decode
        # strips trailing newlines, so validation checked a different string than the
        # renderer substituted — {"DEFAULT_BRANCH": "main\n"} passed the refname check
        # while rendering a dead push-to-default-branch deny rule (old engine rejects
        # it). Decoding must be in-process (nameref out-param) so trailing newlines
        # survive. Every class-checked name must abort on a trailing wire-\n with the
        # exact class message; a raw-class value must still render it (old-engine
        # parity — raw class has no newline rule). Validation fires at parse time,
        # before any rendering, so the minimal map fixture (created by
        # New-TestWorkspace) reproduces the identical abort without a full-map render.
        $trailMiniMap = Join-Path $tmp2 'mini-map.json'
        $vectors = @(
            @{ Name = 'DEFAULT_BRANCH'; Wire = 'main\n'; Message = 'refname characters only, no shell metacharacters' },
            @{ Name = 'HOOK_TIMEOUTS'; Wire = '5\n'; Message = 'number required' },
            @{ Name = 'COMMIT_POLICY'; Wire = 'human-commits-only\n'; Message = 'unknown commit policy' },
            @{ Name = 'DISPLAY_NAME'; Wire = 'x\n'; Message = 'double quote, backslash, $ backtick or newline not allowed in this value' },
            @{ Name = 'TEST_PERSONA'; Wire = 'x\n'; Message = 'double quote, backslash, $ backtick or newline not allowed in this value' },
            @{ Name = 'READONLY_DIR_LIST'; Wire = 'a\n'; Message = 'single quote, tab or newline not allowed in this value' }
        )
        $problems = [System.Collections.Generic.List[string]]::new()
        foreach ($v in $vectors) {
            $proj = Join-Path $tmp2 ("h1-trailnn-" + $v.Name)
            New-Item -ItemType Directory -Path $proj -Force | Out-Null
            $vals = Join-Path $tmp2 ("h1-trailnn-" + $v.Name + ".json")
            [System.IO.File]::WriteAllText($vals, '{"' + $v.Name + '": "' + $v.Wire + '"}', [System.Text.UTF8Encoding]::new($false))
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $trailMiniMap, '-Values', $vals) 2>&1 | Out-String
            if ($LASTEXITCODE -ne 1) { $problems.Add("$($v.Name): expected exit 1, got $LASTEXITCODE. output: $out"); continue }
            $okLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
            $expectedMsg = '{"ok":false,"error":"invalid value for ' + $v.Name + ': ' + $v.Message + '"}'
            if ($okLine -ne $expectedMsg) { $problems.Add("$($v.Name): expected '$expectedMsg', got '$okLine'") }
            if ((Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count -ne 0) { $problems.Add("$($v.Name): files were written on abort") }
        }
        # Raw-class positive control: the trailing newline must reach the rendered
        # output byte-exact (template line + value newline + template newline).
        $rawStack = Join-Path $tmp2 'h1-trailnn-rawstack'
        New-Item -ItemType Directory -Path (Join-Path $rawStack 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $rawStack 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $rawStack 'stack/manifest.json')
        $rawDefaults = Join-Path $rawStack 'defaults.json'
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination $rawDefaults
        [System.IO.File]::WriteAllText((Join-Path $rawStack 'scratch/rawnl.template'), "p={{PROJECT_PURPOSE}}`n", [System.Text.UTF8Encoding]::new($false))
        $rawMap = Join-Path $rawStack 'map.json'
        [System.IO.File]::WriteAllText($rawMap, '{ "entries": [ { "source": "scratch/rawnl.template", "target": "out.txt", "mode": "render", "class": "template" } ] }', [System.Text.UTF8Encoding]::new($false))
        $proj = Join-Path $tmp2 'h1-trailnn-raw'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'h1-trailnn-raw.json'
        [System.IO.File]::WriteAllText($vals, '{"PROJECT_PURPOSE": "line one\n"}', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $rawStack, '-Defaults', $rawDefaults, '-ProjectRoot', $proj, '-Map', $rawMap, '-Values', $vals) 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { $problems.Add("raw-class trailing newline must still render, got exit $LASTEXITCODE. output: $out") }
        else {
            $rendered = [System.IO.File]::ReadAllText((Join-Path $proj 'out.txt'))
            if ($rendered -ne "p=line one`n`n") { $problems.Add("raw-class trailing newline lost in render: '$rendered'") }
        }
        Assert-Equal 0 $problems.Count "trailing-newline vectors: $($problems -join ' | ')"
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
