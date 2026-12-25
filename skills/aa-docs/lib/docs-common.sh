#!/usr/bin/env bash
# Shared helpers for the aa-docs scripts. Source it after lib/common.sh:
#   . "$HERE/../lib/docs-common.sh"
#
# Internal tables (*.tsv in $DOCS_TMP) separate fields with the ASCII unit separator
# (\037, "$US") so that empty Markdown cells survive `read` (a tab would collapse them).
#
# After docs_load ROOT DOCS_DIR TMP:
#   $DOCS_TMP/files.txt     every repository file (relative paths)
#   $DOCS_TMP/domains.tsv   line, name, code, slug, ears file, app-flows file, modules, metadata, description
#   $DOCS_TMP/ears.tsv      file, line, id, pattern, requirement, rationale, source, verified by, status, code, domain
# docs_verify adds tests.txt, testids.tsv, refres.tsv, verify.tsv and verify-diag.tsv.

DOCS_SKILL=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DOCS_LIB="$DOCS_SKILL/lib"
DOCS_TEMPLATES="$DOCS_SKILL/templates"
US=$'\037'

# Header aliases for mdtable.awk ("|" separates aliases, "x*" matches a header starting with x).
DOCS_DOMAIN_NEED='domain;code'
DOCS_DOMAIN_COLS='domain;code;description|purpose;modules|main modules|modules*|code paths;ears|ears*|requirements*;app flows|app-flows|app flow*|use cases*;metadata|meta'
DOCS_EARS_NEED='id;requirement'
DOCS_EARS_COLS='id;pattern|ears pattern|ears type|type;requirement;rationale;source;verified by|verified*|verification;status'
DOCS_TERMS_NEED='term;definition|meaning'
DOCS_TERMS_COLS='term;definition|meaning;domain(s)|domains|domain;aliases*|alias*;code reference|code ref*|where in code|code'

# Paths (ERE) that count as test sources; override with DOCS_TEST_RE or --tests.
DOCS_TEST_RE_DEFAULT='(^|/)(test|tests|__tests__|spec|specs|e2e|testing|integration-tests?)/|[._-](test|tests|spec|specs)\.[A-Za-z0-9]+$|(^|/)test_[^/]*$|(Test|Tests|Spec|Specs|IT)\.[A-Za-z0-9]+$|\.t\.sol$|\.bats$'
DOCS_NOT_SOURCE_RE='\.(md|markdown|mdx|rst|adoc|txt|png|jpe?g|gif|svg|ico|webp|pdf|zip|gz|tgz|bz2|xz|7z|jar|war|class|so|dylib|dll|exe|wasm|woff2?|ttf|otf|eot|mp3|mp4|mov|webm|bin|dat|db|sqlite)$'

# Pages that are never checked for citations (generated or future code), relative to docs/.
DOCS_EXCLUDE_RE='^proposals/'

docs_mdtable() { # need cols file...  (run from the repository root so FILENAME is relative)
  local need="$1" cols="$2"; shift 2
  awk -v need="$need" -v cols="$cols" -v OFS="$US" -f "$DOCS_LIB/mdtable.awk" "$@"
}

# Kebab-case slug of a name: "Graph & Navigation" -> graph-navigation
docs_slug() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9][^a-z0-9]*/-/g' -e 's/^-//' -e 's/-$//'; }

# Trim leading and trailing white space.
docs_trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# Path relative to the docs folder -> path relative to the repository root.
docs_under() { if [[ "$DOCS_REL" == "." ]]; then printf '%s' "$1"; else printf '%s/%s' "$DOCS_REL" "$1"; fi; }

