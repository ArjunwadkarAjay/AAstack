#!/usr/bin/env bash
# Tests for the aa-docs skill: docs-check on a good and a bad tree, docs-init, docs-add-domain,
# docs-adr, docs-trace and docs-coverage on a hand-written graph.json.
#
#   skills/aa-docs/tests/run.sh            run everything
#   AA_TEST_TMP=/some/dir run.sh           put the scratch repos there (default: a mktemp dir)
#   AA_TEST_KEEP=1 run.sh                  keep the scratch repos for a look afterwards
#
# Exits non-zero when a test fails.
set -eo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd "$HERE/.." && pwd)
S="$SKILL/scripts"
FIX="$HERE/fixtures"

case "${1:-}" in -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
command -v jq >/dev/null 2>&1 || { echo "tests need jq" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "tests need git" >&2; exit 2; }

if [[ -n "${AA_TEST_TMP:-}" ]]; then
  mkdir -p "$AA_TEST_TMP"
  W=$(mktemp -d "$AA_TEST_TMP/aa-docs.XXXXXX")
else
  W=$(mktemp -d "${TMPDIR:-/tmp}/aa-docs.XXXXXX")
fi
cleanup() {
  if [[ -n "${AA_TEST_KEEP:-}" || "${fail:-0}" -gt 0 ]]; then echo "scratch repos and failure logs kept in $W" >&2; return 0; fi
  rm -rf "$W"
}
trap cleanup EXIT
export GIT_AUTHOR_NAME=ArjunwadkarAjay GIT_COMMITTER_NAME=ArjunwadkarAjay
export GIT_AUTHOR_EMAIL=aastack@example.invalid GIT_COMMITTER_EMAIL=aastack@example.invalid
export NO_COLOR=1

pass=0; fail=0; failed=""
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() {
  fail=$((fail + 1)); failed="$failed
  - $1"; printf '  FAIL %s\n' "$1"
  [[ -z "${2:-}" ]] || { printf '%s\n' "$2" > "$W/fail-$fail.log"; printf '%s\n' "$2" | sed 's/^/       /' | head -40; }
}
section() { printf '\n%s\n' "$1"; }

# run CMD...: run with a timeout when one is available; sets OUT (stdout+stderr) and RC.
run() {
  local t=""
  command -v timeout >/dev/null 2>&1 && t="timeout 120"
  set +e
  OUT=$($t "$@" 2>&1)
  RC=$?
  set -e
}
expect_rc() { if [[ "$RC" == "$1" ]]; then ok "$2"; else bad "$2 (exit $RC, wanted $1)" "$OUT"; fi; }
expect_in() { if printf '%s\n' "$OUT" | grep -F -q -- "$1"; then ok "$2"; else bad "$2 (no \"$1\")" "$OUT"; fi; }
expect_not_in() { if printf '%s\n' "$OUT" | grep -F -q -- "$1"; then bad "$2 (found \"$1\")" "$OUT"; else ok "$2"; fi; }
file_has() { if grep -F -q -- "$2" "$1" 2>/dev/null; then ok "$3"; else bad "$3 (no \"$2\" in ${1#"$W"/})" "$(cat "$1" 2>/dev/null)"; fi; }

# repo NAME [FIXTURE...]: copy fixtures (in order) into $W/NAME, make it a git repo with one commit.
repo() {
  local d="$W/$1"; shift
  mkdir -p "$d"
  local f
  for f in "$@"; do cp -R "$FIX/$f/." "$d/"; done
  (cd "$d" && git init -q . && git add -A && git commit -q -m fixture --allow-empty)
  printf '%s\n' "$d"
}

# ---------------------------------------------------------------------------------------------
section "scripts"
for s in "$S"/docs-*.sh; do
  n=$(basename "$s")
  if [[ -x "$s" ]]; then ok "$n is executable"; else bad "$n is not executable"; fi
  run bash "$s" --help
  if [[ "$RC" == 0 && "$OUT" == *"--"* ]]; then ok "$n --help"; else bad "$n --help (exit $RC)" "$OUT"; fi
  run bash -n "$s"
  expect_rc 0 "$n parses"
done
run bash "$S/docs-check.sh" --no-such-flag
expect_rc 2 "unknown flag is a usage error"

