#!/usr/bin/env bash
# measure.sh — the measurements behind references/evaluation.md, reproducible:
#   1. size: bytes and approximate tokens (characters / 4) of examples/P-0001-coupon.json against the same change
#      written as a CodeAtlas proposal (examples/codeatlas-proposal.json), and of the implementation itself;
#   2. staleness: after an unrelated commit near the change, does the CodeAtlas diff for quote() still apply
#      (git apply --check), and does the PDL proposal still validate against the new graph?
#
# Usage: measure.sh [--markdown]
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
case "${1:-}" in -h|--help) sed -n '2,8p' "$0"; exit 0 ;; esac
aa_need git jq awk
EX="$SKILL/examples"; A="$EX/P-0001-coupon.json"; C="$EX/codeatlas-proposal.json"
aa_tmpdir T
R="$T/repo"
gitq() { git -C "$R" -c user.name=aastack-test -c user.email=test@example.invalid "$@"; }
chars() { LC_ALL=C.UTF-8 wc -m | tr -d ' '; }
tok() { echo $(( $1 / 4 )); }

# ---------------------------------------------------------------- 1. size
row() { printf '| %s | %s | %s |\n' "$1" "$2" "$3"; }
a_pretty=$(chars < "$A"); c_pretty=$(chars < "$C")
a_min=$(jq -c . "$A" | chars); c_min=$(jq -c . "$C" | chars)
a_head=$(jq -c 'del(.changes)' "$A" | chars); c_head=$(jq -c 'del(.changes)' "$C" | chars)
a_ch=$(jq -c '.changes' "$A" | chars); c_ch=$(jq -c '.changes' "$C" | chars)
a_n=$(jq '.changes | length' "$A"); c_n=$(jq '.changes | length' "$C")
c_code=$(jq -r '[.changes[] | .code // empty | .. | strings] | add // "" | length' "$C")
c_code_json=$(jq '[.changes[] | .code // empty | .. | strings | tojson | length] | add // 0' "$C")
c_code_lines=$(jq '[.changes[] | .code // empty | .. | strings | split("\n") | length] | add // 0' "$C")
c_edges=$(jq '[.changes[] | select(.op | test("edge|^add_(calls|instantiates|imports|renders|tested_by)$"))] | length' "$C")
a_lld=$(jq -r '[.changes[] | .lld // empty | .. | strings] | add // "" | length' "$A")
a_pdl=$(jq -r '[.changes[] | .lld.pdl // empty | .[]] | add // "" | length' "$A")
a_pdl_lines=$(jq '[.changes[] | .lld.pdl // empty | length] | add // 0' "$A")

mkdir -p "$R"
cp -R "$SKILL/../aa-graph/tests/fixtures/typescript/." "$R/"
gitq init -q; gitq add -A; gitq commit -qm base
cp "$HERE/fixtures/impl-full/src/lib/"*.ts "$R/src/lib/"
gitq add -A -N
impl_diff=$(gitq diff | chars)
impl_added=$(gitq diff | awk '/^\+[^+]/ { n += length($0) - 1 } END { print n + 0 }')
impl_stat=$(gitq diff --shortstat | sed 's/^ *//')
gitq reset -q; gitq checkout -q -- .; gitq clean -qfd

echo "## Size (characters; tokens ≈ characters / 4)"
echo
row "Measure" "aastack (P-0001)" "CodeAtlas equivalent"
row "---" "---" "---"
row "Whole file, as written" "$a_pretty ≈ $(tok "$a_pretty") tokens" "$c_pretty ≈ $(tok "$c_pretty") tokens"
row "Whole file, minified (jq -c)" "$a_min ≈ $(tok "$a_min") tokens" "$c_min ≈ $(tok "$c_min") tokens"
row "Header, intent and plan" "$a_head" "$c_head"
row "changes[]" "$a_ch ≈ $(tok "$a_ch") tokens ($a_n changes)" "$c_ch ≈ $(tok "$c_ch") tokens ($c_n changes)"
row "Embedded code" "0" "$c_code characters, $c_code_lines lines; $c_code_json as JSON strings ≈ $(tok "$c_code_json") tokens ($((100 * c_code_json / c_min))% of the file)"
row "Changes that only declare an edge" "0 (implied by CALL / NEW / RAISE)" "$c_edges"
row "Low-level design" "$a_lld characters (PDL: $a_pdl characters, $a_pdl_lines lines)" "-"
echo
echo "Implementation of the change (impl-full fixture): $impl_stat; unified diff $impl_diff characters;"
echo "added lines $impl_added characters. Code embedded in the CodeAtlas proposal / added code = $(awk -v a="$c_code" -v b="$impl_added" 'BEGIN { printf "%.2f", a / b }')."
echo

# ---------------------------------------------------------------- 2. staleness
jq -r '.changes[] | select(.target == "src/lib/pricing.ts::quote" and .code.diff != null) | .code.diff' "$C" > "$T/quote.diff"
jq --arg rev "$(gitq rev-parse --short HEAD)" '.base.rev = $rev' "$A" > "$T/P1.json"
edit() { # name awk-program
  gitq checkout -q -- .
  awk "$2" "$R/src/lib/pricing.ts" > "$T/p.ts"; cp "$T/p.ts" "$R/src/lib/pricing.ts"
  local applies="yes" valid="yes"
  gitq apply --check "$T/quote.diff" > /dev/null 2>&1 || applies="no (context mismatch)"
  "$SKILL/../aa-graph/scripts/graph-build.sh" "$R" --out "$T/g.json" --quiet > /dev/null
  "$SKILL/scripts/propose-validate.sh" "$T/P1.json" --graph "$T/g.json" --root "$R" > "$T/v.txt" 2>&1 || valid="no"
  row "$1" "$applies" "$valid ($(head -1 "$T/v.txt" | sed -E 's/.*: ([0-9]+ error\(s\)).*/\1/'))"
}
echo "## Staleness: an unrelated commit lands before the change is implemented"
echo
row "Commit on src/lib/pricing.ts" "CodeAtlas diff for quote() applies" "PDL proposal still valid"
row "---" "---" "---"
edit "none (base)" '{ print }'
edit "TAX_RATE 0.2 -> 0.25 (line 4)" '{ sub(/TAX_RATE = 0.2;/, "TAX_RATE = 0.25;"); print }'
edit "doc comment added above quote()" '/^export function quote/ { print "/** Price of a cart, tax included. */" } { print }'
edit "demo() renamed to sample() (line 11)" '{ sub(/function demo\(\)/, "function sample()"); print }'
edit "comment added at the top of the file" 'NR == 1 { print "// pricing rules" } { print }'
