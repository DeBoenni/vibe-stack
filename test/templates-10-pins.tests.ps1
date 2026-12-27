# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$reducedMapShell = Join-Path $tmp2 'reduced-map-shell.json'

try {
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

    Test-Case 'ADR-008 D3: check-prerequisites.sh aborts below bash 5.2 (simulated) and passes on the host bash' {
        # Failing-first test for the bash floor (simplification plan Task 1.1): the optional
        # major/minor arguments simulate an older bash so the abort path is proven without
        # an old bash install; with no arguments the running bash's BASH_VERSINFO is checked.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        Assert-FileExists $check
        $skill = Get-Content -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/SKILL.md') -Raw
        Assert-True ($skill -match 'check-prerequisites\.sh') 'vibe-stack-init SKILL.md must run the prerequisite gate'
        $out = Invoke-Bash $check @('4', '4') 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "simulated bash 4.4 must abort. output: $out"
        Assert-True ($out -match 'bash >= 5\.2') "abort message must name the floor. output: $out"
        $out = Invoke-Bash $check @('5', '1') 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "simulated bash 5.1 must abort. output: $out"
        $out = Invoke-Bash $check @('5', '2') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "simulated bash 5.2 must pass. output: $out"
        $out = Invoke-Bash $check @('6', '0') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "simulated bash 6.0 must pass. output: $out"
        $out = Invoke-Bash $check @() 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "host bash must pass the gate. output: $out"
    }

    Test-Case 'ADR-008 D1: check-prerequisites.sh aborts when jq is absent from PATH, naming the per-OS install commands' {
        # Failing-first test for the jq gate (simplification plan Task 2.1). jq absence is
        # simulated with a restricted PATH holding only a git stub (the version check reads
        # BASH_VERSINFO internally and the script uses builtins only, so bash itself needs
        # no PATH entry). Portable: the stub is git.exe on Windows, an executable `git`
        # file elsewhere.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-jqgate-$([guid]::NewGuid())"
        $bin = Join-Path $t 'bin'
        New-Item -ItemType Directory -Path $bin | Out-Null
        try {
            $gitStub = Join-Path $bin $(if ($IsWindows) { 'git.exe' } else { 'git' })
            [System.IO.File]::WriteAllText($gitStub, '')
            if (-not $IsWindows) { & chmod +x $gitStub; Assert-Equal 0 $LASTEXITCODE 'chmod git stub' }
            $oldPath = $env:PATH
            try {
                $env:PATH = $bin
                $out = & $script:Bash $check 2>&1 | Out-String
                Assert-True ($LASTEXITCODE -ne 0) "jq-absent PATH must abort. output: $out"
                foreach ($cmd in 'winget install jqlang.jq', 'apt install jq', 'dnf install jq', 'brew install jq') {
                    Assert-True ($out.Contains($cmd)) "abort message must name '$cmd'. output: $out"
                }
            } finally {
                $env:PATH = $oldPath
            }
            # control: the REAL jq reachable on the restricted PATH passes the gate
            # (the gate runs a functional probe; see the present-but-non-functional jq
            # test below). Runs outside the restricted-PATH block and locates jq's dir
            # through bash, not pwsh Get-Command: the suite guarantees jq on PATH for
            # bash (every jq-path hook test depends on it), while pwsh's own PATH may
            # not list it depending on how the suite was launched.
            $ctl = Join-Path $t 'jqgate-control.sh'
            @'
#!/usr/bin/env bash
set -u
bin=$1; check=$2
jqdir=$(dirname "$(command -v jq)")
PATH="$bin:$jqdir" "$BASH" "$check"
printf 'rc=%s\n' "$?"
'@ | Set-Content -LiteralPath $ctl
            $o = Invoke-Bash $ctl @((ConvertTo-BashPath $bin), (ConvertTo-BashPath $check)) 2>&1 | Out-String
            Assert-True ($o -match 'rc=0') "git stub + real jq must pass the gate. output: $o"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D2: a jq-less runtime emits ONE system_message warning and fails open (no deny)' {
        # Pins the decided runtime behavior (plan section 12 decision 2): with jq
        # hidden from PATH, a guard hook emits exactly one system_message warning and
        # exits 0 WITHOUT denying — fail open per the hook contract. jq absence is
        # simulated by filtering jq's own directory out of PATH (on Windows that is
        # the WinGet Links dir, so the MSYS runtime dirs stay usable). The hook sources
        # lib.sh with builtins only, so no stub is needed on any platform.
        $proj = Join-Path $tmp2 'nojq-runtime'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $payloadFile = Join-Path $tmp2 'nojq-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"git push --force origin main"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'nojq-probe.sh'
        @'
#!/usr/bin/env bash
set -u
hook=$1; payloadFile=$2
jqdir=$(dirname "$(command -v jq)")
newpath=$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF "$jqdir" | paste -sd: -)
# precondition: the simulation is only valid when jq is actually hidden — an
# inseparable host layout must fail loud, not confusingly. The hook sources lib.sh
# with builtins only, so no dirname stub is needed on any platform.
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
        Assert-True ($o -match 'precondition-ok=1') "the no-jq simulation precondition must hold (jq hidden); an inseparable host layout fails here loudly instead of confusingly. output: $o"
        Assert-True ($o -match 'rc=0') "hook must exit 0 (fail open). output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a jq-less runtime must NOT deny (fail open), got: $o"
        Assert-Equal 1 ([regex]::Matches($o, '"system_message"')).Count "exactly ONE system_message warning expected, got: $o"
        Assert-True ($o -match 'jq is required') "the warning must name jq and the install commands, got: $o"
    }

    Test-Case 'ADR-008 D1: check-prerequisites.sh aborts when jq is present but NOT functional (functional probe)' {
        # Pins the functional jq probe (plan section 13, SA-M1): the presence-only gate
        # let a broken, too-old (jq < 1.6 has no -j flag), or no-op jq pass init, after
        # which every hook failed open SILENTLY — all JSON-based rules dead with no
        # warning. The probe asserts the OUTPUT, not just the exit status. Failing-first:
        # pre-fix the gate passed (exit 0) for both stub shapes below.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-jqprobe-$([guid]::NewGuid())"
        $bin = Join-Path $t 'bin'
        New-Item -ItemType Directory -Path $bin | Out-Null
        try {
            $gitStub = Join-Path $bin $(if ($IsWindows) { 'git.exe' } else { 'git' })
            [System.IO.File]::WriteAllText($gitStub, '')
            if (-not $IsWindows) { & chmod +x $gitStub; Assert-Equal 0 $LASTEXITCODE 'chmod git stub' }
            if ($IsWindows) {
                # a real PE that ignores its args and exits 1: present, executable, non-functional.
                # Failure-mode note: on some Windows versions the copied false.exe may fail via a
                # missing msys-2.0.dll rather than a clean exit 1 (Git's usr\bin is off the
                # restricted PATH) — the assertions hold either way; verified clean on this
                # host (no dialog, exit 1).
                $falseExe = (Get-Command false.exe -ErrorAction SilentlyContinue).Source
                if (-not $falseExe) { $falseExe = Join-Path (Split-Path $script:Bash) 'false.exe' }
                Assert-True (Test-Path $falseExe) 'false.exe must be available for the non-functional jq stub'
                Copy-Item -LiteralPath $falseExe -Destination (Join-Path $bin 'jq.exe')
            } else {
                $jqStub = Join-Path $bin 'jq'
                [System.IO.File]::WriteAllText($jqStub, "#!/bin/sh`nexit 1`n")
                & chmod +x $jqStub; Assert-Equal 0 $LASTEXITCODE 'chmod jq stub'
            }
            $oldPath = $env:PATH
            try {
                $env:PATH = $bin
                $out = & $script:Bash $check 2>&1 | Out-String
                Assert-True ($LASTEXITCODE -ne 0) "a present-but-non-functional jq must abort the gate. output: $out"
                Assert-True ($out -match 'WORKING jq') "the abort must name the functional-probe failure. output: $out"
                foreach ($cmd in 'winget install jqlang.jq', 'apt install jq', 'dnf install jq', 'brew install jq') {
                    Assert-True ($out.Contains($cmd)) "abort message must name '$cmd'. output: $out"
                }
            } finally {
                $env:PATH = $oldPath
            }
            # no-op shape: a jq that exits 0 WITHOUT output must also abort — the probe
            # asserts the output, not just the exit status (plan section 13).
            # Pre-fix the exit-status-only probe let this shape pass the gate. Runs as a
            # bash probe outside the restricted-PATH block (pwsh's PATH may not resolve
            # chmod/true.exe depending on how the suite was launched); the probe writes
            # and chmods the script stub itself and restricts PATH for the gate run.
            # Extensionless shebang scripts execute on Git Bash — proven by the
            # noisy/noop stub test below.
            $noopProbe = Join-Path $t 'noop-gate-probe.sh'
            @'
#!/usr/bin/env bash
set -u
bin=$1; check=$2
cat > "$bin/jq" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
exit 0
EOF
chmod +x "$bin/jq"
# prepend, not replace: the stub must shadow the real jq AND still execute (its
# shebang needs env to find bash) — a replaced PATH would abort for the wrong reason
out=$(PATH="$bin:$PATH" "$BASH" "$check" 2>&1)
printf 'rc=%s\n%s\n' "$?" "$out"
'@ | Set-Content -LiteralPath $noopProbe
            $o = Invoke-Bash $noopProbe @((ConvertTo-BashPath $bin), (ConvertTo-BashPath $check)) 2>&1 | Out-String
            Assert-True ($o -match 'rc=1') "a no-op jq (exit 0, no output) must abort the gate. output: $o"
            Assert-True ($o -match 'WORKING jq') "the abort must name the functional-probe failure. output: $o"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D2: a present-but-broken jq emits ONE system_message warning per hook run and fails open (no deny)' {
        # Pins the broken-jq runtime warning (plan section 13, SA-M1): pre-fix, a jq
        # that is on PATH but fails (too old for -j, corrupted install) made json_load
        # return 1 SILENTLY — every JSON-based rule dead, indistinguishable from
        # enforcement. json_load probes jq's environmental health on the failure path
        # and warns (same shape as the jq-missing warning) only when jq itself is
        # broken; an unparseable payload with a working jq stays silent (decided L-1,
        # pinned by the L-1 regression test). Failing-first: pre-fix the broken-jq run
        # emitted no system_message at all.
        $proj = Join-Path $tmp2 'brokenjq-runtime'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $reducedMapShell) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "render exit. output: $out"
        $hook = Join-Path $proj '.vibe/hooks/Guard-Shell-Command.sh'
        Assert-FileExists $hook
        $payloadFile = Join-Path $tmp2 'brokenjq-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"git status"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'brokenjq-probe.sh'
        @'
#!/usr/bin/env bash
set -u
bin=$1; hook=$2; payloadFile=$3
mkdir -p "$bin"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    if ! command -v false.exe >/dev/null 2>&1; then printf 'precondition-fail=false.exe-missing\n'; exit 0; fi
    cp "$(command -v false.exe)" "$bin/jq.exe"
    ;;
  *)
    printf '#!/bin/sh\nexit 1\n' > "$bin/jq"
    chmod +x "$bin/jq"
    ;;
esac
printf 'precondition-ok=1\n'
out=$(PATH="$bin:$PATH" "$BASH" "$hook" < "$payloadFile" 2>/dev/null)
rc=$?
printf 'rc=%s\n%s\n' "$rc" "$out"
'@ | Set-Content -LiteralPath $probe
        $bin = Join-Path $proj 'bin'
        $o = Invoke-Bash $probe @($bin, (ConvertTo-BashPath $hook), (ConvertTo-BashPath $payloadFile)) 2>&1 | Out-String
        Assert-True ($o -match 'precondition-ok=1') "the broken-jq stub precondition must hold (false.exe available on Windows). output: $o"
        Assert-True ($o -match 'rc=0') "hook must exit 0 (fail open). output: $o"
        Assert-False ($o -match '"decision"\s*:\s*"deny"') "a broken-jq runtime must NOT deny (fail open), got: $o"
        Assert-Equal 1 ([regex]::Matches($o, '"system_message"')).Count "exactly ONE system_message warning expected, got: $o"
        Assert-True ($o -match 'jq is required') "the warning must name jq and the install commands, got: $o"
    }

    Test-Case 'ADR-008 D1/D2: no-op and stdout-noisy broken jq stubs still warn (probes assert output, not just exit status)' {
        # Pins the probe hardening (plan section 13): the init gate and the
        # json_load health probe assert the probe OUTPUT ('1'), not only the exit
        # status, and the runtime probe runs unless the first record is the
        # demonstrated-working scope flag "0" — so a no-op jq (exit 0, no output) and
        # a stdout-noisy jq (emits garbage, then fails) both warn instead of failing
        # open silently. The noisy stub answers the gate probe correctly by design and
        # breaks only at runtime — the silent-fail-open shape from the SA-M1 finding.
        # Failing-first: pre-fix both shapes failed open with no system_message, and
        # the no-op shape passed the init gate.
        $lib = ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh')
        $check = ConvertTo-BashPath (Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh')
        $probe = Join-Path $tmp2 'jqstub-shapes-probe.sh'
        @'
#!/usr/bin/env bash
set -u
bin=$1; lib=$2; check=$3; shape=$4
mkdir -p "$bin"
if [[ $shape == noisy ]]; then
  cat > "$bin/jq" <<'EOF'
#!/usr/bin/env bash
input=$(cat)
case "$input" in
  *'"a":1'*) printf '1'; exit 0 ;;
  *) printf 'BANNER\n'; exit 1 ;;
