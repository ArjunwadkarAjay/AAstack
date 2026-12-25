# patch-lines.awk — changed locations of a unified (git) diff, on the OLD side (the base commit).
# Output: "F<TAB>path" once per changed file that exists at the base, "A<TAB>path" for added files, and
#         "L<TAB>path<TAB>line" for every old line a hunk removes, plus the old line just before
#         each run of added lines (the insertion point), so pure additions map to their enclosing code.
# Hunk lengths from the @@ header are honoured, so content lines that look like headers are safe.
function flushadd() { if (pending && file != "") print "L\t" file "\t" (oline > 1 ? oline - 1 : 1); pending = 0 }
/^diff --git / && ob <= 0 && nb <= 0 { flushadd(); file = ""; old = ""; inh = 0; next }
!inh && /^--- / { old = substr($0, 5); sub(/^a\//, "", old); sub(/\t.*$/, "", old); if (old == "/dev/null") old = ""; next }
!inh && /^\+\+\+ / {
  new = substr($0, 5); sub(/^b\//, "", new); sub(/\t.*$/, "", new); if (new == "/dev/null") new = ""
  file = old
  if (old == "" && new != "" && !(new in SEEN)) { SEEN[new] = 1; print "A\t" new }
  if (file != "" && !(file in SEEN)) { SEEN[file] = 1; print "F\t" file }
  next
}
/^@@ / && ob <= 0 && nb <= 0 {
  flushadd()
  h = $0; sub(/^@@ -/, "", h); split(h, parts, " ")
  split(parts[1], o, ","); oline = o[1] + 0; ob = (2 in o) ? o[2] + 0 : 1
  nh = parts[2]; sub(/^\+/, "", nh); split(nh, nn, ","); nb = (2 in nn) ? nn[2] + 0 : 1
  if (oline == 0) oline = 1
  inh = 1; next
}
inh && /^\\/ { next }
inh && /^-/ { flushadd(); if (file != "") print "L\t" file "\t" oline; oline++; ob--; if (ob <= 0 && nb <= 0) inh = 0; next }
inh && /^\+/ { pending = 1; nb--; if (ob <= 0 && nb <= 0) { flushadd(); inh = 0 }; next }
inh && /^ / { flushadd(); oline++; ob--; nb--; if (ob <= 0 && nb <= 0) inh = 0; next }
inh && /^$/ { flushadd(); oline++; ob--; nb--; if (ob <= 0 && nb <= 0) inh = 0; next }
END { flushadd() }
