# hashjoin.jq: join sha256sum output with write.tsv, emit files.jsonl lines.
# Invoked as: jq -Rnr -f hashjoin.jq --rawfile hashes <hashes.txt> --rawfile writes <write.tsv>
#   hashes: <64 hex><space><space|*>abspath per line (sha256sum/shasum output format)
#   writes: mode<TAB>src<TAB>tgtRel<TAB>class<TAB>srcRel per line
# L-13: GNU sha256sum escapes filenames containing a backslash or newline (leading
# backslash, \\ and \n escaped) — unescaped left to right below; a write.tsv source
# with no hash entry aborts exit 1 naming the path (a silent empty sha256 is worse
# than a loud failure).
#
# Record semantics match awk's: records split on \n and a trailing newline does not
# create an empty final record. -r because the filter emits one JSON line per record;
# jq adds its own line terminator per output. Regexes are string-form: some jq builds
# (the Windows winget package) reject /literal/ regex syntax.
#
# The record is built as an object and serialized with tojson, so jq owns the escaping:
# quote, backslash, newline and every other C0 byte come out as JSON escapes, which keeps
# the one-record-per-line transport intact even if a field ever carries one. (The awk
# original escaped only backslash and quote and relied on the field validation to reject
# TAB/CR/LF; a control byte outside those three would have made an invalid JSON line.)

def records: split("\n") | if .[-1] == "" then .[:-1] else . end;

# Decode the GNU sha256sum escaped-filename form in one pass: a doubled backslash becomes
# one backslash and \n becomes a newline; any other backslash sequence is kept literal
# rather than decoded — no supported sha256 tool emits one (GNU escapes only those two;
# shasum and the openssl fallback emit no escaping), so that branch is defensive only: if a
# foreign producer ever emits one, the join misses and aborts instead of silently dropping
# the backslash. A trailing lone backslash matches nothing and is preserved.
def unescape_name:
  gsub("\\\\(?<e>\\\\|n|.)";
       if .e == "\\" then "\\" elif .e == "n" then "\n" else "\\" + .e end);

reduce ($hashes | records)[] as $line ({};
  if ($line | startswith("\\"))
  then ($line[1:]) as $l | .[($l[66:] | unescape_name)] = $l[0:64]
  else .[$line[66:]] = $line[0:64]
  end)
| . as $hash
| ($writes | records)[]
| split("\t") as $f
| ($f[1] // "") as $src
| if ($hash | has($src) | not)
  then "hashjoin: no sha256 entry for source path: \($src)\n" | halt_error(1)
  else {path: ($f[2] // ""), source: ($f[4] // ""), sha256: $hash[$src], class: ($f[3] // "")}
       | tojson
  end