esac
EOF
else
  cat > "$bin/jq" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
exit 0
EOF
fi
chmod +x "$bin/jq"
. "$lib"
out=$(PATH="$bin:$PATH" json_load tool_input command <<< '{"tool_input":{"command":"git status"}}')
rc=$?
warnings=$(printf '%s' "$out" | grep -c system_message)
PATH="$bin:$PATH" "$BASH" "$check" >/dev/null 2>&1
gaterc=$?
printf 'shape=%s rc=%s warnings=%s gate_rc=%s\n' "$shape" "$rc" "$warnings" "$gaterc"
'@ | Set-Content -LiteralPath $probe
        foreach ($shape in 'noisy', 'noop') {
            $bin = Join-Path $tmp2 "jqstub-$shape-bin"
            $o = Invoke-Bash $probe @((ConvertTo-BashPath $bin), $lib, $check, $shape) 2>&1 | Out-String
            Assert-True ($o -match "shape=$shape rc=1 warnings=1") "a $shape broken jq must emit exactly ONE warning and fail open (rc 1). output: $o"
            if ($shape -eq 'noop') {
                Assert-True ($o -match 'gate_rc=1') "a no-op jq must abort the init gate (output-asserting probe). output: $o"
            } else {
                Assert-True ($o -match 'gate_rc=0') "the noisy stub answers the gate probe correctly by design and passes init. output: $o"
            }
        }
    }

    Test-Case 'ADR-008 D1: json_load enforces its identifier contract for scope and keys' {
        # Pins the identifier-contract enforcement (plan section 13, CR-O1/SA-L3): the
        # documented contract "keys must be valid shell identifiers" was not enforced —
        # scope and keys are interpolated into the jq program text. json_load validates
        # both and returns 1 on violation. Failing-first: pre-fix a scope with a
        # trailing space extracted normally (rc 0) and a dotted key extracted a nested
        # value (rc 0, the printf -v identifier error being non-fatal).
        $probe = Join-Path $tmp2 'jsonload-contract-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1
. "$lib"
# herestrings, not pipelines: a pipeline would run json_load in a subshell and its
# JSON_* assignments would not propagate to this shell
json_load tool_input command <<< '{"tool_input":{"command":"git status"}}'
printf 'valid_rc=%s valid_val=%s\n' "$?" "$JSON_command"
json_load 'tool_input ' command <<< '{"tool_input":{"command":"git status"}}'
printf 'trailingscope_rc=%s\n' "$?"
json_load tool_input a.b <<< '{"tool_input":{"a":{"b":"nested"}}}'
printf 'dotkey_rc=%s\n' "$?"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh'))) 2>&1 | Out-String
        Assert-True ($o -match 'valid_rc=0 valid_val=git status') "the valid call must still work. output: $o"
        Assert-True ($o -match 'trailingscope_rc=1') "a scope violating the identifier contract must be rejected (rc 1). output: $o"
        Assert-True ($o -match 'dotkey_rc=1') "a key violating the identifier contract must be rejected (rc 1). output: $o"
    }

    Test-Case 'ADR-008 D1: json_load fails open cleanly when a decoded NUL inside a value would split a record' {
        # Pins the record-count invariant (plan section 13, CR-O2/SA-L2): a decoded
        # \u0000 inside a value acts as a record separator and misaligns every
        # subsequent value/PRESENT assignment. json_load checks the record count
        # against 1 + 2*keys and returns 1 on any mismatch. Failing-first: pre-fix the
        # NUL payload returned rc 0 with misassigned variables.
        $payloadFile = Join-Path $tmp2 'nul-payload.json'
        [System.IO.File]::WriteAllText($payloadFile, '{"tool_input":{"command":"git\u0000status"}}', [System.Text.UTF8Encoding]::new($false))
        $probe = Join-Path $tmp2 'jsonload-nul-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1; payload=$2
. "$lib"
json_load tool_input command < "$payload"
printf 'nul_rc=%s\n' "$?"
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh')), (ConvertTo-BashPath $payloadFile)) 2>&1 | Out-String
        Assert-True ($o -match 'nul_rc=1') "a NUL-split record must fail open cleanly (rc 1). output: $o"
    }

    Test-Case 'ADR-008 D3: check-prerequisites.sh rejects malformed simulated versions cleanly (usage exit 2)' {
        # Pins the simulated-version validation (plan section 13, CR-N1/N2): the numeric
        # regex allowed leading zeros ("08"), which (( )) reads as octal — an arithmetic
        # error that let the gate sail through (exit 0) instead of the clean usage exit.
        # The regex is now ^(0|[1-9][0-9]*)$; this pins the usage path (exit 2 + usage
        # message) for malformed input and the documented single-argument semantics.
        # Failing-first: pre-fix "08" passed the regex and the gate returned 0.
        $check = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/check-prerequisites.sh'
        $out = Invoke-Bash $check @('08', '0') 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "leading-zero major must be a usage error (exit 2). output: $out"
        Assert-True ($out -match 'usage:') "the usage message must print. output: $out"
        $out = Invoke-Bash $check @('x', '0') 2>&1 | Out-String
        Assert-Equal 2 $LASTEXITCODE "non-numeric major must be a usage error (exit 2). output: $out"
        Assert-True ($out -match 'usage:') "the usage message must print. output: $out"
        # single-argument semantics (documented in the script header): the simulated
        # major pairs with the host's real minor version
        $out = Invoke-Bash $check @('4') 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "simulated major 4 must abort below the floor (exit 1). output: $out"
        Assert-True ($out -match 'bash >= 5\.2') "the abort must name the floor. output: $out"
    }

    Test-Case 'ADR-008 D1 pin: one jq call site in lib.sh, one json_load call per parsing hook, no deleted-helper leftovers' {
        # Structural pin for the single-pass extraction (plan D1/D3): lib.sh must
        # contain exactly one jq extraction invocation plus the one functional probe
        # (failure path only) and the one command -v jq presence gate, each parsing
        # hook template must call json_load exactly once, and no reference to the
        # deleted awk-era helpers may remain in the hook sources. Occurrence counts,
        # not line counts: two invocations on one line must not count as one.
        $libRaw = Get-Content -LiteralPath (Join-Path $stackRoot 'stack/hooks/lib.sh') -Raw
        $codeText = (@($libRaw -split "`n" | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
        Assert-Equal 1 ([regex]::Matches($codeText, [regex]::Escape('jq -j "'))).Count "exactly one jq extraction invocation expected in lib.sh"
        Assert-Equal 1 ([regex]::Matches($codeText, [regex]::Escape("jq -e -j '1'"))).Count "exactly one jq functional probe expected in lib.sh (runs on the failure path only)"
        Assert-Equal 1 ([regex]::Matches($codeText, 'command -v jq')).Count "exactly one jq presence gate expected in lib.sh"
        Assert-Equal 0 ([regex]::Matches($codeText, 'jq -(r|c)\b')).Count "no old-style jq invocation forms may remain in lib.sh"
        Assert-Equal 1 ([regex]::Matches($codeText, 'jq -e\b')).Count "the only jq -e usage may be the functional probe literal (a future jq -e extraction without -j must not evade the pins)"
        foreach ($t in 'Guard-Shell-Command', 'Guard-Git-Commit', 'Guard-Shell-Audit', 'Guard-File-Write', 'Run-Fast-Checks') {
            $lines = Get-Content -LiteralPath (Join-Path $stackRoot "templates/hooks/$t.sh.template")
            $calls = @($lines | Where-Object { $_ -notmatch '^\s*#' -and $_ -match '\bjson_load\b' })
            Assert-Equal 1 $calls.Count "$t must call json_load exactly once, got: $($calls -join ' | ')"
        }
        $leftover = @()
        foreach ($dir in 'stack/hooks', 'templates/hooks') {
            $leftover += Get-ChildItem -LiteralPath (Join-Path $stackRoot $dir) -File |
                Select-String -Pattern 'json_get_str|json_extract_obj|json_has_key|json_get_str_top|_JSON_TOPSCAN' |
                ForEach-Object { "$($_.Path):$($_.LineNumber)" }
        }
        Assert-Equal 0 $leftover.Count "deleted JSON helpers still referenced: $($leftover -join '; ')"
    }

    Test-Case 'Task 3.1 pin: no external-spawn leftovers (cat/head/sed/grep/dirname/awk/tr/cut/wc) in hook hot paths' {
        # Failing-first pin for the spawn reduction (simplification plan Task 3.1
        # acceptance): one hook run may spawn at most the jq call plus git where
        # needed — no cat/head/sed/grep/dirname (or the S2 awk/tr/cut/wc) may remain
        # in the hook sources. Code lines only (full-line comments excluded); the
        # patterns match command positions ($(), pipes, line starts, backticks,
        # command-prefixed) plus dirname anywhere (the lib.sh source line) and grep
        # as a command word.
        $hits = @()
        foreach ($dir in 'stack/hooks', 'templates/hooks') {
            foreach ($f in Get-ChildItem -LiteralPath (Join-Path $stackRoot $dir) -File) {
                $text = (@(Get-Content -LiteralPath $f.FullName | Where-Object { $_ -notmatch '^\s*#' })) -join "`n"
                foreach ($pattern in @(
                    '\$\(\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '\|\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '^\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\s',
                    '`\s*(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '\bcommand\s+(cat|head|sed|grep|awk|tr|cut|wc|dirname)\b',
                    '\bdirname\b',
                    '\bgrep\s'
                )) {
                    foreach ($m in [regex]::Matches($text, $pattern, [System.Text.RegularExpressions.RegexOptions]::Multiline)) {
                        $hits += "$($f.Name): $($m.Value.Trim())"
                    }
                }
            }
        }
        Assert-Equal 0 $hits.Count "external-spawn leftovers in hook hot paths: $($hits -join '; ')"
    }

    Test-Case 'Task 3.1 pin: regex_escape output stays byte-identical (builtin parity guard)' {
        # Parity pin for the builtin regex_escape (plan Task 3.1): the escaped output
        # must remain byte-identical to the previous sed form so deny patterns see the
        # same text. Green before and after the rewrite — it guards the rewrite; the
        # failing-first pin for the task is the spawn audit above.
        $probe = Join-Path $tmp2 'regex-escape-parity-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1
. "$lib"
while IFS= read -r t; do
  printf '%s => %s\n' "$t" "$(regex_escape "$t")"
done <<'EOF'
main
feature-x
a.b
a*b
x[.]y
C:\path
a&b
we!rd
a/b
fix/bash-surface
^
$
(
)
{
}
?
+
|
a\.b
x[y
a|b&c
EOF
'@ | Set-Content -LiteralPath $probe
        $o = Invoke-Bash $probe @((ConvertTo-BashPath (Join-Path $stackRoot 'stack/hooks/lib.sh'))) 2>&1 | Out-String
        $o = $o -replace "`r`n", "`n" # the bash->pwsh pipeline delivers CRLF; normalize before line-anchored matching
        foreach ($pair in @(
            'main => main', 'feature-x => feature-x', 'a.b => a\.b', 'a*b => a\*b',
            'x[.]y => x\[\.\]y', 'C:\path => C:\\path', 'a&b => a\&b', 'we!rd => we!rd',
            'a/b => a/b', 'fix/bash-surface => fix/bash-surface',
            '^ => \^', '$ => \$', '( => \(', ') => \)', '{ => \{', '} => \}',
            '? => \?', '+ => \+', '| => \|',
            'a\.b => a\\\.b', 'x[y => x\[y', 'a|b&c => a\|b\&c'
        )) {
            # line-anchored: a regression that appends a suffix to the escaped output must fail
            Assert-True ($o -match "(?m)^$([regex]::Escape($pair))$") "regex_escape parity: expected line '$pair'. output: $o"
        }
    }

    Test-Case 'Task 3.1 pin: Session-Context truncates status at 50 entries with the total count' {
        # Parity pin for the builtin head/grep replacement (plan Task 3.1): with more
        # than 50 status entries the hook must emit exactly 50 status lines plus the
        # "... (N entries total)" marker. Green before and after the rewrite. File
        # names are zero-padded so alphabetical order equals numeric order.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-sctx-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            & git init -q $t
            Assert-Equal 0 $LASTEXITCODE 'git init'
            for ($i = 1; $i -le 60; $i++) {
                [System.IO.File]::WriteAllText((Join-Path $t ("file{0:00}.txt" -f $i)), 'x')
            }
            $hook = Join-Path $stackRoot 'stack/hooks/Session-Context.sh'
            Push-Location $t
            try {
                $out = ('{}') | & $script:Bash (ConvertTo-BashPath $hook) | Out-String
            } finally { Pop-Location }
            $doc = [System.Text.Json.JsonDocument]::Parse($out.Trim()) # output must be valid JSON
            $ctx = $doc.RootElement.GetProperty('hook_specific_output').GetProperty('additional_context').GetString()
            Assert-True ($ctx.Contains('(60 entries total)')) "the truncation marker must carry the total count. context: $ctx"
            $statusLines = @($ctx -split "`n" | Where-Object { $_ -match '^\?\? file\d\d\.txt$' })
            Assert-Equal 50 $statusLines.Count "exactly 50 status lines expected after truncation. context: $ctx"
            Assert-True ($ctx.Contains('file50.txt')) "the 50th entry must survive truncation. context: $ctx"
            Assert-False ($ctx.Contains('file51.txt')) "the 51st entry must be cut. context: $ctx"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-008 D3 pin: no bash <= 4.3 empty-array idiom ([@]+ form) remains in hooks, lib.sh or init scripts' {
        # Grep audit pinned as a test (simplification plan Task 1.1 acceptance): the L-14
        # compatibility idiom is dead weight under the bash >= 5.2 floor. The pattern
        # matches the idiom's "[@]+" marker in code and prose alike, so comments must not
        # quote it either.
        $hits = @()
        foreach ($dir in 'templates', 'stack', 'skills') {
            $hits += Get-ChildItem -LiteralPath (Join-Path $stackRoot $dir) -Recurse -File |
                Where-Object { $_.Extension -in '.sh', '.template', '.md' } |
                Select-String -Pattern '\[@\]\+' |
                ForEach-Object { "$($_.Path):$($_.LineNumber): $($_.Line.Trim())" }
        }
        Assert-Equal 0 $hits.Count "empty-array idiom sites remain: $($hits -join '; ')"
    }

    Test-Case 'CRLF template renders without \r\r corruption (audit H-4)' {
        # H-4 regression pin, re-pointed at the bash renderer after the jq-only rewrite
        # (plan Phase 2): the engine no longer reads templates through an external
        # text-mode filter, so the CRLF contract is verified directly against the
        # renderer — a CRLF template must render a non-.sh target with single-CRLF
        # endings (no \r\r) and a .sh target with LF. Fixture stack files are written
        # LF by this test; only the template is CRLF — the input the engine must survive.
        # The second template pins the stray-CR half of the contract (hardening plan
        # Task 2, decision D2): a line ending \r\r\n must not render as \r\r\n — the
        # extra CR is collapsed, so the output is still single-CRLF. Feeding only pure
        # CRLF left the "no \r\r" assertion unable to fail.
        $fs = Join-Path $tmp2 'crlfstack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        foreach ($f in @('stack/manifest.json', 'skills/vibe-stack-init/references/defaults.json')) {
            $lf = (Get-Content -LiteralPath (Join-Path $stackRoot $f) -Raw) -replace "`r`n", "`n"
            [System.IO.File]::WriteAllText((Join-Path $fs $f), $lf, [System.Text.UTF8Encoding]::new($false))
        }
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), "alpha`r`nbeta`r`n", [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/y.template'), "gamma`r`r`ndelta`r`n", [System.Text.UTF8Encoding]::new($false))
        $cmap = Join-Path $tmp2 'crlf-map.json'
        $mapJson = @{ entries = @(
            @{ source = 'scratch/x.template'; target = 'out.md'; mode = 'render'; class = 'template' }
            @{ source = 'scratch/x.template'; target = 'tool.sh'; mode = 'render'; class = 'template' }
            @{ source = 'scratch/y.template'; target = 'stray.md'; mode = 'render'; class = 'template' }
        ) } | ConvertTo-Json -Depth 5 -Compress
        [System.IO.File]::WriteAllText($cmap, $mapJson, [System.Text.UTF8Encoding]::new($false))
        $cproj = Join-Path $tmp2 'crlfproj'
        New-Item -ItemType Directory -Path $cproj -Force | Out-Null
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-ProjectRoot', $cproj, '-Map', $cmap) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit code. output: $out"
        $md = [System.IO.File]::ReadAllText((Join-Path $cproj 'out.md'))
        Assert-False ($md.Contains("`r`r")) "non-.sh target from a CRLF template contains \r\r: $($md -replace "`r", '<CR>' -replace "`n", '<LF>')"
        Assert-Equal "alpha`r`nbeta`r`n" $md 'non-.sh target keeps single-CRLF line endings'
        $sh = [System.IO.File]::ReadAllText((Join-Path $cproj 'tool.sh'))
        Assert-Equal "alpha`nbeta`n" $sh '.sh target is written with LF endings'
        $stray = [System.IO.File]::ReadAllText((Join-Path $cproj 'stray.md'))
        Assert-False ($stray.Contains("`r`r")) "stray-CR target contains \r\r: $($stray -replace "`r", '<CR>' -replace "`n", '<LF>')"
        Assert-Equal "gamma`r`ndelta`r`n" $stray "a stray extra CR (line ending \r\r\n) collapses to a single CRLF: $($stray -replace "`r", '<CR>' -replace "`n", '<LF>')"
    }

    Test-Case 'M-3: SIGTERM mid-render exits 143 and writes no partial project (render-templates.sh)' {
        # Regression test for audit finding M-3 (pre-fix: the combined EXIT/HUP/INT/TERM
        # trap deleted the staging dir on SIGTERM and the script continued, exiting 1
        # instead of 128+signal); see docs/analyses/bash-project-surface-audit.md.
        # The fix under test: EXIT-only cleanup trap plus trap 'exit 129' HUP /
        # 'exit 130' INT / 'exit 143' TERM.
        # The huge but VALID -Defaults file passes the engine's -f check (a FIFO would not)
        # and jq needs many seconds to parse it, giving a deterministic mid-render
        # window in the staging phase.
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
  local out='' pid='' ppid='' rest=''
  while read -r pid ppid rest; do
    [[ $ppid == "$1" ]] && out+="$pid "
  done < <(ps -ax -o pid=,ppid= 2>/dev/null)
  if [[ -z $out ]]; then
    while read -r _uid pid ppid rest; do
      [[ $ppid == "$1" ]] && out+="$pid "
    done < <(ps -ef 2>/dev/null)
  fi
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
  local out='' pid='' ppid='' rest=''
  while read -r pid ppid rest; do
    [[ $ppid == "$1" ]] && out+="$pid "
  done < <(ps -ax -o pid=,ppid= 2>/dev/null)
  if [[ -z $out ]]; then
    while read -r _uid pid ppid rest; do
      [[ $ppid == "$1" ]] && out+="$pid "
    done < <(ps -ef 2>/dev/null)
  fi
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

    Test-Case 'L-13: hashjoin.jq unescapes GNU sha256sum escaped filenames when joining' {
        # Regression test for audit finding L-13 (pre-fix: hashjoin parsed sha256sum output with
        # fixed-width substr($0,1,64)/substr($0,67), which breaks on GNU sha256sum's
        # escaped-filename form (line starts with \, backslashes in the name doubled) — the join
        # missed silently and the files.jsonl line carried "sha256":"" with exit 0); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: strip a leading \,
        # parse hash/name at the same offsets, unescape \\ -> \ and \n -> newline left-to-right.
        # Real backslash filenames cannot exist on Windows, so the sha256sum output is simulated
        # as text. jq is run through bash -c because Invoke-BashArgs invokes bash itself; the
        # argv is exactly what the engine uses: jq -Rnr -f <jq> --rawfile hashes <hashes>
        # --rawfile writes <write.tsv>. Case (a) is a pin (passes pre- and post-fix), case (b) is red
        # pre-fix; the join-miss abort behavior is covered by the next test.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l13-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            # the shipped hashjoin.jq (the engine loads it from scripts/jq next to itself)
            $jqFile = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/jq/hashjoin.jq'
            Assert-FileExists $jqFile
            # sha256 of the single byte "y" (verified with sha256sum)
            $knownHash = 'a1fce4363854ff888cff4b8e7875d600c2682390412a8cf79b37d0b11148b0fa'
            # (a) control: normal filename — joins correctly pre- and post-fix (pin)
            $absA = '/tmp/l13-control/a.txt'
            $hashesA = Join-Path $t 'hashes-a.txt'
            $writeA = Join-Path $t 'write-a.tsv'
            [System.IO.File]::WriteAllText($hashesA, "$knownHash  $absA`n", [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::WriteAllText($writeA, "copy`t$absA`tname`tstack`tstack/name`n", [System.Text.UTF8Encoding]::new($false))
            $outA = Invoke-BashArgs @('-c', 'jq -Rnr -f "$1" --rawfile hashes "$2" --rawfile writes "$3"', 'hashjoin', $jqFile, $hashesA, $writeA) 2>&1 | Out-String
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
            $outB = Invoke-BashArgs @('-c', 'jq -Rnr -f "$1" --rawfile hashes "$2" --rawfile writes "$3"', 'hashjoin', $jqFile, $hashesB, $writeB) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "escaped-form exit. output: $outB"
            $docB = [System.Text.Json.JsonDocument]::Parse($outB.Trim())
            Assert-Equal $knownHash $docB.RootElement.GetProperty('sha256').GetString() 'escaped filename must unescape and join to the correct sha256 (pre-fix: empty)'
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'L-13: hashjoin.jq aborts non-zero naming the path on a join miss' {
        # Regression test for audit finding L-13, second behavior (pre-fix: a write.tsv source
        # path with no hashes.txt entry passed silently — exit 0 and "sha256":"" in the emitted
        # files.jsonl line); see docs/analyses/bash-project-surface-audit.md. The fix under
        # test: abort non-zero with a stderr message naming the path when a source has no hash
        # entry. Same simulated-input setup as the previous test (real backslash filenames
        # cannot exist on Windows; jq runs through bash -c — see the previous test).
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-l13b-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            # the shipped hashjoin.jq (the engine loads it from scripts/jq next to itself)
            $jqFile = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/jq/hashjoin.jq'
            Assert-FileExists $jqFile
            # sha256 of the single byte "y" (verified with sha256sum)
            $knownHash = 'a1fce4363854ff888cff4b8e7875d600c2682390412a8cf79b37d0b11148b0fa'
            $absA = '/tmp/l13-control/a.txt'
            $hashesA = Join-Path $t 'hashes-a.txt'
            [System.IO.File]::WriteAllText($hashesA, "$knownHash  $absA`n", [System.Text.UTF8Encoding]::new($false))
            # join miss: a write.tsv source path with no hashes.txt entry must abort non-zero
            # with a stderr message naming the path (pre-fix: exit 0, silent empty sha256)
            $writeC = Join-Path $t 'write-c.tsv'
            [System.IO.File]::WriteAllText($writeC, "copy`t/tmp/l13-control/missing.txt`tname`tstack`tstack/name`n", [System.Text.UTF8Encoding]::new($false))
            $outC = Invoke-BashArgs @('-c', 'jq -Rnr -f "$1" --rawfile hashes "$2" --rawfile writes "$3"', 'hashjoin', $jqFile, $hashesA, $writeC) 2>&1 | Out-String
            Assert-True ($LASTEXITCODE -ne 0) "a join miss must abort non-zero (pre-fix: exit 0). output: $outC"
            Assert-True ($outC.Contains('/tmp/l13-control/missing.txt')) "the abort message must name the missing path. output: $outC"
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'hashjoin.jq serializes a field carrying a control byte as valid JSON' {
        # A field carrying a C0 byte the field check does not enumerate (0x01) must still emit
        # exactly one valid JSON record: the summary and the manifest both parse this line.
        $t = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-hjctl-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $t | Out-Null
        try {
            $jqFile = Join-Path $stackRoot 'skills/vibe-stack-init/scripts/jq/hashjoin.jq'
            Assert-FileExists $jqFile
            $knownHash = 'a1fce4363854ff888cff4b8e7875d600c2682390412a8cf79b37d0b11148b0fa'
            $absA = '/tmp/hjctl/a.txt'
            $hashesA = Join-Path $t 'hashes.txt'
            # class carries 0x01 — allowed past the engine's TAB/CR/LF field check
            $writeA = Join-Path $t 'write.tsv'
            [System.IO.File]::WriteAllText($hashesA, "$knownHash  $absA`n", [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::WriteAllText($writeA, "copy`t$absA`tname`tst$([char]1)ack`tstack/name`n", [System.Text.UTF8Encoding]::new($false))
            $out = Invoke-BashArgs @('-c', 'jq -Rnr -f "$1" --rawfile hashes "$2" --rawfile writes "$3"', 'hashjoin', $jqFile, $hashesA, $writeA) 2>&1 | Out-String
            Assert-Equal 0 $LASTEXITCODE "exit. output: $out"
            Assert-True ($out -notmatch [regex]::Escape([string][char]1)) 'no raw control byte may reach the emitted line'
            $doc = [System.Text.Json.JsonDocument]::Parse($out.Trim())
            Assert-Equal "st$([char]1)ack" $doc.RootElement.GetProperty('class').GetString() 'the control byte must survive the round trip as an escape'
        } finally {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'ADR-011 D1: normalize_path/path_under_dir path-identity semantics (lib.sh, builtin-only)' {
        # Plan Phase 2 Task 2.1 (ADR-011 D1): the file-tool guard decides by PATH
        # IDENTITY, not command-string spelling. normalize_path canonicalizes
        # (strip ./, collapse .. lexically against the hook cwd, backslash->slash and
        # case-fold on Windows, strip trailing slashes, drive-absolute -> /x/ form);
        # un-normalizable input ($, backtick, globs, ~, UNC/\\?\, drive-relative,
        # 8.3, over-cap, ..-past-root) fails toward ALLOW. path_under_dir returns
        # 0 under / 1 not-under / 2 skip. Red-green: pre-implementation the functions
        # do not exist, so every probe line reports 127.
        $t = Join-Path $tmp2 'normprobe'
        New-Item -ItemType Directory -Path $t -Force | Out-Null
        $lib = Join-Path $stackRoot 'stack/hooks/lib.sh'
        $probe = Join-Path $t 'norm-probe.sh'
        @'
#!/usr/bin/env bash
set -u
lib=$1; cwd=$2
cd "$cwd" || exit 1
. "$lib"
iswin=0
case $OSTYPE in msys*|cygwin*|mingw*|win32*) iswin=1 ;; esac
printf 'iswin=%s\n' "$iswin"
pu() { path_under_dir "$1" "$2"; printf '%s=%s\n' "$3" "$?"; }
np() { local out; out=$(normalize_path "$1"); printf '%s=%s:%s\n' "$2" "$?" "$out"; }
pu 'references/x' 'references/' plain
pu './references/x' 'references/' dotslash
pu 'sub/../references/x' 'references/' dotdot
pu '.vibe/references/x' 'references/' deeper
pu 'references2/x' 'references/' prefix
pu 'references' 'references/' equal
pu 'references/x/' 'references/' trailinput
pu "$cwd/references/x" 'references/' absunder
pu '/etc/references/x' 'references/' absoutside
pu '../../references/x' 'references/' escape
pu 'References/X' 'references/' casevar
pu 'references\x' 'references/' backslash
if [[ $iswin -eq 1 ]]; then
    case $PWD in
        /[A-Za-z]/*)
            printf 'cwdform=physical\n'
            drive="${PWD:1:1}:/${PWD:3}"
            pu "${drive}\\references\\x" 'references/' driveabs
            ;;
        *)
            printf 'cwdform=logical\n'
            pu 'C:\\synthetic\\references\\x' 'references/' driveabs
            ;;
    esac
fi
# --- Windows-form hook cwd (measured 2026-12-26: the local runtime spawns hooks
# with PWD=C:/... - plan section 7, Checkpoint 2 anomaly). In-process override:
# normalize_path reads the PWD shell variable, so this simulates the harness
# condition deterministically on any Windows host, whatever the real cwd form.
if [[ $iswin -eq 1 ]]; then
    savePWD=$PWD
    PWD='C:/Users/benja/projects/vibe-stack'
    pu 'references/x' 'references/' winpwd-relative
    pu 'C:/Users/benja/projects/vibe-stack/references/x' 'references/' winpwd-driveabs
    pu 'C:\Users\benja\projects\vibe-stack\references\x' 'references/' winpwd-driveabs-bs
    pu 'C:/Users/benja/projects/vibe-stack/other/x' 'references/' winpwd-outside
    pu 'D:/elsewhere/references/x' 'references/' winpwd-otherdrive
    pu '/c/Users/benja/projects/vibe-stack/references/x' 'references/' winpwd-msysform
    PWD=$savePWD
fi
pu '$HOME/references/x' 'references/' skipdollar
pu '~/references/x' 'references/' skiphome
pu 'references/*' 'references/' skipglob
pu 'references/?' 'references/' skipq
pu 'ref`id`x' 'references/' skipbacktick
pu '//server/share/x' 'references/' skipunc
pu '\\?\C:\x' 'references/' skipdevice
pu 'C:foo/x' 'references/' skipdriverel
pu 'REFER~1/x' 'references/' skip83
long=$(printf 'x%.0s' $(seq 1 5000))
pu "${long}/references/x" 'references/' skipcap
np 'a/./b/../c' normcollapse
np '/a//b' normempty
np 'references/' normtrail
np '/../x' normpoproot
np '/a/b/../../../x' normpoproot2
np '/a/../x' normup
'@ | Set-Content -LiteralPath $probe
        $cwdBash = ConvertTo-BashPath $t
        $out = Invoke-Bash $probe @((ConvertTo-BashPath $lib), $cwdBash) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "probe exit. output: $out"
        $kv = @{}
        foreach ($line in ($out -split "`r?`n")) {
            if ($line -match '^([A-Za-z0-9_-]+)=(\d+)(?::(.*))?$') { $kv[$Matches[1]] = @{ rc = [int]$Matches[2]; out = $Matches[3] } }
            elseif ($line -match '^iswin=(\d)$') { $kv['iswin'] = @{ rc = [int]$Matches[1]; out = '' } }
            elseif ($line -match '^cwdform=(\w+)$') { $kv['cwdform'] = @{ rc = 0; out = $Matches[1] } }
        }
        $iswin = $kv['iswin'].rc -eq 1
        foreach ($c in @(@('plain',0),@('dotslash',0),@('dotdot',0),@('deeper',1),@('prefix',1),@('equal',0),@('trailinput',0),@('absunder',0),@('absoutside',1),@('escape',1))) {
            Assert-True ($kv.ContainsKey($c[0])) "probe line missing: $($c[0]). output: $out"
            Assert-Equal $c[1] $kv[$c[0]].rc "path_under_dir case $($c[0])"
        }
        Assert-Equal $(if ($iswin) { 0 } else { 1 }) $kv['casevar'].rc "case variant folds only on Windows"
        Assert-Equal $(if ($iswin) { 0 } else { 1 }) $kv['backslash'].rc "backslash converts only on Windows"
        if ($iswin) {
            # Drive-absolute inputs convert only when the hook cwd uses the physical
            # /x/ form; under a logical mount (this host maps $TEMP to /tmp) they skip.
            $cwdPhysical = $kv.ContainsKey('cwdform') -and $kv['cwdform'].out -eq 'physical'
            Assert-True ($kv.ContainsKey('cwdform')) "probe must report the cwd form. output: $out"
            Assert-Equal $(if ($cwdPhysical) { 0 } else { 2 }) $kv['driveabs'].rc "drive-absolute form: under only under a physical-form cwd, else skip"
        }
        if ($iswin) {
            # Windows-form hook cwd (measured 2026-12-26: the local runtime spawns
            # hooks with PWD=C:/... - plan section 7, Checkpoint 2 anomaly):
            # drive-absolute inputs canonicalize in Windows form and compare by path
            # identity - they must NOT skip. winpwd-msysform pins the accepted
            # residual (an MSYS-form input under a Windows-form cwd allows).
            foreach ($c in @(@('winpwd-relative',0),@('winpwd-driveabs',0),@('winpwd-driveabs-bs',0),@('winpwd-outside',1),@('winpwd-otherdrive',1),@('winpwd-msysform',1))) {
                Assert-True ($kv.ContainsKey($c[0])) "probe line missing: $($c[0]). output: $out"
                Assert-Equal $c[1] $kv[$c[0]].rc "path_under_dir under a Windows-form cwd: $($c[0])"
            }
        }
        foreach ($c in @('skipdollar','skiphome','skipglob','skipq','skipbacktick','skipunc','skipdevice','skipdriverel','skip83','skipcap')) {
            Assert-True ($kv.ContainsKey($c)) "probe line missing: $c. output: $out"
            Assert-Equal 2 $kv[$c].rc "un-normalizable input must skip (fail toward ALLOW): $c"
        }
        $fold = { param([string]$s) if ($iswin) { $s.ToLowerInvariant() } else { $s } }
        Assert-Equal 0 $kv['normcollapse'].rc "normcollapse rc"
        Assert-Equal (& $fold ("$cwdBash/a/c")) $kv['normcollapse'].out "normcollapse output"
        Assert-Equal 0 $kv['normempty'].rc; Assert-Equal '/a/b' $kv['normempty'].out "empty segment collapses"
        Assert-Equal 0 $kv['normtrail'].rc
        Assert-Equal (& $fold ("$cwdBash/references")) $kv['normtrail'].out "trailing slash stripped"
        Assert-Equal 1 $kv['normpoproot'].rc ".. past root is un-normalizable"
        Assert-Equal 1 $kv['normpoproot2'].rc ".. past root is un-normalizable (deep)"
        Assert-Equal 0 $kv['normup'].rc; Assert-Equal '/x' $kv['normup'].out "lexical .. collapse"
    }

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
}
