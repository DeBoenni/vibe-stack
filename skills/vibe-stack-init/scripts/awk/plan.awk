BEGIN { FS = "\t" }
$1 ~ /^entries\.[0-9]+\.source$/ { i = $1; sub(/\.source$/, "", i); src[i] = $2 }
$1 ~ /^entries\.[0-9]+\.target$/ { i = $1; sub(/\.target$/, "", i); tgt[i] = $2 }
$1 ~ /^entries\.[0-9]+\.mode$/   { i = $1; sub(/\.mode$/, "", i);   mod[i] = $2 }
$1 ~ /^entries\.[0-9]+\.class$/  { i = $1; sub(/\.class$/, "", i);  cls[i] = $2 }
END {
    for (i in src) print unescape(mod[i]) "\t" unescape(src[i]) "\t" unescape(tgt[i]) "\t" unescape(cls[i])
}
