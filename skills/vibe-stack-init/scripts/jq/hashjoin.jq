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
# create an empty final record. -r because the filter emits pre-formatted JSON
# lines; jq adds its own line terminator per output. Regexes are string-form:
# some jq builds (the Windows winget package) reject /literal/ regex syntax.

def records: split("\n") | if .[-1] == "" then .[:-1] else . end;

# Left-to-right decode of the GNU sha256sum escaped-filename form: \\ -> \ and
# \n -> newline; any other backslash sequence is kept literal rather than decoded
# — no supported sha256 tool emits one (GNU escapes only \\ and \n; shasum and the
# openssl fallback emit no escaping), so this branch is defensive only: if a
# foreign producer ever emits one, the join misses and aborts instead of silently
# dropping the backslash.
def unescape_name:
  def u:
    if . == "" then ""
    elif startswith("\\\\") then "\\" + (.[2:] | u)
    elif startswith("\\n") then "\n" + (.[2:] | u)
    elif startswith("\\") then .[0:2] + (.[2:] | u)
    else .[0:1] + (.[1:] | u)
    end;
  u;

# JSON-string escape matching the awk emit: backslash first, then quote.
def esc: gsub("\\\\"; "\\\\") | gsub("\""; "\\\"");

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
  else "{\"path\":\"\(($f[2] // "") | esc)\",\"source\":\"\(($f[4] // "") | esc)\",\"sha256\":\"\($hash[$src])\",\"class\":\"\($f[3] // "")\"}"
  end
