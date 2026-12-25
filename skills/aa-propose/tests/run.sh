#!/usr/bin/env bash
# run.sh — tests of aa-propose on a temporary git copy of the aa-graph TypeScript fixture:
# validate (the example, then one broken proposal per error class), impact, conformance end to end (full, partial,
# unplanned, committed head, stale), Markdown, CodeAtlas import round trip, new and list, and the JSON Schemas.
#
# Usage: run.sh [-h|--help]
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
case "${1:-}" in -h|--help) sed -n '2,6p' "$0"; exit 0 ;; esac
aa_need git jq awk tar

SCRIPTS="$SKILL/scripts"; FIX="$HERE/fixtures"; EX="$SKILL/examples"
TS="$SKILL/../aa-graph/tests/fixtures/typescript"
aa_tmpdir T
R="$T/repo"; G="$T/graph.json"
pass=0; fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
no() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; [[ -z "$2" ]] || printf '%s\n' "$2" | head -8 | sed 's/^/     /'; }
gitq() { git -C "$R" -c user.name=aastack-test -c user.email=test@example.invalid "$@"; }
# run NAME CMD...: CMD must succeed.
run() { local n="$1"; shift; if "$@" > "$T/out" 2>&1; then ok "$n"; else no "$n" "$(cat "$T/out")"; fi; }
# jqt NAME FILE FILTER: FILTER must be true for FILE.
jqt() { if jq -e "$3" "$2" > /dev/null 2>&1; then ok "$1"; else no "$1" "$(jq -c "$3" "$2" 2>&1 | head -3)"; fi; }
# has NAME TEXT FILE: FILE contains TEXT.
has() { if grep -qF -- "$2" "$3"; then ok "$1"; else no "$1" "missing: $2"; fi; }
# expect_invalid NAME TEXT FILE [ARGS]: propose-validate fails and says TEXT.
expect_invalid() {
  local n="$1" text="$2" f="$3"; shift 3
  if "$SCRIPTS/propose-validate.sh" "$f" --graph "$G" --root "$R" "$@" > "$T/out" 2>&1; then no "$n" "expected a failure: $(cat "$T/out")"
  elif grep -qF -- "$text" "$T/out"; then ok "$n"
  else no "$n" "missing \"$text\" in: $(cat "$T/out")"; fi
}
# mk NAME FILTER: a variant of the example proposal.
mk() { jq "$2" "$T/P1.json" > "$T/bad-$1.json"; printf '%s\n' "$T/bad-$1.json"; }
reset_tree() { gitq checkout -q -- . ; gitq clean -qfd; }

# ---------------------------------------------------------------- setup
mkdir -p "$R"
cp -R "$TS/." "$R/"
cp -R "$FIX/docs/." "$R/"
gitq init -q
gitq add -A
gitq commit -qm base
BASE=$(gitq rev-parse --short HEAD)
"$SKILL/../aa-graph/scripts/graph-build.sh" "$R" --out "$G" --quiet > /dev/null
jq --arg rev "$BASE" '.base.rev = $rev' "$EX/P-0001-coupon.json" > "$T/P1.json"