# Glob (*, **, ?, [..], {a,b}) -> anchored ERE that also matches files below a matched directory.
docs_glob_re() {
  printf '%s\n' "$1" | awk '{
    s = $0; sub(/^\.\//, "", s); sub(/^\//, "", s); out = ""; n = length(s); i = 1; inbr = 0
    while (i <= n) {
      c = substr(s, i, 1)
      if (c == "*") {
        if (substr(s, i + 1, 1) == "*") {
          if (substr(s, i + 2, 1) == "/") { out = out "(.*/)?"; i += 3; continue }
          out = out ".*"; i += 2; continue
        }
        out = out "[^/]*"
      } else if (c == "?") out = out "[^/]"
      else if (c == "{") { inbr = 1; out = out "(" }
      else if (c == "}" && inbr) { inbr = 0; out = out ")" }
      else if (c == "," && inbr) out = out "|"
      else if (c == "[") {
        j = index(substr(s, i), "]")
        if (j > 0) { cls = substr(s, i, j); if (substr(cls, 2, 1) == "!") cls = "[^" substr(cls, 3); out = out cls; i += j; continue }
        out = out "\\["
      } else if (index(".+()^$|\\", c) > 0) out = out "\\" c
      else out = out c
      i++
    }
    sub(/\/$/, "", out)
    print "^" out "(/.*)?$"
  }'
}

