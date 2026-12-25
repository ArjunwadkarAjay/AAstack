# query-terms.awk — search terms of an issue text: identifiers of 3+ characters, lowercased, plus the
# parts of snake_case and camelCase identifiers, minus English and issue-tracker stop words.
BEGIN {
  n = split("the and for are but not you all any can had her was one our out day get has him his how man new now old see two way who did its let put say she too use that with have this will your from they know want been good much some time very when come here just like long make many over such take than them well were what which their there would about could other into more only also then these those should where after before being because does done each might must same still through while upon using used issue error bug fix code file line expected actual following example would below above thanks please however without https http www com github org", W, " ")
  for (i = 1; i <= n; i++) STOP[W[i]] = 1
}
{ text = text " " $0 }
function add(t) { t = tolower(t); if (length(t) < 3 || (t in STOP) || t ~ /^[0-9]+$/) return; OUT[t] = 1 }
function camel(s,   out, i, ch, prev) {
  out = ""; prev = ""
  for (i = 1; i <= length(s); i++) { ch = substr(s, i, 1); if (ch ~ /[A-Z]/ && prev ~ /[a-z0-9]/) out = out " "; out = out ch; prev = ch }
  return out
}
END {
  n = split(text, toks, /[^A-Za-z0-9_]+/)
  for (i = 1; i <= n; i++) {
    t = toks[i]; if (t == "") continue
    add(t)
    if (index(t, "_")) { m = split(t, sp, "_"); for (j = 1; j <= m; j++) add(sp[j]) }
    c = camel(t); if (c != t) { m = split(c, cp, " "); for (j = 1; j <= m; j++) add(cp[j]) }
  }
  for (t in OUT) print t
}
