#!/usr/bin/env bash
# docs-add-domain.sh — add a domain to docs/terms.md and create its EARS and app-flows files.
#
# Usage: docs-add-domain.sh --name NAME --code CODE [options]
#   --name NAME      business capability, e.g. "Cart" or "Order fulfilment"
#   --code CODE      unique prefix of 2-5 upper-case letters or digits (starting with a letter) for
#                    requirement ids (CODE-001) and use cases (UC-CODE-01)
#   --desc TEXT      one sentence on what the domain does for the business
#   --modules GLOBS  comma separated path globs of the code, e.g. "src/cart/**,src/shared/money.ts"
#   --meta PAIRS     metadata, e.g. "owner=team-shop; status=active"
#   --slug SLUG      file name without .md (default: the name in kebab-case)
#   --root DIR       repository (default: git top level of the current directory)
#   --docs DIR       docs folder (default: <root>/docs)
#   --force          overwrite the domain's EARS and app-flows files if they exist
#   -h, --help       show this help
#
# Appends a row to the Domains table (| Domain | Code | Description | Modules | EARS | App flows |
# Metadata |), writes docs/ears/<slug>.md and docs/app-flows/<slug>.md from the templates (a
# placeholder requirement CODE-001 and use case UC-CODE-01 to replace) and refreshes the matrix in
# testcases.md. Fails if the code, name or slug is already used.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/docs-common.sh
. "$HERE/../lib/docs-common.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
root="."; docs=""; name=""; code=""; desc=""; modules=""; meta=""; slug=""; force=false
while (($#)); do
  case "$1" in
    --name) name="$2"; shift 2 ;;
    --code) code="$2"; shift 2 ;;
    --desc|--description) desc="$2"; shift 2 ;;
    --modules) modules="$2"; shift 2 ;;
    --meta|--metadata) meta="$2"; shift 2 ;;
    --slug) slug="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --docs) docs="$2"; shift 2 ;;
    --force) force=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
aa_need awk sort
name=$(docs_trim "$name"); code=$(docs_trim "$code")
[[ -n "$name" ]] || aa_die "--name is required (see --help)" 2
code_re='^[A-Z][A-Z0-9]{1,4}$'
[[ "$code" =~ $code_re ]] || aa_die "--code must be 2-5 upper-case letters or digits starting with a letter (got \"$code\")" 2
[[ -n "$slug" ]] || slug=$(docs_slug "$name")
slug_re='^[a-z0-9][a-z0-9-]*$'
[[ "$slug" =~ $slug_re ]] || aa_die "cannot make a file name from \"$name\"; pass --slug" 2

root=$(aa_root "$root")
[[ -n "$docs" ]] || docs="$root/docs"
[[ -d "$docs" ]] || aa_die "no docs folder at $docs (run: aastack docs init)"
docs=$(aa_abspath "$docs")
aa_tmpdir tmp
docs_load "$root" "$docs" "$tmp"
terms="$root/$DOCS_TERMS"
[[ -f "$terms" ]] || aa_die "no $DOCS_TERMS (run: aastack docs init)"

clash=$(awk -v FS="$US" -v c="$code" -v n="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" -v s="$slug" '
  $3 == c { print "code " c " is already used by domain " $2; exit }
  tolower($2) == n { print "domain " $2 " already exists"; exit }
  $4 == s { print "file name " s ".md is already used by domain " $2; exit }' "$tmp/domains.tsv")
[[ -z "$clash" ]] || aa_die "$clash in $DOCS_TERMS"

cell() { local s="$1"; s="${s//|/\\|}"; printf '%s' "$s"; }
mods=""
if [[ -n "$modules" ]]; then
  IFS=',' read -r -a globs <<< "$modules"
  for g in "${globs[@]}"; do
    g=$(docs_trim "$g"); [[ -n "$g" ]] || continue
    mods="${mods:+$mods, }\`$(cell "$g")\`"
  done
fi
[[ -n "$desc" ]] || desc="TODO: one sentence on what this domain does for the business."
row="| $(cell "$name") | $code | $(cell "$desc") | ${mods:-—} | [ears/$slug.md](ears/$slug.md) | [app-flows/$slug.md](app-flows/$slug.md) | $(cell "${meta:-—}") |"

# Insert the row after the last row of the first Domains table (or add the table at the end).
AA_DOMAIN_ROW="$row" awk '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function is_delim(l) { return l ~ /^[ \t]*\|[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/ }
  function is_domains(l,   s) { s = tolower(l); gsub(/[ \t*_`]/, "", s); return index(s, "|domain|") > 0 && index(s, "|code|") > 0 }
  FNR == NR {
    if (!found && is_delim($0) && prev ~ /^[ \t]*\|/ && is_domains(prev)) { found = 1; intab = 1; last = FNR }
    else if (intab) { if ($0 ~ /^[ \t]*\|/) last = FNR; else intab = 0 }
    prev = $0
    next
  }
  { print; if (FNR == last) print ENVIRON["AA_DOMAIN_ROW"] }
  END {
    if (!last) {
      print ""; print "## Domains"; print ""
      print "| Domain | Code | Description | Modules | EARS | App flows | Metadata |"
      print "| --- | --- | --- | --- | --- | --- | --- |"
      print ENVIRON["AA_DOMAIN_ROW"]
    }
  }' "$terms" "$terms" > "$tmp/terms.md"
cat "$tmp/terms.md" > "$terms"
aa_ok "added $name ($code) to $DOCS_TERMS"

system=$(docs_system_name)
today=$(date -u +%Y-%m-%d)
for pair in "ears:ears.md" "app-flows:app-flow.md"; do
  dir="${pair%%:*}"; tpl="${pair##*:}"; page="$docs/$dir/$slug.md"
  mkdir -p "$docs/$dir"
  if [[ -e "$page" ]] && ! $force; then aa_warn "kept ${page#"$root"/} (exists; --force overwrites)"; continue; fi
  docs_render "$DOCS_TEMPLATES/$tpl" "$page" "SYSTEM=$system" "DATE=$today" "DOMAIN=$name" "CODE=$code" "SLUG=$slug" "DESCRIPTION=$desc"
  aa_ok "wrote ${page#"$root"/}"
  if [[ -f "$docs/$dir/.gitkeep" ]]; then rm -f "$docs/$dir/.gitkeep"; fi
done

if [[ -f "$docs/testcases.md" ]]; then "$HERE/docs-trace.sh" --root "$root" --docs "$docs" >/dev/null 2>&1 || true; fi
aa_info "next: write UC-$code-01 in ${docs#"$root"/}/app-flows/$slug.md, then its requirements in ${docs#"$root"/}/ears/$slug.md; check with: aastack docs check"
