# compare.awk — A/B report for compare.sh. Needs stats.awk loaded first.
# Input (tab separated): id repo condition seed resolved(1|0|NA) cost_usd wall_seconds num_turns
#                        output_tokens input_tokens tool_calls empty_patch(1|0|NA)
# Variables: A, B (condition names), BOOT (resamples), RSEED (bootstrap seed), RUN, JSON (output path)
BEGIN {
  FS = "\t"
  nm = split("cost_usd wall_seconds num_turns output_tokens input_tokens tool_calls", MET, " ")
  for (k = 1; k <= nm; k++) MCOL[k] = 5 + k
  if (BOOT == "") BOOT = 2000
  rng_seed(RSEED == "" ? 12345 : RSEED)
}
{
  id = $1; repo = $2; c = $3; s = $4
  if (!(c in SEENC)) { SEENC[c] = 1; NC++; CL[NC] = c }
  if (!(s in SEENS)) { SEENS[s] = 1; NS++; SL[NS] = s + 0 }
  key = c SUBSEP s SUBSEP id
  if (!(key in ROW)) { ROW[key] = 1 }
  RES[key] = $5; REPO[id] = repo
  for (k = 1; k <= nm; k++) VAL[k, key] = $(MCOL[k])
  EMPTY[key] = $12
  if (!((s SUBSEP id) in SID)) { SID[s SUBSEP id] = 1; NP++; PS[NP] = s; PI[NP] = id }
}
function pct(x) { return sprintf("%.1f%%", 100 * x) }
function fmt(k, x) {
  if (MET[k] == "cost_usd") return sprintf("%.3f", x)
  if (MET[k] == "num_turns" || MET[k] == "tool_calls") return sprintf("%.1f", x)
  return sprintf("%.0f", x)
}
function sfmt(k, x) { return (x >= 0 ? "+" : "") fmt(k, x) }
END {
  # sort seeds numerically
  for (i = 1; i <= NS; i++) SS[i] = SL[i]
  qsort(SS, 1, NS)
  # condition order: A, B, then the rest as seen
  NO = 0
  if (A in SEENC) ORD[++NO] = A
  if (B in SEENC && B != A) ORD[++NO] = B
  for (i = 1; i <= NC; i++) if (CL[i] != A && CL[i] != B) ORD[++NO] = CL[i]

  printf "# AAstack evaluation report: %s\n\n", RUN
  printf "A = `%s`, B = `%s`. Seeds: %d. Bootstrap: %d resamples, seed %s.\n\n", A, B, NS, BOOT, (RSEED == "" ? 12345 : RSEED)

  printf "## Resolve rate\n\n| Condition | Attempts scored | Resolved | Rate | 95%% CI (Wilson) | Empty patches |\n|---|---:|---:|---:|---|---:|\n"
  for (o = 1; o <= NO; o++) {
    c = ORD[o]; n = 0; x = 0; e = 0
    for (p = 1; p <= NP; p++) {
      key = c SUBSEP PS[p] SUBSEP PI[p]
      if (!(key in ROW)) continue
      if (EMPTY[key] == "1") e++
      if (RES[key] == "1") { n++; x++ } else if (RES[key] == "0") n++
    }
    RN[c] = n; RX[c] = x
    if (n > 0) printf "| %s | %d | %d | %s | %s – %s | %d |\n", c, n, x, pct(x / n), pct(wilson_lo(x, n)), pct(wilson_hi(x, n)), e
    else printf "| %s | 0 | – | – | – | %d |\n", c, e
  }

  printf "\n## Paired comparison: %s (B) vs %s (A)\n\n", B, A
  printf "b = only A resolved, c = only B resolved. p: exact two-sided McNemar test on the discordant pairs.\n\n"
  printf "| Seed | Pairs | Both | Only A (b) | Only B (c) | Neither | Rate A | Rate B | Δ (B−A) | McNemar p |\n|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|\n"
  TB = 0; TC = 0; TBOTH = 0; TNEI = 0; TPAIRS = 0
  for (si = 1; si <= NS; si++) {
    s = SS[si]; both = 0; bb = 0; cc = 0; nei = 0; pairs = 0
    for (p = 1; p <= NP; p++) {
      if (PS[p] != s) continue
      ka = A SUBSEP s SUBSEP PI[p]; kb = B SUBSEP s SUBSEP PI[p]
      if (!(ka in ROW) || !(kb in ROW)) continue
      ra = RES[ka]; rb = RES[kb]
      if ((ra != "0" && ra != "1") || (rb != "0" && rb != "1")) continue
      pairs++
      if (ra == "1" && rb == "1") both++
      else if (ra == "1") bb++
      else if (rb == "1") cc++
      else nei++
      r = REPO[PI[p]]
      if (!(r in RP)) { RP[r] = 0; NREPO++; RLIST[NREPO] = r }
      RP[r]++; if (ra == "1") RA[r]++; if (rb == "1") RB[r]++
    }
    if (pairs == 0) continue
    printf "| %s | %d | %d | %d | %d | %d | %s | %s | %+.1f pp | %.4f |\n", s, pairs, both, bb, cc, nei, \
      pct((both + bb) / pairs), pct((both + cc) / pairs), 100 * (cc - bb) / pairs, mcnemar_p(bb, cc)
    TB += bb; TC += cc; TBOTH += both; TNEI += nei; TPAIRS += pairs
    SEED_B[s] = bb; SEED_C[s] = cc; SEED_N[s] = pairs
  }
  if (NS > 1 && TPAIRS > 0)
    printf "| pooled* | %d | %d | %d | %d | %d | %s | %s | %+.1f pp | %.4f |\n", TPAIRS, TBOTH, TB, TC, TNEI, \
      pct((TBOTH + TB) / TPAIRS), pct((TBOTH + TC) / TPAIRS), 100 * (TC - TB) / TPAIRS, mcnemar_p(TB, TC)
  if (TPAIRS == 0) printf "| – | 0 | | | | | | | | |\n\nNo instance has a scored result in both conditions yet (run evaluate.sh).\n"
  if (NS > 1) printf "\n\\* pooled treats (instance, seed) pairs as independent, which overstates confidence; read the per-seed rows.\n"

  printf "\n## Cost, time and effort per attempt\n\nMean with a 95%% percentile-bootstrap CI. Δ is the paired mean difference B−A over attempts present in both.\n\n"
  printf "| Metric | %s (A) | %s (B) | Δ paired (B−A) |\n|---|---|---|---|\n", A, B
  for (k = 1; k <= nm; k++) {
    line = "| " MET[k]
    for (w = 1; w <= 2; w++) {
      c = (w == 1) ? A : B; n = 0
      split("", V)
      for (p = 1; p <= NP; p++) {
        key = c SUBSEP PS[p] SUBSEP PI[p]
        if ((key in ROW) && VAL[k, key] != "NA" && VAL[k, key] != "") V[++n] = VAL[k, key] + 0
      }
      if (n == 0) { line = line " | –"; continue }
      m = mean(V, n); boot_ci(V, n, BOOT)
      line = line sprintf(" | %s [%s, %s] (n=%d)", fmt(k, m), fmt(k, BOOT_LO), fmt(k, BOOT_HI), n)
      MEANS[k, w] = m
    }
    n = 0; split("", V)
    for (p = 1; p <= NP; p++) {
      ka = A SUBSEP PS[p] SUBSEP PI[p]; kb = B SUBSEP PS[p] SUBSEP PI[p]
      if (!(ka in ROW) || !(kb in ROW)) continue
      va = VAL[k, ka]; vb = VAL[k, kb]
      if (va == "NA" || vb == "NA" || va == "" || vb == "") continue
      V[++n] = (vb + 0) - (va + 0)
    }
    if (n == 0) line = line " | –"
    else { m = mean(V, n); boot_ci(V, n, BOOT); line = line sprintf(" | %s [%s, %s] (n=%d)", sfmt(k, m), sfmt(k, BOOT_LO), sfmt(k, BOOT_HI), n); DMEAN[k] = m; DLO[k] = BOOT_LO; DHI[k] = BOOT_HI; DN[k] = n }
    print line " |"
  }

  if (NREPO > 0) {
    printf "\n## Per repository (paired attempts)\n\n| Repository | Pairs | A resolved | B resolved | Δ |\n|---|---:|---:|---:|---:|\n"
    for (i = 1; i <= NREPO; i++) { r = RLIST[i]; printf "| %s | %d | %d | %d | %+d |\n", r, RP[r], RA[r] + 0, RB[r] + 0, (RB[r] + 0) - (RA[r] + 0) }
  }

  printf "\n## How to read this\n\n"
  printf "- A difference is worth reporting when the McNemar p is below your threshold (0.05 is common) and the Wilson intervals are not wide; with 50 pairs a difference usually has to be about 15 points or more to reach p < 0.05 (e.g. b = 10, c = 2 gives p = 0.039).\n"
  printf "- Δ cost/time CIs that exclude 0 mean B is reliably cheaper (negative) or dearer (positive) per attempt.\n"
  printf "- Empty patches count as unresolved. Check `metrics.hook_events` and `metrics.aastack_commands` in the result files to confirm that B actually used AAstack.\n"

  if (JSON != "") {
    printf "{\"run\":\"%s\",\"a\":\"%s\",\"b\":\"%s\",\"pairs\":%d,\"both\":%d,\"only_a\":%d,\"only_b\":%d,\"neither\":%d,\"mcnemar_p\":%.6f,", RUN, A, B, TPAIRS, TBOTH, TB, TC, TNEI, mcnemar_p(TB, TC) > JSON
    printf "\"rate\":{" > JSON
    for (o = 1; o <= NO; o++) { c = ORD[o]; printf "%s\"%s\":{\"n\":%d,\"resolved\":%d,\"rate\":%.6f,\"wilson_lo\":%.6f,\"wilson_hi\":%.6f}", (o > 1 ? "," : ""), c, RN[c], RX[c], (RN[c] ? RX[c] / RN[c] : 0), wilson_lo(RX[c], RN[c]), wilson_hi(RX[c], RN[c]) > JSON }
    printf "},\"paired_delta\":{" > JSON
    first = 1
    for (k = 1; k <= nm; k++) if (k in DN) { printf "%s\"%s\":{\"mean\":%.6f,\"ci_lo\":%.6f,\"ci_hi\":%.6f,\"n\":%d}", (first ? "" : ","), MET[k], DMEAN[k], DLO[k], DHI[k], DN[k] > JSON; first = 0 }
    printf "}}\n" > JSON
  }
}
