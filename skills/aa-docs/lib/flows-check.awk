# flows-check.awk: check the Cockburn use cases in app-flows/<domain>.md (docs-check stage).
#
#   awk -v FS="$US" -v OFS="$US" -v inv=INVENTORY -f flows-check.awk domains.tsv FLOWS_FILE...
#
# A use case starts at a level-2 heading "## UC-<CODE>-NN: <goal>" and ends at the next level-1
# or level-2 heading. Fields are bold labels (**Scope:** ...), plain labels at the start of a
# line (Scope: ...) or level-3 headings (### Main success scenario). Main steps are numbered
# items ("1. ..."); extensions are labelled "2a. ...", "2a1. ...", "*a. ...".
# Output: severity, file, line, rule, message. INVENTORY gets "U id file line" for each use case
# and "S id label" for each step and extension label (used to check "UC-CART-01 step 2a").
# Rules: uc-id-code, uc-id-dup, uc-field, uc-level, uc-steps, uc-ext-step, uc-none.

function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function E(l, rule, msg) { print "error", file, l, rule, msg }
function W(l, rule, msg) { print "warning", file, l, rule, msg }
function canon(l) {
  l = tolower(l); gsub(/[*_`]/, "", l); gsub(/&/, "and", l); gsub(/[ \t]+/, " ", l)
  l = trim(l); sub(/[ \t]*:$/, "", l)
  if (l ~ /^(goal in context|goal|context of use)$/) return "goal"
  if (l == "scope") return "scope"
  if (l == "level") return "level"
  if (l ~ /^primary actors?$/) return "actor"
  if (l ~ /^stakeholders( and interests)?$/) return "stakeholders"
  if (l ~ /^pre-?conditions?$/) return "pre"
  if (l ~ /^(minimal|minimum) guarantees?$/) return "minimal"
  if (l ~ /^(success guarantees?|post-?conditions?|success end conditions?)$/) return "success"
  if (l ~ /^triggers?$/) return "trigger"
  if (l ~ /^(main success scenario|main scenario|basic flow|main flow)$/) return "main"
  if (l ~ /^extensions?$/) return "ext"
  if (l ~ /^(technology and data variations( list)?|variations)$/) return "variations"
  if (l ~ /^frequency( of occurrence)?$/) return "frequency"
  if (l ~ /^open issues?$/) return "issues"
  if (l ~ /^related information$/) return "related"
  return ""
}
function fname(k) {
  if (k == "goal") return "Goal in context"; if (k == "scope") return "Scope"; if (k == "level") return "Level"
  if (k == "actor") return "Primary actor"; if (k == "stakeholders") return "Stakeholders & interests"
  if (k == "pre") return "Preconditions"; if (k == "minimal") return "Minimal guarantees"
  if (k == "success") return "Success guarantees"; if (k == "trigger") return "Trigger"
  if (k == "main") return "Main success scenario"; if (k == "ext") return "Extensions"
  if (k == "variations") return "Technology & data variations"; if (k == "frequency") return "Frequency"
  if (k == "issues") return "Open issues"
  return k
}
function checklevel(v, l) {
  v = tolower(v); gsub(/[*_`]/, "", v); sub(/^[ \t]*:?[ \t]*/, "", v); sub(/[ \t]+·.*$/, "", v); v = trim(v)
  if (v == "") return
  if (v !~ /^(summary|user[- ]goal|sub-?function|kite|cloud|sea[- ]level|fish|clam)/)
    W(l, "uc-level", cur ": Level \"" v "\" is not one of Summary, User goal or Subfunction")
}
function startuc(id, l) {
  cur = id; curline = l; nsteps = 0; next_ = 0; section = ""
  split("", have); split("", steps)
  if (code != "" && substr(id, 1, length(code) + 4) != "UC-" code "-")
    E(l, "uc-id-code", id ": this file belongs to the domain with code " code "; number it UC-" code "-NN")
  if (id in ucseen) E(l, "uc-id-dup", id " is also defined at " ucseen[id])
  else ucseen[id] = file ":" l
  print "U", id, file, l > inv
  nuc++
}
function enduc(   i, k, n, base) {
  if (cur == "") return
  n = split("goal scope level actor stakeholders pre minimal success trigger main ext", K, " ")
  for (i = 1; i <= n; i++) if (!(K[i] in have)) E(curline, "uc-field", cur ": no " fname(K[i]) " (Cockburn fully dressed)")
  n = split("variations frequency issues", K, " ")
  for (i = 1; i <= n; i++) if (!(K[i] in have)) W(curline, "uc-field", cur ": no " fname(K[i]))
  if (("main" in have) && nsteps == 0) E(curline, "uc-steps", cur ": the main success scenario has no numbered steps")
  if (nsteps > 9) W(curline, "uc-steps", cur ": " nsteps " steps in the main success scenario; Cockburn suggests 3 to 9")
  for (i = 1; i <= next_; i++) {
    if (extlab[i] !~ /^[0-9]+[a-z]+$/) continue
    base = extlab[i]; sub(/[^0-9].*$/, "", base)
    if (!(base in steps))
      E(extline[i], "uc-ext-step", cur ": extension " extlab[i] " refers to step " base ", which the main success scenario does not have")
  }
  cur = ""
}
function endfile() {
  enduc()
  if (file != "" && nuc == 0) W(1, "uc-none", "no use cases yet; add one as \"## UC-" (code != "" ? code : "CODE") "-01: <goal>\"")
}

