#!/usr/bin/env bash
# docs-trace.sh — build the EARS requirement <-> test matrix and write it into docs/testcases.md.
#
# Usage: docs-trace.sh [options]
#   --root DIR      repository (default: git top level of the current directory)
#   --docs DIR      docs folder (default: <root>/docs)
#   --tests REGEX   extended regex for test source paths (default in lib/docs-common.sh)
#   --stdout        print the generated region instead of writing testcases.md
#   --check         write nothing; exit 1 when testcases.md does not hold the current matrix
#   --format F      md (default) | tsv (id, file, line, domain, status, tests) | json (tests as a list)
#   -h, --help      show this help
#
# Where tests come from, per requirement row of every EARS file:
#   1. its "Verified by" cell: test files (tests/cart.test.ts), file::test name, file:line,
#      a bare test name found in a test source, "manual: <procedure>", or TBD;
#   2. any test source that cites the id (CART-001, cart_001, in names, comments or tags).
# Status: tested | manual | untested | broken ("Verified by" names something that does not exist)
#         | draft (requirement still TODO) | withdrawn.
# The region between <!-- aa:trace:start --> and <!-- aa:trace:end --> is replaced; markers are
# appended (under "## Traceability (generated)") when testcases.md has none. Output is sorted the
# same way every run, so `--check` (and docs-check) can tell when it is stale.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/docs-common.sh
. "$HERE/../lib/docs-common.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
root="."; docs=""; mode=write; format=md
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --docs) docs="$2"; shift 2 ;;
    --tests) DOCS_TEST_RE="$2"; shift 2 ;;
    --stdout) mode=stdout; shift ;;
    --check) mode=check; shift ;;
    --format) format="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
case "$format" in md|tsv|json) ;; *) aa_die "--format must be md, tsv or json" 2 ;; esac
aa_need awk sort grep
[[ "$format" == json ]] && aa_need jq

root=$(aa_root "$root")
[[ -n "$docs" ]] || docs="$root/docs"
[[ -d "$docs" ]] || aa_die "no docs folder at $docs (create it with: aastack docs init)" 2
docs=$(aa_abspath "$docs")
aa_tmpdir tmp
docs_load "$root" "$docs" "$tmp"

if [[ "$format" != md ]]; then
  docs_verify
  if [[ "$format" == tsv ]]; then
    awk -v FS="$US" -v OFS='\t' '{ print $3, $1, $2, $4, $5, $6 }' "$tmp/verify.tsv"
  else
    jq -R -s '{
      requirements: (split("\n") | map(select(length > 0) | split("\u001f")
        | {id: .[2], file: .[0], line: (.[1] | tonumber), domain: .[3], status: .[4],
           tests: ((.[6] // "") | if . == "" then [] else split("\u001e") end)})) }' "$tmp/verify.tsv" |
      jq --rawfile ids "$tmp/testids.tsv" --rawfile ears "$tmp/ears.tsv" '
        ($ears | split("\n") | map(select(length > 0) | split("\u001f")[2])) as $known
        | . + {unknownIds: ($ids | split("\n") | map(select(length > 0) | split("\u001f")
            | select(.[0] as $i | $known | any(. == $i) | not) | {id: .[0], file: .[1], line: (.[2] | tonumber)}))}'
  fi
  exit 0
fi

docs_trace_block "$tmp/block.md"
tc="$docs/testcases.md"
case "$mode" in
  stdout) cat "$tmp/block.md"; exit 0 ;;
  check)
    [[ -f "$tc" ]] || { aa_warn "no $tc"; exit 1; }
    docs_trace_current "$tc" > "$tmp/now.md"
    if cmp -s "$tmp/block.md" "$tmp/now.md"; then aa_ok "traceability matrix in ${tc#"$root"/} is current"; exit 0; fi
    aa_warn "traceability matrix in ${tc#"$root"/} is out of date (run: aastack docs trace)"
    exit 1
    ;;
esac

if [[ ! -f "$tc" ]]; then
  docs_render "$DOCS_TEMPLATES/testcases.md" "$tc" "SYSTEM=$(docs_system_name)" "DATE=$(date -u +%Y-%m-%d)"
  aa_info "created ${tc#"$root"/} from the template"
fi
starts=$(grep -c 'aa:trace:start' "$tc" || true); ends=$(grep -c 'aa:trace:end' "$tc" || true)
if [[ "$starts" != "$ends" || "$starts" -gt 1 ]]; then
  aa_die "${tc#"$root"/} must have one <!-- aa:trace:start --> and one <!-- aa:trace:end --> line (found $starts and $ends)"
fi
awk -v blockfile="$tmp/block.md" '
  FILENAME == blockfile { block = block $0 "\n"; next }
  /<!--[ \t]*aa:trace:start/ { print; printf "%s", block; skip = 1; done = 1; next }
  /<!--[ \t]*aa:trace:end/ { skip = 0; print; next }
  !skip { print }
  END {
    if (!done) {
      print ""; print "## Traceability (generated)"; print ""
      print "<!-- aa:trace:start -->"; printf "%s", block; print "<!-- aa:trace:end -->"
    }
  }' "$tmp/block.md" "$tc" > "$tmp/testcases.md"
if cmp -s "$tmp/testcases.md" "$tc"; then
  aa_ok "traceability matrix in ${tc#"$root"/} is already current"
else
  cat "$tmp/testcases.md" > "$tc"
  aa_ok "wrote the traceability matrix to ${tc#"$root"/}"
fi
counts=$(awk -v FS="$US" '{ c[$5]++; n++ } END {
  split("tested manual broken untested draft withdrawn", o, " "); s = (n + 0) " requirement(s)"
  for (i = 1; i <= 6; i++) if (c[o[i]] > 0) s = s ", " c[o[i]] " " o[i]
  print s }' "$tmp/verify.tsv")
aa_info "$counts"
