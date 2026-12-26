# Group file split from templates.tests.ps1 (round-2 plan phase 2). Test blocks are
# verbatim; framework and shared helpers live in test/helpers.ps1 (dot-sourced by the runner).

$tmp2 = New-TestWorkspace
$miniMap = Join-Path $tmp2 'mini-map.json'

# own s6c root (helpers close over $s6c via dynamic scoping)
$s6c = Join-Path ([System.IO.Path]::GetTempPath()) "vibe-stack-s6c-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $s6c | Out-Null

try {
    Test-Case 'L-3: a FORBIDDEN_COMMAND_RULES line without a TAB aborts the render (exit 1, ok:false, names the value, nothing written)' {
        # Regression test for audit finding L-3 (pre-fix: render-time validation never
        # checked the rule-line shape, so a custom rule line without a TAB rendered fine
        # (exit 0) and then silently no-opped at runtime — a matching TAB-less line even
        # breaks the rule loop with an empty deny, masking every later rule); see
        # docs/analyses/bash-project-surface-audit.md. The fix under test: validate.awk
        # rejects any non-empty FORBIDDEN_COMMAND_RULES line without a TAB (or with an
        # empty pattern/reason side) before anything is written. The miniMap render is
        # enough: validation runs on the values entries before the ops.
        $proj = Join-Path $tmp2 'l3-notab'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-notab-values.json'
        @{ FORBIDDEN_COMMAND_RULES = 'git status' } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a TAB-less rule line. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FORBIDDEN_COMMAND_RULES') "error must name FORBIDDEN_COMMAND_RULES. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-3: a FORBIDDEN_COMMAND_RULES line with an empty reason side aborts the render' {
        # L-3, second malformed shape: "<pattern><TAB>" with nothing after the TAB renders
        # pre-fix (exit 0) and no-ops at runtime (the deny reason would be empty).
        $proj = Join-Path $tmp2 'l3-emptyreason'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-emptyreason-values.json'
        @{ FORBIDDEN_COMMAND_RULES = "git status`t" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on an empty reason side. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FORBIDDEN_COMMAND_RULES') "error must name FORBIDDEN_COMMAND_RULES. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-3: a FORBIDDEN_COMMAND_RULES line with an empty pattern side aborts the render' {
        # L-3, third malformed shape: "<TAB><reason>" with nothing before the TAB renders
        # pre-fix (exit 0); the empty pattern can never match, so the rule is dead weight.
        $proj = Join-Path $tmp2 'l3-emptypattern'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-emptypattern-values.json'
        @{ FORBIDDEN_COMMAND_RULES = "`treason one" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on an empty pattern side. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FORBIDDEN_COMMAND_RULES') "error must name FORBIDDEN_COMMAND_RULES. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-3 pin: well-formed multi-line FORBIDDEN_COMMAND_RULES still renders (exit 0)' {
        # Pin (passes pre- and post-fix): every non-empty line carries
        # <ERE pattern><TAB><reason>, so the new render-time validation must accept it.
        $proj = Join-Path $tmp2 'l3-wellformed'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l3-wellformed-values.json'
        @{ FORBIDDEN_COMMAND_RULES = "git status`treason one`ngit diff`treason two" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "well-formed rules must render. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $out"
    }

    Test-Case 'L-17: a TAB in PROTECTED_DIR_LIST aborts the render (exit 1, ok:false, names the value, nothing written)' {
        # Regression test for audit finding L-17 (docs/analyses/bash-project-surface-audit.md).
        # Pre-fix (measured on HEAD 174f0bb): validate.awk's sqsafe class rejected ',\n,\r
        # but not TAB, so a values.json entry whose DECODED value contains a TAB — the JSON
        # escape form "a\t" (raw TAB bytes in the JSON source are already rejected at parse
        # time by the L-9 hardening, so the escape form is the gap) — rendered fine
        # (exit 0, ok:true) and the literal TAB landed in the rendered hook's TAB-separated
        # rule lines: the runtime rules loop (IFS=$VIBE_TAB read -r pat reason) split
        # pattern/reason early, truncating the pattern (probe: cp /tmp/x apple/y → false
        # DENY whose reason is the post-TAB pattern remainder; sanity controls allow).
        # The fix under test: validate.awk rejects TAB in the sqsafe class (render-templates.sh
        # classof) before anything is written.
        $proj = Join-Path $tmp2 'l17-tab'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l17-tab-values.json'
        # ConvertTo-Json writes the TAB as the JSON escape \t — the exact gap form.
        @{ PROTECTED_DIR_LIST = "a`tb/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a TAB in PROTECTED_DIR_LIST. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'PROTECTED_DIR_LIST') "error must name PROTECTED_DIR_LIST. output: $out"
        Assert-True ($out -match 'tab') "error must name TAB as the rejected character. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-17 pin: a TAB in any other sqsafe-class value also aborts the render (FIXTURE_DIR_LIST)' {
        # The fix rejects TAB in the whole sqsafe class (FIXTURE_DIR_LIST, PROTECTED_DIR_LIST,
        # EPHEMERAL_DIRS, FORBIDDEN_STAGED_FILE, FORBIDDEN_STAGED_FILE_NONASCII
        # — render-templates.sh classof), not just PROTECTED_DIR_LIST; this pin guards the
        # class-wide behavior against a future narrowing to one name.
        $proj = Join-Path $tmp2 'l17-tab-fixture'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l17-tab-fixture-values.json'
        @{ FIXTURE_DIR_LIST = "a`tb/" } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "render must abort on a TAB in FIXTURE_DIR_LIST. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "error output must be a JSON ok:false. output: $out"
        Assert-True ($out -match 'FIXTURE_DIR_LIST') "error must name FIXTURE_DIR_LIST. output: $out"
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
    }

    Test-Case 'L-17 pin: well-formed sqsafe values still render (no over-rejection)' {
        # Pin (passes pre- and post-fix): every sqsafe-class name with a normal, TAB-free
        # value must still render — the TAB rejection must not over-reject legitimate lists.
        $proj = Join-Path $tmp2 'l17-wellformed'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $tmp2 'l17-wellformed-values.json'
        @{
            FIXTURE_DIR_LIST = 'test/'
            PROTECTED_DIR_LIST = 'references/'
            EPHEMERAL_DIRS = 'graphify-out/'
            FORBIDDEN_STAGED_FILE = 'out/result.log'
            FORBIDDEN_STAGED_FILE_NONASCII = 'data.log'
        } | ConvertTo-Json | Set-Content -LiteralPath $vals
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $miniMap, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "well-formed sqsafe values must render. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $out"
    }

    Test-Case 'engine rejects invalid JSON escapes in -Values (strict unescape, nothing written)' {
        $bproj = Join-Path $tmp2 'badjson'
        New-Item -ItemType Directory -Path $bproj -Force | Out-Null
        $badVals = Join-Path $tmp2 'bad-values.json'
        Set-Content -LiteralPath $badVals -Value '{"PROJECT_PURPOSE": "a\<b"}'
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $bproj, '-Map', $map, '-Values', $badVals) 2>&1 | Out-String
        Assert-True ($LASTEXITCODE -ne 0) "engine must reject invalid JSON escapes. output: $out"
        Assert-False (Test-Path -LiteralPath (Join-Path $bproj 'AGENTS.md')) 'nothing may be written'
    }

    Test-Case 'engine decodes \uXXXX escapes with b-f hex digits correctly (M-8)' {
        # Wire-format \u escapes via a values file: b-f hex digits (the M-8 defect class),
        # uppercase hex, the 0x7f decode, non-ASCII. Escaped control chars decode after
        # the TSV transport, so \u000d -> CR renders exactly (measured). Invalid hex used
        # to pass through literally too — the L-9 parser hardening (slice 6c) rejects it
        # at parse time, and raw control bytes in the JSON source abort there as well;
        # see the L-9 tests in the "Slice 6c tests" section at the end of this file.
        #
        # Non-ASCII \uXXXX (>= 0x80) DECODES TO UTF-8 since the jq-only rewrite (plan
        # docs/plans/jq-only-render-engine/plan.md section 10 answer 1): the old awk
        # engine passed it through literally because awk cannot emit UTF-8 bytes
        # locale-independently — an awk limitation workaround (M-8), not a design choice.
        # jq decodes natively and the @json transport carries raw UTF-8, so \u0080 and
        # \u00e9 now render as their UTF-8 characters. \u007f (DEL) still decodes to the
        # raw byte (jq @json re-escapes it as \u007f; the bash decoder emits bytes < 0x80).
        $fs = Join-Path $tmp2 'hexstack'
        New-Item -ItemType Directory -Path (Join-Path $fs 'stack') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'skills/vibe-stack-init/references') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fs 'scratch') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $stackRoot 'stack/manifest.json') -Destination (Join-Path $fs 'stack/manifest.json')
        Copy-Item -LiteralPath (Join-Path $stackRoot 'skills/vibe-stack-init/references/defaults.json') -Destination (Join-Path $fs 'skills/vibe-stack-init/references/defaults.json')
        [System.IO.File]::WriteAllText((Join-Path $fs 'scratch/x.template'), "value={{NAME}}`n", [System.Text.UTF8Encoding]::new($false))
        $hmap = Join-Path $tmp2 'hex-map.json'
        @{ entries = @(@{ source = 'scratch/x.template'; target = 'x.txt'; mode = 'render'; class = 'template' }) } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $hmap
        $hproj = Join-Path $tmp2 'hexproj'
        New-Item -ItemType Directory -Path $hproj -Force | Out-Null
        # wire-format \u escapes: \u002d=- \u003d== \u003c=< \u003e=> \u002f=/ \u002D=- (uppercase)
        # \u000d=CR \u007f=DEL (both decode) \u0080 \u00e9 (non-ASCII: decodes to UTF-8
        # since the jq-only rewrite — see comment above). Invalid hex (\u00zz) is rejected
        # at parse time (covered by the L-9 tests in the "Slice 6c tests" section at the
        # end of this file).
        $hvals = Join-Path $tmp2 'hex-values.json'
        [System.IO.File]::WriteAllText($hvals, '{"NAME": "a\u002db\u003dc\u003cd\u003ee\u002ff\u002Dg\u000dh\u007fi\u0080j\u00e9k"}', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $fs, '-ProjectRoot', $hproj, '-Map', $hmap, '-Values', $hvals) 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "engine exit. output: $out"
        $rendered = [System.IO.File]::ReadAllText((Join-Path $hproj 'x.txt'))
        $expected = 'value=a-b=c<d>e/f-g' + [char]13 + 'h' + [char]0x7f + 'i' + [char]0x80 + 'j' + [char]0xe9 + 'k' + "`n"
        Assert-Equal $expected $rendered 'b-f-digit \u escapes must decode to the correct chars; non-ASCII decodes to UTF-8 (jq-only rewrite decision)'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-Equal 0 (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count) 'nothing may be written on abort'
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
        Assert-True (@(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count -gt 0) 'the render must have written files (non-vacuous pin)'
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

    Test-Case 'L-9: an empty values file aborts the render (exit 1, ok:false, nothing written)' {
        # Code-review Critical (Phase 1 v2): without the json_to_tsv slurp-mode
        # length check, jq silently accepted an empty input (rc=0, zero output)
        # where the old awk parser rejected it (PARSE_ERROR: number at 1). The
        # engine contract is strict parsing — empty data is a clean error, not
        # a silent success.
        $proj = Join-Path $s6c 'l9-empty'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-empty-values.json'
        [System.IO.File]::WriteAllText($vals, '', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "empty values file must abort. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "abort must be ok:false. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'L-9: a whitespace-only values file aborts the render (exit 1, ok:false, nothing written)' {
        # Same strictness class as the empty-file test: whitespace between where
        # JSON tokens would be is not a JSON document.
        $proj = Join-Path $s6c 'l9-ws'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-ws-values.json'
        [System.IO.File]::WriteAllText($vals, "  `n`t`n  ", [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "whitespace-only values file must abort. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "abort must be ok:false. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'L-9: multiple concatenated JSON documents in one values file abort the render' {
        # Code-review Critical (Phase 1 v2): without the slurp-mode length check,
        # jq silently merged both documents into the TSV (last-wins downstream)
        # where the old parser rejected the trailing content (PARSE_ERROR at
        # offset). One input file = one JSON document.
        $proj = Join-Path $s6c 'l9-multidoc'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-multidoc-values.json'
        [System.IO.File]::WriteAllText($vals, '{"PROJECT_NAME":"a"} {"PROJECT_NAME":"b"}', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals) 2>&1 | Out-String
        Assert-Equal 1 $LASTEXITCODE "multi-document values file must abort. output: $out"
        Assert-True ($out -match '"ok"\s*:\s*false') "abort must be ok:false. output: $out"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $proj -Recurse -File -Force).Count 'nothing may be written on abort'
    }

    Test-Case 'Phase 1 accepted drift pin: duplicate keys collapse last-wins (jq semantic parse)' {
        # Code-review Required (Phase 1 v2): jq parses semantically, so duplicate
        # keys collapse last-wins before validation — the old awk parser emitted
        # both occurrences and validate.awk checked both. Recorded as an accepted
        # drift in the plan (section 6.12); pinned here so the behavior is
        # deliberate, not accidental. The render path is unaffected (loadinto is
        # last-wins on both engines).
        $proj = Join-Path $s6c 'l9-dupkey'
        New-Item -ItemType Directory -Path $proj -Force | Out-Null
        $vals = Join-Path $s6c 'l9-dupkey-values.json'
        [System.IO.File]::WriteAllText($vals, '{"PROJECT_NAME":"first","PROJECT_NAME":"second"}', [System.Text.UTF8Encoding]::new($false))
        $out = Invoke-Bash $engine @('-StackRoot', $stackRoot, '-ProjectRoot', $proj, '-Map', $map, '-Values', $vals, '-DryRun') 2>&1 | Out-String
        Assert-Equal 0 $LASTEXITCODE "duplicate keys must not abort (last-wins accepted drift). output: $out"
        Assert-True ($out -match '"ok"\s*:\s*true') "render must report ok:true. output: $out"
    }

    # ---- L-8 coverage: the 3 hooks that previously got only bash -n --------------------

} finally {
    Remove-Item -LiteralPath $tmp2 -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $s6c -Recurse -Force -ErrorAction SilentlyContinue
}
