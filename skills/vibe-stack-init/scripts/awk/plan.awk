# plan.awk: turn map.tsv (entries.N.field) into plan lines
# "mode<TAB>srcRel<TAB>tgtRel<TAB>class". Phase 3: factored into plan_line/plan_emit
# so the parse-inputs.awk driver runs the transform in-process over the just-written
# map TSV; standalone use (pattern-action over its inputs) is preserved via the
# !DRIVER guards. Emission order is the array iteration order of the same awk
# implementation over the same insertion sequence — unchanged from the
# pattern-action form (probed; the rendered manifest's GENERATED_FILES order
# depends on it and the golden diff pins it).
BEGIN {
    FS = "\t"
    if (OUT == "") OUT = "/dev/stdout"
}
function plan_line(rec,   f, n, i) {
    n = split(rec, f, "\t")
    if (f[1] ~ /^entries\.[0-9]+\.source$/) { i = f[1]; sub(/\.source$/, "", i); src[i] = f[2] }
    if (f[1] ~ /^entries\.[0-9]+\.target$/) { i = f[1]; sub(/\.target$/, "", i); tgt[i] = f[2] }
    if (f[1] ~ /^entries\.[0-9]+\.mode$/   ) { i = f[1]; sub(/\.mode$/, "", i);   mod[i] = f[2] }
    if (f[1] ~ /^entries\.[0-9]+\.class$/  ) { i = f[1]; sub(/\.class$/, "", i);  cls[i] = f[2] }
}
function plan_emit(   i) {
    for (i in src) print unescape(mod[i]) "\t" unescape(src[i]) "\t" unescape(tgt[i]) "\t" unescape(cls[i]) > OUT
}
!DRIVER { plan_line($0) }
END { if (!DRIVER) plan_emit() }
