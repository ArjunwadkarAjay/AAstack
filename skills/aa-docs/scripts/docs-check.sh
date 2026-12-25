#!/usr/bin/env bash
# docs-check.sh — drift check for the intent docs in docs/ (run it in CI and before finishing a change).
#
# Usage: docs-check.sh [options]
#   --root DIR        repository (default: git top level of the current directory)
#   --docs DIR        docs folder (default: <root>/docs)
#   --graph FILE      code graph for symbol citations (default: <root>/.aastack/out/graph.json if present)
#   --repo NAME=DIR   check cross-repository citations NAME:path/file.ext::Symbol against DIR (repeatable)
#   --tests REGEX     extended regex for test source paths (default in lib/docs-common.sh)
#   --exclude GLOB    pages not to check, as docs/x/** or x/** (repeatable; docs/proposals/** is never checked)
#   --format F        text (default) | json | github (GitHub Actions annotations)
#   --strict          exit 1 on warnings as well
#   --no-trace        do not check that testcases.md holds the current traceability matrix
#   -h, --help        show this help
#
# Exit status: 0 no errors (warnings allowed), 1 errors (or warnings with --strict), 2 usage error.
#
# What it checks (rule ids in brackets, explained in references/*.md):
#   terms.md       Domains rows: name, code [domain-code], duplicates [domain-dup], EARS and app-flows files
#                  exist [domain-file], module globs match files [domain-modules], metadata is key=value
#                  [domain-meta]; files in ears/ and app-flows/ without a row [domain-orphan]; Terms rows
#                  name known domains [terms-domain] and are unique [terms-dup]
#   ears/*.md      id format, domain prefix, uniqueness [ears-id*], pattern [ears-pattern], one "shall"
#                  [ears-shall], wording matches the pattern [ears-shape, ears-then], vague words [ears-weak],
#                  source cites a use case [ears-source], status [ears-status], "Verified by" resolves to a
#                  test file or test name [verified-missing, verified-none, verified-manual]
#   app-flows/*.md Cockburn fields [uc-field], level [uc-level], numbered steps [uc-steps], extensions point
#                  at real steps [uc-ext-step], ids [uc-id-code, uc-id-dup], at least one use case [uc-none]
#   all pages      UC-, requirement ids and "UC-X-01 step 2" exist [ref-unknown, ref-step]; code citations
#                  path::Symbol, path:line and paths exist [cite-path, cite-symbol, cite-symbol-text,
#                  cite-line]; relative links resolve [link-broken]; TODO and {{...}} left [todo]
#   C4 pages       a ```mermaid flowchart with legend and element table [c4-*]
#   testcases.md   the generated matrix is current [trace-stale, trace-markers]; tests cite known ids
#                  [trace-unknown-id]
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/docs-common.sh
. "$HERE/../lib/docs-common.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
root="."; docs=""; graph=""; format="text"; strict=false; trace=true; repos=(); excludes=()
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --docs) docs="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --repo) [[ "$2" == *=* ]] || aa_die "--repo takes NAME=DIR" 2; repos+=("$2"); shift 2 ;;
    --tests) DOCS_TEST_RE="$2"; shift 2 ;;
    --exclude) excludes+=("$2"); shift 2 ;;
    --format) format="$2"; shift 2 ;;
    --strict) strict=true; shift ;;
    --no-trace) trace=false; shift ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
case "$format" in text|json|github) ;; *) aa_die "--format must be text, json or github" 2 ;; esac
aa_need awk sort grep
[[ "$format" == json ]] && aa_need jq

