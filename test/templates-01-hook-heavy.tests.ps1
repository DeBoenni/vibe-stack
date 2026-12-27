# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'
$reducedMapGit = Join-Path $tmp2 'reduced-map-git.json'
$reducedMapAudit = Join-Path $tmp2 'reduced-map-audit.json'
$reducedMapFileWrite = Join-Path $tmp2 'reduced-map-filewrite.json'

try {

    Test-Case 'Phase 3 anti-over-deletion: eval/iex variants still deny' {
        # Phase 3 regression guard: the eval/iex command-shaped rules sit outside the removed protected-dir block and must still deny.
        # Liveness control: the 'eval \$x' sample proves the payload helper on a deny path — a malformed payload fails open silently (lib.sh json_load L-1), so no deny would appear.
        $proj = Join-Path $tmp2 'p3-eval-iex'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $invokeHook = {
            param([string]$Cmd)
            # JSON wire escaping, backslashes first then quotes: an inline build that
            # escapes only quotes leaves a backslash unescaped, and a malformed payload
            # fails open SILENTLY (lib.sh json_load L-1) — no deny, no warning.
            $wire = $Cmd.Replace('\', '\\').Replace('"', '\"')
            $payload = '{"tool_input":{"command":"' + $wire + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            return @{ Out = $o; Exit = $LASTEXITCODE }
        }
        foreach ($cmd in @(
            'eval $x',
            'Eval $x',
            'iex $x',
            'echo hi && iex $x',
            'Invoke-Expression ''$x''',
            'eval \$x'
        )) {
            $r = & $invokeHook $cmd
            Assert-Equal 0 $r.Exit "hook must exit 0 (deny travels in stdout JSON): '$cmd'. output: $($r.Out)"
            Assert-True ($r.Out -match '"decision"\s*:\s*"deny"') "expected deny for '$cmd', got: $($r.Out)"
        }
    }

    Test-Case 'Phase 3: reads from protected dirs ALLOW through every path' {
        # Plan Phase 3 Task 3.2: once the protected-dir ERE block leaves the shell guard
        # (Task 3.1), read-style commands touching a protected dir must ALLOW through
        # every spelling family. This carries the read-ALLOW half of the slice-8 case,
        # which Task 3.1 deletes. Green before and after: reads always allowed (the
        # ADR-007 write-target rules never matched read verbs), and after the trim the
        # shell hook no longer decides paths at all. Rendered WITH
        # READONLY_DIR_LIST='references/' — the same values-carrying render the removed
        # block used; an unreferenced values key does not fail the render (measured on
        # this engine), so the pin survives the placeholder's removal. The 'rm -rf /'
        # liveness control proves the rendered hook still decides through the same
        # payload helper — without it every allow below could pass vacuously on a silent
        # fail-open (a malformed payload or broken render exits 0 with no output). It is
        # a command-shaped rule Task 3.2 keeps, so the control stays green after the trim.
        $proj = Join-Path $tmp2 'p3-reads'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'p3-reads-values.json'
        @{ READONLY_DIR_LIST = 'references/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $cwdBash = ConvertTo-BashPath $proj
        $isWinPS = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
        $invokeHook = {
            param([string]$Cmd)
            $wire = $Cmd.Replace('\', '\\').Replace('"', '\"')
            $payload = '{"tool_input":{"command":"' + $wire + '"}}'
            $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
            return @{ Out = $o; Exit = $LASTEXITCODE }
        }
        $r = & $invokeHook 'rm -rf /'
        Assert-Equal 0 $r.Exit "hook must exit 0 (deny travels in stdout JSON). output: $($r.Out)"
        Assert-True ($r.Out -match '"decision"\s*:\s*"deny"') "liveness control must DENY ('rm -rf /'), got: $($r.Out)"
        $allowCmds = @(
            'cat references/x',          # plain
            'cat ./references/x',        # dot-slash
            'cat sub/../references/x',   # dot-dot collapse
            "cat $cwdBash/references/x", # absolute MSYS form
            'cat references\x'           # backslash separator (wire-escaped by the helper)
        )
        # case variant: a read of the same dir only where the filesystem folds case
        if ($isWinPS) { $allowCmds += 'Cat References/X' }
        foreach ($cmd in $allowCmds) {
            $r = & $invokeHook $cmd
            Assert-Equal 0 $r.Exit "hook must exit 0 (no crash-fail-open) on read probe: '$cmd'"
            Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "read from the protected dir must ALLOW: '$cmd', got: $($r.Out)"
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

    Test-Case 'option G: guard-shell-audit logs protected-dir mentions, never denies, fails open' {
        # Plan Phase 1 Task 1.2 / ADR-011 D4: post_tool LOG-ONLY instrument — a command
        # mentioning a protected dir appends one line to .vibe/guard-audit.log; never
        # denies, never blocks, exit 0 on every error path (fail-open; jq-less = ONE
        # system_message warning, ADR-008 D2). Red-green: pre-template the render fails.
        $proj = Join-Path $tmp2 'g-audit'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'g-audit-values.json'
        @{ READONLY_DIR_LIST = 'references/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapAudit, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Audit.sh'
        Assert-FileExists $hook
        # Extraction-anchor pin: the rendered suite locates the dir list by grepping
        # this line; a rename must fail HERE loudly instead of silently skipping the
        # rendered-suite audit pins.
        Assert-True ((Get-Content -LiteralPath $hook -Raw) -match 'read -ra auditDirs <<<') 'rendered audit hook must carry the auditDirs extraction anchor line'

        # The log anchors to the hook's own location (BASH_SOURCE), not the cwd:
        # run from a foreign cwd WITHOUT .vibe/ — the log must still land next to
        # the hook (review L-1/L-3: cwd-relative logging silently lost data).
        $run = Join-Path $tmp2 'g-audit-run'
        New-Item -ItemType Directory -Path $run -Force | Out-Null
        $log = Join-Path $proj '.vibe/guard-audit.log'
        $invokeHook = {
            param([string]$Payload)
            Push-Location $run
            try {
                $o = $Payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
                return @{ Out = $o; Exit = $LASTEXITCODE }
            } finally { Pop-Location }
        }

        # mention -> exactly one log line naming the dir and the command; no deny; exit 0
        $r = & $invokeHook '{"tool_input":{"command":"cp /tmp/x references/y"}}'
        Assert-Equal 0 $r.Exit "audit hook must exit 0 on a mention. output: $($r.Out)"
        Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "audit hook must NEVER deny, got: $($r.Out)"
        Assert-FileExists $log
        $lines = @(Get-Content -LiteralPath $log)
        Assert-Equal 1 $lines.Count "exactly one log line expected, got: $($lines -join ' | ')"
        Assert-True ($lines[0] -match 'references') "log line must name the matched dir, got: $($lines[0])"
        Assert-True ($lines[0] -match [regex]::Escape('cp /tmp/x references/y')) "log line must carry the command, got: $($lines[0])"

        # TAB flattening (review N1/L-5): a decoded TAB inside the command must not
        # forge extra log columns — the line stays 3 TAB-separated fields. Single-quoted
        # PS string: fully literal, so the wire form carries the JSON \t escape.
        $r = & $invokeHook '{"tool_input":{"command":"cp /tmp/x references/y\tforged\tfields"}}'
        Assert-Equal 0 $r.Exit "audit hook must exit 0 on a TAB command. output: $($r.Out)"
        $tabLine = @(Get-Content -LiteralPath $log | Select-Object -Last 1)[0]
        Assert-Equal 3 @($tabLine -split "`t").Count "log line must keep exactly 3 TAB-separated fields, got: $tabLine"

        # quote fragmentation (review M-1): ref''erences executes as references —
        # normalize_cmd must make the instrument see the executed word like the deny
        # layer does, so the mention LOGS. PS single-quoted strings escape a quote by
        # doubling it, so four quotes here render the two literal quotes on the wire.
        $r = & $invokeHook '{"tool_input":{"command":"cp /tmp/x ref''''erences/y"}}'
        Assert-Equal 0 $r.Exit "audit hook must exit 0 on a fragmented mention. output: $($r.Out)"
        Assert-Equal 3 @(Get-Content -LiteralPath $log).Count "a quote-fragmented mention must log (normalize_cmd), got: $($r.Out)"

        $r = & $invokeHook '{"tool_input":{"command":"rm references/y"}}'
        Assert-Equal 0 $r.Exit "audit hook must exit 0. output: $($r.Out)"
        Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "audit hook must NEVER deny, got: $($r.Out)"
        Assert-Equal 4 @(Get-Content -LiteralPath $log).Count "second mention must append one more line"

        $r = & $invokeHook '{"tool_input":{"command":"git status"}}'
        Assert-Equal 0 $r.Exit "audit hook must exit 0 on a clean command. output: $($r.Out)"
        Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "audit hook must NEVER deny, got: $($r.Out)"
        Assert-Equal 4 @(Get-Content -LiteralPath $log).Count "a clean command must not log"

        # word cap with skip-on-cap (review M-2 / plan D6): an over-cap command is
        # not logged, and still exits 0 without denying.
        $longCmd = ('x' * 300000) + ' references/y'
        $r = & $invokeHook ('{"tool_input":{"command":"' + $longCmd + '"}}')
        Assert-Equal 0 $r.Exit "over-cap command must still exit 0. output: $($r.Out)"
        Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "over-cap must never deny, got: $($r.Out)"
        Assert-Equal 4 @(Get-Content -LiteralPath $log).Count "an over-cap command must not log (skip-on-cap)"

        # empty rendered list -> silent no-op (skip contract)
        $projEmpty = Join-Path $tmp2 'g-audit-empty'
        New-Item -ItemType Directory -Path $projEmpty -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $projEmpty, '-Map', $reducedMapAudit) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit (empty list default). output: $out"
        $hookEmpty = Join-Path $projEmpty '.vibe/hooks/Guard-Shell-Audit.sh'
        Assert-FileExists $hookEmpty
        Push-Location $run
        try {
            $o = '{"tool_input":{"command":"cp /tmp/x references/y"}}' | & $script:Bash (ConvertTo-BashPath $hookEmpty) 2>$null | Out-String
            $rc = $LASTEXITCODE
        } finally { Pop-Location }
        Assert-Equal 0 $rc "empty-list audit hook must exit 0. output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "empty-list audit hook must not deny, got: $o"
        Assert-False (Test-Path -LiteralPath (Join-Path $projEmpty '.vibe/guard-audit.log')) 'empty list must log nothing'

        # jq-less runtime -> fail open: exit 0, no deny, ONE system_message warning
        # (ADR-008 D2). Same PATH-filtering simulation as the templates-10 pin.
        $payloadFile = Join-Path $tmp2 'g-audit-nojq-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"cp /tmp/x references/y"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'g-audit-nojq-probe.sh'
        @'
#!/usr/bin/env bash
set -u
hook=$1; payloadFile=$2
jqdir=$(dirname "$(command -v jq)")
newpath=$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF "$jqdir" | paste -sd: -)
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
        Assert-True ($o -match 'precondition-ok=1') "the no-jq simulation precondition must hold (jq hidden). output: $o"
        Assert-True ($o -match 'rc=0') "jq-less audit hook must exit 0 (fail open). output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a jq-less audit hook must NOT deny, got: $o"
        Assert-Equal 1 ([regex]::Matches($o, '"system_message"')).Count "exactly ONE system_message warning expected, got: $o"
        Assert-Equal 4 @(Get-Content -LiteralPath $log).Count "the jq-less run must not log"
    }

    Test-Case 'option D: guard-file-write denies protected-dir writes by path identity (pre_tool write_file|edit)' {
        # Plan Phase 2 Task 2.2 (ADR-011 D1; hook name Guard-File-Write confirmed by
        # human 2026-12-26): pre_tool on re:write_file|edit decides from
        # tool_input.file_path by PATH IDENTITY via lib.sh normalize_path /
        # path_under_dir — no command-string modelling at this layer.
        # Un-normalizable input skips (fail toward ALLOW, D5); degenerate list values
        # fire the loud canary; fail-open + loud on error paths (ADR-008).
        # Red-green: pre-template the render fails, so every assert below is red.
        $proj = Join-Path $tmp2 'd-filewrite'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'd-filewrite-values.json'
        @{ READONLY_DIR_LIST = 'references/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapFileWrite, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-File-Write.sh'
        Assert-FileExists $hook
        Assert-True ((Get-Content -LiteralPath $hook -Raw) -match 'read -ra roDirs <<<') 'rendered file-write hook must carry the roDirs extraction anchor line'

        # Run from the render project root (production-like: hook cwd = project root,
        # and both sides of the comparison resolve against the same cwd).
        $cwdBash = ConvertTo-BashPath $proj
        $isWinPS = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
        $invokeFW = {
            param([string]$FilePath, [string]$HookPath = $hook, [string]$Cwd = $proj)
            $wire = $FilePath.Replace('\', '\\').Replace('"', '\"')
            $payload = '{"tool_input":{"file_path":"' + $wire + '"}}'
            Push-Location $Cwd
            try {
                $o = $payload | & $script:Bash (ConvertTo-BashPath $HookPath) 2>$null | Out-String
                return @{ Out = $o; Exit = $LASTEXITCODE }
            } finally { Pop-Location }
        }
        $expectDeny = {
            param([string]$FilePath, [string]$Because)
            $r = & $invokeFW $FilePath
            Assert-Equal 0 $r.Exit "hook must exit 0 (deny travels in stdout JSON): $Because. output: $($r.Out)"
            Assert-True ($r.Out -match '"decision"\s*:\s*"deny"') "expected DENY: $Because ($FilePath), got: $($r.Out)"
            Assert-True ($r.Out -match 'references') "deny reason must name the dir: $Because, got: $($r.Out)"
        }
        $expectAllow = {
            param([string]$FilePath, [string]$Because)
            $r = & $invokeFW $FilePath
            Assert-Equal 0 $r.Exit "hook must exit 0: $Because. output: $($r.Out)"
            Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "expected ALLOW: $Because ($FilePath), got: $($r.Out)"
        }

        & $expectDeny 'references/x.md' 'plain relative write into the protected dir'
        & $expectDeny './references/x.md' 'dot-slash spelling'
        & $expectDeny 'sub/../references/x.md' 'dot-dot collapse'
        & $expectDeny 'references/x.md/' 'trailing slash'
        & $expectDeny "$cwdBash/references/x.md" 'absolute POSIX form'
        if ($isWinPS) {
            & $expectDeny 'References/X.md' 'case variant folds on Windows'
            & $expectDeny 'references\x.md' 'backslash separator on Windows'
            # Drive-absolute inputs deny only when the hook cwd uses the physical
            # /x/ form; under a logical mount (this host maps $TEMP to /tmp) they skip.
            if ($cwdBash -match '^/[A-Za-z]/') {
                & $expectDeny ("$proj\references\x.md") 'drive-absolute Windows form under a physical-form cwd'
            } else {
                & $expectAllow ("$proj\references\x.md") 'drive-absolute form skips under a logical-mount cwd (fail toward ALLOW)'
            }
        } else {
            & $expectAllow 'References/X.md' 'case-sensitive filesystem: no fold on POSIX'
            & $expectAllow 'references\x.md' 'backslash is a filename char on POSIX'
        }
        # Windows-form hook cwd (measured 2026-12-26: the local runtime spawns hooks
        # with PWD=C:/... - plan section 7, Checkpoint 2 anomaly; the write that
        # exposed it passed C:\...\references\probe-accept.md and was ALLOWED).
        # Reproduced faithfully: bash keeps an inherited PWD that matches its cwd,
        # so inheriting the Windows form of the project root from that cwd puts the
        # hook in exactly the production condition.
        if ($isWinPS) {
            $projWinForm = ($proj -replace '\\', '/')
            $invokeFWWinPwd = {
                param([string]$FilePath, [string]$Because, [bool]$ExpectDeny)
                $wire = $FilePath.Replace('\', '\\').Replace('"', '\"')
                $payload = '{"tool_input":{"file_path":"' + $wire + '"}}'
                Push-Location $proj
                $oldEnvPwd = $env:PWD
                try {
                    $env:PWD = $projWinForm
                    $o = $payload | & $script:Bash (ConvertTo-BashPath $hook) 2>$null | Out-String
                    $rc = $LASTEXITCODE
                } finally {
                    if ($null -eq $oldEnvPwd) { Remove-Item Env:PWD -ErrorAction SilentlyContinue } else { $env:PWD = $oldEnvPwd }
                    Pop-Location
                }
                Assert-Equal 0 $rc "hook must exit 0 under a Windows-form cwd: $Because. output: $o"
                if ($ExpectDeny) {
                    Assert-True ($o -match '"decision"\s*:\s*"deny"') "expected DENY under a Windows-form hook cwd: $Because ($FilePath), got: $o"
                } else {
                    Assert-False ($o -match '"decision"\s*:\s*"deny"') "expected ALLOW under a Windows-form hook cwd: $Because ($FilePath), got: $o"
                }
            }
            & $invokeFWWinPwd ("$proj\references\x.md") 'Windows-absolute backslash form under a Windows-form hook cwd' $true
            & $invokeFWWinPwd ("$projWinForm/references/x.md") 'Windows-absolute forward-slash form under a Windows-form hook cwd' $true
            & $invokeFWWinPwd 'references/x.md' 'relative form still denies under a Windows-form hook cwd (control)' $true
            & $invokeFWWinPwd ("$proj\other\x.md") 'Windows-absolute outside the protected dir allows (no over-deny)' $false
            & $invokeFWWinPwd 'D:\elsewhere\references\x.md' 'Windows-absolute on another drive allows' $false
            & $invokeFWWinPwd "$cwdBash/references/x.md" 'MSYS-form absolute under a Windows-form cwd allows (accepted residual)' $false
        }

        & $expectAllow '.vibe/references/x.md' 'deeper same-named dir is NOT the protected dir'
        & $expectAllow 'references2/x.md' 'prefix collision is not path identity'
        & $expectAllow 'docs/x.md' 'unrelated path'
        & $expectAllow '/etc/references/x.md' 'absolute path outside the project'
        & $expectAllow '$HOME/references/x.md' 'dollar expansion skips (fail toward ALLOW)'
        & $expectAllow '~/references/x.md' 'tilde skips'
        & $expectAllow 'references/*.md' 'glob skips'
        & $expectAllow '//server/share/references/x.md' 'UNC skips'
        & $expectAllow '\\?\C:\references\x.md' 'device form skips'
        & $expectAllow 'C:foo/references/x.md' 'drive-relative skips'
        & $expectAllow 'REFER~1/x.md' '8.3 name skips'
        & $expectAllow ((('x' * 5000) + '/references/x.md')) 'over-cap path skips'

        # skip canary (interrogator F2, 2026-12-27): a legal-but-un-normalizable
        # spelling (brackets are legal in NTFS names) must ALLOW loudly, not silently
        $r = & $invokeFW 'references/a[1].md'
        Assert-Equal 0 $r.Exit "bracket path must exit 0. output: $($r.Out)"
        Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "bracket path must ALLOW, got: $($r.Out)"
        Assert-True ($r.Out -match '"system_message"') "bracket path skip must fire the loud canary, got: $($r.Out)"

        # degenerate list values fire the loud canary and still ALLOW the write
        foreach ($deg in @(@('///', 'slashonly'), @('.', 'cwdresolving'), @('~bad', 'unnormalizable'))) {
            $projDeg = Join-Path $tmp2 ("d-filewrite-deg-" + $deg[1])
            New-Item -ItemType Directory -Path $projDeg -Force | Out-Null
            $valsDeg = Join-Path $tmp2 ("d-filewrite-deg-" + $deg[1] + ".json")
            @{ READONLY_DIR_LIST = $deg[0] } | ConvertTo-Json | Set-Content -LiteralPath $valsDeg
            $outDeg = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $projDeg, '-Map', $reducedMapFileWrite, '-Values', $valsDeg) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "degenerate render exit ($($deg[1])). output: $outDeg"
            $hookDeg = Join-Path $projDeg '.vibe/hooks/Guard-File-Write.sh'
            Assert-FileExists $hookDeg
            $r = & $invokeFW 'references/x.md' $hookDeg $projDeg
            Assert-Equal 0 $r.Exit "degenerate list must still exit 0 ($($deg[1])). output: $($r.Out)"
            Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "degenerate list must fail toward ALLOW ($($deg[1])), got: $($r.Out)"
            Assert-True ($r.Out -match '"system_message"') "degenerate list must fire the loud canary ($($deg[1])), got: $($r.Out)"
            Assert-True ($r.Out -match 'NO directory is protected') "canary must say no directory is protected ($($deg[1])), got: $($r.Out)"
        }

        # empty rendered list -> silent allow (a project with no protected dirs)
        $projEmpty = Join-Path $tmp2 'd-filewrite-empty'
        New-Item -ItemType Directory -Path $projEmpty -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $projEmpty, '-Map', $reducedMapFileWrite) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "empty-list render exit. output: $out"
        $hookEmpty = Join-Path $projEmpty '.vibe/hooks/Guard-File-Write.sh'
        Assert-FileExists $hookEmpty
        $r = & $invokeFW 'references/x.md' $hookEmpty $projEmpty
        Assert-Equal 0 $r.Exit "empty list must exit 0. output: $($r.Out)"
        Assert-False ($r.Out -match '"decision"\s*:\s*"deny"') "empty list must allow, got: $($r.Out)"
        Assert-False ($r.Out -match '"system_message"') "empty list is a valid config — no canary, got: $($r.Out)"

        # jq-less runtime -> fail open: exit 0, no deny, ONE system_message (ADR-008 D2)
        $payloadFile = Join-Path $tmp2 'd-filewrite-nojq-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"file_path":"references/x.md"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'd-filewrite-nojq-probe.sh'
        @'
#!/usr/bin/env bash
set -u
hook=$1; payloadFile=$2; cwd=$3
jqdir=$(dirname "$(command -v jq)")
newpath=$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF "$jqdir" | paste -sd: -)
if ( PATH="$newpath"; command -v jq >/dev/null 2>&1 ); then
  printf 'precondition-fail=jq-still-visible\n'
  exit 0
fi
printf 'precondition-ok=1\n'
cd "$cwd" || exit 1
out=$(PATH="$newpath" "$BASH" "$hook" < "$payloadFile" 2>/dev/null)
rc=$?
printf 'rc=%s\n%s\n' "$rc" "$out"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath $hook), (ConvertTo-BashPath $payloadFile), $cwdBash) 2>&1 | Out-String
        Assert-True ($o -match 'precondition-ok=1') "the no-jq simulation precondition must hold. output: $o"
        Assert-True ($o -match 'rc=0') "jq-less file-write hook must exit 0 (fail open). output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a jq-less file-write hook must NOT deny, got: $o"
        Assert-Equal 1 ([regex]::Matches($o, '"system_message"')).Count "exactly ONE system_message warning expected, got: $o"
    }

    Test-Case 'Pre-PR fix C: degenerate ancestor dir entries skip with a canary (Guard-File-Write)' {
        # Pre-PR fix C (final-review finding, proven pre-fix): a READONLY_DIR_LIST
        # entry that is a strict ANCESTOR of the hook cwd (e.g. '..') made the
        # guard deny broadly with NO canary — with the hook cwd under the temp
        # dir, entry '..' silently DENIED writes landing outside the project.
        # (The finding originally covered both guards; the shell half died with
        # the option E removal — ADR-014 — and only Guard-File-Write carries a
        # dirs loop today.) Fix under test: in the template's dirs loop, an entry
        # whose normalized form strictly contains the hook cwd (canonCwd starts
        # with "$canonD/") is degenerate -> skipped with a loud canary. Rows,
        # both directions: ancestor entry -> skipped with canary, writes ALLOW;
        # normal entry -> still DENY (mixed config); descendant entry (cwd not
        # under it) -> unchanged. Project dirs are nested two levels so '..' is a
        # strict ancestor in any cwd geometry (never the filesystem root, which
        # the older root check already catches). Red-green: pre-fix the hook
        # DENIED the ancestor rows and fired no canary on the mixed-config allow
        # rows.
        $mapBoth = Join-Path $tmp2 'fixC-map.json'
        @{ entries = @(
            @{ source = 'templates/hooks/Guard-File-Write.sh.template'; target = '.vibe/hooks/Guard-File-Write.sh'; mode = 'render'; class = 'template' }
            @{ source = 'stack/hooks/lib.sh'; target = '.vibe/hooks/lib.sh'; mode = 'copy'; class = 'generic' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $mapBoth
        $probeSh = Join-Path $tmp2 'fixC-run.sh'
        $probeText = @'
#!/usr/bin/env bash
set -u
hook=$1; payloadFile=$2
out=$("$BASH" "$hook" < "$payloadFile" 2>/dev/null)
rc=$?
printf 'rc=%s\n' "$rc"
printf '%s\n' '---out---'
printf '%s' "$out"
'@
        [System.IO.File]::WriteAllText($probeSh, $probeText, [System.Text.UTF8Encoding]::new($false))
        $jsonEscape = {
            param([string]$S)
            return $S.Replace('\', '\\').Replace('"', '\"').Replace("`r", '\r').Replace("`n", '\n').Replace("`t", '\t')
        }
        $runPayload = {
            param([string]$HookPath, [string]$PayloadFile, [string]$Cwd)
            Push-Location $Cwd
            try {
                $o = Invoke-Bash $probeSh @((ConvertTo-BashPath $HookPath), (ConvertTo-BashPath $PayloadFile)) 2>&1 | Out-String
            } finally { Pop-Location }
            $m = [regex]::Match($o, '(?s)rc=(\d+)\r?\n---out---\r?\n(.*)$')
            if (-not $m.Success) { throw "unparseable probe output: $o" }
            return @{ Rc = [int]$m.Groups[1].Value; Out = $m.Groups[2].Value.TrimEnd("`r", "`n") }
        }
        $classify = {
            param([string]$Out)
            if ($Out -match '"decision"\s*:\s*"deny"') { return 'deny' }
            if ([string]::IsNullOrWhiteSpace($Out)) { return 'allow' }
            # A lone system_message (the degenerate-config canary) is still an
            # ALLOW decision — the deny/allow answer travels in "decision".
            if ($Out.Trim() -match '^\{"system_message"') { return 'allow' }
            return 'OTHER'
        }
        $oldEnvPwd = $env:PWD
        Remove-Item Env:PWD -ErrorAction SilentlyContinue
        $payloadDir = Join-Path $tmp2 'fixC-payloads'
        New-Item -ItemType Directory -Path $payloadDir -Force | Out-Null
        $configs = @(
            @{ Name = 'ancestor'; List = '..'; FwRows = @(
                @{ Fp = 'references/x.md'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $true; DenyDir = '' },
                @{ Fp = '../sibling/x.md'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $true; DenyDir = '' }) },
            @{ Name = 'mixed'; List = 'references/ ..'; FwRows = @(
                @{ Fp = 'references/x.md'; Exp = 'deny'; Canary = $false; Anc = $false; NoDir = $false; DenyDir = 'references/' },
                @{ Fp = 'other/x.md'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $false; DenyDir = '' }) },
            @{ Name = 'descendant'; List = 'sub/'; FwRows = @(
                @{ Fp = 'sub/x.md'; Exp = 'deny'; Canary = $false; Anc = $false; NoDir = $false; DenyDir = 'sub/' }) }
        )
        $rowNo = 0
        foreach ($cfg in $configs) {
            $dproj = Join-Path $tmp2 ("p4-fixC/inner/" + $cfg.Name)
            New-Item -ItemType Directory -Path $dproj -Force | Out-Null
            $dvals = Join-Path $tmp2 ("fixC-" + $cfg.Name + "-values.json")
            @{ READONLY_DIR_LIST = $cfg.List } | ConvertTo-Json | Set-Content -LiteralPath $dvals
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $dproj, '-Map', $mapBoth, '-Values', $dvals) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "fix C render exit ($($cfg.Name)). output: $out"
            $fwHook = Join-Path $dproj '.vibe/hooks/Guard-File-Write.sh'
            Assert-FileExists $fwHook
            foreach ($row in $cfg.FwRows) {
                $rowNo++
                $payloadFile = Join-Path $payloadDir ("fixC-fw-$rowNo.json")
                $wire = '{"tool_input":{"file_path":"' + (& $jsonEscape $row.Fp) + '"}}'
                [System.IO.File]::WriteAllText($payloadFile, $wire, [System.Text.UTF8Encoding]::new($false))
                $r = & $runPayload $fwHook $payloadFile $dproj
                Assert-Equal 0 $r.Rc "fix C file-write row ($($cfg.Name)) '$($row.Fp)' must exit 0. output: $($r.Out)"
                Assert-Equal $row.Exp (& $classify $r.Out) "fix C file-write row ($($cfg.Name), dirs='$($cfg.List)'): '$($row.Fp)'"
                Assert-Equal $row.Canary $r.Out.Contains('"system_message"') "fix C file-write row ($($cfg.Name)): '$($row.Fp)' canary presence, got: $($r.Out)"
                if ($row.Anc) {
                    Assert-True ($r.Out.Contains('ancestor of the hook cwd')) "fix C file-write row ($($cfg.Name)): '$($row.Fp)' canary must name the ancestor skip, got: $($r.Out)"
                }
                if ($row.NoDir) {
                    Assert-True ($r.Out.Contains('NO directory is protected')) "fix C file-write row ($($cfg.Name)): '$($row.Fp)' must say NO directory is protected, got: $($r.Out)"
                } else {
                    Assert-False ($r.Out.Contains('NO directory is protected')) "fix C file-write row ($($cfg.Name)): '$($row.Fp)' must not say NO directory is protected, got: $($r.Out)"
                }
                if ($row.Exp -eq 'deny') {
                    Assert-True ($r.Out -match "[']$([regex]::Escape($row.DenyDir))['] is protected: never write into it") "fix C file-write row ($($cfg.Name)): deny must name '$($row.DenyDir)', got: $($r.Out)"
                }
            }
        }
        if ($null -ne $oldEnvPwd) { $env:PWD = $oldEnvPwd }
    }
} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