# docs_load ROOT DOCS_DIR TMP: list files and parse terms.md and the EARS files.
docs_load() {
  DOCS_ROOT="$1"; DOCS_DIR="$2"; DOCS_TMP="$3"
  case "$DOCS_DIR" in
    "$DOCS_ROOT") DOCS_REL="." ;;
    "$DOCS_ROOT"/*) DOCS_REL="${DOCS_DIR#"$DOCS_ROOT"/}" ;;
    *) aa_die "the docs folder must be inside the repository: $DOCS_DIR" ;;
  esac
  DOCS_TERMS=$(docs_under terms.md)
  aa_list_files "$DOCS_ROOT" | LC_ALL=C sort -u > "$DOCS_TMP/files.txt"
  docs_domains > "$DOCS_TMP/domains.tsv"
  docs_ears_files > "$DOCS_TMP/ears-files.txt"
  docs_ears_rows > "$DOCS_TMP/ears.tsv"
}

# Rows of the Domains table in terms.md (see the header of this file for the fields).
docs_domains() {
  [[ -f "$DOCS_ROOT/$DOCS_TERMS" ]] || return 0
  (cd "$DOCS_ROOT" && docs_mdtable "$DOCS_DOMAIN_NEED" "$DOCS_DOMAIN_COLS" "$DOCS_TERMS") |
    awk -v FS="$US" -v OFS="$US" -v docs="$DOCS_REL" '
      function clean(s) { gsub(/[`*]/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
      function target(s,   t) {
        if (match(s, /\]\([^)]*\)/)) {
          t = substr(s, RSTART + 2, RLENGTH - 3); sub(/[ \t].*$/, "", t); sub(/#.*$/, "", t); sub(/^\.\//, "", t); return t
        }
        s = clean(s); sub(/^\.\//, "", s)
        return (s ~ /\.md$/) ? s : ""
      }
      function under(p) { return (docs == ".") ? p : docs "/" p }
      {
        name = clean($3); code = clean($4)
        slug = tolower(name); gsub(/[^a-z0-9]+/, "-", slug); sub(/^-+/, "", slug); sub(/-+$/, "", slug)
        e = target($7); if (e == "") e = "ears/" slug ".md"
        f = target($8); if (f == "") f = "app-flows/" slug ".md"
        print $2, name, code, slug, under(e), under(f), $6, $9, $5
      }'
}

# Markdown files directly in docs/SUB (not README.md, index.md, _*.md or DOCS_EXCLUDE_RE), relative to the root.
docs_md_under() {
  local p; p="$(docs_under "$1")/"
  DOCS_EX="$DOCS_EXCLUDE_RE" awk -v p="$p" -v sd="$1/" 'BEGIN { ex = ENVIRON["DOCS_EX"] } index($0, p) == 1 {
      r = substr($0, length(p) + 1)
      if (ex != "" && (sd r) ~ ex) next
      if (r !~ /\// && r ~ /\.md$/ && r != "README.md" && r != "index.md" && r !~ /^_/) print
    }' "$DOCS_TMP/files.txt" |
    while IFS= read -r f; do if [[ -f "$DOCS_ROOT/$f" ]]; then printf '%s\n' "$f"; fi; done
}

# Every Markdown file under the docs folder, minus DOCS_EXCLUDE_RE (matched against the path inside docs/).
docs_md_all() {
  local p=""; if [[ "$DOCS_REL" != "." ]]; then p="$DOCS_REL/"; fi
  DOCS_EX="$DOCS_EXCLUDE_RE" awk -v p="$p" 'BEGIN { ex = ENVIRON["DOCS_EX"] } (p == "" || index($0, p) == 1) && /\.md$/ { r = substr($0, length(p) + 1); if (ex != "" && r ~ ex) next; print }' "$DOCS_TMP/files.txt" |
    while IFS= read -r f; do if [[ -f "$DOCS_ROOT/$f" ]]; then printf '%s\n' "$f"; fi; done
}

# EARS files: those named by Domains rows, then any other file in docs/ears/.
docs_ears_files() {
  { awk -v FS="$US" '{ print $5 }' "$DOCS_TMP/domains.tsv"; docs_md_under ears; } | awk '!seen[$0]++' |
    while IFS= read -r f; do if [[ -f "$DOCS_ROOT/$f" ]]; then printf '%s\n' "$f"; fi; done
}

# Requirement rows of every EARS file, with the domain code and name of the file.
docs_ears_rows() {
  [[ -s "$DOCS_TMP/ears-files.txt" ]] || return 0
  local files=() f
  while IFS= read -r f; do files+=("$f"); done < "$DOCS_TMP/ears-files.txt"
  (cd "$DOCS_ROOT" && docs_mdtable "$DOCS_EARS_NEED" "$DOCS_EARS_COLS" "${files[@]}") |
    awk -v FS="$US" -v OFS="$US" -v dom="$DOCS_TMP/domains.tsv" '
      BEGIN { while ((getline l < dom) > 0) { split(l, d, FS); if (!(d[5] in code)) { code[d[5]] = d[3]; name[d[5]] = d[2] } } }
      { id = $3; gsub(/[`*]/, "", id); $3 = id; print $0, code[$1], name[$1] }'
}

# Known domain codes as an ERE alternation (CART|CHK), from terms.md and from the ids in use.
docs_codes() {
  { awk -v FS="$US" '{ print $3 }' "$DOCS_TMP/domains.tsv"
    awk -v FS="$US" '{ id = $3; if (id ~ /^[A-Z][A-Z0-9]*-[0-9]+$/) { sub(/-[0-9]+$/, "", id); print id } }' "$DOCS_TMP/ears.tsv"
  } | { grep -E '^[A-Z][A-Z0-9]{1,4}$' || true; } | LC_ALL=C sort -u | paste -sd'|' -
}

# Test sources -> $DOCS_TMP/tests.txt (DOCS_TEST_RE overrides the default path pattern).
docs_test_files() {
  local re="${DOCS_TEST_RE:-$DOCS_TEST_RE_DEFAULT}" p=""
  if [[ "$DOCS_REL" != "." ]]; then p="$DOCS_REL/"; fi
  { grep -E -- "$re" "$DOCS_TMP/files.txt" || true; } | { grep -v -E "$DOCS_NOT_SOURCE_RE" || true; } |
    awk -v p="$p" 'p == "" || index($0, p) != 1' |
    while IFS= read -r f; do if [[ -f "$DOCS_ROOT/$f" ]]; then printf '%s\n' "$f"; fi; done > "$DOCS_TMP/tests.txt"
}

# Requirement ids cited in test sources -> $DOCS_TMP/testids.tsv (id, file, line), sorted, unique.
docs_scan_test_ids() {
  : > "$DOCS_TMP/testids.tsv"
  local codes; codes=$(docs_codes)
  [[ -n "$codes" && -s "$DOCS_TMP/tests.txt" ]] || return 0
  (cd "$DOCS_ROOT" && tr '\n' '\0' < "$DOCS_TMP/tests.txt" | xargs -0 awk -v codes="$codes" -v OFS="$US" -f "$DOCS_LIB/testids.awk") |
    LC_ALL=C sort -t "$US" -k1,1 -k2,2 -k3,3n -u > "$DOCS_TMP/testids.tsv" || true
}

# A file named by a "Verified by" entry: the path itself, else a test file with that base name.
docs_find_test_path() {
  DOCS_FOUND=""
  local p="${1#./}"
  if [[ -f "$DOCS_ROOT/$p" ]]; then DOCS_FOUND="$p"; return 0; fi
  if [[ "$p" != */* ]]; then
    DOCS_FOUND=$(awk -v b="$p" '{ n = $0; sub(/^.*\//, "", n); if (n == b) { print; exit } }' "$DOCS_TMP/files.txt")
    [[ -n "$DOCS_FOUND" ]] && return 0
  fi
  return 1
}

