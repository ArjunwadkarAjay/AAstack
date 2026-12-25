# cites.awk: find code citations and relative links in Markdown pages (docs-check stage).
#
#   awk -v OFS="$US" -f cites.awk PAGE...
#
# Code citations are code spans (single backticks) in one of these forms:
#   path/to/file.ext::Symbol      a symbol (Type.member for members; Ruby-style Type#member too)
#   path/to/file.ext:42           a line; path/to/file.ext:40-52 a line range
#   path/to/dir-or-file           a path with a "/" (checked when its first segment exists)
#   repo:path/to/file.ext::Symbol any of the above in another repository (docs-check --repo)
# The path must contain "/" or end in an extension. Spans with spaces, globs or placeholders
# (<...>, {...}, *, ?) are not citations. Links are [text](target) and [ref]: target with a
# relative target (no scheme, no leading "#").
# Skipped: fenced code blocks, the generated trace region, and table columns whose rows are
# checked elsewhere ("Verified by" in any table; Modules, EARS and App flows in the Domains table).
# Output: FILENAME, line, kind (sym | line | path | link), repo, path, extra (symbol or range).

function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function norm(s) { s = tolower(s); gsub(/[*_`]/, "", s); gsub(/[ \t]+/, " ", s); return trim(s) }
function is_delim(l) { return l ~ /^[ \t]*\|[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/ }
function header(l,   s, n, H, j, isdom) {
  split("", skip)
  s = l; gsub(/\\\|/, "\001", s); s = trim(s); sub(/^\|/, "", s); sub(/\|$/, "", s)
  n = split(s, H, "|"); isdom = 0
  for (j = 1; j <= n; j++) { H[j] = norm(H[j]); if (H[j] == "code") isdom++; if (H[j] == "domain") isdom++ }
  for (j = 1; j <= n; j++) {
    if (H[j] ~ /^verified/ || H[j] == "verification") skip[j] = 1
    if (isdom >= 2 && (H[j] ~ /^(main )?modules/ || H[j] ~ /^ears/ || H[j] ~ /^requirements/ || H[j] ~ /^app[ -]flows?/ || H[j] ~ /^use cases/)) skip[j] = 1
  }
}
function blank_cols(l,   s, n, C, j, out) {
  s = l; gsub(/\\\|/, "\001", s); s = trim(s); sub(/^\|/, "", s); sub(/\|$/, "", s)
  n = split(s, C, "|"); out = ""
  for (j = 1; j <= n; j++) out = out "|" ((j in skip) ? "" : C[j])
  return out "|"
}
function pathlike(p) { return p ~ /^[A-Za-z0-9_.\/@+~-]+$/ && (p ~ /\// || p ~ /\.[A-Za-z0-9]+$/) && p !~ /^\.+$/ }
function span(c,   repo, p, sym, r) {
  c = trim(c)
  if (c == "" || c ~ /[][ \t<>{}*?"'(),|=]/ || c ~ /:\/\//) return
  repo = ""
  if (match(c, /^[A-Za-z0-9_.-]+:/) && substr(c, RLENGTH + 1) ~ /\// && substr(c, RLENGTH + 1, 1) !~ /[0-9:]/) {
    repo = substr(c, 1, RLENGTH - 1); c = substr(c, RLENGTH + 1)
  }
  if (index(c, "::") > 0) {
    p = substr(c, 1, index(c, "::") - 1); sym = substr(c, index(c, "::") + 2)
    if (pathlike(p) && sym ~ /^[A-Za-z0-9_$.#?!~-]+$/) print FILENAME, FNR, "sym", repo, p, sym
    return
  }
  if (match(c, /:[0-9]+(-[0-9]+)?$/)) {
    p = substr(c, 1, RSTART - 1); r = substr(c, RSTART + 1)
    if (pathlike(p)) print FILENAME, FNR, "line", repo, p, r
    return
  }
  sub(/#.*$/, "", c)
  if (c ~ /\// && pathlike(c)) print FILENAME, FNR, "path", repo, c, ""
}
function link(t) {
  t = trim(t); sub(/[ \t].*$/, "", t); gsub(/^<|>$/, "", t)
  if (t == "" || t ~ /^#/ || t ~ /^[A-Za-z][A-Za-z0-9+.-]*:/) return
  sub(/[#?].*$/, "", t)
  if (t != "") print FILENAME, FNR, "link", "", t, ""
}

FNR == 1 { incode = 0; intrace = 0; intable = 0; prev = ""; split("", skip) }
{
  l = $0
  if (l ~ /^[ \t]*(```|~~~)/) { incode = !incode; intable = 0; prev = ""; next }
  if (incode) next
  if (l ~ /<!--[ \t]*aa:trace:start/) { intrace = 1; next }
  if (l ~ /<!--[ \t]*aa:trace:end/) { intrace = 0; next }
  if (intrace) next
  if (is_delim(l) && prev ~ /^[ \t]*\|/) { header(prev); intable = 1; prev = l; next }
  if (intable && l !~ /^[ \t]*\|/) { intable = 0; split("", skip) }
  if (intable) l = blank_cols(l)
  prev = $0
  s = l
  while (match(s, /`[^`]+`/)) { a = RSTART; b = RLENGTH; span(substr(s, a + 1, b - 2)); s = substr(s, a + b) }
  s = l; gsub(/`[^`]*`/, "", s)
  while (match(s, /\]\([^)]*\)/)) { a = RSTART; b = RLENGTH; link(substr(s, a + 2, b - 3)); s = substr(s, a + b) }
  if (match(s, /^[ \t]*\[[^]]+\]:[ \t]*[^ \t]+/)) { t = substr(s, RSTART, RLENGTH); sub(/^[ \t]*\[[^]]+\]:[ \t]*/, "", t); link(t) }
}
