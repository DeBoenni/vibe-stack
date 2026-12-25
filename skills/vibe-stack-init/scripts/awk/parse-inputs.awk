# parse-inputs.awk — driver: parse every JSON input in ONE awk process (invoked by
# render-templates.sh with -v DRIVER=1 -v SPEC -v ERRFILE -v MAPTSV -v PLANOUT; see
# the live invocation there). SPEC lines: <outTsv><TAB><inJson><TAB><role> (role:
# parse | values), in engine order (Map, Defaults, StackManifest[, Values]) — first
# failure wins. Each output TSV is created up front (printf "" > out) so it appears
# when its parse STARTS — the M-3 SIGTERM anchor watches defaults.tsv appear at
# exactly that moment. Parse errors go through json.awk's perr(): message on stderr
# plus a FAILED_FILE marker in ERRFILE for the bash wrapper's per-file ok:false
# answer. A values-role input is additionally validated in-process (validate_line
# over the just-written TSV; fail() prints the ok:false JSON to stdout itself and
# exits 1, ERRFILE stays empty). After all inputs the install-map TSV is transformed
# to the plan in-process (run_plan).
BEGIN {
    if (ERRFILE == "") ERRFILE = "/dev/null"
    while ((getline line < SPEC) > 0) {
        i = index(line, "\t")
        out = substr(line, 1, i - 1)
        rest = substr(line, i + 1)
        j = index(rest, "\t")
        inf = (j > 0) ? substr(rest, 1, j - 1) : rest
        role = (j > 0) ? substr(rest, j + 1) : "parse"
        CURFILE = inf
        printf "" > out          # create/truncate up front (M-3 anchor semantics)
        OUT = out
        buf = slurp(inf)
        parse_doc()
        close(out)
        if (role == "values") run_validate(out)
    }
    close(SPEC)
    CURFILE = ""
    if (MAPTSV != "") run_plan()
    exit 0
}
# Slurp one input file exactly like the standalone record pattern did
# ({ buf = buf $0 "\n" }: one "\n" re-added per record, including the last).
function slurp(f,   line, b, r) {
    b = ""
    while ((r = (getline line < f)) > 0) b = b line "\n"
    close(f)
    if (r < 0) perr("PARSE_ERROR: cannot read input " f)
    return b
}
function run_validate(f,   line, r) {
    while ((r = (getline line < f)) > 0) validate_line(line)
    close(f)
    if (r < 0) perr("PARSE_ERROR: cannot read input " f)
}
function run_plan(   line, r) {
    while ((r = (getline line < MAPTSV)) > 0) plan_line(line)
    close(MAPTSV)
    if (r < 0) perr("PARSE_ERROR: cannot read input " MAPTSV)
    printf "" > PLANOUT
    OUT = PLANOUT
    plan_emit()
    close(PLANOUT)
}
