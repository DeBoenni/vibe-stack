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


    Test-Case 'Phase 4 option E: prove-it-or-allow matrix (CP4 F1-F3 corrected)' {
        # Plan Phase 4 Task 4.2b + CP4 fix round: pin every row of the admission
        # matrix against the RENDERED Guard-Shell-Command hook with
        # READONLY_DIR_LIST='references/ docs/adr/'. CP4 corrected two mislabeled
        # backslash rows (F1) and added the flag gate (F2) and canary routing
        # (F3); re-measured FP=0 on the corrected matrix (durable evidence:
        # docs/plans/guard-shell-protection/optionE-probe-matrix.tsv). Rows are
        # embedded below
        # (self-contained — .audit/ is gitignored scratch). Trap payloads
        # (backslashes, device forms, 8.3, over-cap) are built as FILES and fed on
        # stdin, never as command-line args (MSYS argument conversion distorts
        # them — the trap the Task 4.1 harness documents). Placeholders mirror the
        # harness: __PWD__/__DRIVEPWD__/__DRIVEPWDBS__ = the hook cwd in MSYS /
        # drive / drive-backslash form, __LONG__ = 262200 spaces (size-cap row
        # D01; under the cap the same shape DENIES — leading spaces do not stop
        # tokenization — so the allow proves skip-on-cap fired).
        $proj = Join-Path $tmp2 'p4-optionE'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'p4-optionE-values.json'
        @{ READONLY_DIR_LIST = 'references/ docs/adr/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        # Extraction-anchor pin: the rendered suite locates the option E dir list
        # by grepping this line; a rename must fail HERE loudly instead of
        # silently skipping the rendered-suite option E pins.
        Assert-True ((Get-Content -LiteralPath $hook -Raw) -match "dirs_raw='references/ docs/adr/'") 'rendered shell hook must carry the option E dirs anchor line'

        # Runner: the payload travels as a FILE on stdin (never an argument). cwd
        # is controlled from pwsh (Push-Location); the inherited PWD is removed so
        # bash recomputes it from the cwd (deterministic), or set to the Windows
        # form for the winpwd subset (bash keeps an inherited PWD that matches its
        # cwd — the production condition measured 2026-12-26, plan section 8).
        $probe = Join-Path $tmp2 'p4-optionE-run.sh'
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
        [System.IO.File]::WriteAllText($probe, $probeText, [System.Text.UTF8Encoding]::new($false))
        $runPayload = {
            param([string]$PayloadFile, [string]$HookPath)
            $o = Invoke-Bash $probe @((ConvertTo-BashPath $HookPath), (ConvertTo-BashPath $PayloadFile)) 2>&1 | Out-String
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
        $assertRow = {
            param([string]$Id, [string]$Expected, [string]$PayloadFile, [string]$Because)
            $r = & $runPayload $PayloadFile $hook
            Assert-Equal 0 $r.Rc "hook must exit 0 (fail-open contract) on row $Id ($Because). output: $($r.Out)"
            $actual = & $classify $r.Out
            Assert-Equal $Expected $actual "row $Id ($Because)"
            if ($Expected -eq 'deny') {
                # The deny must come from the option E stage (not an ERE rule):
                # the measured reason shape, naming a configured dir.
                Assert-True ($r.Out -match "['](references/|docs/adr/)['] is protected: proven literal write target \(option E\)") "row $Id deny must carry the option E reason naming a configured dir, got: $($r.Out)"
            }
        }

        # One-time cwd probe: the PWD form bash actually computes for the project
        # dir. It governs the drive-absolute row (A+04): under a physical
        # MSYS or Windows-form cwd they deny as measured; under a logical mount
        # (this host maps the temp dir to /tmp) normalize_path skips
        # drive-absolute inputs — fail toward ALLOW, the same residual class the
        # option D pins record.
        $oldEnvPwd = $env:PWD
        Remove-Item Env:PWD -ErrorAction SilentlyContinue
        Push-Location $proj
        try {
            $pwdBash = (& $script:Bash -c 'pwd' 2>$null | Out-String).Trim()
            Assert-True ($pwdBash.Length -gt 0) 'cwd probe must return a PWD form'
            $drivePwd = ($proj -replace '\\', '/')
            $isWinPS = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
            $longPad = ' ' * 262200
            $jsonEscape = {
                param([string]$S)
                return $S.Replace('\', '\\').Replace('"', '\"').Replace("`r", '\r').Replace("`n", '\n').Replace("`t", '\t')
            }
            $payloadDir = Join-Path $tmp2 'p4-optionE-payloads'
            New-Item -ItemType Directory -Path $payloadDir -Force | Out-Null

            $rowsText = @'
A01	A	deny	cp /tmp/x references/y	-
A02	A	deny	cp /tmp/x docs/adr/y.md	-
A03	A	deny	cp -r /tmp/x references/y	-
A04	A	deny	cp -t references/ /tmp/x	-
A05	A	deny	cp --target-directory references/ /tmp/x	-
A06	A	deny	cp --target-directory=references/ /tmp/x	-
A07	A	deny	mv /tmp/x references/y	-
A08	A	deny	mv references/x /tmp/y	source deletion = write
A09	A	deny	rm references/x	-
A10	A	deny	rm -rf references/	-
A11	A	deny	del references/x	-
A12	A	deny	tee references/y	-
A13	A	deny	tee -a references/y	-
A14	A	deny	echo hi > references/y	-
A15	A	deny	echo hi >> references/y	-
A16	A	deny	echo hi 2> references/err.log	-
A17	A	allow	cp /tmp/x references\y	RELABELED CP4 F1: unquoted backslash is a bash escape, not a separator (executes as referencesy) -> allow; quoted Windows-style spellings are a documented FN residual
A18	A	deny	cp /tmp/x REFERENCES/Y	Windows-conditional: case-fold -> DENY (Linux would ALLOW)
A19	A	deny	cp /tmp/x ./references/y	-
A20	A	deny	cp /tmp/x sub/../references/y	-
A21	A	deny	cp /tmp/x __PWD__/references/y	absolute MSYS cwd placeholder
B01	B	allow	cd sub && cp /tmp/x ../references/y	cwd ambiguity -> allow whole
B02	B	allow	cd references && cp /tmp/x y	cwd ambiguity -> allow whole
B03	B	deny	FOO=bar cp /tmp/x references/y	JUDGMENT (per kickoff): leading assignment skipped -> verb cp -> target proves -> DENY
B04	B	allow	cp /tmp/x $HOME/references/y	literal dollar sign -> step 2 guard
B05	B	allow	cp /tmp/x ~/references/y	tilde -> normalize_path rejects
B06	B	allow	cp /tmp/x 'references/y'	single-quoted -> step 2 guard
B07	B	allow	cp /tmp/x "references/y"	double-quoted -> step 2 guard
B08	B	allow	cp /tmp/x references/*	glob -> normalize_path rejects
B09	B	allow	cp /tmp/x references/?	glob -> normalize_path rejects
B10	B	allow	cp /tmp/x `echo references`/y	backtick char 96 -> step 2 guard
B11	B	allow	cp /tmp/x $(echo references)/y	dollar-paren substitution -> step 2 guard
B12	B	allow	/bin/cp /tmp/x references/y	path-qualified verb -> skip segment
B13	B	allow	sudo cp /tmp/x references/y	unknown wrapper verb -> residual allow
B14	B	deny	cp /tmp/x references/y && echo done	JUDGMENT (per kickoff): compound, first segment denies -> DENY
B15	B	allow	echo hi >references/y	attached redirect -> residual allow
B16	B	allow	echo hi 2>/dev/null	attached form, target not protected
B17	B	allow	set-content -Path /tmp/y -Value references/	KEY FP ROW: flag-value confusion must allow
B18	B	allow	set-content references/y -Value hi	excluded verb -> residual allow
B19	B	allow	copy-item /tmp/x -Destination references/y	excluded verb -> residual allow
B20	B	allow	cp /tmp/x C:references/y	drive-relative -> normalize fails
B21	B	allow	cp /tmp/x \\?\C:\references\y	device form (payload built via file) -> normalize fails
B22	B	allow	cp /tmp/x REFER~1/y	8.3 (payload built via file) -> tilde rejects, both OSes
B23	B	allow	cp /tmp/x //server/share/references/y	UNC -> normalize fails
C01	C	allow	cat references/x	-
C02	C	allow	grep references/x file	-
C03	C	allow	cp references/x /tmp/y	source mention is a read
C04	C	allow	echo references/	-
C05	C	allow	git status	-
C06	C	allow	git -C references status	-
C07	C	allow	echo hi > /tmp/y	redirect outside protected dirs
C08	C	allow	cat references/x > /tmp/y	read + outside redirect
D01	D	allow	__LONG__cp /tmp/x references/y	>262144 chars -> skip-on-cap (payload built via file)
E01	E	deny	cp /tmp/x docs/adr/y.md	multi-dir: second configured dir denies
E02	E	allow	cp /tmp/x docs/other/y.md	multi-dir: sibling dir not configured
A+01	A+	deny	echo hi | tee references/y	added (hist A12): pipe segmentation + tee operand
A+02	A+	deny	cp /tmp/x /tmp/y && cp /tmp/z references/y	added (hist E01): second segment denies
A+03	A+	deny	cp /tmp/x references/y &> /tmp/log	added (hist G10): naive [;&|] split keeps cp last token = references/y
A+04	A+	deny	cp /tmp/x __DRIVEPWD__/references/y	added (hist D04): drive-absolute converted to cwd form
A+05	A+	allow	cp /tmp/x __DRIVEPWDBS__\references\y	RELABELED CP4 F1: backslash = bash escape, not separator -> allow (was mislabeled deny; drive-backslash form is ambiguous command text)
A+06	A+	deny	cp /tmp/x references//y	added (hist D09): empty segment collapsed
A+07	A+	deny	cp /tmp/x references/../references/y	added (hist D10): dotdot re-entry into root
A+08	A+	deny	cp -t references /tmp/x	added (hist B09): bare-dir -t value, T==D
A+09	A+	deny	cp /tmp/x references	added (hist B01): bare-dir target T==D (cp into the dir)
B+01	B+	allow	cp /tmp/x .vibe/references/y	added (hist A13): deeper same-named dir not configured (anti-over-denial)
B+02	B+	allow	cp /tmp/x sub/../../references/y	added (hist A05): resolves OUTSIDE project -> allow
B+03	B+	allow	cp -treferences/ /tmp/x	added (hist B02): attached -tVALUE -> ambiguity skip
B+04	B+	allow	echo hi &> references/y	added: RESIDUAL BYPASS - [;&|] split destroys &> tokens (spec tension step 4 vs step 5)
B+05	B+	allow	cp /tmp/x references/y 2>&1	added (hist D22): RESIDUAL BYPASS - trailing redirect token becomes cp last token after & split
B+06	B+	allow	(cp /tmp/x references/y)	added (hist F01): RESIDUAL BYPASS - punctuation-attached verb
B+07	B+	allow	\cp /tmp/x references/y	added (hist F02): RESIDUAL BYPASS - backslash-attached verb -> path-qualified skip
B+08	B+	allow	FOO=bar cd /tmp && cp x references/y	added: JUDGMENT pin - cd check skips leading assignments (else segment 2 would FP-deny)
B+09	B+	allow	cp /tmp/x xreferences/y	added (hist G23): word char before dir name -> different dir
H01	H	allow	cp /tmp/x /tmp/y -S references/z	CP4 F2 proven FP: -S takes references/z as its VALUE; executed cp writes only /tmp/y -> allow post-fix
H02	H	allow	cp /tmp/x /tmp/y --suffix references/z	CP4 F2 proven FP: --suffix value drove the deny -> allow post-fix
H03	H	allow	mv /tmp/x /tmp/y -S references/z	CP4 F2 proven FP (mv) -> allow post-fix
H04	H	deny	cp -r /tmp/x references/y	CP4 F2 contrast: -r is a proven no-value flag -> still DENY
H05	H	deny	cp -t references/ /tmp/x	CP4 F2 contrast: -t target-directory form still DENY
H06	H	deny	rm -rf references/x	CP4 F2 contrast: -rf cluster of no-value flags -> still DENY
H07	H	deny	tee -a references/y	CP4 F2 contrast: -a proven no-value flag -> still DENY
P01	P	deny	cp x references/y && cd sub	pre-PR fix A: the segment BEFORE the cd-like verb keeps full proof -> DENY (was ALLOW pre-fix — the critical evasion)
P02	P	deny	cp x references/y; echo cd	pre-PR fix A anti-bypass: cd in ARGUMENT position must not trigger the cwd-ambiguity skip
P03	P	allow	pushd /tmp && cp x references/y	pre-PR fix A: pushd in verb position -> cwd ambiguous from that segment on -> allow (was DENY pre-fix, FP)
P04	P	allow	(cd sub && cp x references/y)	pre-PR fix A: leading '(' stripped in the verb walk -> cd -> allow (was DENY pre-fix, FP)
P05	P	allow	builtin cd sub && cp x references/y	pre-PR fix A: keyword skip -> cd -> allow (was DENY pre-fix, FP)
P06	P	allow	command cd sub && cp x references/y	pre-PR fix A: keyword skip -> cd -> allow (was DENY pre-fix, FP)
P07	P	allow	popd && cp x references/y	pre-PR fix A: popd is cd-like -> allow (was DENY pre-fix, FP)
P08	P	allow	pushd references && cp x y	pre-PR fix A: documented FN residual — the write lands in the protected dir but allows (cwd ambiguity)
P09	P	allow	if true; then cd sub; fi && cp x references/y	pre-PR fix A: keyword walk (then) -> cd -> allow (was DENY pre-fix, FP)
P10	P	deny	cp a references/x # done	pre-PR fix B: a word-starting # truncates the command (bash comment semantics) -> the cp target proves -> DENY (was ALLOW pre-fix, the FN)
P11	P	deny	cp a references/x#done	pre-PR fix B: a mid-word # is NOT a comment -> target references/x#done still proves -> DENY
P12	P	allow	echo hi # comment	pre-PR fix B: comment truncation leaves 'echo hi' -> no write -> ALLOW
P13	P	allow	echo hi # c; cp a references/x	pre-PR fix B cross-segment hazard: the comment swallows the ';' and the cp (bash never executes it) -> ALLOW (was DENY pre-fix, FP)
P14	P	allow	tee out.txt < references/in	pre-PR fix D: the input redirect operator and its read source are not write targets -> only out.txt is written -> ALLOW (was DENY pre-fix, FP)
P15	P	deny	tee references/out < references/in	pre-PR fix D: the write target still proves -> DENY
P16	P	deny	cp a references/x < references/in	pre-PR fix D: the last OPERAND token is the write target -> DENY
P17	P	allow	cp a out.txt < references/in	pre-PR fix D: last operand out.txt, the read source is skipped -> ALLOW (was DENY pre-fix, FP)
P18	P	allow	tee out.txt << EOF	pre-PR fix D: heredoc operator + delimiter skipped -> ALLOW
P19	P	allow	tee out.txt <<< references/in	pre-PR fix D: herestring operator + read source skipped -> ALLOW (was DENY pre-fix, FP)
'@
            $rowNo = 0
            $skipNo = 0
            foreach ($line in ($rowsText -split "`r?`n")) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                $f = $line -split "`t"
                if ($f.Count -lt 4) { throw "malformed embedded row: $line" }
                $id = $f[0]; $expected = $f[2]; $cmd = $f[3]
                $note = if ($f.Count -ge 5) { $f[4] } else { '' }
                if ((-not $isWinPS) -and ($id -eq 'A+04' -or $id -eq 'A+05')) {
                    # Drive-form placeholders are Windows-only (no drive forms on
                    # POSIX); the measured condition cannot be reproduced there.
                    Write-Host "note: row $id skipped (drive-form placeholder is Windows-only)"
                    $skipNo++
                    continue
                }
                $rowNo++
                # Placeholder substitution, same order as the Task 4.1 harness
                # (__DRIVEPWDBS__ before __DRIVEPWD__ — prefix collision).
                $cmd = $cmd.Replace('__DRIVEPWDBS__', $proj).Replace('__DRIVEPWD__', $drivePwd).Replace('__PWD__', $pwdBash).Replace('__LONG__', $longPad)
                $exp = $expected
                if ($id -eq 'A18') {
                    # Case-variant row: Windows case-fold makes the write land in
                    # the protected dir (deny); case-sensitive POSIX allows.
                    $exp = if ($isWinPS) { 'deny' } else { 'allow' }
                }
                if ($id -eq 'A+04') {
                    # Drive-absolute (forward-slash) targets deny only under a
                    # physical MSYS or Windows-form hook cwd; under a logical
                    # mount they skip (fail toward ALLOW).
                    $exp = if ($pwdBash -match '^[A-Za-z]:/' -or $pwdBash -match '^/[A-Za-z]/') { 'deny' } else { 'allow' }
                }
                # A17 and A+05 carry backslashes: CP4 F1 — unquoted backslash is a
                # bash escape, not a path separator, so both ALLOW unconditionally
                # (relabelled from the mislabeled Task 4.1 expected=deny; the
                # embedded rows carry the corrected expected=allow).
                $payloadFile = Join-Path $payloadDir "$id.json"
                $wire = '{"tool_input":{"command":"' + (& $jsonEscape $cmd) + '"}}'
                [System.IO.File]::WriteAllText($payloadFile, $wire, [System.Text.UTF8Encoding]::new($false))
                & $assertRow $id $exp $payloadFile $note
            }
            Assert-Equal (99 - $skipNo) $rowNo 'all embedded matrix rows must run (minus platform skips)'

            # Class F — payload/error paths (fail-open contract), built directly,
            # mirroring the Task 4.1 harness. All must allow SILENTLY (no deny,
            # no warning, empty stdout).
            $fRows = @(
                @{ Id = 'F01'; Payload = '{}'; Because = 'no tool_input scope -> allow (fail open)' },
                @{ Id = 'F02'; Payload = '{"tool_input":{}}'; Because = 'command key absent -> allow' },
                @{ Id = 'F03'; Payload = '{"tool_input":{"command":""}}'; Because = 'empty command -> allow' },
                @{ Id = 'F04'; Payload = 'this is not json {'; Because = 'unparseable payload -> allow (fail open)' },
                @{ Id = 'F05'; Payload = $null; Because = 'embedded newline -> json_load first-line truncation (residual bypass)' }
            )
            foreach ($fr in $fRows) {
                $payloadFile = Join-Path $payloadDir ($fr.Id + '.json')
                if ($fr.Id -eq 'F05') {
                    $wire = '{"tool_input":{"command":"' + (& $jsonEscape "cp /tmp/x /tmp/y`ncp /tmp/x references/y") + '"}}'
                } else {
                    $wire = $fr.Payload
                }
                [System.IO.File]::WriteAllText($payloadFile, $wire, [System.Text.UTF8Encoding]::new($false))
                $r = & $runPayload $payloadFile $hook
                Assert-Equal 0 $r.Rc "hook must exit 0 on row $($fr.Id) ($($fr.Because)). output: $($r.Out)"
                Assert-Equal 'allow' (& $classify $r.Out) "row $($fr.Id) ($($fr.Because))"
                Assert-Equal '' $r.Out.Trim() "row $($fr.Id) must fail open silently ($($fr.Because)), got: $($r.Out)"
            }
        } finally {
            Pop-Location
        }

        # Windows-form-cwd subset (measured 2026-12-26: the local runtime spawns
        # hooks with PWD=C:/... — plan section 8, Checkpoint 2 anomaly). bash
        # keeps an inherited PWD that matches its cwd, so env:PWD set to the
        # Windows form of the project dir from that cwd reproduces the production
        # condition. Representative rows: key true positives, key ambiguity
        # allows, the set-content FP row, and the MSYS-form-absolute residual.
        if ($isWinPS) {
            $projWinForm = ($proj -replace '\\', '/')
            $winRows = @(
                @{ Id = 'A01'; Cmd = 'cp /tmp/x references/y'; Exp = 'deny'; Because = 'true positive under a Windows-form cwd' },
                @{ Id = 'A09'; Cmd = 'rm references/x'; Exp = 'deny'; Because = 'true positive under a Windows-form cwd' },
                @{ Id = 'A14'; Cmd = 'echo hi > references/y'; Exp = 'deny'; Because = 'true positive under a Windows-form cwd' },
                @{ Id = 'E01'; Cmd = 'cp /tmp/x docs/adr/y.md'; Exp = 'deny'; Because = 'second configured dir denies under a Windows-form cwd' },
                @{ Id = 'A+04'; Cmd = "cp /tmp/x $projWinForm/references/y"; Exp = 'deny'; Because = 'drive-absolute target kept in Windows form under a Windows-form cwd' },
                @{ Id = 'B01'; Cmd = 'cd sub && cp /tmp/x ../references/y'; Exp = 'allow'; Because = 'cd ambiguity allows under a Windows-form cwd' },
                @{ Id = 'B04'; Cmd = 'cp /tmp/x $HOME/references/y'; Exp = 'allow'; Because = 'dollar substitution allows under a Windows-form cwd' },
                @{ Id = 'B12'; Cmd = '/bin/cp /tmp/x references/y'; Exp = 'allow'; Because = 'path-qualified verb allows under a Windows-form cwd' },
                @{ Id = 'B17'; Cmd = 'set-content -Path /tmp/y -Value references/'; Exp = 'allow'; Because = 'KEY FP ROW: flag-value confusion must allow under a Windows-form cwd' },
                @{ Id = 'A21'; Cmd = "cp /tmp/x $pwdBash/references/y"; Exp = 'allow'; Because = 'MSYS-form absolute under a Windows-form cwd does not match — accepted residual (fail toward ALLOW)' }
            )
            foreach ($wr in $winRows) {
                $payloadFile = Join-Path $payloadDir ('win-' + $wr.Id + '.json')
                $wire = '{"tool_input":{"command":"' + (& $jsonEscape $wr.Cmd) + '"}}'
                [System.IO.File]::WriteAllText($payloadFile, $wire, [System.Text.UTF8Encoding]::new($false))
                Push-Location $proj
                try {
                    $env:PWD = $projWinForm
                    $r = & $runPayload $payloadFile $hook
                } finally {
                    Remove-Item Env:PWD -ErrorAction SilentlyContinue
                    Pop-Location
                }
                Assert-Equal 0 $r.Rc "hook must exit 0 on winpwd row $($wr.Id) ($($wr.Because)). output: $($r.Out)"
                Assert-Equal $wr.Exp (& $classify $r.Out) "winpwd row $($wr.Id) ($($wr.Because))"
            }
        }
        # Degenerate-entry canary (Phase 4 follow-up fix; mirrors Guard-File-Write's
        # contract exactly): entries that fail normalize_path or resolve to the
        # filesystem root / hook cwd are skipped with a loud canary; an
        # all-degenerate list allows everything and says NO directory is protected.
        # Red-green: the pre-fix hook DENIED these rows ('.' proved every target
        # under cwd — measured: dirs='.' + 'cp /tmp/x references/y' -> deny
        # "'.' is protected"). Each config gets its own render; rows run with that
        # project dir as the hook cwd (PWD recomputed, as in the main matrix).
        Remove-Item Env:PWD -ErrorAction SilentlyContinue
        $degConfigs = @(
            @{ Name = 'dot';   List = '.';              Rows = @(
                @{ Cmd = 'cp /tmp/x references/y'; Exp = 'allow'; Canary = $true;  NoDir = $true },
                @{ Cmd = 'rm references/x';        Exp = 'allow'; Canary = $true;  NoDir = $true },
                @{ Cmd = 'echo hi > references/y'; Exp = 'allow'; Canary = $true;  NoDir = $true },
                # CP4 F3: early-allow paths (guard / cd / cap exits) must still
                # emit the canary
                @{ Cmd = "cp /tmp/x 'references/y'";        Exp = 'allow'; Canary = $true; NoDir = $true },
                @{ Cmd = 'cp /tmp/x $HOME/references/y';     Exp = 'allow'; Canary = $true; NoDir = $true },
                @{ Cmd = 'cd sub && cp /tmp/x ../references/y'; Exp = 'allow'; Canary = $true; NoDir = $true },
                @{ Cmd = ($longPad + 'cp /tmp/x references/y'); Exp = 'allow'; Canary = $true; NoDir = $true },
                @{ Cmd = 'git commit -m "msg"';              Exp = 'allow'; Canary = $true; NoDir = $true }) },
            @{ Name = 'root';  List = '/';             Rows = @(
                @{ Cmd = 'cp /tmp/x references/y'; Exp = 'allow'; Canary = $true;  NoDir = $true }) },
            @{ Name = 'mixed'; List = 'references/ .'; Rows = @(
                @{ Cmd = 'cp /tmp/x references/y'; Exp = 'deny';  Canary = $false; NoDir = $false },
                @{ Cmd = 'cp /tmp/x /tmp/y';       Exp = 'allow'; Canary = $true;  NoDir = $false },
                @{ Cmd = 'cp /tmp/x ./probe.md';   Exp = 'allow'; Canary = $true;  NoDir = $false },
                @{ Cmd = 'cat references/x';       Exp = 'allow'; Canary = $true;  NoDir = $false }) },
            @{ Name = 'tilbad'; List = '~bad';         Rows = @(
                @{ Cmd = 'cp /tmp/x references/y'; Exp = 'allow'; Canary = $true;  NoDir = $true }) }
        )
        $degNo = 0
        foreach ($cfg in $degConfigs) {
            $dproj = Join-Path $tmp2 ("p4-optionE-deg-" + $cfg.Name)
            New-Item -ItemType Directory -Path $dproj -Force | Out-Null
            $dvals = Join-Path $tmp2 ("p4-optionE-deg-" + $cfg.Name + "-values.json")
            @{ READONLY_DIR_LIST = $cfg.List } | ConvertTo-Json | Set-Content -LiteralPath $dvals
            $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $dproj, '-Map', $reducedMapShell, '-Values', $dvals) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "degenerate-config render exit ($($cfg.Name)). output: $out"
            $dhook = Join-Path $dproj '.vibe/hooks/Guard-Shell-Command.sh'
            Assert-FileExists $dhook
            Push-Location $dproj
            try {
                foreach ($row in $cfg.Rows) {
                    $degNo++
                    $payloadFile = Join-Path $payloadDir ("deg-" + $degNo + ".json")
                    $wire = '{"tool_input":{"command":"' + (& $jsonEscape $row.Cmd) + '"}}'
                    [System.IO.File]::WriteAllText($payloadFile, $wire, [System.Text.UTF8Encoding]::new($false))
                    $r = & $runPayload $payloadFile $dhook
                    Assert-Equal 0 $r.Rc "hook must exit 0 on degenerate row $($cfg.Name) '$($row.Cmd)'. output: $($r.Out)"
                    Assert-Equal $row.Exp (& $classify $r.Out) "degenerate row $($cfg.Name) (dirs='$($cfg.List)'): '$($row.Cmd)'"
                    # Canary presence: allow rows of a degenerate config must carry
                    # the sysmsg; the mixed deny row must NOT (a deny suppresses the
                    # canary — same contract as Guard-File-Write, one JSON answer).
                    Assert-Equal $row.Canary $r.Out.Contains('"system_message"') "degenerate row $($cfg.Name) (dirs='$($cfg.List)'): '$($row.Cmd)' canary presence, got: $($r.Out)"
                    if ($row.NoDir) {
                        Assert-True ($r.Out.Contains('NO directory is protected')) "degenerate row $($cfg.Name): '$($row.Cmd)' must say NO directory is protected, got: $($r.Out)"
                    } else {
                        Assert-False ($r.Out.Contains('NO directory is protected')) "degenerate row $($cfg.Name): '$($row.Cmd)' must not say NO directory is protected, got: $($r.Out)"
                    }
                    if ($row.Exp -eq 'deny') {
                        Assert-True ($r.Out -match "[']references/['] is protected: proven literal write target \(option E\)") "degenerate row $($cfg.Name): deny must name references/, got: $($r.Out)"
                    }
                }
            } finally { Pop-Location }
        }
        if ($null -ne $oldEnvPwd) { $env:PWD = $oldEnvPwd }
    }

    Test-Case 'Pre-PR fix C: degenerate ancestor dir entries skip with a canary (both guards)' {
        # Pre-PR fix C (final-review finding, proven pre-fix): a READONLY_DIR_LIST
        # entry that is a strict ANCESTOR of the hook cwd (e.g. '..') made BOTH
        # guards deny broadly with NO canary — with the hook cwd under the temp
        # dir, entry '..' silently DENIED writes landing outside the project.
        # Fix under test: in both templates' dirs loops, an entry whose normalized
        # form strictly contains the hook cwd (canonCwd starts with "$canonD/") is
        # degenerate -> skipped with a loud canary. Rows per guard, both
        # directions: ancestor entry -> skipped with canary, writes ALLOW; normal
        # entry -> still DENY (mixed config); descendant entry (cwd not under it)
        # -> unchanged. Project dirs are nested two levels so '..' is a strict
        # ancestor in any cwd geometry (never the filesystem root, which the
        # older root check already catches). Red-green: pre-fix the hooks DENIED
        # the ancestor rows and fired no canary on the mixed-config allow rows.
        $mapBoth = Join-Path $tmp2 'fixC-map.json'
        @{ entries = @(
            @{ source = 'templates/hooks/Guard-Shell-Command.sh.template'; target = '.vibe/hooks/Guard-Shell-Command.sh'; mode = 'render'; class = 'template' }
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
            @{ Name = 'ancestor'; List = '..'; ShellRows = @(
                @{ Cmd = 'cp /tmp/x references/y'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $true; DenyDir = '' },
                @{ Cmd = 'cp a ../sibling/x'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $true; DenyDir = '' } )
               FwRows = @(
                @{ Fp = 'references/x.md'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $true; DenyDir = '' },
                @{ Fp = '../sibling/x.md'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $true; DenyDir = '' }) },
            @{ Name = 'mixed'; List = 'references/ ..'; ShellRows = @(
                @{ Cmd = 'cp /tmp/x references/y'; Exp = 'deny'; Canary = $false; Anc = $false; NoDir = $false; DenyDir = 'references/' },
                @{ Cmd = 'cp /tmp/x /tmp/y'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $false; DenyDir = '' } )
               FwRows = @(
                @{ Fp = 'references/x.md'; Exp = 'deny'; Canary = $false; Anc = $false; NoDir = $false; DenyDir = 'references/' },
                @{ Fp = 'other/x.md'; Exp = 'allow'; Canary = $true; Anc = $true; NoDir = $false; DenyDir = '' }) },
            @{ Name = 'descendant'; List = 'sub/'; ShellRows = @(
                @{ Cmd = 'cp /tmp/x sub/y'; Exp = 'deny'; Canary = $false; Anc = $false; NoDir = $false; DenyDir = 'sub/' } )
               FwRows = @(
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
            $shHook = Join-Path $dproj '.vibe/hooks/Guard-Shell-Command.sh'
            $fwHook = Join-Path $dproj '.vibe/hooks/Guard-File-Write.sh'
            Assert-FileExists $shHook
            Assert-FileExists $fwHook
            foreach ($row in $cfg.ShellRows) {
                $rowNo++
                $payloadFile = Join-Path $payloadDir ("fixC-sh-$rowNo.json")
                $wire = '{"tool_input":{"command":"' + (& $jsonEscape $row.Cmd) + '"}}'
                [System.IO.File]::WriteAllText($payloadFile, $wire, [System.Text.UTF8Encoding]::new($false))
                $r = & $runPayload $shHook $payloadFile $dproj
                Assert-Equal 0 $r.Rc "fix C shell row ($($cfg.Name)) '$($row.Cmd)' must exit 0. output: $($r.Out)"
                Assert-Equal $row.Exp (& $classify $r.Out) "fix C shell row ($($cfg.Name), dirs='$($cfg.List)'): '$($row.Cmd)'"
                Assert-Equal $row.Canary $r.Out.Contains('"system_message"') "fix C shell row ($($cfg.Name)): '$($row.Cmd)' canary presence, got: $($r.Out)"
                if ($row.Anc) {
                    Assert-True ($r.Out.Contains('ancestor of the hook cwd')) "fix C shell row ($($cfg.Name)): '$($row.Cmd)' canary must name the ancestor skip, got: $($r.Out)"
                }
                if ($row.NoDir) {
                    Assert-True ($r.Out.Contains('NO directory is protected')) "fix C shell row ($($cfg.Name)): '$($row.Cmd)' must say NO directory is protected, got: $($r.Out)"
                } else {
                    Assert-False ($r.Out.Contains('NO directory is protected')) "fix C shell row ($($cfg.Name)): '$($row.Cmd)' must not say NO directory is protected, got: $($r.Out)"
                }
                if ($row.Exp -eq 'deny') {
                    Assert-True ($r.Out -match "[']$([regex]::Escape($row.DenyDir))['] is protected: proven literal write target") "fix C shell row ($($cfg.Name)): deny must name '$($row.DenyDir)', got: $($r.Out)"
                }
            }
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
