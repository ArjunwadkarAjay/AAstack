# ears-check.awk: check the requirement rows of the EARS files (docs-check stage).
#
#   awk -v FS="$US" -v OFS="$US" -f ears-check.awk ears.tsv
#
# Input fields (docs_ears_rows): file, line, id, pattern, requirement, rationale, source,
# verified by, status, domain code of the file, domain name.
# Output: severity, file, line, rule, message (one diagnostic per line).
#
# Rules: ears-id (format), ears-id-code (prefix is the file's domain code), ears-id-dup,
# ears-pattern, ears-text, ears-shall (exactly one "shall"), ears-shape (text matches the
# pattern's template), ears-then, ears-weak (vague words), ears-source, ears-status.
# Rows whose requirement still says TODO are skipped (docs-check reports placeholders per file).
# The shape test works on the lower-cased text; see references/ears.md for the regexes.

function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function clean(s) { gsub(/[`*]/, "", s); return trim(s) }
function E(rule, msg) { print "error", file, line, rule, msg }
function W(rule, msg) { print "warning", file, line, rule, msg }

function canon_pattern(p) {
  p = tolower(clean(p)); gsub(/[ \t_]+/, " ", p); sub(/behavior/, "behaviour", p)
  if (p == "ubiquitous") return "Ubiquitous"
  if (p == "event-driven" || p == "event driven" || p == "event") return "Event-driven"
  if (p == "state-driven" || p == "state driven" || p == "state") return "State-driven"
  if (p == "unwanted behaviour" || p == "unwanted-behaviour" || p == "unwanted") return "Unwanted behaviour"
  if (p == "optional feature" || p == "optional-feature" || p == "optional") return "Optional feature"
  if (p == "complex") return "Complex"
  return ""
}
function tmpl(p) {
  if (p == "Ubiquitous") return "The <system> shall <response>"
  if (p == "Event-driven") return "When <trigger>, the <system> shall <response>"
  if (p == "State-driven") return "While <state>, the <system> shall <response>"
  if (p == "Unwanted behaviour") return "If <condition>, then the <system> shall <response>"
  if (p == "Optional feature") return "Where <feature is included>, the <system> shall <response>"
  return "While <state>, when <trigger>, the <system> shall <response>"
}
# Distinct EARS keywords that open a clause (at the start or after ", ") before the first "shall".
function kwcount(t,   s, n, k, seen, i) {
  i = index(t, " shall "); if (i > 0) t = substr(t, 1, i)
  split("", seen); n = 0; s = ", " t
  while (match(s, /[,;] (while|when|where|if) /)) {
    k = substr(s, RSTART + 2, RLENGTH - 3)
    if (!(k in seen)) { seen[k] = 1; n++ }
    s = substr(s, RSTART + RLENGTH - 1)
  }
  return n
}
function detect(t) {
  if (kwcount(t) >= 2) return "Complex"
  if (t ~ /^when /) return "Event-driven"
  if (t ~ /^while /) return "State-driven"
  if (t ~ /^if /) return "Unwanted behaviour"
  if (t ~ /^where /) return "Optional feature"
  if (t ~ /^the /) return "Ubiquitous"
  return ""
}
function fits(p, t) {
  if (p == "Ubiquitous") return t ~ /^the [^ ].* shall [^ ]/
  if (p == "Event-driven") return t ~ /^when [^ ].*, .*shall [^ ]/
  if (p == "State-driven") return t ~ /^while [^ ].*, .*shall [^ ]/
  if (p == "Unwanted behaviour") return t ~ /^if [^ ].*, .*shall [^ ]/
  if (p == "Optional feature") return t ~ /^where [^ ].*, .*shall [^ ]/
  return t ~ /^(while|when|where|if) [^ ].*, .*shall [^ ]/ && kwcount(t) >= 2
}
function count_shall(t,   s, n, i) {
  n = 0; s = " " t " "; gsub(/[^a-z]/, " ", s)
  while ((i = index(s, " shall ")) > 0) { n++; s = substr(s, i + 6) }
  return n
}
function weak(t,   s, n, w, i, found) {
  s = " " t " "; gsub(/[^a-z\/-]/, " ", s); gsub(/ +/, " ", s)
  n = split("should|may|might|could|etc|and/or|as appropriate|if possible|as needed|user-friendly|user friendly|easy|easily|quick|quickly|fast|efficient|efficiently|robust|flexible|adequate|sufficient|normally|usually|typically|seamless|seamlessly|intuitive", w, "|")
  found = ""
  for (i = 1; i <= n; i++) if (index(s, " " w[i] " ") > 0) found = found (found == "" ? "" : ", ") "\"" w[i] "\""
  return found
}

{
  file = $1; line = $2; id = clean($3); pat = clean($4); req = $5; src = $7
  st = tolower(clean($9)); code = $10
  if (id == "") { E("ears-id", "requirement row has no ID"); next }
  if (id !~ /^[A-Z][A-Z0-9]*-[0-9][0-9][0-9][0-9]*$/)
    E("ears-id", id ": an id is the domain code, a dash and three or more digits (" (code != "" ? code : "CODE") "-001)")
  else if (code != "" && substr(id, 1, length(code) + 1) != code "-")
    E("ears-id-code", id ": this file belongs to the domain with code " code "; number it " code "-NNN")
  if (id in seen) E("ears-id-dup", id " is also defined at " seen[id])
  else seen[id] = file ":" line
  if (req ~ /TODO/) next
  withdrawn = (st ~ /^(withdrawn|deprecated|rejected)$/)
  cp = canon_pattern(pat)
  if (pat == "") E("ears-pattern", id ": no Pattern (Ubiquitous, Event-driven, State-driven, Unwanted behaviour, Optional feature or Complex)")
  else if (cp == "") E("ears-pattern", id ": unknown Pattern \"" pat "\" (use Ubiquitous, Event-driven, State-driven, Unwanted behaviour, Optional feature or Complex)")
  t = tolower(clean(req)); gsub(/[ \t]+/, " ", t)
  if (t == "") { E("ears-text", id ": the requirement is empty"); next }
  if (st == "") W("ears-status", id ": no Status (Draft, Proposed, Approved, Implemented, Verified, Deprecated or Withdrawn)")
  else if (st !~ /^(draft|proposed|approved|implemented|verified|deprecated|withdrawn|rejected)$/)
    W("ears-status", id ": unknown Status \"" clean($9) "\" (Draft, Proposed, Approved, Implemented, Verified, Deprecated or Withdrawn)")
  if (withdrawn) next
  n = count_shall(t)
  if (n == 0) E("ears-shall", id ": no \"shall\"; state the response as \"the <system> shall <response>\"")
  else if (n > 1) E("ears-shall", id ": " n " times \"shall\" in one row; write one requirement per row")
  if (cp != "" && n >= 1) {
    d = detect(t)
    if (d != "" && d != cp) E("ears-shape", id ": Pattern is " cp " but the text reads as " d " (\"" tmpl(d) "\")")
    else if (!fits(cp, t)) E("ears-shape", id ": " cp " requirements read \"" tmpl(cp) "\"")
    else if ((cp == "Unwanted behaviour" || (cp == "Complex" && t ~ /(^|[,;] )if /)) && t !~ /, then /)
      W("ears-then", id ": write \"If <condition>, then the <system> shall ...\" (EARS puts \"then\" after the condition)")
  }
  wk = weak(t)
  if (wk != "") W("ears-weak", id ": vague or optional wording " wk "; state what is observable and testable")
  if (src !~ /UC-[A-Z][A-Z0-9]*-[0-9]/) W("ears-source", id ": Source cites no use case step (for example UC-" (code != "" ? code : "CODE") "-01 step 2)")
}
