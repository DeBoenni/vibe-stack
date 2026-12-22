# test/zzz-slice6c.tests.ps1 — failing-first regression tests for slice 6c of the
# bash-surface audit fix (findings in docs/analyses/bash-project-surface-audit.md):
#   L-9  engine strict-JSON parse hardening (render-templates.sh parse_string_raw)
#   L-8  coverage: hook smoke payloads, rendered-LF assertion, project-manifest
#        substrate, regenerate-manifest.ps1
#   M-7  Find-Bash resolution (curated Git candidates vs PATH/System32 bash)
#   L-14 pins: empty-array `set -u` behavior on this bash (5.3 — the bash <= 4.3
#        benefit is inferred and untestable here, so these are pins)
#
# This file loads LAST (zzz-): test/run-tests.ps1 dot-sources every test/*.tests.ps1
# alphabetically into ONE scope, so the helpers defined in test/templates.tests.ps1 are
# visible here ($script:Bash, Find-Bash, Invoke-Bash, Invoke-BashArgs, ConvertTo-BashPath,
# $engine, $stackRoot, $map) plus the runner's Test-Case/Assert-*. templates.tests.ps1
# deletes its $tmp/$tmp2 in its finally block, so this file defines its own temp root.
#
# Pre-fix measurements below were taken at HEAD e8fdd6e before the slice-6c source
# fixes landed in this same diff (red evidence: 110/4, then review-round 114/3 and
# 117/1, green 118/0).

$s6c = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-s6c-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $s6c | Out-Null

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

function Invoke-S6cHook([string]$Hook, [string]$Payload) {
    # Pipe the payload straight into the native bash (stdin does not flow through a pwsh
    # function). Returns @{ Out; Exit }.
    $out = $Payload | & $script:Bash (ConvertTo-BashPath $Hook) 2>$null | Out-String
    $code = $LASTEXITCODE
    return @{ Out = $out; Exit = $code }
}

function Limit-S6cOut([string]$Out, [int]$Max = 400) {
    # Keep failure messages readable: a full-render summary JSON is ~10 KB.
    if ($null -eq $Out -or $Out.Length -le $Max) { return $Out }
    return $Out.Substring(0, $Max) + ' ...[truncated]'
}

