# validate.awk: render-time validation of values.json entries (ADR-005 D1).
# Rules apply to the DECODED value (same unescape() as lookup(), so \u-encoded
# wire forms cannot bypass them). The per-line body is validate_line(rec), run
# in-process by the parse-inputs.awk driver; standalone use is preserved via the
# !DRIVER guard. fail() prints the ok:false JSON to stdout itself and exits 1.
function classof(name) {
    if (name == "DEFAULT_BRANCH") return "refname"
    if (name == "HOOK_TIMEOUTS") return "number"
    if (name == "COMMIT_POLICY") return "enum"
    if (name == "FIXTURE_DIR_LIST" || name == "PROTECTED_DIR_LIST" || name == "EPHEMERAL_DIRS" || name == "FORBIDDEN_STAGED_FILE" || name == "FORBIDDEN_STAGED_FILE_NONASCII") return "sqsafe"
    if (name == "MERGE_POLICY" || name == "TEST_PERSONA" || name == "DISPLAY_NAME" || name == "INTERROGATOR_MODEL" || name == "INTERROGATOR_THINKING" || name == "ALLOWED_WRITE_PATHS") return "dqsafe"
    return "raw"
}
function fail(name, reason) {
    printf "{\"ok\":false,\"error\":\"invalid value for %s: %s\"}\n", name, reason
    # Mark that the ok:false JSON was already printed, so the engine wrapper can
    # tell this exit apart from a driver failure that printed nothing.
    if (ERRFILE != "") printf "ANSWERED\n" >> ERRFILE
    exit 1
}
function validate_line(rec,   i, name, tok, val, cls, nlines, rlines, li, rline, t) {
    # Split on the FIRST tab only, mirroring the renderer's loadinto(). Pre-L-9 json.awk
    # accepted raw control bytes in strings, so a values.tsv line could hold extra
    # tabs; the L-9 parser hardening (slice 6c) now rejects raw control chars in
    # strings AND in decoded keys at parse time, so this first-tab split is defense in
    # depth only — keep it mirroring loadinto so both sides always agree.
    i = index(rec, "\t")
    if (i == 0) return
    name = substr(rec, 1, i - 1)
    if (name == "") return
    tok = substr(rec, i + 1)
    if (length(tok) >= 2 && substr(tok, 1, 1) == "\"" && substr(tok, length(tok), 1) == "\"") val = unescape(tok)
    else val = tok
    # Raw TOML config lines are stack-authored (comment defaults / defaults.json
    # refs); a values.json entry must not override them (ADR-005 D4).
    if (name == "PERSONA_SCOPE" || name == "TOOL_PERMISSIONS" || name == "ACTIVE_MODEL_LINE") fail(name, "must not be set via values.json (stack-authored config line)")
    if (index(val, "{{") > 0 || index(val, "}}") > 0) fail(name, "must not contain {{ or }} (placeholder chaining)")
    cls = classof(name)
    if (cls == "refname" && val !~ /^[A-Za-z0-9._\/-]+$/) fail(name, "refname characters only, no shell metacharacters")
    if (cls == "number" && val !~ /^[0-9]+(\.[0-9]+)?$/) fail(name, "number required")
    if (cls == "enum" && val !~ /^(pr-human-approval|agent-commits-per-slice|human-commits-only)$/) fail(name, "unknown commit policy")
    # L-17: TAB is rejected too — a decoded TAB in PROTECTED_DIR_LIST lands in the
    # rendered hook's TAB-separated rule lines and the rules loop splits pattern/reason
    # early, truncating patterns (measured false deny, audit doc L-17). Rejected
    # class-wide (classof) as defense-in-depth: the other sqsafe names render into
    # contexts where a TAB is inert (no TAB-separated transport).
    if (cls == "sqsafe" && (index(val, "'") > 0 || index(val, "\n") > 0 || index(val, "\r") > 0 || index(val, "\t") > 0)) fail(name, "single quote, tab or newline not allowed in this value")
    if (cls == "dqsafe" && val ~ /["\\$`\n\r]/) fail(name, "double quote, backslash, $ backtick or newline not allowed in this value")
    # Raw values rendered inside quoted heredocs (delimiter EOF) must not contain a
    # line equal to the delimiter — it breaks out into live shell (ADR-005 D4).
    # .sh targets are \r-stripped after substitution (render_one), so a value line
    # "EOF\r" would become a bare EOF line after validation; rejecting \r for these
    # names is harmless (a raw rule line with CR is anomalous; they also render into
    # markdown prose where \r is preserved but meaningless).
    if (name == "FORBIDDEN_PATTERN_LIST" || name == "FORBIDDEN_COMMAND_RULES" || name == "DENY_SHELL_SAMPLES" || name == "DENY_SHELL_RAW_SAMPLES" || name == "ALLOW_SHELL_SAMPLES" || name == "DENY_PUSH_SAMPLES") {
        if (index(val, "\r") > 0) fail(name, "carriage return not allowed in this value (.sh render strips it)")
        if (val ~ /(^|\n)EOF(\n|$)/) fail(name, "must not contain a line equal to the heredoc delimiter EOF")
    }
    # L-3: every non-empty FORBIDDEN_COMMAND_RULES line must be <ERE pattern><TAB><reason>
    # — a TAB-less line silently no-ops when it does not match, and when it matches it
    # breaks the hook's rules loop with an empty deny, masking every later rule
    # (protected dirs included). values.json is the untrusted boundary here;
    # stack-authored comment defaults / defaults.json refs are trusted.
    # Multi-TAB lines are harmless: the first TAB splits pattern from reason and any
    # interior TAB lands in the reason text (json_escape'd into the rendered hook).
    if (name == "FORBIDDEN_COMMAND_RULES") {
        nlines = split(val, rlines, "\n")
        for (li = 1; li <= nlines; li++) {
            rline = rlines[li]
            if (rline == "") continue
            t = index(rline, "\t")
            if (t <= 1 || t == length(rline)) fail(name, "every rule line must be <ERE pattern><TAB><reason> (line " li " has no TAB or an empty side)")
        }
    }
}
!DRIVER { validate_line($0) }