for s in "$SCRIPTS"/*.sh; do
  if "$s" --help > "$T/out" 2>&1 && [[ -s "$T/out" ]]; then :; else no "--help: $(basename "$s")"; fi
done
ok "--help of every script"

# ---------------------------------------------------------------- validate
run "validate: example is valid with --strict" "$SCRIPTS/propose-validate.sh" "$T/P1.json" --graph "$G" --root "$R" --strict
"$SCRIPTS/propose-validate.sh" "$T/P1.json" --graph "$G" --root "$R" --format json > "$T/v.json"
jqt "validate: json counts" "$T/v.json" '.counts == {errors: 0, warnings: 0, infos: 0}'
run "validate: CodeAtlas proposal read leniently" "$SCRIPTS/propose-validate.sh" "$EX/codeatlas-proposal.json" --graph "$G" --root "$R"
has "validate: CodeAtlas notice" "read leniently" "$T/out"

expect_invalid "invalid: no format" "format is missing" "$(mk format 'del(.format)')"
expect_invalid "invalid: status" "status must be one of" "$(mk status '.status = "done"')"
expect_invalid "invalid: duplicate seq" "duplicate seq 1" "$(mk seq '.changes[1].seq = 1')"
expect_invalid "invalid: unknown step" "step S9 is not in plan.steps" "$(mk step '.changes[0].step = "S9"')"
expect_invalid "invalid: unknown op" "unknown op 'patch'" "$(mk op '.changes[0].op = "patch"')"
expect_invalid "invalid: add without kind" "add needs kind" "$(mk kind 'del(.changes[1].kind)')"
expect_invalid "invalid: add of an existing node" "already exists in the graph" "$(mk exists '.changes[1].node = "src/lib/cart.ts::Cart"')"
expect_invalid "invalid: modify of an unknown node" "unknown node src/lib/pricing.ts::quot" "$(mk unknown '.changes[7].node = "src/lib/pricing.ts::quot"')"
expect_invalid "invalid: parent not added" "parent src/lib/coupons.ts of src/lib/coupons.ts::Coupon does not exist" "$(mk parent 'del(.changes[0])')"
expect_invalid "invalid: move without to" "move needs to" "$(mk move '.changes[7].op = "move"')"
expect_invalid "invalid: remove of a missing edge" "no such edge" \
  "$(mk edge '.changes[5] = {seq: 6, step: "S2", op: "remove_edge", edge: {from: "src/lib/cart.ts", to: "src/lib/pricing.ts", relation: "imports"}, rationale: "x"}')"
expect_invalid "invalid: unknown relation" "unknown relation" "$(mk rel '.changes[5].edge.relation = "pokes"')"
expect_invalid "invalid: EARS id" "is not an EARS id" "$(mk ears '.intent.requirements += ["cart4"]')"
expect_invalid "invalid: template placeholder" "unfilled template placeholder" "$(mk tpl '.intent.why = "{{Why}}"')"
expect_invalid "pdl: odd indentation" "indentation must be a multiple of 2" "$(mk pdl1 '.changes[7].lld.pdl[2] = "   SET discount = 1"')"
expect_invalid "pdl: indent without a block" "the line above does not open a block" "$(mk pdl2 '.changes[7].lld.pdl[6] = "  " + .changes[7].lld.pdl[6]')"
expect_invalid "pdl: ELSE without IF" "ELSE must follow an IF" "$(mk pdl3 '.changes[7].lld.pdl[1] = "SET x = 1"')"
expect_invalid "pdl: block without keyword" "must start with IF, ELSE IF, ELSE" "$(mk pdl4 '.changes[6].lld.pdl[1] = "When the coupon is missing:"')"
expect_invalid "pdl: TRY without CATCH" "TRY needs a CATCH or FINALLY" "$(mk pdl5 '.changes[4].lld.pdl = ["TRY:", "  SET x = CALL findCoupon(code)", "RETURN x"]')"
expect_invalid "pdl: empty block" "empty block" "$(mk pdl6 '.changes[4].lld.pdl = ["IF code is empty:", "RETURN nothing"]')"
expect_invalid "pdl: FOR EACH without IN" "FOR EACH <item> IN <collection>" "$(mk pdl7 '.changes[4].lld.pdl = ["FOR EACH coupon:", "  RETURN coupon"]')"
expect_invalid "warning (strict): verifies outside requirements" "which intent.requirements does not list" "$(mk w1 '.plan.tests[0].verifies = ["CART-009"]')" --strict
expect_invalid "warning (strict): requirement not in docs/ears" "CART-777 is not in docs/ears" "$(mk w2 '.intent.requirements += ["CART-777"] | .plan.tests[0].verifies += ["CART-777"]')" --strict
expect_invalid "warning (strict): unresolved CALL target" "applyDiscount is neither in the graph" "$(mk w3 '.changes[7].lld.pdl[2] = "  SET discount = CALL applyDiscount(couponCode)"')" --strict
expect_invalid "warning (strict): code in PDL" "looks like implementation code" "$(mk w4 '.changes[7].lld.pdl[5] = "RETURN total && label;"')" --strict
expect_invalid "warning (strict): ambiguous target" "ambiguous" "$(mk w5 '.changes[7].lld.pdl[0] = "SET n = CALL size()"')" --strict
run "validate: implemented proposal skips graph ids" "$SCRIPTS/propose-validate.sh" "$(mk hist '.status = "implemented" | .changes[1].node = "src/lib/cart.ts::Cart"')" --graph "$G" --root "$R"
has "validate: implemented notice" "ids are not checked against the current graph" "$T/out"

# ---------------------------------------------------------------- impact
"$SCRIPTS/propose-impact.sh" "$T/P1.json" --graph "$G" --root "$R" --json > "$T/impact.json"
jqt "impact: seed is quote" "$T/impact.json" '[.seeds[].id] == ["src/lib/pricing.ts::quote"]'
jqt "impact: direct dependents" "$T/impact.json" \
  '([.dependents[] | select(.distance == 1) | .id] | sort) == ["src/lib/pricing.test.ts", "src/lib/pricing.ts::demo", "src/ui/Summary.tsx::Summary", "src/ui/legacy.js::Legacy.run"]'
jqt "impact: two hops" "$T/impact.json" 'any(.dependents[]; .id == "src/ui/legacy.js::helper" and .distance == 2)'
jqt "impact: tests" "$T/impact.json" '.tests.files == ["src/lib/pricing.test.ts"]'
jqt "impact: requirements" "$T/impact.json" '([.requirements[].id] | sort) == ["CART-001", "CART-002", "CART-004", "CART-005"]'
jqt "impact: test name match" "$T/impact.json" '.requirements[] | select(.id == "CART-002") | .why == ["verified by an affected test"]'
"$SCRIPTS/propose-impact.sh" "$T/P1.json" --graph "$G" --root "$R" --depth 1 --json > "$T/impact1.json"
jqt "impact: --depth 1" "$T/impact1.json" 'all(.dependents[]; .distance == 1)'
jq '.changes = [{seq: 1, step: "S1", op: "remove", node: "src/lib/money.ts::roundCents", rationale: "x"}]' "$T/P1.json" > "$T/rm.json"
"$SCRIPTS/propose-impact.sh" "$T/rm.json" --graph "$G" --root "$R" --json > "$T/impact-rm.json"
jqt "impact: remove reaches callers" "$T/impact-rm.json" 'any(.dependents[]; .id == "src/lib/pricing.ts::computeTax")'
jqt "impact: remove reaches importers" "$T/impact-rm.json" 'any(.dependents[]; .id == "src/lib/cart.ts") and any(.dependents[]; .id == "src/lib/pricing.ts")'
"$SCRIPTS/propose-impact.sh" "$T/P1.json" --graph "$G" --root "$R" > "$T/impact.md"
has "impact: markdown" "### Tests to run" "$T/impact.md"

# ---------------------------------------------------------------- conformance
check() { (cd "$R" && "$SCRIPTS/propose-check.sh" "$@"); }
cp "$FIX/impl-full/src/lib/"*.ts "$R/src/lib/"
check "$T/P1.json" --format json > "$T/c-full.json"
jqt "check full: 8/8 done" "$T/c-full.json" '.counts.planned == 8 and .counts.done == 8 and .score == 1'
jqt "check full: planned calls present" "$T/c-full.json" '[.changes[] | .planned[] | .check] | all(. == "present") and length == 7'
jqt "check full: nothing unplanned" "$T/c-full.json" '.unplanned == [] and .unplanned_edges == [] and .ok'
run "check full: --strict passes" check "$T/P1.json" --strict
check "$T/P1.json" --format md > "$T/c-full.md"
has "check: markdown" "## Conformance: P-0001" "$T/c-full.md"

reset_tree
cp "$FIX/impl-full/src/lib/coupons.ts" "$R/src/lib/"
cp "$FIX/impl-partial/src/lib/cart.ts" "$R/src/lib/"
check "$T/P1.json" --format json > "$T/c-part.json"
jqt "check partial: applyCoupon partial" "$T/c-part.json" \
  '.changes[] | select(.seq == 7) | .status == "partial" and ([.planned[] | select(.check == "missing") | .target] == ["src/lib/money.ts::roundCents"])'
jqt "check partial: quote missing" "$T/c-part.json" '.changes[] | select(.seq == 8) | .status == "missing"'
jqt "check partial: score 6/8" "$T/c-part.json" '.counts.done == 6 and .counts.partial == 1 and .counts.missing == 1 and .score == 0.75'
if check "$T/P1.json" --strict > "$T/out" 2>&1; then no "check partial: --strict fails"; else ok "check partial: --strict fails"; fi

reset_tree
cp "$FIX/impl-full/src/lib/"*.ts "$R/src/lib/"
cp "$FIX/impl-unplanned/src/lib/money.ts" "$R/src/lib/"
check "$T/P1.json" --format json > "$T/c-unpl.json"
jqt "check unplanned: formatCents reported" "$T/c-unpl.json" '[.unplanned[].id] == ["src/lib/money.ts::formatCents"] and .counts.done == 8 and (.ok | not)'
if check "$T/P1.json" --strict > "$T/out" 2>&1; then no "check unplanned: --strict fails"; else ok "check unplanned: --strict fails"; fi

reset_tree
cp "$FIX/impl-full/src/lib/"*.ts "$R/src/lib/"
awk '{ print } /const total =/ { print "  const audit = money.roundCents(total);" }' "$R/src/lib/pricing.ts" > "$T/pricing.ts"
cp "$T/pricing.ts" "$R/src/lib/pricing.ts"
check "$T/P1.json" --format json > "$T/c-edge.json"
jqt "check unplanned edge: quote calls roundCents" "$T/c-edge.json" \
  '.unplanned_edges == [{from: "src/lib/pricing.ts::quote", relation: "calls", to: "src/lib/money.ts::roundCents", source_changed: true}] and .unplanned == [] and .counts.done == 8'

reset_tree
cp "$FIX/impl-full/src/lib/"*.ts "$R/src/lib/"
gitq add -A
gitq commit -qm impl
IMPL=$(gitq rev-parse --short HEAD)
gitq checkout -q "$BASE" -- src
check "$T/P1.json" --head "$IMPL" --format json > "$T/c-head.json"
jqt "check --head REV: 8/8 from the commit" "$T/c-head.json" '.counts.done == 8 and .head.rev == "'"$IMPL"'" and .ok'
gitq checkout -q "$IMPL" -- src
jq '.changes += [{seq: 9, step: "S2", op: "add", node: "src/lib/cart.ts::Cart.subtotal", kind: "method", rationale: "x"}]' "$T/P1.json" > "$T/stale.json"
check "$T/stale.json" --base "$BASE" --format json > "$T/c-stale.json"
jqt "check: stale when the base already has the node" "$T/c-stale.json" '.changes[] | select(.seq == 9) | .status == "stale"'

# ---------------------------------------------------------------- markdown
"$SCRIPTS/propose-md.sh" "$T/P1.json" --root "$R" > "$T/p1.md"
has "md: PDL block" '```pdl' "$T/p1.md"
has "md: PDL line" "SET coupon = CALL src/lib/coupons.ts::findCoupon(code)" "$T/p1.md"
has "md: requirement text" "**CART-004** — When the shopper enters a valid coupon code" "$T/p1.md"
has "md: tests table" "| T4 | integration |" "$T/p1.md"
mkdir -p "$T/props"
cp "$T/P1.json" "$T/props/P-0001-coupon.json"
cat > "$T/props/P-0001.review.json" <<'EOF'
{ "format": "aastack.review/v1", "proposal": "P-0001", "reviewer": "reviewer", "reviewed": "2026-01-01T10:00:00Z",
  "decisions": [ { "seq": 4, "decision": "reject", "comment": "Load the coupons from config." }, { "seq": 7, "decision": "accept" } ] }
EOF
"$SCRIPTS/propose-md.sh" "$T/props/P-0001-coupon.json" --root "$R" > "$T/p1r.md"
has "md: review found beside the proposal" "❌ rejected" "$T/p1r.md"
has "md: review comment" "Load the coupons from config." "$T/p1r.md"

# ---------------------------------------------------------------- import
"$SCRIPTS/propose-import.sh" "$EX/codeatlas-proposal.json" --graph "$G" --root "$R" --id P-0002 --out "$T/P2.json" > /dev/null 2> "$T/import.err"
jqt "import: aastack format and id" "$T/P2.json" '.format == "aastack.proposal/v1" and .id == "P-0002"'
jqt "import: file added before its symbols" "$T/P2.json" '.changes[0] | .op == "add" and .node == "src/lib/coupons.ts" and .kind == "file"'
jqt "import: code moved to legacy_code" "$T/P2.json" '[.changes[] | select(.legacy_code != null)] | length == 7'
jqt "import: ops mapped" "$T/P2.json" '([.changes[].op] | unique) == ["add", "add_edge", "modify"]'
jqt "import: test nodes become plan tests" "$T/P2.json" '(.plan.tests | length) == 5 and ([.changes[] | select(.kind == "test")] | length) == 0'
has "import: warns about embedded code" "moved to legacy_code" "$T/import.err"
run "import: result validates" "$SCRIPTS/propose-validate.sh" "$T/P2.json" --graph "$G" --root "$R"
jq -L "$SKILL/lib" 'include "proposal"; normalize' "$T/P2.json" > "$T/P2n.json"
if cmp -s <(jq -S . "$T/P2.json") <(jq -S . "$T/P2n.json"); then ok "import: round trip is stable"; else no "import: round trip is stable"; fi
if "$SCRIPTS/propose-import.sh" "$T/P2.json" > "$T/out" 2>&1; then no "import: refuses an aastack proposal"; else ok "import: refuses an aastack proposal"; fi
jq --arg rev "$BASE" '.base.rev = $rev' "$T/P2.json" > "$T/P2b.json"
check "$T/P2b.json" --format json > "$T/c-p2.json"
jqt "import: imported proposal conforms" "$T/c-p2.json" '.counts.done == .counts.planned and .counts.na == 1 and .unplanned == [] and .unplanned_edges == []'

# ---------------------------------------------------------------- new and list
n1=$(cd "$R" && "$SCRIPTS/propose-new.sh" --title "Coupon codes at checkout" --requirement CART-004)
n2=$(cd "$R" && "$SCRIPTS/propose-new.sh" --title "Second change")
if [[ "$n1" == "$R/docs/proposals/P-0001-coupon-codes-at-checkout.json" && "$n2" == "$R/docs/proposals/P-0002-second-change.json" ]]; then ok "new: ids and slugs"
else no "new: ids and slugs" "$n1 $n2"; fi
jqt "new: filled fields" "$n1" '.id == "P-0001" and .base.rev == "'"$(gitq rev-parse --short HEAD)"'" and .intent.requirements == ["CART-004"] and .status == "draft"'
expect_invalid "new: placeholders fail validation" "unfilled template placeholder" "$n1"
(cd "$R" && "$SCRIPTS/propose-list.sh" --json) > "$T/list.json"
jqt "list: both proposals" "$T/list.json" '[.[].id] == ["P-0001", "P-0002"] and all(.[]; .status == "draft")'

# ---------------------------------------------------------------- schemas (when python3 has jsonschema)
if command -v python3 > /dev/null 2>&1 && python3 -c 'import jsonschema' > /dev/null 2>&1; then
  if python3 -I - "$SKILL/schema" "$T/P1.json" "$T/P2.json" "$T/props/P-0001.review.json" > "$T/out" 2>&1 <<'EOF'
import json, sys, jsonschema
d, p1, p2, rv = sys.argv[1:5]
ps = json.load(open(d + "/aastack.proposal.v1.schema.json")); rs = json.load(open(d + "/aastack.review.v1.schema.json"))
V = jsonschema.Draft202012Validator
V.check_schema(ps); V.check_schema(rs)
bad = [e.message for f in (p1, p2) for e in V(ps).iter_errors(json.load(open(f)))]
bad += [e.message for e in V(rs).iter_errors(json.load(open(rv)))]
broken = json.load(open(p1)); del broken["changes"][1]["kind"]
if not list(V(ps).iter_errors(broken)): bad.append("an add without kind passed the schema")
print("\n".join(bad)); sys.exit(1 if bad else 0)
EOF
  then ok "schemas: examples and review validate"; else no "schemas: examples and review validate" "$(cat "$T/out")"; fi
else
  printf 'skip schemas (python3 jsonschema not installed)\n'
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