try {
    Test-Case 'slice 6c setup: the templates.tests.ps1 helpers are visible (zzz- loads last into the same scope)' {
        Assert-True ($null -ne $script:Bash -and (Test-Path -LiteralPath $script:Bash)) "Find-Bash result `$script:Bash must be set to an existing bash, got: $script:Bash"
        Assert-FileExists $engine
        Assert-FileExists $map
        Assert-True ($null -ne $stackRoot -and (Test-Path -LiteralPath $stackRoot)) 'stackRoot must be set'
        foreach ($fn in @('Find-Bash', 'Invoke-Bash', 'Invoke-BashArgs', 'ConvertTo-BashPath')) {
            Assert-True ($null -ne (Get-Command $fn -ErrorAction SilentlyContinue)) "helper function $fn must be defined by templates.tests.ps1"
        }
    }

    # ---- L-9: engine strict-JSON parse hardening (parse_string_raw) --------------------
    # Pre-fix (measured at HEAD e8fdd6e): parse_string_raw copies any escape character
    # and any raw control byte inside a string without validating. Consumers decode at
    # different points per input: validate.awk decodes every -Values entry and plan.awk
    # every -Map entry field, while -Defaults entries are decoded only on lookup; the
    # TSV transport truncates at raw newlines. Post-fix: parse_string_raw validates
    # escape chars and rejects raw control chars below 0x20 inside strings (and
    # parse_object rejects control chars in decoded keys), so the render aborts
    # non-zero with a PARSE_ERROR on stderr and 0 files written.

    Test-Case 'L-9: an invalid escape letter in an unreferenced values entry aborts the render (non-zero exit, nothing written)' {
        # Finding L-9: "JSON inputs are parsed strictly" was overstated — an invalid
        # escape in an UNREFERENCED value was never validated (slice-0 measurement:
        # render exit 0). NOTE measured at HEAD e8fdd6e: slice-3 validate.awk already
        # decodes every values entry with the strict unescape(), so this vector already
        # aborts via that path (exit 1, PARSE_ERROR: invalid escape); the parse_string_raw
        # hardening under test moves the rejection into the parser itself so it also
        # covers the -Defaults/-Map inputs validate.awk never sees.
        $proj = Join-Path $s6c 'l9-badescape'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-badescape-values.json'
        Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\<escape", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an invalid escape in an unreferenced value. output: $(Limit-S6cOut $out)"
        # Regression assertion (comment-hunter): pre-fix this vector aborted via
        # unescape() inside validate.awk with raw PARSE_ERROR on stderr and NO ok:false
        # line on stdout (measured at HEAD); post-fix the parser rejects it and the
        # wrapper emits the ok:false contract — so this line distinguishes pre/post.
        $okLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        Assert-True ($null -ne $okLine -and $okLine -match '"ok"\s*:\s*false') "the abort must carry the ok:false JSON contract on stdout (pre-fix: none). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9: an invalid \u escape with bad hex in a values entry aborts the render (non-zero exit, nothing written)' {
        # Pre-fix (measured at HEAD): unescape() passes an invalid \uXXXX through
        # literally (hexval returns -1), so a value holding "bad\u00ZZ" renders exit 0
        # with 138 files written — the parser never rejects the malformed escape.
        # Post-fix: parse_string_raw validates the \u hex digits and the render aborts
        # non-zero before anything is written.
        $proj = Join-Path $s6c 'l9-badhex'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-badhex-values.json'
        Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\u00ZZ", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an invalid \u escape with bad hex (pre-fix: exit 0, literal passthrough). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9: a raw newline byte inside a values string aborts the render (non-zero exit, PARSE_ERROR, nothing written)' {
        # Pre-fix (measured at HEAD): parse_string_raw accepts a raw LF inside a string;
        # the value then truncates silently via the TSV transport (the values.tsv line
        # splits at the raw newline) and the render exits 0 with all files written —
        # here with an UNREFERENCED key, so the truncated value is never even looked up.
        # Post-fix: parse_string_raw rejects raw control chars below 0x20 inside strings,
        # so json.awk fails with PARSE_ERROR and the render aborts before writing.
        $proj = Join-Path $s6c 'l9-rawnewline'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-rawnewline-values.json'
        # explicit LF inside the string value — NOT Set-Content (which would write CRLF)
        Write-S6cText $vals ('{"ZZ_UNREFERENCED": "bad' + "`n" + 'value", "DEFAULT_BRANCH": "main"}')
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on a raw newline inside a string (pre-fix: exit 0, silently truncated value). output: $(Limit-S6cOut $out)"
        Assert-True ($out -match 'PARSE_ERROR') "the abort must be a PARSE_ERROR from the JSON parser. output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9: an invalid escape in an unreferenced -Defaults entry aborts the render (non-zero exit, nothing written)' {
        # Same parser-level gap on the -Defaults input (measured at HEAD e8fdd6e by the
        # test-engineer: defaults entries are only decoded on lookup, so an invalid
        # escape in an UNREFERENCED defaults entry renders exit 0 — validate.awk never
        # sees defaults). The file is the real defaults.json plus one injected
        # unreferenced key holding an invalid escape (text surgery, so the backslash
        # stays a single raw byte). Post-fix: parse_string_raw validates every string
        # token of every JSON input, so the render aborts before anything is written.
        $proj = Join-Path $s6c 'l9-defaults-badescape'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $defs = Join-Path $s6c 'l9-defaults-badescape.json'
        $raw = [System.IO.File]::ReadAllText((Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json'))
        $trimmed = $raw.TrimEnd()
        Assert-True ($trimmed.EndsWith('}')) 'defaults.json must end with a root closing brace for the injection'
        $injected = $trimmed.Substring(0, $trimmed.Length - 1) + ', "zz_unreferenced": "bad\<escape"' + "`n}"
        Write-S6cText $defs $injected
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Defaults', $defs) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an invalid escape in an unreferenced -Defaults entry (pre-fix: exit 0, defaults only decoded on lookup). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: a raw NUL byte inside a values string aborts the render (non-zero exit, nothing written)' {
        # Security-auditor MEDIUM (slice 6c review round, measured): gawk 5.4.2 carries
        # a raw NUL through substr/index, so a raw NUL byte inside a string passed the
        # 0x01-0x1f control check and rendered exit 0. The vector uses a REFERENCED
        # raw-class key (FORBIDDEN_PATTERN_LIST) so the pre-fix claim is exact:
        # measured at HEAD, the NUL reached the rendered Guard-Git-Commit.sh heredoc
        # past the bash -n guard (comment-hunter re-measurement; an unreferenced key
        # renders exit 0 but writes no NUL anywhere). Post-fix: a RAW NUL byte in any
        # input file is rejected — in the parser (CTRL includes sprintf("%c",0),
        # measured on gawk) and awk-agnostically before parsing (bash tr/cmp pre-check,
        # covers mawk). Scope note: the WIRE-FORM \u0000 escape (valid JSON) still
        # decodes to a NUL in rendered values — the engine-side instance of the
        # documented H-2a residual class; rejecting valid-JSON \u0000 is a product
        # decision flagged to the human, not fixed here.
        $proj = Join-Path $s6c 'l9-rawnul'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-rawnul-values.json'
        $bytes = [System.Text.Encoding]::UTF8.GetBytes('{"FORBIDDEN_PATTERN_LIST": "a' + [char]0 + 'b"}')
        [System.IO.File]::WriteAllBytes($vals, $bytes)
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on a raw NUL byte inside a string (pre-fix: exit 0, NUL reaches the rendered hook heredoc). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: an escaped control char in a JSON KEY aborts the render (phantom-entry injection)' {
        # Security-auditor MEDIUM (slice 6c review round, measured): object keys are
        # DECODED (unescape) before entering the TSV path column, so an escaped \n or
        # \t in a key forged field/line boundaries — {"ZZ\nDEFAULT_BRANCH": "evil"}
        # rendered exit 0 with a phantom DEFAULT_BRANCH entry (defaultBranch='evil').
        # Post-fix: parse_object rejects decoded keys containing control chars.
        $proj = Join-Path $s6c 'l9-keyctrl'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-keyctrl-values.json'
        Write-S6cText $vals '{"ZZ\nDEFAULT_BRANCH": "evil", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "render must abort on an escaped control char in a key (pre-fix: exit 0, phantom entry injected). output: $(Limit-S6cOut $out)"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: the ok:false error JSON stays valid JSON on the parse-failure path (quoted-path vector off-Windows)' {
        # Security-auditor LOW (slice 6c review round, measured): the parse-failure
        # wrappers interpolated the input path unescaped into the ok:false JSON, so a
        # path containing a double quote produced stdout that strict-parses FAIL.
        # Post-fix: the interpolated path is JSON-escaped (backslash, quote, newline).
        # A double quote is refused by the .NET/Win32 path APIs used here (New-Item),
        # though MSYS bash can create such names — the security-auditor verified the
        # full quoted-path vector end-to-end on this host via MSYS (pre-fix: invalid
        # JSON on stdout; post-fix: strict-parses). The full vector runs off-Windows
        # in this test; on Windows it exercises the same ok:false contract on the
        # reachable vector — red pre-fix, green post-fix (regression test, not a pin:
        # measured at HEAD, the pre-fix validate.awk/unescape abort emitted no ok:false
        # line on stdout for this vector shape).
        $proj = Join-Path $s6c 'l9-quotedpath-proj'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        if ($IsWindows) {
            $vals = Join-Path $s6c 'l9-badjson-values.json'
            Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\<escape"}'
        } else {
            $quoteDir = Join-Path $s6c 'quo"te'
            New-Item -ItemType Directory -Path $quoteDir -Force | Out-Null
            $vals = Join-Path $quoteDir 'bad.json'
            Write-S6cText $vals '{"ZZ_UNREFERENCED": "bad\<escape"}'
        }
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the invalid values file. output: $(Limit-S6cOut $out)"
        # Select the ok:false line, not the first non-empty line: awk's PARSE_ERROR
        # (stderr) is chronologically written BEFORE the wrapper's stdout line in the
        # merged 2>&1 capture (measured in the slice-6c review round).
        $jsonLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        $parsed = $null
        try { $parsed = $jsonLine | ConvertFrom-Json -ErrorAction Stop } catch { $parsed = $null }
        Assert-True ($null -ne $parsed) "the ok:false stdout line must strict-parse as JSON. line: $jsonLine"
        Assert-Equal 'false' ([string]$parsed.ok) 'the parsed error JSON must carry ok:false'
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 review round: ok:false stdout strict-parses with a control-char byte in the input path (MSYS-built)' {
        # Code-reviewer round-2 REQUIRED (measured end-to-end on this host): the C0
        # loop in json_err_escape emitted \uXX (2 hex digits) instead of \u00XX (4),
        # so an input path containing e.g. byte 0x01 produced a stdout line that
        # strict JSON parsing rejects ("Invalid Unicode escape sequence"). MSYS bash
        # can create control-char filenames on Windows (the .NET APIs behind New-Item
        # cannot), so the vector is constructed via bash here; pwsh ConvertFrom-Json
        # rejects the malformed \u escape, which makes the assertion catch the bug.
        $proj = Join-Path $s6c 'l9-ctrlpath-proj'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $ctrlDir = Join-Path $s6c ("dir" + [char]1 + "x")
        $vals = Join-Path $ctrlDir 'bad.json'
        $json = '{"ZZ_UNREFERENCED": "bad\<escape"}'
        # bash single-quotes the paths (none contain a single quote); PS double quotes
        # interpolate without escaping issues since the command holds no double quotes.
        $mk = "mkdir -p -- '$ctrlDir' && printf '%s' '$json' > '$vals'"
        $null = Invoke-BashArgs @('-c', $mk) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "MSYS mkdir/printf of the control-char path must succeed. output: $mk"
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on the invalid values file. output: $(Limit-S6cOut $out)"
        $jsonLine = ($out -split "`r?`n" | Where-Object { $_ -match '^\{"ok":' } | Select-Object -First 1)
        $parsed = $null
        try { $parsed = $jsonLine | ConvertFrom-Json -ErrorAction Stop } catch { $parsed = $null }
        Assert-True ($null -ne $parsed) "the ok:false stdout line must strict-parse as JSON even with a control-char byte in the path (pre-fix: malformed \uXX escape). line: $jsonLine"
        Assert-Equal 'false' ([string]$parsed.ok) 'the parsed error JSON must carry ok:false'
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-9 pin: valid JSON escapes in a values file still render (exit 0)' {
        # Pin (passes pre- and post-fix): every standard escape — quote, backslash, slash,
        # b, f, n, r, t and a valid \u0041 — must keep rendering; the hardening must not
        # over-reject well-formed input.
        $proj = Join-Path $s6c 'l9-validescapes'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-validescapes-values.json'
        Write-S6cText $vals '{"ZZ_UNREFERENCED": "q\"b\\s\/b\b\f\n\r\tA\u0041", "DEFAULT_BRANCH": "main"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "valid escapes must render. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $out)"
        Assert-True (@(Get-ChildItem -LiteralPath $proj -Recurse -File).Count -gt 0) 'the render must have written files (non-vacuous pin)'
    }

    Test-Case 'L-9 pin: a multi-line values file with newlines BETWEEN tokens still renders (exit 0)' {
        # Pin: newlines between JSON tokens are whitespace, not string content — ws()
        # eats them and the hardening (which rejects control chars only INSIDE strings)
        # must keep accepting them.
        $proj = Join-Path $s6c 'l9-multiline'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-multiline-values.json'
        Write-S6cText $vals ("{" + "`n" + '  "ZZ_UNREFERENCED": "ok",' + "`n" + '  "DEFAULT_BRANCH": "main"' + "`n" + "}" + "`n")
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "a multi-line values file must render. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $out)"
    }

    Test-Case 'L-9 pin: a CRLF-line-ending values file still renders (exit 0, ws eats CR between tokens)' {
        # Pin: on Windows a values file may carry CRLF line endings; the CR sits between
        # tokens (never inside a string here), ws() eats it, and the render must stay
        # green pre- and post-fix.
        $proj = Join-Path $s6c 'l9-crlf'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-crlf-values.json'
        Write-S6cText $vals ("{" + "`r`n" + '  "ZZ_UNREFERENCED": "ok",' + "`r`n" + '  "DEFAULT_BRANCH": "main"' + "`r`n" + "}" + "`r`n")
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "a CRLF-line-ending values file must render. output: $(Limit-S6cOut $out)"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $out)"
    }

    # ---- L-8 coverage: the 4 hooks that previously got only bash -n --------------------

    Test-Case 'L-8 coverage: rendered Review-Verdict-Notice surfaces REQUEST CHANGES and CRITICAL verdicts and stays silent otherwise (exit 0)' {
        # Coverage for audit finding L-8 (this hook previously got only bash -n). Run the
        # RENDERED hook from a fresh full-map render with smoke payloads piped to bash.
        $r = Render-S6cFull 'l8-review'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Review-Verdict-Notice.sh'
        Assert-FileExists $hook
        $h = Invoke-S6cHook $hook '{"response_text":"verdict: REQUEST CHANGES on the diff"}'
        Assert-Equal 0 $h.Exit 'hook must exit 0 (fail-open contract)'
        Assert-True ($h.Out -match '"system_message"') "a REQUEST CHANGES verdict must surface a system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'REQUEST CHANGES') "the system_message must mention REQUEST CHANGES, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"response_text":"contains a CRITICAL finding"}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"system_message"') "a CRITICAL finding must surface a system_message, got: $($h.Out)"
        Assert-True ($h.Out -match 'CRITICAL') "the system_message must mention CRITICAL, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"response_text":"all good"}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "no finding must give EMPTY stdout, got: $($h.Out)"
    }

    Test-Case 'L-8 coverage: rendered Run-Fast-Checks is silent on the stub default, surfaces a failing check, silent on success (exit 0)' {
        # Coverage for L-8. Default render keeps the stub FAST_CHECK_COMMAND (prints a
        # 'not configured' notice and exits 0 — the hook stays silent); a failing command
        # must surface a system_message; a passing command stays silent. Exit 0 always
        # (fail-open contract).
        $r = Render-S6cFull 'l8-fastcheck-default'
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "the stub default must stay silent, got: $($h.Out)"
        $r = Render-S6cFull 'l8-fastcheck-fail' @{ FAST_CHECK_COMMAND = 'exit 3' }
        Assert-Equal 0 $r.Exit "re-render with FAST_CHECK_COMMAND=exit 3 must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0 even when the check fails (fail-open)'
        Assert-True ($h.Out -match '"system_message"') "a failing fast check must surface a system_message, got: $($h.Out)"
        $r = Render-S6cFull 'l8-fastcheck-ok' @{ FAST_CHECK_COMMAND = 'echo ok' }
        Assert-Equal 0 $r.Exit "re-render with FAST_CHECK_COMMAND=echo ok must succeed. output: $(Limit-S6cOut $r.Out)"
        $h = Invoke-S6cHook (Join-Path $r.Proj '.vibe/hooks/Run-Fast-Checks.sh') '{}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ([string]::IsNullOrWhiteSpace($h.Out)) "a passing fast check must stay silent, got: $($h.Out)"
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
        $shFiles = @(Get-ChildItem -LiteralPath $r.Proj -Recurse -File -Filter '*.sh')
        Assert-True ($shFiles.Count -ge 8) "expected at least the 8 hook scripts plus test/vibe-config.tests.sh, got $($shFiles.Count)"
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
        $onDisk = @(Get-ChildItem -LiteralPath $r.Proj -Recurse -File | Where-Object { $_.FullName -ne $mp })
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
    # Finding L-14 (inferred, untestable on this host): `set -u` + "${arr[@]}" on an EMPTY
    # array errors on bash <= 4.3, which would exit the hook 1 and fail open. bash 5.3
    # here cannot demo that, so these are PINS: an empty list value must render and the
    # rendered hooks must keep their deny/allow behavior on the bash that exists here.

    Test-Case 'L-14 pin: empty PROTECTED_DIR_LIST/FIXTURE_DIR_LIST/PERSONA_NAME_LIST values still render (exit 0)' {
        $r = Render-S6cFull 'l14-render' @{ PROTECTED_DIR_LIST = ''; FIXTURE_DIR_LIST = ''; PERSONA_NAME_LIST = '' }
        Assert-Equal 0 $r.Exit "render with empty list values must succeed. output: $(Limit-S6cOut $r.Out)"
        Assert-True ($r.Out -match '"ok"\s*:\s*true') "render must report ok:true. output: $(Limit-S6cOut $r.Out)"
        Assert-FileExists (Join-Path $r.Proj '.vibe/hooks/Guard-Shell-Command.sh')
        Assert-FileExists (Join-Path $r.Proj '.vibe/hooks/Validate-Subagent-Spawn.sh')
    }

    Test-Case 'L-14 pin: with empty list values the rendered Guard-Shell still denies a force push and allows git status (exit 0)' {
        $r = Render-S6cFull 'l14-guard' @{ PROTECTED_DIR_LIST = ''; FIXTURE_DIR_LIST = ''; PERSONA_NAME_LIST = '' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Guard-Shell-Command.sh'
        $h = Invoke-S6cHook $hook '{"tool_input":{"command":"git push --force origin main"}}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "a direct force push must still deny with empty list values, got: $($h.Out)"
        $h = Invoke-S6cHook $hook '{"tool_input":{"command":"git status"}}'
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "git status must stay allowed, got: $($h.Out)"
    }

    Test-Case 'L-14 pin: with an empty PERSONA_NAME_LIST the rendered spawn hook denies an unlisted config_name and allows a generic spawn (exit 0)' {
        $r = Render-S6cFull 'l14-spawn' @{ PROTECTED_DIR_LIST = ''; FIXTURE_DIR_LIST = ''; PERSONA_NAME_LIST = '' }
        Assert-Equal 0 $r.Exit "render exit. output: $(Limit-S6cOut $r.Out)"
        $hook = Join-Path $r.Proj '.vibe/hooks/Validate-Subagent-Spawn.sh'
        $msg = 'Review the diff for correctness and report findings with file references'
        Assert-True ($msg.Length -ge 40) 'the fixture message must clear the SPAWN_MIN_MESSAGE_LENGTH floor (40)'
        $h = Invoke-S6cHook $hook ('{"tool_input":{"config_name":"code-reviewer","message":"' + $msg + '"}}')
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-True ($h.Out -match '"decision"\s*:\s*"deny"') "code-reviewer is not in the empty list — the spawn must deny, got: $($h.Out)"
        $h = Invoke-S6cHook $hook ('{"tool_input":{"message":"' + $msg + '"}}')
        Assert-Equal 0 $h.Exit 'hook must exit 0'
        Assert-False ($h.Out -match '"decision"\s*:\s*"deny"') "a generic spawn (no config_name) with a long message must be allowed, got: $($h.Out)"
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
    Remove-Item -LiteralPath $s6c -Recurse -Force -ErrorAction SilentlyContinue
}
