# hashjoin.awk: join sha256sum output with write.tsv, emit files.jsonl lines.
# Usage: awk -F'\t' -f hashjoin.awk hashes.txt write.tsv
#   hashes.txt: <64 hex><space><space|*>abspath  (sha256sum/shasum output format)
#   write.tsv:  mode<TAB>src<TAB>tgtRel<TAB>class<TAB>srcRel
# Replicates the per-file sed escaping (backslash then double-quote) exactly.
# L-13: GNU sha256sum escapes filenames containing a backslash or newline (leading
# backslash, \\ and \n escaped) — parsed below by stripping the leading backslash
# and unescaping left to right; a write.tsv source with no hash entry aborts
# non-zero naming the path (a silent empty sha256 is worse than a loud failure).
function unescape_name(s,   out, i, c, n) {
    # Left-to-right decode of the GNU sha256sum escaped-filename form: \\ -> \ and
    # \n -> newline; any other backslash sequence is kept literal rather than decoded
    # — no supported sha256 tool emits one (GNU escapes only \\ and \n; shasum and the
    # openssl fallback emit no escaping), so this branch is defensive only: if a
    # foreign producer ever emits one, the join misses and aborts instead of silently
    # dropping the backslash.
    out = ""
    n = length(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\" && i < n) {
            i++
            c = substr(s, i, 1)
            if (c == "n") out = out "\n"
            else if (c == "\\") out = out "\\"
            else out = out "\\" c
        } else {
            out = out c
        }
    }
    return out
}
FILENAME == ARGV[1] {
    line = $0
    if (substr(line, 1, 1) == "\\") {
        # escaped-filename form (L-13): the leading backslash shifts every offset by one
        line = substr(line, 2)
        hash[unescape_name(substr(line, 67))] = substr(line, 1, 64)
    } else {
        hash[substr(line, 67)] = substr(line, 1, 64)
    }
    next
}
{
    src = $2; tgtRel = $3; class = $4; srcRel = $5
    if (!(src in hash)) {
        # L-13: never emit a silent empty sha256 — abort naming the path
        printf "hashjoin: no sha256 entry for source path: %s\n", src > "/dev/stderr"
        exit 1
    }
    h = hash[src]
    ep = tgtRel; gsub(/\\/, "\\\\", ep); gsub(/"/, "\\\"", ep)
    es = srcRel; gsub(/\\/, "\\\\", es); gsub(/"/, "\\\"", es)
    printf "{\"path\":\"%s\",\"source\":\"%s\",\"sha256\":\"%s\",\"class\":\"%s\"}\n", ep, es, h, class
}
