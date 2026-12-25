# mdtable.awk: print the rows of GitHub-flavoured Markdown tables, chosen by their header.
#
#   awk -v need='id;requirement' -v cols='id;pattern|ears type;requirement' -v OFS="$US" \
#       -f mdtable.awk FILE...
#
# need   columns that must all be in a table's header for its rows to be printed
# cols   columns to print, in order. Each entry is a list of aliases separated by "|";
#        an alias ending in "*" matches any header that starts with it. Header text is
#        compared in lower case, without Markdown emphasis or backticks.
# Output per data row: FILENAME, line number, then one field per entry of cols (empty
# when the table has no such column). Cells are trimmed, "\|" becomes "|", tabs become
# spaces. Tables in fenced code blocks and in the generated region between
# <!-- aa:trace:start --> and <!-- aa:trace:end --> are ignored.
# A table row starts with "|"; the header is the row right above the delimiter row.
# POSIX awk only (no gawk extensions, no regex intervals).

function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function norm(s) { s = tolower(s); gsub(/[*_`]/, "", s); gsub(/[ \t]+/, " ", s); return trim(s) }
function cells(line, arr,    s, n, i) {
  s = line
  gsub(/\\\|/, "\001", s)
  s = trim(s)
  sub(/^\|/, "", s)
  sub(/\|$/, "", s)
  n = split(s, arr, "|")
  for (i = 1; i <= n; i++) {
    arr[i] = trim(arr[i])
    gsub(/\001/, "|", arr[i])
    gsub(/\t/, " ", arr[i])
  }
  return n
}
function is_delim(line) { return line ~ /^[ \t]*\|[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/ }
function alias_match(spec, h,    n, a, i, al) {
  n = split(spec, a, "|")
  for (i = 1; i <= n; i++) {
    al = a[i]
    if (al ~ /\*$/) {
      al = substr(al, 1, length(al) - 1)
      if (index(h, al) == 1) return 1
    } else if (h == al) return 1
  }
  return 0
}
BEGIN {
  if (OFS == " ") OFS = "\t"
  ncols = split(cols, C, ";")
  nneed = split(need, N, ";")
}
FNR == 1 { incode = 0; intrace = 0; mode = 0; prev = "" }
{
  line = $0
  if (line ~ /^[ \t]*(```|~~~)/) { incode = !incode; mode = 0; prev = ""; next }
  if (incode) next
  if (line ~ /<!--[ \t]*aa:trace:start/) { intrace = 1; mode = 0; next }
  if (line ~ /<!--[ \t]*aa:trace:end/) { intrace = 0; next }
  if (intrace) next
  if (mode != 0) {
    if (line ~ /^[ \t]*\|/) {
      if (mode == 1) {
        n = cells(line, R)
        out = FILENAME OFS FNR
        for (c = 1; c <= ncols; c++) out = out OFS ((idx[c] > 0 && idx[c] <= n) ? R[idx[c]] : "")
        print out
      }
      next
    }
    mode = 0
  }
  if (is_delim(line) && prev ~ /^[ \t]*\|/) {
    n = cells(prev, H)
    for (j = 1; j <= n; j++) H[j] = norm(H[j])
    ok = 1
    for (k = 1; k <= nneed; k++) {
      f = 0
      for (j = 1; j <= n; j++) if (alias_match(N[k], H[j])) { f = 1; break }
      if (!f) ok = 0
    }
    for (c = 1; c <= ncols; c++) {
      idx[c] = 0
      for (j = 1; j <= n; j++) if (alias_match(C[c], H[j])) { idx[c] = j; break }
    }
    mode = ok ? 1 : 2
    prev = ""
    next
  }
  prev = line
}
