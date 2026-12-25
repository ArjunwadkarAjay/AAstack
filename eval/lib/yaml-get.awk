# yaml-get.awk — read one scalar from a simple YAML file (enough for ast-grep rule files).
# -v KEY=name [-v PARENT=mapping]: top-level KEY, or KEY inside the top-level block mapping PARENT
# (also a one-line flow mapping PARENT: {KEY: value}). Handles quotes and | / > block scalars.
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function unq(s) {
  s = trim(s)
  if (s ~ /^".*"$/) { s = substr(s, 2, length(s) - 2); gsub(/\\"/, "\"", s); return s }
  if (s ~ /^'.*'$/) { s = substr(s, 2, length(s) - 2); gsub(/''/, "'", s); return s }
  sub(/[ \t]+#.*$/, "", s)
  return s
}
function indent(s) { match(s, /^ */); return RLENGTH }
BEGIN { inpar = (PARENT == ""); done = 0; block = 0 }
done { next }
block {
  if ($0 ~ /^[ \t]*$/) { val = val (style == "|" ? "\n" : " "); next }
  if (indent($0) > kind) { line = $0; sub(/^ +/, "", line); val = (val == "" ? line : val (style == "|" ? "\n" : " ") line); next }
  print trim(val); done = 1; next
}
{
  if (PARENT != "" && $0 ~ ("^" PARENT ":")) {
    rest = $0; sub("^" PARENT ":[ \t]*", "", rest)
    if (rest ~ /^\{/) {
      if (match(rest, KEY ":[ \t]*(\"[^\"]*\"|'[^']*'|[^,}]*)")) {
        v = substr(rest, RSTART, RLENGTH); sub("^" KEY ":[ \t]*", "", v); print unq(v); done = 1
      }
      next
    }
    inpar = 1; pind = -1; next
  }
  if (PARENT != "" && inpar && $0 ~ /^[^ \t#]/) { inpar = 0 }
  if (!inpar) next
  if (PARENT != "") { if ($0 ~ /^[ \t]*$/ || $0 ~ /^[ \t]*#/) next; if (pind < 0) pind = indent($0); if (indent($0) != pind) next }
  else if ($0 ~ /^[ \t]/) next
  line = $0; sub(/^ +/, "", line)
  if (index(line, KEY ":") == 1) {
    v = substr(line, length(KEY) + 2)
    vt = trim(v)
    if (vt ~ /^[|>][-+]?$/) { block = 1; style = substr(vt, 1, 1); kind = indent($0); val = ""; next }
    print unq(v); done = 1
  }
}
END { if (block && !done) print trim(val) }
