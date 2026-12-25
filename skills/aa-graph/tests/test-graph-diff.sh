#!/usr/bin/env bash
# test-graph-diff.sh — graph-diff.sh on a temporary git copy of the TypeScript fixture:
# a function body grows (lines below it shift), a method is added and a function is removed.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
aa_need git jq
aa_tmpdir tmp
repo="$tmp/repo"
build() { "$HERE/../scripts/graph-build.sh" "$repo" --out "$1" --quiet >/dev/null; }
gitq() { git -C "$repo" -c user.name=aastack-test -c user.email=test@example.invalid "$@"; }

mkdir -p "$repo"
cp -R "$HERE/fixtures/typescript/." "$repo/"
gitq init -q
gitq add -A
gitq commit -qm base
build "$tmp/base.json"

# 1. roundCents: one line becomes four, so formatCents moves down but does not change.
cat > "$repo/src/lib/money.ts" <<'EOF'
/** Smallest currency unit. */
export type Cents = number;
export const CURRENCY = 'USD';
let counter = 0;
/** Round to whole cents. */
export function roundCents(x: number): Cents {
  counter += 1;
  return Math.round(x);
}
export const formatCents = (c: Cents) => '$' + (roundCents(c) / 100).toFixed(2);
EOF
# 2. Cart gains a method after size().
awk '{ print } /^  size\(\)/ { print "  clear() { this.lines = []; }" }' "$repo/src/lib/cart.ts" > "$tmp/cart.ts"
mv "$tmp/cart.ts" "$repo/src/lib/cart.ts"
# 3. demo() is removed.
grep -v '^export function demo' "$repo/src/lib/pricing.ts" > "$tmp/pricing.ts"
mv "$tmp/pricing.ts" "$repo/src/lib/pricing.ts"
build "$tmp/head.json"

git -C "$repo" diff -U0 --no-color > "$tmp/hunks.diff"
"$HERE/../scripts/graph-diff.sh" "$tmp/base.json" "$tmp/head.json" --hunks "$tmp/hunks.diff" > "$tmp/d1.json"
"$HERE/../scripts/graph-diff.sh" "$tmp/base.json" "$tmp/head.json" --git HEAD --root "$repo" > "$tmp/d2.json"
"$HERE/../scripts/graph-diff.sh" "$tmp/base.json" "$tmp/head.json" --git HEAD --root "$repo" --format text > "$tmp/d.txt"
# Without hunks only signature/line-count changes are visible.
"$HERE/../scripts/graph-diff.sh" "$tmp/base.json" "$tmp/head.json" > "$tmp/d0.json"

fail=0
check() { # description jq-filter file
  if jq -e "$2" "$3" >/dev/null; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi
}
check "format"                          '.format == "aastack.graph-diff/v1"' "$tmp/d1.json"
check "added method Cart.clear"         '[.nodes.added[].id] | index("src/lib/cart.ts::Cart.clear") != null' "$tmp/d1.json"
check "removed function demo"           '[.nodes.removed[].id] | index("src/lib/pricing.ts::demo") != null' "$tmp/d1.json"
check "roundCents changed (hunk, span)" '.nodes.changed[] | select(.id == "src/lib/money.ts::roundCents") | (.reasons | index("hunk") != null and index("span") != null)' "$tmp/d1.json"
check "Cart changed (gained a member)"  'any(.nodes.changed[]; .id == "src/lib/cart.ts::Cart")' "$tmp/d1.json"
check "formatCents only moved"          'all(.nodes.changed[]; .id != "src/lib/money.ts::formatCents")' "$tmp/d1.json"
check "Cart.subtotal only moved"        'all(.nodes.changed[]; .id != "src/lib/cart.ts::Cart.subtotal")' "$tmp/d1.json"
check "untouched file unchanged"        'all(.nodes.changed[]; .id != "src/ui/Summary.tsx")' "$tmp/d1.json"
check "changed files listed"            '[.nodes.changed[] | select(.kind == "file") | .id] | sort == ["src/lib/cart.ts","src/lib/money.ts","src/lib/pricing.ts"]' "$tmp/d1.json"
check "demo's calls removed"            'any(.edges.removed[]; .from == "src/lib/pricing.ts::demo" and .relation == "calls" and .to == "src/lib/pricing.ts::quote")' "$tmp/d1.json"
check "no edge added"                   '.summary.edgesAdded == 0' "$tmp/d1.json"
check "--git gives the same diff"       '.' "$tmp/d2.json"
if [[ "$(jq -S 'del(.head, .base)' "$tmp/d1.json")" == "$(jq -S 'del(.head, .base)' "$tmp/d2.json")" ]]; then echo "ok   --hunks and --git agree"; else echo "FAIL --hunks and --git disagree"; fail=1; fi
check "no hunks: roundCents via span"   'any(.nodes.changed[]; .id == "src/lib/money.ts::roundCents" and (.reasons | index("hunk") == null))' "$tmp/d0.json"
if grep -q '^+ method src/lib/cart.ts::Cart.clear$' "$tmp/d.txt" && grep -q '^- function src/lib/pricing.ts::demo$' "$tmp/d.txt"; then
  echo "ok   text format"; else echo "FAIL text format"; cat "$tmp/d.txt"; fail=1; fi
exit "$fail"
