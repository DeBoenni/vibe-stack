# parse-inputs.awk — phase-3 driver: parse every JSON input in ONE awk process.
# Invoked by render-templates.sh as:
#   awk -f jsonlib.awk -f json.awk -f validate.awk -f plan.awk -f parse-inputs.awk \
#       -v DRIVER=1 -v SPEC=<spec> -v ERRFILE=<file> -v MAPTSV=<map.tsv> -v PLANOUT=<plan.tsv> \
#       < /dev/null
# SPEC lines: <outTsv><TAB><inJson><TAB><role>  (role: parse | values), in the same
# order the engine always parsed them (Map, Defaults, StackManifest[, Values]) —
# first failure wins, as before. Each output TSV is created up front (printf "" > out)
# so it appears when its parse STARTS — the M-3 SIGTERM anchor watches defaults.tsv
# appear at exactly that moment. Parse errors go through json.awk's perr(): the
# message reaches stderr unchanged, plus a FAILED_FILE marker in ERRFILE so the bash
# wrapper answers with the same per-file ok:false JSON as before. A values-role input
# is additionally validated in-process (validate_line over the just-written TSV;
# fail() prints the ok:false JSON to stdout itself and exits 1, ERRFILE stays empty).
# After all inputs, the install-map TSV is transformed to the plan in-process
# (plan_line/plan_emit over MAPTSV into PLANOUT).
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
}
function run_plan(   line, r) {
    while ((r = (getline line < MAPTSV)) > 0) plan_line(line)
    close(MAPTSV)
    printf "" > PLANOUT
    OUT = PLANOUT
    plan_emit()
    close(PLANOUT)
}
