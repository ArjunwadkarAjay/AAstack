# refs.awk: check requirement and use-case ids mentioned in the docs (docs-check stage).
#
#   awk -v FS="$US" -v OFS="$US" -v codes='CART|CHK' -f refs.awk KNOWN PAGE...
#
# KNOWN has lines "R id" (requirement ids defined in EARS tables), "U id" (use cases defined in
# app-flows files) and "S id label" (their steps and extension labels).
# Every UC-<CODE>-NN in a page must be a defined use case; "UC-CART-01 step 2a" (also
# "ext 2a", UC-CART-01.2, UC-CART-01#2, UC-CART-01/2a) must name a step or extension of it. Every
# <CODE>-NNN with a known code must be a defined requirement. Fenced code and the generated
# trace region are skipped.
# Output: severity, file, line, rule (ref-unknown | ref-step), message.

FILENAME == ARGV[1] {
  if ($1 == "R") R[$2] = 1
  else if ($1 == "U") U[$2] = 1
  else if ($1 == "S") S[$2 SUBSEP $3] = 1
  next
}
FNR == 1 { incode = 0; intrace = 0 }
{
  l = $0
  if (l ~ /^[ \t]*(```|~~~)/) { incode = !incode; next }
  if (incode) next
  if (l ~ /<!--[ \t]*aa:trace:start/) { intrace = 1; next }
  if (l ~ /<!--[ \t]*aa:trace:end/) { intrace = 0; next }
  if (intrace) next
  s = l; base = 0
  while (match(s, /UC-[A-Z][A-Z0-9]*-[0-9]+/)) {
    st = base + RSTART; len = RLENGTH
    id = substr(l, st, len); rest = substr(l, st + len)
    pre = (st > 1) ? substr(l, st - 1, 1) : ""
    if (pre !~ /[A-Za-z0-9_-]/ && rest !~ /^[A-Za-z0-9_]/) {
      if (!(id in U)) print "error", FILENAME, FNR, "ref-unknown", id " is not a use case of any app-flows file"
      else if (match(rest, /^([ \t]+([Ss]tep|[Ee]xt|[Ee]xtension)[ \t]+|\.|#|\/)([0-9]+[a-z]*[0-9]*|\*[a-z]+[0-9]*)/)) {
        lab = substr(rest, RSTART, RLENGTH); sub(/^([ \t]+([Ss]tep|[Ee]xt|[Ee]xtension)[ \t]+|\.|#|\/)/, "", lab)
        if (!((id SUBSEP lab) in S)) print "error", FILENAME, FNR, "ref-step", id " has no step " lab
      }
    }
    base = st + len - 1; s = substr(l, base + 1)
  }
  if (codes == "") next
  s = l; base = 0; re = "(" codes ")-[0-9][0-9][0-9][0-9]*"
  while (match(s, re)) {
    st = base + RSTART; len = RLENGTH
    id = substr(l, st, len); post = substr(l, st + len, 1)
    pre = (st > 1) ? substr(l, st - 1, 1) : ""
    if (pre !~ /[A-Za-z0-9_-]/ && post !~ /[A-Za-z0-9_]/ && !(id in R))
      print "error", FILENAME, FNR, "ref-unknown", id " is not a requirement of any EARS file"
    base = st + len - 1; s = substr(l, base + 1)
  }
}
