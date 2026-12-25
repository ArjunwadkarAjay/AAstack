# expand.awk — graph expansion of a lexical ranking.
# -v LEX=file (file<TAB>score, best first) -v M=seeds -v ALPHA=weight; stdin: expand.jq adjacency.
# score(f) = lex(f)/max + ALPHA * max over the top-M lexical files t adjacent to f of lex(t)/max.
BEGIN {
  n = 0
  while ((getline line < LEX) > 0) {
    split(line, p, "\t"); n++; S[p[1]] = p[2] + 0
    if (n == 1) MAX = p[2] + 0
    if (n <= M) SEED[p[1]] = 1
  }
  close(LEX); FS = "\t"
}
($1 in SEED) { g = (MAX > 0) ? S[$1] / MAX : 0; if (g > G[$2]) G[$2] = g }
END {
  for (f in S) C[f] = ((MAX > 0) ? S[f] / MAX : 0) + ALPHA * G[f]
  for (f in G) if (!(f in C)) C[f] = ALPHA * G[f]
  for (f in C) printf "%s\t%.6f\n", f, C[f]
}