# Lines in a file (the last line counts without a trailing newline).
docs_line_count() { awk 'END { print NR }' "$1"; }

# docs_resolve_ref REF: one "Verified by" entry.
# Sets DOCS_R_KIND (ok | manual | tbd | missing), DOCS_R_SHOW (what to display), DOCS_R_WHY.
DOCS_RE_PATHLINE='^([^[:space:]]+):([0-9]+)(-([0-9]+))?$'
DOCS_RE_EXT='\.[A-Za-z0-9]+$'
docs_resolve_ref() {
  local ref lc path name a b n hits
  ref=$(docs_trim "$1"); DOCS_R_KIND=missing; DOCS_R_SHOW="$ref"; DOCS_R_WHY=""
  lc=$(printf '%s' "$ref" | tr '[:upper:]' '[:lower:]')
  case "$lc" in
    ""|tbd|tbd.|todo|"—"|"–"|"-"|"--"|n/a|na|none|"?") DOCS_R_KIND=tbd; return 0 ;;
    manual|manual:*|"manual "*|manually*) DOCS_R_KIND=manual; return 0 ;;
  esac
  if [[ "$ref" == *"::"* ]]; then
    path="${ref%%::*}"; name="${ref#*::}"
    if ! docs_find_test_path "$path"; then DOCS_R_WHY="file $path does not exist"; return 0; fi
    if grep -qF -- "$name" "$DOCS_ROOT/$DOCS_FOUND" 2>/dev/null; then DOCS_R_KIND=ok; DOCS_R_SHOW="$DOCS_FOUND::$name"
    else DOCS_R_WHY="\"$name\" does not occur in $DOCS_FOUND"; fi
    return 0
  fi
  if [[ "$ref" =~ $DOCS_RE_PATHLINE ]]; then
    path="${BASH_REMATCH[1]}"; a="${BASH_REMATCH[2]}"; b="${BASH_REMATCH[4]:-${BASH_REMATCH[2]}}"
    if ! docs_find_test_path "$path"; then DOCS_R_WHY="file $path does not exist"; return 0; fi
    n=$(docs_line_count "$DOCS_ROOT/$DOCS_FOUND")
    if (( a >= 1 && a <= b && b <= n )); then DOCS_R_KIND=ok; DOCS_R_SHOW="$DOCS_FOUND:${ref##*:}"
    else DOCS_R_WHY="line ${ref##*:} is outside $DOCS_FOUND ($n lines)"; fi
    return 0
  fi
  if [[ "$ref" != *[[:space:]]* ]] && [[ "$ref" == */* || "$ref" =~ $DOCS_RE_EXT ]]; then
    if docs_find_test_path "$ref"; then DOCS_R_KIND=ok; DOCS_R_SHOW="$DOCS_FOUND"; else DOCS_R_WHY="file $ref does not exist"; fi
    return 0
  fi
  # A test name: it must occur in a test source.
  if [[ -s "$DOCS_TMP/tests.txt" ]]; then
    hits=$(cd "$DOCS_ROOT" && tr '\n' '\0' < "$DOCS_TMP/tests.txt" | { xargs -0 grep -l -F -- "$ref" 2>/dev/null || true; } | awk 'NR == 1')
    if [[ -n "$hits" ]]; then DOCS_R_KIND=ok; DOCS_R_SHOW="$hits::$ref"; return 0; fi
  fi
  DOCS_R_WHY="no test file contains \"$ref\""
  return 0
}

# docs_verify: resolve every "Verified by" entry and the ids cited by tests.
# verify.tsv: file, line, id, domain, status (tested | manual | untested | broken | draft | withdrawn),
# tests (Markdown, at most six shown), tests (raw, separated by \036)
docs_verify() {
  [[ -n "${DOCS_VERIFIED:-}" ]] && return 0
  DOCS_VERIFIED=1
  docs_test_files
  docs_scan_test_ids
  # One line per entry of each row's "Verified by" cell: row key, entry.
  awk -v FS="$US" -v OFS="$US" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    {
      key = $1 ":" $2; v = $8; cnt = 0
      gsub(/<[bB][rR][ \t]*\/?>/, ";", v)
      n = split(v, parts, ";")
      for (i = 1; i <= n; i++) {
        p = trim(parts[i])
        if (p == "") continue
        if (p ~ /^`[^`]+`([ \t]*,[ \t]*`[^`]+`)+$/) {
          while (match(p, /`[^`]+`/)) { print key, substr(p, RSTART + 1, RLENGTH - 2); p = substr(p, RSTART + RLENGTH); cnt++ }
          continue
        }
        gsub(/`/, "", p)
        m = split(p, cp, /[ \t]*,[ \t]*/); allpath = (m > 1)
        for (k = 1; k <= m; k++) if (cp[k] ~ /[ \t]/ || cp[k] !~ /[\/.]/) allpath = 0
        if (allpath) { for (k = 1; k <= m; k++) { print key, cp[k]; cnt++ } }
        else { print key, p; cnt++ }
      }
      if (cnt == 0) print key, ""
    }' "$DOCS_TMP/ears.tsv" > "$DOCS_TMP/refs.tsv"
  local key ref
  while IFS="$US" read -r key ref; do
    docs_resolve_ref "$ref"
    printf '%s\037%s\037%s\037%s\n' "$key" "$DOCS_R_KIND" "$DOCS_R_SHOW" "$DOCS_R_WHY"
  done < "$DOCS_TMP/refs.tsv" > "$DOCS_TMP/refres.tsv"
  awk -v FS="$US" -v OFS="$US" -v vdiag="$DOCS_TMP/verify-diag.tsv" '
    function esc(s) { gsub(/\|/, "\\|", s); return s }
    function add(k, s, r) { if (shown[k] < 6) { tests[k] = tests[k] (tests[k] == "" ? "" : ", ") s }; shown[k]++; raw[k] = raw[k] (raw[k] == "" ? "" : "\036") r }
    FILENAME == ARGV[1] { tag[$1] = tag[$1] (tag[$1] == "" ? "" : SUBSEP) $2 ":" $3; next }
    FILENAME == ARGV[2] {
      k = $1
      if ($2 == "ok") { ok[k]++; add(k, "`" esc($3) "`", $3); okfile[k SUBSEP $3] = 1 }
      else if ($2 == "manual") { man[k]++; add(k, esc($3), $3) }
      else if ($2 == "missing") { miss[k]++; why[k] = why[k] (why[k] == "" ? "" : "; ") "\"" $3 "\": " $4 }
      next
    }
    {
      file = $1; line = $2; id = $3; k = file ":" line; st = tolower($9); gsub(/[`*]/, "", st)
      ntag = 0
      if (id in tag) {
        nt = split(tag[id], T, SUBSEP)
        for (i = 1; i <= nt; i++) { f = T[i]; sub(/:[0-9]+$/, "", f); if (!((k SUBSEP f) in okfile)) add(k, "`" esc(T[i]) "`", T[i]); ntag++ }
      }
      if ($5 ~ /TODO/) status = "draft"
      else if (st ~ /^(withdrawn|deprecated|rejected)$/) status = "withdrawn"
      else if (miss[k] > 0) status = "broken"
      else if (ok[k] > 0 || ntag > 0) status = "tested"
      else if (man[k] > 0) status = "manual"
      else status = "untested"
      t = tests[k]; if (shown[k] > 6) t = t ", +" (shown[k] - 6) " more"
      if (t == "") t = "—"
      print file, line, id, ($11 == "" ? "—" : $11), status, t, raw[k]
      if (status == "draft" || status == "withdrawn") next
      if (miss[k] > 0) print "error", file, line, "verified-missing", id ": Verified by " why[k] > vdiag
      else if (status == "untested") print "warning", file, line, "verified-none", id ": no test verifies it yet (Verified by is empty or TBD and no test cites " id ")" > vdiag
      else if (status == "manual") print "warning", file, line, "verified-manual", id ": verified by a manual procedure only" > vdiag
    }' "$DOCS_TMP/testids.tsv" "$DOCS_TMP/refres.tsv" "$DOCS_TMP/ears.tsv" > "$DOCS_TMP/verify.tsv"
  [[ -f "$DOCS_TMP/verify-diag.tsv" ]] || : > "$DOCS_TMP/verify-diag.tsv"
}

# docs_trace_block OUT: the generated region of testcases.md (without the marker lines).
docs_trace_block() {
  docs_verify
  awk -v FS="$US" -v docs="$DOCS_REL" '
    function rel(p) { return (docs == "." || index(p, docs "/") != 1) ? p : substr(p, length(docs) + 2) }
    FILENAME == ARGV[1] { known[$3] = 1; next }
    FILENAME == ARGV[2] { n++; row[n] = $0; c[$5]++; next }
    !($1 in known) { u++; unk[u] = "| `" $2 ":" $3 "` | " $1 " |" }
    END {
      print "<!-- Generated by `aastack docs trace`: change the EARS files and the tests, then run it again. -->"
      print ""
      if (n == 0) { print "No requirements yet: add rows to the EARS files in `ears/`." }
      else {
        s = n " requirement" (n == 1 ? "" : "s") ":"; sep = " "
        split("tested manual broken untested draft withdrawn", order, " ")
        for (i = 1; i <= 6; i++) if (c[order[i]] > 0) { s = s sep c[order[i]] " " order[i]; sep = ", " }
        print s "."
        print ""
        print "| Requirement | Domain | Tests | Status |"
        print "| --- | --- | --- | --- |"
        for (i = 1; i <= n; i++) {
          split(row[i], r, FS)
          print "| [" r[3] "](" rel(r[1]) ") | " r[4] " | " r[6] " | " r[5] " |"
        }
      }
      if (u > 0) {
        print ""
        print "Tests that cite requirement ids no EARS file defines:"
        print ""
        print "| Test | Id |"
        print "| --- | --- |"
        for (i = 1; i <= u; i++) print unk[i]
      }
    }' "$DOCS_TMP/ears.tsv" "$DOCS_TMP/verify.tsv" "$DOCS_TMP/testids.tsv" > "$1"
}

# The generated region currently in FILE (without the markers); empty when there are no markers.
docs_trace_current() {
  awk '/<!--[ \t]*aa:trace:end/ { inr = 0 } inr { print } /<!--[ \t]*aa:trace:start/ { inr = 1 }' "$1"
}

# docs_render TEMPLATE OUT KEY=VALUE...: copy TEMPLATE to OUT replacing {{KEY}} (values may span lines).
docs_render() {
  local tpl="$1" out="$2" kv k keys=""
  shift 2
  for kv in "$@"; do k="${kv%%=*}"; keys="$keys $k"; export "AA_T_$k=${kv#*=}"; done
  awk '
    {
      line = $0; out = ""
      while ((i = index(line, "{{")) > 0) {
        j = index(substr(line, i + 2), "}}")
        if (j == 0) break
        name = substr(line, i + 2, j - 1)
        if (("AA_T_" name) in ENVIRON) { out = out substr(line, 1, i - 1) ENVIRON["AA_T_" name]; line = substr(line, i + j + 3) }
        else { out = out substr(line, 1, i + 1); line = substr(line, i + 2) }
      }
      print out line
    }' "$tpl" > "$out"
}

# The system name: the title of terms.md ("# Terms — Shop"), else the repository folder name.
docs_system_name() {
  local t=""
  if [[ -f "$DOCS_ROOT/$DOCS_TERMS" ]]; then
    t=$(awk 'NR <= 5 && /^# / { s = $0; if (sub(/^# *Terms *(—|-|–|:) */, "", s)) { print s; exit } }' "$DOCS_ROOT/$DOCS_TERMS")
  fi
  if [[ -z "$t" ]]; then t=$(basename "$DOCS_ROOT"); fi
  printf '%s' "$t"
}