# bash 3.2 compatibility: no bash-4-only constructs in the scripts and the library.
hits=$(grep -n -E '\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)|declare -A|mapfile|readarray|&>>|sed -i|readlink -f|find [^|]*-printf|xargs -r|grep -[A-Za-z]*P' \
  "$S"/*.sh "$SKILL"/lib/*.sh "$HERE/run.sh" | grep -v 'hits=' || true)
if [[ -z "$hits" ]]; then ok "no bash-4-only constructs"; else bad "bash-4-only constructs" "$hits"; fi

# ---------------------------------------------------------------------------------------------
section "docs-check: good tree"
G=$(repo good good)
(cd "$G" && bash "$S/docs-trace.sh" >/dev/null 2>&1 && git add -A && git commit -q -m trace)
run bash -c "cd '$G' && bash '$S/docs-check.sh'"
expect_rc 0 "good tree passes"
expect_in "0 error(s), 0 warning(s)" "good tree has no findings"
expect_in "2 domain(s), 7 requirement(s), 2 use case(s)" "good tree counts"
run bash "$S/docs-check.sh" --root "$G" --strict
expect_rc 0 "good tree passes --strict"
run bash -c "cd '$G/src' && bash '$S/docs-check.sh'"
expect_rc 0 "check works from a subdirectory"
run bash "$S/docs-check.sh" --root "$G" --format json
if [[ "$RC" == 0 ]] && printf '%s\n' "$OUT" | sed -n '/^{/,$p' | jq -e '.errors == 0 and .warnings == 0 and .counts.requirements == 7' >/dev/null; then
  ok "json report"; else bad "json report" "$OUT"; fi

# Graph-backed symbol citations: a fresh graph knows definitions, a stale one falls back to grep.
rev=$(cd "$G" && git rev-parse --short HEAD)
mkdir -p "$G/.aastack/out"
jq --arg rev "$rev" '.meta.rev = $rev' "$FIX/graph.json" > "$G/.aastack/out/graph.json"
printf '\nThe subtotal folds the lines (`src/cart/cart.ts::reduce`).\n' >> "$G/docs/architecture.md"
run bash "$S/docs-check.sh" --root "$G"
expect_rc 0 "text-only symbol is a warning"
expect_in "[cite-symbol-text]" "graph tells a definition from a mention"
jq '.meta.rev = "0000000"' "$FIX/graph.json" > "$W/stale-graph.json"
run bash "$S/docs-check.sh" --root "$G" --graph "$W/stale-graph.json"
expect_in "is not from HEAD" "stale graph is reported"
expect_not_in "[cite-symbol-text]" "stale graph falls back to text search"
printf '\nGone (`src/cart/cart.ts::Cart.remove`).\n' >> "$G/docs/architecture.md"
run bash "$S/docs-check.sh" --root "$G"
expect_rc 1 "missing symbol fails"
expect_in "[cite-symbol] \`src/cart/cart.ts::Cart.remove\`" "missing symbol is named"
(cd "$G" && git checkout -q -- docs/architecture.md)

# ---------------------------------------------------------------------------------------------
section "docs-check: bad tree"
B=$(repo bad good bad)
rm "$B/docs/ears/checkout.md"
run bash "$S/docs-check.sh" --root "$B"
expect_rc 1 "bad tree fails"
want_error="domain-file domain-dup domain-code domain-orphan ears-id ears-id-dup ears-id-code ears-pattern
ears-shape ears-shall verified-missing uc-field uc-id-dup uc-id-code uc-ext-step uc-steps cite-symbol cite-line
cite-path c4-mermaid ref-unknown ref-step link-broken"
want_warning="domain-meta domain-modules terms-dup terms-domain ears-then ears-weak ears-source ears-status
verified-none verified-manual uc-level uc-none trace-stale trace-unknown-id"
for r in $want_error; do expect_in "error: [$r]" "error $r"; done
for r in $want_warning; do expect_in "warning: [$r]" "warning $r"; done
expect_in "docs/ears/cart.md:9: error: [ears-pattern] CART-004" "error has file and line"
expect_in "UC-CART-01 has no step 9" "step reference is checked"
expect_in "extension 5a refers to step 5" "extension must hang off a step"
expect_not_in "extension 5a1" "nested extension step is not reported twice"
expect_not_in "CART-012: unknown Pattern" "TBD/manual rows are not shape errors"
run bash "$S/docs-check.sh" --root "$B" --format github
expect_in "::error file=docs/ears/cart.md,line=6,title=docs ears-id-dup::" "github annotations"
run bash "$S/docs-check.sh" --root "$B" --format json
if printf '%s\n' "$OUT" | sed -n '/^{/,$p' | jq -e '.errors > 30 and (.diagnostics | map(.rule) | index("ears-shape") != null)' >/dev/null; then
  ok "json diagnostics"; else bad "json diagnostics" "$OUT"; fi
run bash "$S/docs-check.sh" --root "$B" --exclude 'docs/app-flows/payments.md'
expect_not_in "[domain-orphan]" "--exclude skips a file"

# ---------------------------------------------------------------------------------------------
section "docs-init and docs-add-domain"
F="$W/fresh"
mkdir -p "$F/src/cart" "$F/svc/api" "$F/.github/workflows"
printf '{"name":"x"}\n' > "$F/package.json"
printf 'export const a = 1;\n' > "$F/src/cart/a.ts"
printf 'def f():\n    pass\n' > "$F/svc/api/main.py"
printf 'module example.com/api\n' > "$F/svc/api/go.mod"
printf 'on: push\n' > "$F/.github/workflows/ci.yml"
(cd "$F" && git init -q . && git add -A && git commit -q -m init)
run bash "$S/docs-init.sh" --root "$F" --system Shop
expect_rc 0 "init"
for p in README.md terms.md c4-l1-context.md c4-l2-containers.md techstack.md architecture.md testcases.md \
  adr/0001-record-architecture-decisions.md; do
  if [[ -s "$F/docs/$p" ]]; then ok "init wrote $p"; else bad "init wrote $p"; fi
done
file_has "$F/docs/terms.md" "# Terms — Shop" "system name in terms.md"
file_has "$F/docs/techstack.md" "| TypeScript | 1 |" "languages table"
file_has "$F/docs/techstack.md" '`svc/api/go.mod` | Go module' "manifests table"
file_has "$F/docs/testcases.md" "<!-- aa:trace:start -->" "trace markers"
if grep -q '{{' "$F"/docs/*.md; then bad "init left {{...}} placeholders" "$(grep -n '{{' "$F"/docs/*.md)"; else ok "no template placeholders left"; fi
run bash "$S/docs-check.sh" --root "$F"
expect_rc 0 "a fresh scaffold has warnings only"
expect_in "[domain-none]" "fresh scaffold asks for a domain"
expect_in "[todo]" "fresh scaffold lists placeholders"
printf 'changed\n' >> "$F/docs/terms.md"
run bash "$S/docs-init.sh" --root "$F"
expect_in "kept" "init keeps existing pages"
file_has "$F/docs/terms.md" "changed" "existing page untouched"

run bash "$S/docs-add-domain.sh" --root "$F" --name Cart --code CART --desc "Holds the products a shopper wants to buy." --modules 'src/cart/**' --meta owner=team-shop
expect_rc 0 "add-domain"
if [[ -f "$F/docs/ears/cart.md" && -f "$F/docs/app-flows/cart.md" ]]; then ok "add-domain wrote both files"; else bad "add-domain wrote both files"; fi
file_has "$F/docs/terms.md" '| Cart | CART | Holds the products a shopper wants to buy. | `src/cart/**` | [ears/cart.md](ears/cart.md) | [app-flows/cart.md](app-flows/cart.md) | owner=team-shop |' "row in the Domains table"
file_has "$F/docs/ears/cart.md" "| CART-001 |" "first requirement id"
file_has "$F/docs/app-flows/cart.md" "## UC-CART-01:" "first use case id"
run bash "$S/docs-add-domain.sh" --root "$F" --name "Order Fulfilment" --code OF
expect_rc 0 "second domain"
file_has "$F/docs/terms.md" "[ears/order-fulfilment.md](ears/order-fulfilment.md)" "slug from a two-word name"
rows=$(awk '/^\| (Cart|Order Fulfilment) \|/ { n++ } END { print n + 0 }' "$F/docs/terms.md")
if [[ "$rows" == 2 ]]; then ok "rows go into one table"; else bad "rows go into one table ($rows)" "$(cat "$F/docs/terms.md")"; fi
run bash "$S/docs-add-domain.sh" --root "$F" --name Basket --code CART
expect_rc 1 "duplicate code is refused"
expect_in "already used by domain Cart" "duplicate code message"
run bash "$S/docs-add-domain.sh" --root "$F" --name Bad --code cart
expect_rc 2 "lower-case code is refused"
run bash "$S/docs-check.sh" --root "$F"
expect_rc 0 "scaffold with domains has warnings only"
expect_in "2 domain(s), 2 requirement(s), 2 use case(s)" "new domains are counted"
expect_not_in "[trace-stale]" "add-domain refreshes the trace"

run bash "$S/docs-adr.sh" --root "$F" --title "Use PostgreSQL for orders" --supersedes 1
expect_rc 0 "adr"
file_has "$F/docs/adr/0002-use-postgresql-for-orders.md" "# 2. Use PostgreSQL for orders" "adr number and title"
file_has "$F/docs/adr/0002-use-postgresql-for-orders.md" "Supersedes [ADR 1](0001-record-architecture-decisions.md)." "adr supersedes link"
run bash "$S/docs-adr.sh" --root "$F" --title x --supersedes 9
expect_rc 1 "superseding a missing ADR fails"

# ---------------------------------------------------------------------------------------------
section "docs-trace"
T=$(repo trace good)
run bash "$S/docs-trace.sh" --root "$T" --check
expect_rc 1 "empty matrix is stale"
run bash "$S/docs-trace.sh" --root "$T"
expect_rc 0 "trace writes the matrix"
expect_in "7 requirement(s), 6 tested, 1 withdrawn" "trace summary"
file_has "$T/docs/testcases.md" '| [CART-002](ears/cart.md) | Cart | `tests/cart.test.ts::keeps the subtotal` | tested |' "test name resolved"
file_has "$T/docs/testcases.md" '| [CHK-001](ears/checkout.md) | Checkout | `tests/test_checkout.py:4` | tested |' "id tag in a test name"
file_has "$T/docs/testcases.md" '| [CART-004](ears/cart.md) | Cart | — | withdrawn |' "withdrawn row"
file_has "$T/docs/testcases.md" "## Strategy" "text outside the markers is kept"
cp "$T/docs/testcases.md" "$W/tc-before.md"
run bash "$S/docs-trace.sh" --root "$T"
if cmp -s "$T/docs/testcases.md" "$W/tc-before.md"; then ok "trace is idempotent"; else bad "trace is idempotent" "$(diff "$W/tc-before.md" "$T/docs/testcases.md")"; fi
run bash "$S/docs-trace.sh" --root "$T" --check
expect_rc 0 "fresh matrix passes --check"
run bash "$S/docs-trace.sh" --root "$T" --format json
if printf '%s\n' "$OUT" | jq -e '(.requirements | length) == 7 and (.requirements[0].tests == ["tests/cart.test.ts"]) and (.unknownIds == [])' >/dev/null; then
  ok "trace json"; else bad "trace json" "$OUT"; fi
printf '\ndef test_chk_042_unknown():\n    pass\n' >> "$T/tests/test_checkout.py"
run bash "$S/docs-trace.sh" --root "$T" --stdout
expect_in "CHK-042" "test citing an unknown id is listed"
printf 'stray <!-- aa:trace:start -->\n' >> "$T/docs/testcases.md"
run bash "$S/docs-trace.sh" --root "$T"
expect_rc 1 "two start markers are refused"

# ---------------------------------------------------------------------------------------------
section "docs-coverage"
C="$G"
run bash "$S/docs-coverage.sh" --root "$C" --graph "$FIX/graph.json"
expect_rc 0 "coverage"
expect_in "4 of 7 documented (57.1%)" "exported symbols, implicit and external skipped"
expect_in "TypeScript           4        6     66.7%" "by language"
run bash "$S/docs-coverage.sh" --root "$C" --graph "$FIX/graph.json" --list
expect_in "src/checkout/quote.ts:4 function placeOrder" "undocumented list"
expect_not_in "Cart.lines" "private members are skipped"
run bash "$S/docs-coverage.sh" --root "$C" --graph "$FIX/graph.json" --all --format json
if printf '%s\n' "$OUT" | jq -e '.total == 8 and .documented == 4 and .coverage == 50' >/dev/null; then ok "--all json"; else bad "--all json" "$OUT"; fi
run bash "$S/docs-coverage.sh" --root "$C" --graph "$FIX/graph.json" --kinds function --format json
if printf '%s\n' "$OUT" | jq -e '.total == 3 and .documented == 1' >/dev/null; then ok "--kinds"; else bad "--kinds" "$OUT"; fi
run bash "$S/docs-coverage.sh" --root "$C" --graph "$FIX/graph.json" --min 60
expect_rc 1 "--min fails below the threshold"
run bash "$S/docs-coverage.sh" --root "$C" --graph "$FIX/graph.json" --min 50
expect_rc 0 "--min passes at the threshold"
run bash "$S/docs-coverage.sh" --root "$C" --graph "$W/none.json"
expect_rc 2 "missing graph is a usage error"

# ---------------------------------------------------------------------------------------------
printf '\n%d passed, %d failed\n' "$pass" "$fail"
if [[ "$fail" -gt 0 ]]; then printf 'failed:%s\n' "$failed"; exit 1; fi
