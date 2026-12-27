# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace

# own s6c root (helpers close over $s6c via dynamic scoping)
$s6c = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-s6c-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $s6c | Out-Null

# --- fix E/F pin helpers (Run-Fast-Checks watchdog + debounce) --------------------------
function Read-S6cFileShared([string]$Path) {
    # Read a file another process may still hold open for writing (an orphaned
    # grandchild of a killed hook keeps the handle): share read/write/delete.
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try { return [System.IO.StreamReader]::new($fs).ReadToEnd() } finally { $fs.Dispose() }
}

function Invoke-S6cHookBounded {
    # Bounded, TMPDIR-isolated hook invocation for the Run-Fast-Checks fix pins.
    # Unlike Invoke-S6cHook: (1) the wait is bounded EXTERNALLY — WaitForExit with a
    # timeout, then the process tree is killed — so a hanging hook (the pre-fix
    # watchdog hang) fails the pin fast instead of hanging the suite; (2) TMPDIR is
    # pointed at a caller-controlled dir (exported by the runner) so the debounce
    # state files land where the pin can poison and inspect them; (3) stdout/stderr
    # go to files via a tiny runner script, so an orphaned grandchild holding a pipe
    # open cannot block the reader. Returns @{ Out; Err; Exit; TimedOut; Elapsed }.
    param(
        [string]$Hook,
        [string]$Payload,
        [string]$cwd,
        [string]$TmpDir = '',
        [int]$TimeoutSeconds = 30
    )
    $dir = Join-Path $s6c ('inv-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $payloadFile = Join-Path $dir 'payload.json'
    $outFile = Join-Path $dir 'out.txt'
    $errFile = Join-Path $dir 'err.txt'
    $runner = Join-Path $dir 'runner.sh'
    Write-S6cText $payloadFile $Payload
    # LF endings guaranteed (explicit `n join) — the runner is a bash script.
    Write-S6cText $runner (@(
        '#!/usr/bin/env bash'
        'if [[ -n $5 ]]; then export TMPDIR="$5"; fi'
        'exec bash "$1" < "$2" > "$3" 2> "$4"'
    ) -join "`n")
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $script:Bash
    $psi.UseShellExecute = $false
    $psi.WorkingDirectory = $cwd
    $tmpArg = ''
    if ($TmpDir) { $tmpArg = ConvertTo-BashPath $TmpDir }
    foreach ($a in @((ConvertTo-BashPath $runner), (ConvertTo-BashPath $Hook), (ConvertTo-BashPath $payloadFile), (ConvertTo-BashPath $outFile), (ConvertTo-BashPath $errFile), $tmpArg)) {
        $psi.ArgumentList.Add($a)
    }
    $p = [System.Diagnostics.Process]::Start($psi)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $exited = $p.WaitForExit($TimeoutSeconds * 1000)
    $sw.Stop()
    $timedOut = -not $exited
    if ($timedOut) {
        # red-run bound: kill the whole tree so a hanging hook fails fast
        try { $p.Kill($true) } catch { try { $p.Kill() } catch {} }
        try { $p.WaitForExit(15000) } catch {}
    }
    $exit = $null
    if (-not $timedOut) { $exit = $p.ExitCode }
    $p.Dispose()
    return @{
        Out      = Read-S6cFileShared $outFile
        Err      = Read-S6cFileShared $errFile
        Exit     = $exit
        TimedOut = $timedOut
        Elapsed  = $sw.Elapsed
    }
}

function Get-S6cDebounceKey([string]$cwd) {
    # The debounce key exactly as the hook computes it — key=${PWD//[!A-Za-z0-9._-]/_}
    # over the POSIX form of the cwd (bash converts its Windows working directory at
    # startup; ConvertTo-BashPath produces the same form via cygpath).
    (ConvertTo-BashPath $cwd) -replace '[^A-Za-z0-9._-]', '_'
}

function New-S6cSymlink([string]$Target, [string]$Link) {
    # Create a REAL symlink via MSYS bash, mirroring the existing symlink pins:
    # 'ln -s' degrades to a copy on MSYS unless winsymlinks is enabled. Returns
    # $true only when the link is a real symlink ([[ -L ]]), $false when the host
    # cannot create one (the caller emits a skip-note).
    $null = Invoke-BashArgs @('-c', 'MSYS=winsymlinks:nativestrict ln -s "$1" "$2" 2>/dev/null || ln -s "$1" "$2" 2>/dev/null; [[ -L $2 ]]', '_', $Target, $Link)
    return ($LASTEXITCODE -eq 0)
}

try {
    Test-Case 'L-8 coverage: rendered Run-Fast-Checks is silent on the stub default, denies a failing check, silent on success (exit 0)' {
        # Coverage for L-8. Default render keeps the stub FAST_CHECK_COMMAND (prints a
        # 'not configured' notice and exits 0 — the hook stays silent); a failing command
        # must surface a DENY (post_agent injects a deny as a retry message, Phase 5 /
        # D10); a passing command stays silent. Exit 0 always (fail-open contract).
        # All invocations run with -cwd inside the rendered project dir: a temp dir is
        # NOT a git work tree, so the clean-tree skip fails open toward running the
        # check regardless of the repo's own dirty state (the pwsh cwd is the repo root).
        $r = Render-S6cFull 'l8-fastcheck-default'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}' -cwd $r.Proj
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "the stub default must stay silent, got: $($h.Out)"
        $r = Render-S6cFull 'l8-fastcheck-fail' @{ FAST_CHECK_COMMAND = 'exit 3' }
        Assert-Equal 0 $r.Exit "re-render with FAST_CHECK_COMMAND=exit 3 must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}' -cwd $r.Proj
        Assert-Equal 0 $h.Exit 'hook must exit 0 even when the check fails (fail-open)'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "a failing fast check must emit a deny (retry message), got: $($h.Out)"
        Assert-False ($h.Out -match '"system_message"') "a hard failure denies; it must not also emit a system_message (one JSON answer per run), got: $($h.Out)"
        $r = Render-S6cFull 'l8-fastcheck-ok' @{ FAST_CHECK_COMMAND = 'echo ok' }
        Assert-Equal 0 $r.Exit "re-render with FAST_CHECK_COMMAND=echo ok must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}' -cwd $r.Proj
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "a passing fast check must stay silent, got: $($h.Out)"
    }

    # ---- Phase 5 (D10): run-fast-checks trigger + guards -------------------------------

    Test-Case 'Phase 5: clean work tree skips silently (check provably never runs); a dirty tree runs it and denies on failure' {
        # The clean-tree skip keys off the hook cwd, so the pin builds a REAL git work
        # tree in temp: clean -> silent exit 0 with the check never running (marker
        # absent); one untracked file -> the check runs (marker written) and its failure
        # denies. Payload '{}' is the post_agent shape (no tool_input.file_path).
        $gitrepo = Join-Path $s6c 'p5-cleantree'
        New-Item -ItemType Directory -Path $gitrepo -Force | Out-Null
        Push-Location $gitrepo
        try {
            $null = Invoke-BashArgs @('-c', 'git init -q -b main . && git config user.email t@example.com && git config user.name t && printf "x\n" > f.txt && git add f.txt && git commit -qm init') 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE 'git work-tree setup must succeed'
        } finally { Pop-Location }
        $r = Render-S6cFull 'p5-cleantree-render' @{ FAST_CHECK_COMMAND = 'echo ran > marker-ran; exit 3' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $marker = Join-Path $gitrepo 'marker-ran'
        $h = Invoke-S6cHook $hook '{}' -cwd $gitrepo
        Assert-Equal 0 $h.Exit 'hook must exit 0 on the clean-tree skip'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "a clean tree must skip silently, got: $($h.Out)"
        Assert-False (Test-Path -LiteralPath $marker) 'the check must provably never run on a clean tree (marker absent)'
        Write-S6cText (Join-Path $gitrepo 'dirty.txt') 'dirty'
        $h = Invoke-S6cHook $hook '{}' -cwd $gitrepo
        Assert-Equal 0 $h.Exit 'hook must exit 0 on a dirty tree'
        Assert-True (Test-Path -LiteralPath $marker) 'a dirty tree (untracked file) must run the check (marker written)'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "the failing check on a dirty tree must deny, got: $($h.Out)"
    }

    Test-Case 'Phase 5: the watchdog caps a slow FAST_CHECK_COMMAND (warn-only sysmsg, exit 0, well under the natural runtime)' {
        # FAST_CHECK_COMMAND='sleep 5' with a rendered 1s cap: the hook must kill the
        # check, emit a warning system_message (a slow check is not a failing check —
        # never a deny), exit 0, and finish well under the natural 5s.
        $r = Render-S6cFull 'p5-watchdog' @{ FAST_CHECK_COMMAND = 'sleep 5'; FAST_CHECK_TIMEOUT_SECONDS = '1' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}' -cwd $r.Proj
        $sw.Stop()
        Assert-Equal 0 $h.Exit 'hook must exit 0 when the watchdog fires (fail-open)'
        Assert-True ($h.Out -match '"system_message"') "a watchdog exceed must warn via system_message, got: $($h.Out)"
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "a slow check is not a failing check — the watchdog must not deny, got: $($h.Out)"
        Assert-True ($sw.Elapsed.TotalSeconds -lt 4) "the watchdog must kill well under the natural 5s runtime, took $([math]::Round($sw.Elapsed.TotalSeconds, 2))s"
    }

    Test-Case 'fix E: a TERM-ignoring fast check is KILLed after the grace — the hook returns within cap+grace with the warn sysmsg (exit 0, never a deny)' {
        # Pre-fix the hook blocked at 'wait "$checkpid"' until the check ended
        # naturally (~30s here): a check that ignores SIGTERM (trap '' TERM) survived
        # the watchdog's TERM. The invocation is bounded EXTERNALLY (WaitForExit +
        # process-tree kill) so the red run fails fast instead of hanging the suite;
        # the bound must stay under the check's natural 30s or the pin cannot
        # discriminate. GREEN: TERM, bounded grace poll, KILL, warn sysmsg, exit 0.
        $r = Render-S6cFull 'p5e-term' @{ FAST_CHECK_COMMAND = "trap '' TERM; sleep 30"; FAST_CHECK_TIMEOUT_SECONDS = '2' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $grace = 5 # template default; read back from the render when present
        $m = Select-String -LiteralPath $hook -Pattern '^FAST_CHECK_KILL_GRACE_SECONDS=([0-9]+)$'
        if ($m) { $grace = [int]$m.Matches[0].Groups[1].Value }
        $cap = 2
        $bound = $cap + $grace + 8 # margin: bash startup, read -t overshoot, nap granularity
        Assert-True ($bound -lt 30) "the bound (${bound}s) must stay under the check's natural 30s runtime"
        $cwd = Join-Path $r.Proj 'e-cwd'
        New-Item -ItemType Directory -Path $cwd -Force | Out-Null
        $h = Invoke-S6cHookBounded $hook '{}' -cwd $cwd -TimeoutSeconds $bound
        Assert-False $h.TimedOut "the hook must return within cap+grace+margin (${bound}s) — pre-fix it blocks at wait until the check ends naturally (~30s)"
        Assert-Equal 0 $h.Exit 'hook must exit 0 when the watchdog fires (fail-open)'
        Assert-True ($h.Out -match '"system_message"') "a watchdog exceed must warn via system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'exceeded the 2s watchdog') "the warn must name the watchdog exceed, got: $($h.Out)"
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "a slow check is not a failing check — the watchdog must not deny, got: $($h.Out)"
        Assert-Equal 1 @($h.Out -split "`r?`n" | Where-Object { $_.Trim() }).Count "exactly one JSON answer per run, got: $($h.Out)"
        Assert-True ($h.Elapsed.TotalSeconds -lt $bound) "the hook took $($h.Elapsed.TotalSeconds)s, bound is ${bound}s"
    }

    Test-Case 'Phase 5: post_tool path filter skips listed patterns silently and runs non-matching paths' {
        # Payload shape keys the behavior: tool_input.file_path present = post_tool
        # invocation. A path matching the rendered FAST_CHECK_SKIP_PATHS glob list skips
        # silently (check provably never runs); a non-matching path runs it. Each
        # invocation uses its own cwd subdir so the debounce keys are independent.
        $counter = Join-Path $s6c 'p5-filter-count.txt'
        $counterBash = ConvertTo-BashPath $counter
        $r = Render-S6cFull 'p5-filter' @{ FAST_CHECK_COMMAND = "echo ran >> '$counterBash'"; FAST_CHECK_SKIP_PATHS = '*.md' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $da = Join-Path $r.Proj 'da'; $db = Join-Path $r.Proj 'db'
        New-Item -ItemType Directory -Path $da, $db -Force | Out-Null
        $h1 = Invoke-S6cHook $hook '{"tool_input":{"file_path":"notes.md"}}' -cwd $da
        Assert-Equal 0 $h1.Exit 'hook must exit 0 on a filtered path'
        Assert-True ([string]::IsNullOrWhiteSpace($h1.Out)) "a filtered path must skip silently, got: $($h1.Out)"
        Assert-False (Test-Path -LiteralPath $counter) 'a filtered path must provably not run the check (counter absent)'
        $h2 = Invoke-S6cHook $hook '{"tool_input":{"file_path":"src/code.ts"}}' -cwd $db
        Assert-Equal 0 $h2.Exit 'hook must exit 0 on a non-matching path'
        Assert-True ([string]::IsNullOrWhiteSpace($h2.Out)) "a passing check stays silent, got: $($h2.Out)"
        Assert-True (Test-Path -LiteralPath $counter) 'a non-matching path must run the check (counter written)'
        Assert-Equal 1 @(Get-Content -LiteralPath $counter).Count 'the check must run exactly once for the non-matching path'
    }

    Test-Case 'Phase 5: post_tool debounce coalesces rapid invocations (the check runs exactly once)' {
        # Two rapid post_tool invocations from the same cwd (same debounce key) inside
        # the coalesce window: the second is coalesced — the counter proves the check
        # ran exactly once. The cwd is a GUID-unique temp subdir, so no state from
        # earlier test runs can interfere.
        $counter = Join-Path $s6c 'p5-debounce-count.txt'
        $counterBash = ConvertTo-BashPath $counter
        $r = Render-S6cFull 'p5-debounce' @{ FAST_CHECK_COMMAND = "echo ran >> '$counterBash'" }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $dc = Join-Path $r.Proj 'dc'
        New-Item -ItemType Directory -Path $dc -Force | Out-Null
        $h1 = Invoke-S6cHook $hook '{"tool_input":{"file_path":"src/a.ts"}}' -cwd $dc
        $h2 = Invoke-S6cHook $hook '{"tool_input":{"file_path":"src/b.ts"}}' -cwd $dc
        Assert-Equal 0 $h1.Exit 'first invocation must exit 0'
        Assert-Equal 0 $h2.Exit 'coalesced invocation must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h2.Out)) "the coalesced invocation must stay silent, got: $($h2.Out)"
        Assert-True (Test-Path -LiteralPath $counter) 'the first invocation must run the check'
        Assert-Equal 1 @(Get-Content -LiteralPath $counter).Count "debounce must coalesce the second invocation (counter lines), got: $((Get-Content -LiteralPath $counter) -join ',')"
    }

    Test-Case 'fix F: poisoned debounce timestamps (future, non-numeric, overflowing digit count) fail open toward running the check' {
        # Pre-fix a pre-created/poisoned TMPDIR state file silently suppressed the
        # post_tool check PERMANENTLY with no warning: a future timestamp made
        # (now - ts) negative (always < the window -> coalesced until the clock
        # caught up) and an overflowing digit string wrapped bash arithmetic into
        # the same trap. Fix: the stored timestamp is validated before it is
        # trusted (numeric, <= 15 digits so 10#$ts cannot overflow bash arithmetic,
        # not in the future); any invalid value is treated as ABSENT -> fail open
        # toward RUNNING and refresh the state. Each scenario gets its own
        # GUID-unique cwd subdir (independent debounce key) and its own TMPDIR.
        $r = Render-S6cFull 'p5f-poison' @{ FAST_CHECK_COMMAND = 'echo ran >> count.txt' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $payload = '{"tool_input":{"file_path":"src/a.ts"}}'
        foreach ($name in @('future', 'nonnumeric', 'overflow')) {
            $cwd = Join-Path $r.Proj ("f-$name-" + [guid]::NewGuid().ToString('N'))
            $tmp = Join-Path $s6c ("ft-$name-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $cwd, $tmp -Force | Out-Null
            # baseline run: no state -> the check runs and creates the state file;
            # this also discovers the exact state-file name the hook uses for this cwd
            $h0 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
            Assert-False $h0.TimedOut "baseline run must not hang ($name)"
            Assert-Equal 0 $h0.Exit "baseline run must exit 0 ($name), got: $($h0.Out)"
            Assert-True (Test-Path -LiteralPath (Join-Path $cwd 'count.txt')) "baseline run must run the check ($name)"
            $tsFiles = @(Get-ChildItem -LiteralPath $tmp -Filter 'vibe-fast-check-*.ts' -File)
            Assert-Equal 1 $tsFiles.Count "exactly one debounce state file must appear ($name), got: $($tsFiles.Name -join ',')"
            $tsName = $tsFiles[0].Name
            Assert-Equal "vibe-fast-check-$(Get-S6cDebounceKey $cwd).ts" $tsName "the discovered state file must match the key computed the way the hook computes it ($name)"
            # poison the state, clear the counter, re-run: the check must RUN
            $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            $poison = switch ($name) {
                'future'     { "$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + 100000)" }
                'nonnumeric' { 'not-a-timestamp' }
                'overflow'   { ([System.Numerics.BigInteger]::Parse('18446744073709551616') + $now + 1000).ToString() } # 2^64+now+1000: wraps to now+1000 in bash arithmetic -> reads as a future timestamp pre-fix
            }
            Remove-Item -LiteralPath (Join-Path $cwd 'count.txt'), $tsFiles[0].FullName -Force
            Write-S6cText (Join-Path $tmp $tsName) "$poison`n"
            $h = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
            Assert-False $h.TimedOut "poisoned run must not hang ($name)"
            Assert-Equal 0 $h.Exit "poisoned run must exit 0 ($name), got: $($h.Out)"
            Assert-True (Test-Path -LiteralPath (Join-Path $cwd 'count.txt')) "poisoned '$name' state must fail open toward RUNNING the check (counter written) — pre-fix the check was silently suppressed"
            Assert-Equal 1 @(Get-Content -LiteralPath (Join-Path $cwd 'count.txt')).Count "the check must run exactly once ($name)"
        }
    }

    Test-Case 'fix F: symlinked debounce state (tsfile and steal guard) is never read or written through — the check runs' {
        # Mirror of Guard-Shell-Audit's log-file refusal: [[ -L ]] refusal on BOTH
        # the timestamp file and the steal guard. Pre-fix the hook read straight
        # through a symlinked tsfile (a fresh target timestamp coalesced forever)
        # and treated a symlinked steal guard as a held window (noclobber fails on
        # the link, -e follows it to the existing target -> "another invocation
        # holds this window's guard" -> suppressed). Skip-note on hosts that cannot
        # create real symlinks, mirroring the existing symlink pins.
        $r = Render-S6cFull 'p5f-symlink' @{ FAST_CHECK_COMMAND = 'echo ran >> count.txt' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $payload = '{"tool_input":{"file_path":"src/a.ts"}}'
        foreach ($name in @('symlinkts', 'symlinkguard')) {
            $cwd = Join-Path $r.Proj ("f-$name-" + [guid]::NewGuid().ToString('N'))
            $tmp = Join-Path $s6c ("ft-$name-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $cwd, $tmp -Force | Out-Null
            $h0 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
            Assert-Equal 0 $h0.Exit "baseline run must exit 0 ($name), got: $($h0.Out)"
            Assert-True (Test-Path -LiteralPath (Join-Path $cwd 'count.txt')) "baseline run must run the check ($name)"
            $tsFiles = @(Get-ChildItem -LiteralPath $tmp -Filter 'vibe-fast-check-*.ts' -File)
            Assert-Equal 1 $tsFiles.Count "exactly one debounce state file must appear ($name)"
            $tsName = $tsFiles[0].Name
            $tsPath = Join-Path $tmp $tsName
            $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            Remove-Item -LiteralPath (Join-Path $cwd 'count.txt'), $tsPath -Force
            if ($name -eq 'symlinkts') {
                # symlinked tsfile whose target holds a FRESH timestamp: pre-fix the
                # hook read through it and coalesced forever
                $target = Join-Path $tmp 'target.ts'
                Write-S6cText $target "$now`n"
                if (-not (New-S6cSymlink $target $tsPath)) {
                    Write-Host "note: cannot create a real symlink on this host — symlinked-tsfile pin skipped"
                    continue
                }
            } else {
                # stale valid timestamp + symlinked steal guards for the current and
                # neighbouring windows: pre-fix the guard read as held -> suppressed
                Write-S6cText $tsPath "$($now - 3600)`n"
                $guardTarget = Join-Path $tmp 'guard-target'
                Write-S6cText $guardTarget "x`n"
                $window = [int][math]::Floor($now / 60)
                $realLink = $false
                foreach ($w in @(($window - 1), $window, ($window + 1))) {
                    if (New-S6cSymlink $guardTarget "$tsPath.steal.$w") { $realLink = $true }
                }
                if (-not $realLink) {
                    Write-Host "note: cannot create a real symlink on this host — symlinked-guard pin skipped"
                    continue
                }
            }
            $h = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
            Assert-False $h.TimedOut "symlinked-state run must not hang ($name)"
            Assert-Equal 0 $h.Exit "symlinked-state run must exit 0 ($name), got: $($h.Out)"
            Assert-True (Test-Path -LiteralPath (Join-Path $cwd 'count.txt')) "symlinked '$name' state must fail open toward RUNNING the check (counter written) — pre-fix the check was silently suppressed"
            Assert-Equal 1 @(Get-Content -LiteralPath (Join-Path $cwd 'count.txt')).Count "the check must run exactly once ($name)"
        }
    }

    Test-Case 'fix F: a legitimate recent timestamp still coalesces and a stale timestamp still yields exactly one steal winner' {
        # Regression pins for the standing contract: the state validation must not
        # break legitimate state. Recent timestamp -> the second invocation
        # coalesces (the check does NOT run again, counter stays at 1). Stale
        # timestamp -> the steal path still yields exactly one winner: the first
        # invocation claims the window guard, runs, and refreshes the timestamp; an
        # immediate second invocation coalesces against the refreshed state.
        $r = Render-S6cFull 'p5f-legit' @{ FAST_CHECK_COMMAND = 'echo ran >> count.txt' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh'
        $payload = '{"tool_input":{"file_path":"src/a.ts"}}'
        # recent: two rapid invocations from the same cwd+TMPDIR coalesce to one run
        $cwd = Join-Path $r.Proj ('f-recent-' + [guid]::NewGuid().ToString('N'))
        $tmp = Join-Path $s6c ('ft-recent-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $cwd, $tmp -Force | Out-Null
        $h1 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
        $h2 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
        Assert-Equal 0 $h1.Exit 'first invocation must exit 0'
        Assert-Equal 0 $h2.Exit 'coalesced invocation must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h2.Out)) "the coalesced invocation must stay silent, got: $($h2.Out)"
        Assert-True (Test-Path -LiteralPath (Join-Path $cwd 'count.txt')) 'the first invocation must run the check (recent)'
        Assert-Equal 1 @(Get-Content -LiteralPath (Join-Path $cwd 'count.txt')).Count "a legitimate recent timestamp must still coalesce (counter lines), got: $((Get-Content -LiteralPath (Join-Path $cwd 'count.txt')) -join ',')"
        # stale: an old but VALID timestamp -> steal path, exactly one winner
        $cwd = Join-Path $r.Proj ('f-stale-' + [guid]::NewGuid().ToString('N'))
        $tmp = Join-Path $s6c ('ft-stale-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $cwd, $tmp -Force | Out-Null
        $h0 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
        Assert-Equal 0 $h0.Exit "baseline run must exit 0 (stale), got: $($h0.Out)"
        $tsFiles = @(Get-ChildItem -LiteralPath $tmp -Filter 'vibe-fast-check-*.ts' -File)
        Assert-Equal 1 $tsFiles.Count 'exactly one debounce state file must appear (stale)'
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        Remove-Item -LiteralPath (Join-Path $cwd 'count.txt'), $tsFiles[0].FullName -Force
        Write-S6cText $tsFiles[0].FullName "$($now - 3600)`n"
        $h1 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
        $h2 = Invoke-S6cHookBounded $hook $payload -cwd $cwd -TmpDir $tmp
        Assert-Equal 0 $h1.Exit 'steal-winner invocation must exit 0'
        Assert-Equal 0 $h2.Exit 'post-steal invocation must exit 0'
        Assert-True (Test-Path -LiteralPath (Join-Path $cwd 'count.txt')) 'the steal winner must run the check (stale)'
        Assert-Equal 1 @(Get-Content -LiteralPath (Join-Path $cwd 'count.txt')).Count "a stale timestamp must yield exactly one steal winner (counter lines), got: $((Get-Content -LiteralPath (Join-Path $cwd 'count.txt')) -join ',')"
    }

    Test-Case 'Phase 5: rendered hooks.toml triggers run-fast-checks as post_agent match main with a commented post_tool alternative' {
        # Human decision 2026-12-26 (open question 6): both triggers offered, post_agent
        # the default. The active entry must be post_agent/main; the post_tool
        # alternative must be present but commented out, with swap instructions.
        $r = Render-S6cFull 'p5-hookstoml'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $toml = Get-Content -LiteralPath (Join-Path $r.Proj '.vibe/hooks.toml') -Raw
        Assert-True ($toml -match 'name = "run-fast-checks"\r?\ntype = "post_agent"\r?\nmatch = "main"') "the active run-fast-checks entry must be post_agent match main, got: $toml"
        Assert-True ($toml -match '# type = "post_tool"') 'the post_tool alternative must be offered commented out'
        Assert-True ($toml -match '# match = "re:write_file\|edit"') 'the commented alternative must keep the per-edit match'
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
        Assert-True ($shFiles.Count -ge 7) "expected at least the 6 hook scripts plus test/vibe-config.tests.sh, got $($shFiles.Count)"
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

    Test-Case 'L-14 pin: empty READONLY_DIR_LIST/FIXTURE_DIR_LIST values still render (exit 0)' {
        $r = Render-S6cFull 'l14-render' @{ READONLY_DIR_LIST = ''; FIXTURE_DIR_LIST = '' }
        Assert-Equal 0 $r.Exit "render with empty list values must succeed. output: $(Limit-S6cOut $r.Out)"
        Assert-True ($r.Out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $r.Out)"
        Assert-FileExists (Join-Path $r.Proj '.vibe/hooks/Guard-Shell-Command.sh')
    }

    Test-Case 'L-14 pin: with empty list values the rendered Guard-Shell still denies a force push and allows git status (exit 0)' {
        $r = Render-S6cFull 'l14-guard' @{ READONLY_DIR_LIST = ''; FIXTURE_DIR_LIST = '' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Guard-Shell-Command.sh'
        $h = Invoke-S6cHook $hook '{"tool_input":{"command":"git push --force origin main"}}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "a direct force push must still deny with empty list values, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"tool_input":{"command":"git status"}}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "git status must stay allowed, got: $($h.Out)"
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
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $s6c -Recurse -Force -ErrorAction SilentlyContinue
}