root=$(aa_root "$root")
[[ -n "$docs" ]] || docs="$root/docs"
[[ -d "$docs" ]] || aa_die "no docs folder at $docs (create it with: aastack docs init)" 2
docs=$(aa_abspath "$docs")
if ((${#excludes[@]})); then
  drel="${docs#"$root"/}"
  for g in "${excludes[@]}"; do
    g="${g#./}"; g="${g#"$drel"/}"
    re=$(docs_glob_re "$g"); DOCS_EXCLUDE_RE="${DOCS_EXCLUDE_RE:+$DOCS_EXCLUDE_RE|}$re"
  done
fi
aa_tmpdir tmp
docs_load "$root" "$docs" "$tmp"
DIAG="$tmp/diag.tsv"; : > "$DIAG"
diag() { printf '%s\037%s\037%s\037%s\037%s\n' "$1" "$2" "$3" "$4" "$5" >> "$DIAG"; }
cd "$root"

# Does FILE have a table whose header has every one of the given column names?
has_table() {
  local f="$1"; shift
  awk -v want="$*" 'BEGIN { n = split(want, W, " ") }
    /^[ \t]*\|/ { l = tolower($0); gsub(/[ \t*_`]/, "", l); ok = 1
      for (i = 1; i <= n; i++) if (index(l, "|" W[i] "|") == 0) ok = 0
      if (ok) { f = 1; exit } }
    END { exit !f }' "$f"
}

# ------------------------------------------------------------------ terms.md: Domains and Terms
ndomains=$(awk 'END { print NR }' "$tmp/domains.tsv")
if [[ ! -f "$DOCS_TERMS" ]]; then
  diag error "$DOCS_TERMS" 1 terms-missing "terms.md is missing (create it with: aastack docs init)"
else
  if ! has_table "$DOCS_TERMS" domain code; then
    diag error "$DOCS_TERMS" 1 terms-domains "no Domains table (| Domain | Code | Description | Modules | EARS | App flows | Metadata |)"
  elif ((ndomains == 0)); then
    diag warning "$DOCS_TERMS" 1 domain-none "no domains yet (add one with: aastack docs add-domain --name ... --code ...)"
  fi
  if ! has_table "$DOCS_TERMS" term; then
    diag warning "$DOCS_TERMS" 1 terms-table "no Terms table (| Term | Definition | Domain(s) | Aliases / not to be confused with | Code reference |)"
  fi
fi

awk -v FS="$US" -v OFS="$US" -v f="$DOCS_TERMS" '
  {
    line = $1; name = $2; code = $3; slug = $4
    if (name == "") { print "error", f, line, "domain-name", "Domains row has no domain name"; next }
    if (code == "") print "error", f, line, "domain-code", name ": no Code (a 2-5 character upper-case prefix such as CART)"
    else if (code !~ /^[A-Z][A-Z0-9]+$/ || length(code) > 5)
      print "error", f, line, "domain-code", name ": Code \"" code "\" must be 2-5 upper-case letters or digits, starting with a letter"
    if (code != "" && (code in C)) print "error", f, line, "domain-dup", "code " code " is also used by " C[code]
    else if (code != "") C[code] = name " (line " line ")"
    k = tolower(name)
    if (k in N) print "error", f, line, "domain-dup", "domain " name " is listed twice (also line " N[k] ")"
    else N[k] = line
    if ((slug in S) && S[slug] != k) print "error", f, line, "domain-dup", name " and " S[slug] " both map to " slug ".md"
    else S[slug] = k
  }' "$tmp/domains.tsv" >> "$DIAG"

meta_re='^[A-Za-z][A-Za-z0-9_.-]*=.+'
while IFS="$US" read -r line name code slug ears flows modules meta desc; do
  [[ -n "$name" ]] || continue
  [[ -f "$ears" ]] || diag error "$DOCS_TERMS" "$line" domain-file "$name: $ears does not exist (aastack docs add-domain creates it)"
  [[ -f "$flows" ]] || diag error "$DOCS_TERMS" "$line" domain-file "$name: $flows does not exist (aastack docs add-domain creates it)"
  [[ -n "$desc" ]] || diag warning "$DOCS_TERMS" "$line" domain-desc "$name: no Description"
  m="${modules//\`/}"; m="${m//;/,}"
  IFS=',' read -r -a globs <<< "$m"
  for g in "${globs[@]}"; do
    g=$(docs_trim "$g")
    case "$g" in ""|"—"|"-"|*TODO*|*"<"*) continue ;; esac
    re=$(docs_glob_re "$g")
    grep -q -E -- "$re" "$tmp/files.txt" || diag warning "$DOCS_TERMS" "$line" domain-modules "$name: module glob $g matches no file"
  done
  IFS=';' read -r -a pairs <<< "$meta"
  for p in "${pairs[@]}"; do
    p=$(docs_trim "${p//\`/}")
    case "$p" in ""|"—"|"-"|*TODO*) continue ;; esac
    [[ "$p" =~ $meta_re ]] || diag warning "$DOCS_TERMS" "$line" domain-meta "$name: metadata \"$p\" is not key=value (pairs separated by ;)"
  done
done < "$tmp/domains.tsv"

flows_files() {
  { awk -v FS="$US" '{ print $6 }' "$tmp/domains.tsv"; docs_md_under app-flows; } | awk '!seen[$0]++' |
    while IFS= read -r f; do if [[ -f "$f" ]]; then printf '%s\n' "$f"; fi; done
}
flows_files > "$tmp/flows-files.txt"
for pair in "ears:5" "app-flows:6"; do
  sub="${pair%%:*}"; col="${pair##*:}"
  docs_md_under "$sub" | while IFS= read -r f; do
    if ! awk -v FS="$US" -v c="$col" -v f="$f" '$c == f { found = 1; exit } END { exit !found }' "$tmp/domains.tsv"; then
      diag error "$f" 1 domain-orphan "no row of the Domains table in $DOCS_TERMS links to this file"
    fi
  done
done

if [[ -f "$DOCS_TERMS" ]]; then
  docs_mdtable "$DOCS_TERMS_NEED" "$DOCS_TERMS_COLS" "$DOCS_TERMS" |
    awk -v FS="$US" -v OFS="$US" -v dom="$tmp/domains.tsv" '
      function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
      BEGIN { while ((getline l < dom) > 0) { split(l, d, FS); known[tolower(d[2])] = 1 } }
      $3 ~ /TODO/ || $3 == "" { next }
      {
        t = tolower(trim($3)); gsub(/[`*]/, "", t)
        if (t in seen) print "warning", $1, $2, "terms-dup", "term \"" trim($3) "\" is also defined at line " seen[t]
        else seen[t] = $2
        n = split($5, ds, /[,;]/)
        for (i = 1; i <= n; i++) {
          dn = tolower(trim(ds[i])); gsub(/[`*]/, "", dn)
          if (dn == "" || dn ~ /^(all|any|\*|—|-|–|cross-cutting|shared|n\/a)$/ || dn ~ /todo/) continue
          if (!(dn in known)) print "warning", $1, $2, "terms-domain", "term \"" trim($3) "\" names domain \"" trim(ds[i]) "\", which is not in the Domains table"
        }
      }' >> "$DIAG"
fi

# ------------------------------------------------------------------ ears/*.md
while IFS= read -r f; do
  if ! has_table "$f" id requirement; then
    diag error "$f" 1 ears-table "no requirements table (| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |)"
  elif ! awk -v FS="$US" -v f="$f" '$1 == f { found = 1; exit } END { exit !found }' "$tmp/ears.tsv"; then
    diag warning "$f" 1 ears-empty "no requirements yet"
  fi
done < "$tmp/ears-files.txt"
awk -v FS="$US" -v OFS="$US" -f "$DOCS_LIB/ears-check.awk" "$tmp/ears.tsv" >> "$DIAG"

# ------------------------------------------------------------------ app-flows/*.md
: > "$tmp/inv.tsv"
if [[ -s "$tmp/flows-files.txt" ]]; then
  flows=(); while IFS= read -r f; do flows+=("$f"); done < "$tmp/flows-files.txt"
  awk -v FS="$US" -v OFS="$US" -v inv="$tmp/inv.tsv" -f "$DOCS_LIB/flows-check.awk" "$tmp/domains.tsv" "${flows[@]}" >> "$DIAG"
fi
nucs=$(awk -v FS="$US" '$1 == "U"' "$tmp/inv.tsv" | awk 'END { print NR }')

# ------------------------------------------------------------------ verification and traceability
docs_verify
cat "$tmp/verify-diag.tsv" >> "$DIAG"
awk -v FS="$US" -v OFS="$US" '
  FILENAME == ARGV[1] { known[$3] = 1; next }
  !($1 in known) { print "warning", $2, $3, "trace-unknown-id", "this test cites " $1 ", which no EARS file defines" }' \
  "$tmp/ears.tsv" "$tmp/testids.tsv" >> "$DIAG"

# ------------------------------------------------------------------ ids and citations in every page
docs_md_all > "$tmp/pages.txt"
pages=(); while IFS= read -r f; do pages+=("$f"); done < "$tmp/pages.txt"
{ awk -v FS="$US" '{ if ($3 ~ /^[A-Z][A-Z0-9]*-[0-9]+$/) print "R" FS $3 }' "$tmp/ears.tsv"
  awk -v FS="$US" -v OFS="$US" '{ print $1, $2, $3 }' "$tmp/inv.tsv"; } > "$tmp/known.tsv"
codes=$(docs_codes)
: > "$tmp/cites.tsv"
if ((${#pages[@]})); then
  awk -v FS="$US" -v OFS="$US" -v codes="$codes" -f "$DOCS_LIB/refs.awk" "$tmp/known.tsv" "${pages[@]}" >> "$DIAG"
  awk -v OFS="$US" -f "$DOCS_LIB/cites.awk" "${pages[@]}" > "$tmp/cites.tsv"
fi

[[ -n "$graph" ]] || graph="${AA_OUT:-$root/.aastack/out}/graph.json"
usegraph=0; graph_fresh=0
if [[ -f "$graph" ]] && command -v jq >/dev/null 2>&1; then
  if jq -r '.nodes[]?.id // empty' "$graph" > "$tmp/ids.txt" 2>/dev/null && [[ -s "$tmp/ids.txt" ]]; then
    usegraph=1
    grev=$(jq -r '.meta.rev // ""' "$graph" 2>/dev/null || true); hrev=$(aa_rev "$root")
    if [[ -n "$grev" && "$hrev" != none && ( "$hrev" == "$grev"* || "$grev" == "$hrev"* ) ]]; then graph_fresh=1
    else aa_info "code graph $graph is not from HEAD; symbol citations fall back to text search (aastack graph build)"; fi
  fi
fi

repo_dir() { # NAME -> DIR from --repo NAME=DIR
  local r
  for r in "${repos[@]}"; do if [[ "${r%%=*}" == "$1" ]]; then printf '%s' "${r#*=}"; return 0; fi; done
  return 1
}
# 0 defined in the graph or found as text in a file the graph does not cover, 1 text only, 2 not found
cite_symbol() {
  local base="$1" path="$2" sym="${3//\#/.}" g="$4" rest seg
  if [[ "$g" == 1 ]] && awk -v p="$path::" -v s="$sym" 'index($0, p) == 1 {
        r = substr($0, length(p) + 1)
        if (r == s || (length(r) > length(s) && substr(r, length(r) - length(s)) == "." s)) { f = 1; exit } }
      END { exit !f }' "$tmp/ids.txt"; then
    return 0
  fi
  rest="$sym"
  while [[ -n "$rest" ]]; do
    seg="${rest%%.*}"
    if [[ "$rest" == *.* ]]; then rest="${rest#*.}"; else rest=""; fi
    [[ -n "$seg" ]] || continue
    grep -qwF -- "$seg" "$base/$path" 2>/dev/null || return 2
  done
  if [[ "$g" == 1 && "$graph_fresh" == 1 ]] && grep -qxF -- "$path" "$tmp/ids.txt"; then return 1; fi
  return 0
}

ncites=0; nlinks=0
range_re='^([0-9]+)(-([0-9]+))?$'
while IFS="$US" read -r file line kind repo path extra; do
  base="$root"; g="$usegraph"
  if [[ -n "$repo" ]]; then
    base=$(repo_dir "$repo") || continue
    g=0
  fi
  case "$kind" in
    link)
      nlinks=$((nlinks + 1))
      t="${path//%20/ }"
      if [[ "$t" == /* ]]; then t="$root$t"; else t="$root/$(dirname "$file")/$t"; fi
      [[ -e "$t" ]] || diag error "$file" "$line" link-broken "link target $path does not exist"
      ;;
    path)
      [[ -e "$base/${path%%/*}" ]] || continue
      ncites=$((ncites + 1))
      [[ -e "$base/${path%/}" ]] || diag error "$file" "$line" cite-path "\`$path\` does not exist${repo:+ in $repo}"
      ;;
    line)
      ncites=$((ncites + 1))
      if [[ ! -f "$base/$path" ]]; then diag error "$file" "$line" cite-path "\`$path\` does not exist${repo:+ in $repo}"; continue; fi
      [[ "$extra" =~ $range_re ]] || continue
      a="${BASH_REMATCH[1]}"; b="${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}"
      n=$(docs_line_count "$base/$path")
      if (( a < 1 || a > b || b > n )); then diag error "$file" "$line" cite-line "\`$path:$extra\` is outside the file ($n lines)"; fi
      ;;
    sym)
      ncites=$((ncites + 1))
      if [[ ! -f "$base/$path" ]]; then diag error "$file" "$line" cite-path "\`$path\` does not exist${repo:+ in $repo}"; continue; fi
      rc=0; cite_symbol "$base" "$path" "$extra" "$g" || rc=$?
      if ((rc == 2)); then diag error "$file" "$line" cite-symbol "\`$path::$extra\`: $extra is not in $path"
      elif ((rc == 1)); then diag warning "$file" "$line" cite-symbol-text "\`$path::$extra\` occurs in the file but is not a definition in the code graph"; fi
      ;;
  esac
done < "$tmp/cites.tsv"

# ------------------------------------------------------------------ C4 pages and the other pages
for p in c4-l1-context.md c4-l2-containers.md; do
  f=$(docs_under "$p")
  [[ -f "$f" ]] || diag error "$f" 1 c4-missing "$p is missing (create it with: aastack docs init)"
done
{ grep -E "^$(docs_under c4-)[^/]*\.md\$" "$tmp/pages.txt" || true; } > "$tmp/c4.txt"
c4=(); while IFS= read -r f; do c4+=("$f"); done < "$tmp/c4.txt"
if ((${#c4[@]})); then awk -v OFS="$US" -f "$DOCS_LIB/c4-check.awk" "${c4[@]}" >> "$DIAG"; fi
for p in techstack.md architecture.md testcases.md; do
  f=$(docs_under "$p")
  [[ -f "$f" ]] || diag warning "$f" 1 docs-missing "$p is missing (create it with: aastack docs init)"
done

if ((${#pages[@]})); then
  awk -v OFS="$US" '
    function flush() { if (file != "" && n > 0) print "warning", file, first, "todo", n " placeholder line" (n == 1 ? "" : "s") " to fill (TODO or {{...}}), first at line " first }
    FNR == 1 { flush(); file = FILENAME; n = 0; first = 0 }
    /(^|[^A-Za-z])TODO([^A-Za-z]|$)/ || /\{\{[A-Z_]+\}\}/ { n++; if (!first) first = FNR }
    END { flush() }' "${pages[@]}" >> "$DIAG"
fi

tc=$(docs_under testcases.md)
if $trace && [[ -f "$tc" ]]; then
  if ! grep -q 'aa:trace:start' "$tc" || ! grep -q 'aa:trace:end' "$tc"; then
    diag warning "$tc" 1 trace-markers "no <!-- aa:trace:start --> / <!-- aa:trace:end --> markers for the generated matrix (run: aastack docs trace)"
  else
    docs_trace_block "$tmp/trace.md"
    docs_trace_current "$tc" > "$tmp/trace-now.md"
    if ! cmp -s "$tmp/trace.md" "$tmp/trace-now.md"; then
      tl=$(awk '/aa:trace:start/ { print NR; exit }' "$tc")
      diag warning "$tc" "${tl:-1}" trace-stale "the traceability matrix is out of date (run: aastack docs trace)"
    fi
  fi
fi

# ------------------------------------------------------------------ report
LC_ALL=C sort -t "$US" -k2,2 -k3,3n -k4,4 -k5,5 -u "$DIAG" > "$tmp/sorted.tsv"
errors=$(awk -v FS="$US" '$1 == "error"' "$tmp/sorted.tsv" | awk 'END { print NR }')
warnings=$(awk -v FS="$US" '$1 == "warning"' "$tmp/sorted.tsv" | awk 'END { print NR }')
nreq=$(awk 'END { print NR }' "$tmp/ears.tsv")
case "$format" in
  text)
    awk -v FS="$US" '{ loc = $2; if ($3 != "" && $3 != "0") loc = loc ":" $3; printf "%s: %s: [%s] %s\n", loc, $1, $4, $5 }' "$tmp/sorted.tsv"
    ;;
  github)
    awk -v FS="$US" '
      function esc(s) { gsub(/%/, "%25", s); gsub(/\r/, "%0D", s); return s }
      function escp(s) { s = esc(s); gsub(/:/, "%3A", s); gsub(/,/, "%2C", s); return s }
      { printf "::%s file=%s,line=%s,title=%s::%s\n", ($1 == "error" ? "error" : "warning"), escp($2), ($3 == "" ? 1 : $3), escp("docs " $4), esc($5) }' "$tmp/sorted.tsv"
    ;;
  json)
    jq -R -s --arg root "$root" --argjson errors "$errors" --argjson warnings "$warnings" \
      --argjson domains "$ndomains" --argjson requirements "$nreq" --argjson usecases "$nucs" \
      --argjson citations "$ncites" --argjson links "$nlinks" '
      { root: $root, errors: $errors, warnings: $warnings,
        counts: {domains: $domains, requirements: $requirements, useCases: $usecases, citations: $citations, links: $links},
        diagnostics: (split("\n") | map(select(length > 0) | split("\u001f")
          | {severity: .[0], file: .[1], line: ((.[2] | tonumber?) // null), rule: .[3], message: .[4]})) }' "$tmp/sorted.tsv"
    ;;
esac
summary="docs check: $errors error(s), $warnings warning(s) · $ndomains domain(s), $nreq requirement(s), $nucs use case(s), $ncites code citation(s), $nlinks link(s)"
if [[ "$format" != json ]]; then
  if ((errors > 0)); then aa_warn "$summary"; else aa_ok "$summary"; fi
fi
if ((errors > 0)) || { $strict && ((warnings > 0)); }; then exit 1; fi
exit 0