BEGIN { if (inv == "") inv = "/dev/null" }
FILENAME == ARGV[1] { if (!($6 in codeOf)) codeOf[$6] = $3; next }
FNR == 1 { endfile(); file = FILENAME; code = (file in codeOf) ? codeOf[file] : ""; nuc = 0; incode = 0; cur = "" }
{
  line = $0
  if (line ~ /^[ \t]*(```|~~~)/) { incode = !incode; next }
  if (incode) next
  if (line ~ /^##[ \t]/) {
    enduc()
    if (line ~ /^##[ \t]+UC-[A-Z][A-Z0-9]*-[0-9]+/) { match(line, /UC-[A-Z][A-Z0-9]*-[0-9]+/); startuc(substr(line, RSTART, RLENGTH), FNR) }
    next
  }
  if (line ~ /^#[ \t]/) { enduc(); next }
  if (cur == "") next
  if (line ~ /^###+[ \t]/) {
    lab = line; sub(/^#+[ \t]+/, "", lab); f = canon(lab)
    if (f != "") { have[f] = 1; section = f } else section = "other"
    next
  }
  s = line; found = 0
  while (match(s, /\*\*[^*]+\*\*/)) {
    lab = substr(s, RSTART + 2, RLENGTH - 4); s = substr(s, RSTART + RLENGTH); f = canon(lab)
    if (f != "") { have[f] = 1; section = f; found = 1; if (f == "level") { v = s; sub(/[ \t]*\*\*.*$/, "", v); checklevel(v, FNR) } }
  }
  if (!found && match(line, /^[ \t]*([-*+][ \t]+)?[A-Za-z][A-Za-z &\/-]*:/)) {
    lab = substr(line, RSTART, RLENGTH); rest = substr(line, RSTART + RLENGTH)
    sub(/^[ \t]*([-*+][ \t]+)?/, "", lab); f = canon(lab)
    if (f != "") { have[f] = 1; section = f; found = 1; if (f == "level") checklevel(rest, FNR) }
  }
  if (found) next
  if (section == "main" && line ~ /^ ? ? ?[0-9]+[.)][ \t]/) {
    n = line; sub(/^[ \t]*/, "", n); sub(/[.)].*$/, "", n)
    if (!(n in steps)) { steps[n] = 1; nsteps++; print "S", cur, n > inv }
    next
  }
  if (section == "ext" && match(line, /^[ \t]*([-*+][ \t]+)?([0-9]+|\*)[a-z]+[0-9]*[.):]/)) {
    lab = substr(line, RSTART, RLENGTH); sub(/^[ \t]*([-*+][ \t]+)?/, "", lab); sub(/[.):]$/, "", lab)
    next_++; extlab[next_] = lab; extline[next_] = FNR
    print "S", cur, lab > inv
  }
}
END { endfile() }
