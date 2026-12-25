# bm25-score.awk — pass 2: BM25 (k1 = 1.2, b = 0.75) from bm25-docs.awk output. Prints "file<TAB>score".
$1 == "D" { N++; DL[$2] = $3 + 0; tot += $3; next }
$1 == "T" { TFV[$2 SUBSEP $3] = $4 + 0; DF[$3]++; FT[$2] = FT[$2] " " $3; next }
END {
  avg = (N > 0) ? tot / N : 1; if (avg <= 0) avg = 1
  k1 = 1.2; b = 0.75
  for (f in FT) {
    s = 0; n = split(FT[f], ts, " ")
    for (i = 1; i <= n; i++) {
      t = ts[i]; if (t == "") continue
      tf = TFV[f SUBSEP t]; idf = log((N - DF[t] + 0.5) / (DF[t] + 0.5) + 1)
      s += idf * tf * (k1 + 1) / (tf + k1 * (1 - b + b * DL[f] / avg))
    }
    if (s > 0) printf "%s\t%.6f\n", f, s
  }
}
