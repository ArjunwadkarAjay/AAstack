# bm25-docs.awk — pass 1 of BM25 over files (run from the repo root on a list of files).
# -v QF=FILE with one query term per line. Emits "D<TAB>file<TAB>length" per file and
# "T<TAB>file<TAB>term<TAB>tf" for each query term the file contains. Path tokens count 3 times.
BEGIN { while ((getline t < QF) > 0) if (t != "") Q[t] = 1; close(QF) }
function addterm(t, w) { if (t in Q) TF[t] += w }
function tokens(s, w,   n, i, j, m, toks, sp, t) {
  n = split(s, toks, /[^A-Za-z0-9_]+/)
  for (i = 1; i <= n; i++) {
    t = toks[i]; if (t == "") continue
    dl += w; t = tolower(t); addterm(t, w)
    if (index(t, "_")) { m = split(t, sp, "_"); for (j = 1; j <= m; j++) if (sp[j] != "") addterm(sp[j], w) }
  }
}
function flush(   t) {
  if (cur == "") return
  print "D\t" cur "\t" dl
  for (t in TF) print "T\t" cur "\t" t "\t" TF[t]
}
FNR == 1 { flush(); cur = FILENAME; dl = 0; split("", TF); tokens(cur, 3) }
{ tokens($0, 1) }
END { flush() }
