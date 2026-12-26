# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'
$reducedMapGit = Join-Path $tmp2 'reduced-map-git.json'
$reducedMapAudit = Join-Path $tmp2 'reduced-map-audit.json'
$reducedMapFileWrite = Join-Path $tmp2 'reduced-map-filewrite.json'

try {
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
        @{ PROTECTED_DIR_LIST = 'references/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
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
        @{ PROTECTED_DIR_LIST = 'references/' } | ConvertTo-Json | Set-Content -LiteralPath $vals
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
            @{ PROTECTED_DIR_LIST = $deg[0] } | ConvertTo-Json | Set-Content -LiteralPath $valsDeg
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

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
