# stats.awk — statistics helpers for the eval harness (POSIX awk: mawk, BWK awk, gawk).
# Load with: awk -f stats.awk -f your-program.awk
#
#   wilson_lo(x, n), wilson_hi(x, n)   95% Wilson score interval of a proportion x/n
#   mcnemar_p(b, c)                    exact two-sided McNemar test (binomial on discordant pairs)
#   rng_seed(s), rnd()                 Park–Miller minimal standard LCG; exact in doubles, so the
#                                      same seed gives the same numbers on every awk and platform
#   boot_ci(v, n, B)                   percentile bootstrap 95% CI of the mean of v[1..n];
#                                      sets BOOT_LO and BOOT_HI
#   mean(v, n), qsort(A, lo, hi)

function wilson_lo(x, n,   z, p, d, c, h) {
  if (n <= 0) return 0
  z = 1.959963984540054; p = x / n; d = 1 + z * z / n; c = p + z * z / (2 * n)
  h = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n))
  return (c - h) / d
}
function wilson_hi(x, n,   z, p, d, c, h) {
  if (n <= 0) return 0
  z = 1.959963984540054; p = x / n; d = 1 + z * z / n; c = p + z * z / (2 * n)
  h = z * sqrt(p * (1 - p) / n + z * z / (4 * n * n))
  return (c + h) / d
}

# P = min(1, 2 * sum_{i<=min(b,c)} C(n,i) / 2^n), n = b + c, summed in log space (no overflow).
function mcnemar_p(b, c,   n, k, i, lp, s) {
  n = b + c
  if (n == 0) return 1
  k = (b < c) ? b : c
  lp = n * log(0.5); s = exp(lp)
  for (i = 0; i < k; i++) { lp += log(n - i) - log(i + 1); s += exp(lp) }
  s *= 2
  return (s > 1) ? 1 : s
}

function rng_seed(s) { RNG = int(s) % 2147483647; if (RNG <= 0) RNG += 2147483646; if (RNG <= 0) RNG = 1 }
function rnd() { RNG = (RNG * 16807) % 2147483647; return RNG / 2147483647 }

function mean(v, n,   i, s) { if (n <= 0) return 0; s = 0; for (i = 1; i <= n; i++) s += v[i]; return s / n }

# In-place ascending sort of A[lo..hi]: iterative heapsort, so no recursion (mawk's eval stack is
# small and a recursive quicksort on many equal values goes n levels deep).
function qswap(A, i, j,   t) { t = A[i]; A[i] = A[j]; A[j] = t }
function qsift(A, lo, root, end,   child) {
  while ((child = 2 * (root - lo) + 1 + lo) <= end) {
    if (child + 1 <= end && A[child] < A[child + 1]) child++
    if (A[root] < A[child]) { qswap(A, root, child); root = child } else return
  }
}
function qsort(A, lo, hi,   start, end) {
  if (lo >= hi) return
  for (start = lo + int((hi - lo - 1) / 2); start >= lo; start--) qsift(A, lo, start, hi)
  for (end = hi; end > lo; end--) { qswap(A, lo, end); qsift(A, lo, lo, end - 1) }
}

function boot_ci(v, n, B,   b, i, s, M, lo, hi) {
  if (n <= 0) { BOOT_LO = 0; BOOT_HI = 0; return }
  if (n == 1) { BOOT_LO = v[1]; BOOT_HI = v[1]; return }
  for (b = 1; b <= B; b++) {
    s = 0
    for (i = 1; i <= n; i++) s += v[int(rnd() * n) + 1]
    M[b] = s / n
  }
  qsort(M, 1, B)
  lo = int(0.025 * B) + 1; hi = int(0.975 * B); if (hi < lo) hi = lo
  BOOT_LO = M[lo]; BOOT_HI = M[hi]
}
