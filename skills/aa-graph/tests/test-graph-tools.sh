#!/usr/bin/env bash
# test-graph-tools.sh — tests for graph-query.sh, graph-check.sh and graph-serve.sh.
# Uses the TypeScript fixture (built here) and the hand-written graphs in tests/tools/.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
S="$HERE/../scripts"
T="$HERE/tools"
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
aa_need jq
aa_tmpdir tmp

pass=0; fail=0
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '%s\n' "$2" | head -n 25 | sed 's/^/     /'; return 0; }

# expect DESC CODE [PATTERN|!PATTERN ...] -- CMD ...
#   CMD must exit with CODE; its output (stdout and stderr) must contain every PATTERN and no !PATTERN.
expect() {
  local desc="$1" code="$2"; shift 2
  local pats=() out rc=0 p
  while (($#)) && [[ "$1" != "--" ]]; do pats+=("$1"); shift; done
  shift
  out=$("$@" 2>&1) || rc=$?
  if [[ "$rc" != "$code" ]]; then bad "$desc (exit $rc, want $code)" "$out"; return 0; fi
  for p in "${pats[@]}"; do
    if [[ "$p" == '!'* ]]; then
      if printf '%s\n' "$out" | grep -qF -- "${p#!}"; then bad "$desc (unexpected '${p#!}')" "$out"; return 0; fi
    elif ! printf '%s\n' "$out" | grep -qF -- "$p"; then bad "$desc (missing '$p')" "$out"; return 0; fi
  done
  pass=$((pass + 1))
}
# expect_json DESC JQ-FILTER [CODE] -- CMD ...   (exit CODE, default 0; stdout is JSON for which the filter is true)
expect_json() {
  local desc="$1" filter="$2" code=0; shift 2
  if [[ "$1" != "--" ]]; then code="$1"; shift; fi
  shift
  local out rc=0
  out=$("$@" 2>"$tmp/err") || rc=$?
  if [[ "$rc" != "$code" ]]; then bad "$desc (exit $rc, want $code)" "$(cat "$tmp/err")"; return 0; fi
  if printf '%s' "$out" | jq -e "$filter" >/dev/null 2>&1; then pass=$((pass + 1)); else bad "$desc ($filter)" "$out"; fi
}

bash "$S/graph-build.sh" "$HERE/fixtures/typescript" --out "$tmp/g.json" --quiet >/dev/null
q() { bash "$S/graph-query.sh" --graph "$tmp/g.json" "$@"; }

# ------------------------------------------------------------------ graph-build: minified files
mkdir -p "$tmp/mini"
printf 'export function kept() { return 1; }\n' > "$tmp/mini/app.js"
awk 'BEGIN { s = "export function dropped() { return 2; }"; while (length(s) < 300) s = s " var x=1;"; print s }' > "$tmp/mini/bundle.min.js"
expect "a file with a too long line is listed but not scanned" 0 "not scanning 1 minified" "bundle.min.js" -- \
  env AASTACK_GRAPH_MAX_LINE=200 bash "$S/graph-build.sh" "$tmp/mini" --out "$tmp/mini.json"
expect_json "its file node stays, its symbols do not" \
  '([.nodes[] | select(.kind == "file") | .id] | index("bundle.min.js") != null) and ([.nodes[] | .name] | index("kept") != null and index("dropped") == null)' -- cat "$tmp/mini.json"
c() { bash "$S/graph-check.sh" "$@"; }

# ------------------------------------------------------------------ graph-query: find / node
expect "find ranks the exact name first" 0 "src/lib/money.ts::roundCents" -- q find round
expect "find --limit and --kind" 0 "src/lib/cart.ts::Cart" "!src/lib/cart.ts::Base" -- q find cart --kind class --limit 1
expect "find without matches" 0 "no matches" -- q find zzzz
expect "node shows incoming calls" 0 "calls <- src/lib/pricing.ts::computeTax" "calls <- src/lib/cart.ts::Cart.subtotal" -- q node roundCents
expect "node by partial path" 0 "class src/lib/cart.ts::Cart" "children (4)" "extends -> src/lib/cart.ts::Base" -- q node cart.ts::Cart
expect "an ambiguous name exits 2 with candidates" 2 "src/lib/cart.ts::Base.size" "src/lib/cart.ts::Cart.size" -- q node size
expect "an unknown name exits 1" 1 "no node matches 'nosuch'" -- q node nosuch

# ------------------------------------------------------------------ callers / callees
expect "callers depth 1" 0 "src/lib/pricing.ts::computeTax" "src/lib/cart.ts::Cart.subtotal" "src/lib/money.ts::formatCents" "!src/lib/pricing.ts::quote" \
  -- q callers roundCents --depth 1
expect "callers depth 2 reaches quote" 0 "2   src/lib/pricing.ts::quote" -- q callers roundCents
expect "callers of a class include its members' callers" 0 "src/lib/pricing.ts::demo  instantiates" "via src/lib/cart.ts::Cart.subtotal" -- q callers Cart --depth 1
expect "callees" 0 "src/lib/cart.ts::Cart.subtotal" "src/lib/money.ts::formatCents" "src/lib/pricing.ts::computeTax" -- q callees quote --depth 1
expect "callees include renders" 0 "src/ui/Summary.tsx::Row  renders [local]" -- q callees src/ui/Summary.tsx::Summary

# ------------------------------------------------------------------ impact
expect "impact reaches transitive callers" 0 "src/ui/Summary.tsx" "src/ui/legacy.js::Legacy.run" "src/lib/pricing.ts::demo" "0 test file(s)" -- q impact roundCents
expect "impact with --depth and --relations" 0 "src/lib/pricing.ts::computeTax" "!src/ui/Summary.tsx" -- q impact roundCents --depth 1 --relations calls
expect "impact of a file follows imports" 0 "src/lib/cart.ts" "src/lib/pricing.ts" -- q impact money.ts --depth 1
expect_json "impact --json" '(.files | length) == 5 and .tests == [] and (.symbols | map(.id) | index("src/lib/pricing.ts::quote")) != null' -- q --json impact roundCents

# ------------------------------------------------------------------ deps / path
expect "deps of a file" 0 "src/lib/money.ts  [resolved]" "ext:npm/zod  [external]" "src/lib/pricing.ts  line 2" "src/ui/Summary.tsx" "ext:npm/zod  ^3.22.0 (runtime)" \
  -- q deps cart.ts
expect "deps of a directory" 0 "deps of src/lib (dir" "src/ui/Summary.tsx" "src/ui/legacy.js" "members: object, string" -- q deps src/lib
expect "shortest path" 0 "(3 hop(s))" "--calls [import]--> src/lib/money.ts::roundCents" -- q path Summary roundCents
expect "no path exits 1" 1 "no path from src/lib/money.ts::roundCents" -- q path roundCents Summary
expect "path through containment" 0 "using containment" "--contains [contains]--> src/lib/cart.ts::Line" -- q path LineSchema Line
expect_json "path --json" '(.hops | length) == 3 and .hops[0].from == "src/ui/Summary.tsx::Summary"' -- q --json path Summary roundCents

# ------------------------------------------------------------------ stats / externals / orphans / context
expect "stats" 0 "nodes " "relations:" "top fan-in  (symbols): " "roundCents 3" -- q stats
expect "externals" 0 "ext:npm/zod  pkg:npm/zod" "members: object, string" "declared but never imported" -- q externals
expect "externals --eco" 0 "external modules (0)" -- q externals --eco pypi
expect "orphans" 0 "src/ui/legacy.js" "src/ui/Summary.tsx" "!src/lib/money.ts  (" -- q orphans
expect "context of a method" 0 "calls (1): roundCents (src/lib/money.ts) [import]" "used by (1): quote (src/lib/pricing.ts) [unique]" "in class Cart" \
  -- q context Cart.subtotal
expect "context of a file" 0 "file src/lib/cart.ts (TypeScript" "class Cart (6-11)" "imported by: src/lib/pricing.ts, src/ui/Summary.tsx" -- q context cart.ts
out=$(q context Cart --budget 3)
if [[ $(printf '%s\n' "$out" | wc -l | tr -d ' ') -le 3 ]] && printf '%s' "$out" | grep -qF "raise --budget"; then pass=$((pass + 1)); else bad "context respects --budget" "$out"; fi
expect_json "find --json" '.[0].id == "src/lib/money.ts::roundCents"' -- q --json find round
expect_json "node --json" '.node.kind == "class" and (.children | length) == 4' -- q --json node Cart

# ------------------------------------------------------------------ graph-query: arguments and default graph
expect "path needs two names" 1 "usage: graph-query.sh path" -- bash "$S/graph-query.sh" --graph "$tmp/g.json" path one
expect "unknown command" 1 "unknown command" -- bash "$S/graph-query.sh" --graph "$tmp/g.json" frobnicate
expect "bad --depth" 1 "whole number" -- q callers roundCents --depth x
expect "builds the default graph when missing" 0 "nodes " -- env AA_OUT="$tmp/out" bash "$S/graph-query.sh" --root "$HERE/fixtures/typescript" stats
[[ -f "$tmp/out/graph.json" ]] && pass=$((pass + 1)) || bad "default graph written to \$AA_OUT/graph.json"

# ------------------------------------------------------------------ graph-check
expect "file and dir cycles fail" 1 "file cycle (3 files): src/x/a.ts -> src/x/b.ts -> src/y/c.ts -> src/x/a.ts" "dir cycle (2 dirs): src/x -> src/y -> src/x" \
  -- c --graph "$T/cycle-graph.json"
expect "cycles outside --fail-on are warnings" 0 "[warn] cycles: 2" "result: passed" -- c --graph "$T/cycle-graph.json" --fail-on layers
printf '{"cycles": {"ignore": ["src/y/**"]}}\n' > "$tmp/ignore.json"
expect "cycles.ignore" 0 "[ok]   cycles: 0" -- c --graph "$T/cycle-graph.json" --config "$tmp/ignore.json"
expect "layer rules" 1 "[deny] src/domain/order.ts (layer domain) depends on src/infra/db.ts" "[order] src/infra/db.ts (layer infra) depends on src/ui/theme.ts" \
  "[denyExternal] src/domain/order.ts (layer domain) uses pkg:npm/express" "!uses pkg:npm/react" "![allow]" \
  -- c --graph "$T/layers-graph.json" --config "$T/layers.json" --fail-on layers
expect "github annotations" 1 "::error file=src/domain/order.ts,line=2,title=graph-check layers::" "::warning file=src/domain/order.ts" \
  -- c --graph "$T/layers-graph.json" --config "$T/layers.json" --fail-on layers --format github
expect_json "json report" '.ok == true and .failOn == [] and ([.violations[] | select(.rule == "deny")] | length) == 1 and all(.violations[]; .failing == false) and .stats.unresolvedImports == 2' \
  -- c --graph "$T/layers-graph.json" --config "$T/layers.json" --format json --fail-on none
expect_json "json report, failing" '.ok == false and ([.violations[] | select(.failing)] | map(.category) | unique) == ["layers"]' 1 \
  -- c --graph "$T/layers-graph.json" --config "$T/layers.json" --format json --fail-on layers
expect "--confidence drops edges of other tiers" 1 "[deny]" "[order]" "!denyExternal" \
  -- c --graph "$T/layers-graph.json" --config "$T/layers.json" --fail-on layers --confidence resolved
expect "--confidence rejects unknown tiers" 2 "unknown tier" -- c --graph "$T/layers-graph.json" --confidence maybe
expect "layer globs, allow and external patterns" 1 "[denyExternal] src/app/main.ts (layer app) uses pkg:npm/@aws-sdk/client-s3" \
  "[deny] src/core/deep/test/util.test.ts (layer tests)" "[allowExternal] src/web/view.ts (layer web) uses pkg:npm/lodash" \
  "[allow] src/web/view.ts (layer web) depends on src/app/main.ts" "!uses pkg:npm/react" "!depends on src/core/util.ts" \
  -- c --graph "$T/rules-graph.json" --config "$T/rules.json"
expect "fan-out limit" 1 "src/domain/order.ts depends on 2 files/modules (limit 1)" -- c --graph "$T/layers-graph.json" --max-fan-out 1 --fail-on fan-out
expect "fan-in limit" 1 "2 files depend on src/x/a.ts (limit 1)" -- c --graph "$T/cycle-graph.json" --max-fan-in 1 --fail-on fan-in
expect "unresolved imports under the limit" 0 "unresolved imports: 2 of 6 (33.3%), limit 50%" -- c --graph "$T/layers-graph.json" --max-unresolved 50% --fail-on unresolved
expect "unresolved imports over the limit" 1 "2 of 6 imports are unresolved" -- c --graph "$T/layers-graph.json" --max-unresolved 0.2 --fail-on unresolved
expect "clean graph passes" 0 "result: passed" "[ok]   cycles: 0" -- c --graph "$tmp/g.json"
mkdir -p "$tmp/r/.aastack"
cp "$T/layers.json" "$tmp/r/.aastack/layers.json"
expect "config found in <root>/.aastack/layers.json" 1 "[deny]" -- c --graph "$T/layers-graph.json" --root "$tmp/r" --fail-on layers
printf '{"layers": [{"paths": ["src/**"]}]}\n' > "$tmp/badcfg.json"
expect "malformed config" 2 "every layer needs a name and paths" -- c --graph "$T/layers-graph.json" --config "$tmp/badcfg.json"

printf '{"format": "something-else"}\n' > "$tmp/notgraph.json"
expect "not a graph" 2 "not an aastack.graph/v1 document" -- c --graph "$tmp/notgraph.json"
expect "missing graph" 2 "no graph at" -- c --graph "$tmp/none.json"

# ------------------------------------------------------------------ graph-query: outline
TS="$HERE/fixtures/typescript"
o() { bash "$S/graph-query.sh" --root "$TS" "$@"; }
expect "outline: imports with lines and targets" 0 "1     import { Cents, roundCents } from './money';  -> src/lib/money.ts" "npm/zod" -- o outline src/lib/cart.ts
expect "outline: symbols nested with line ranges and signatures" 0 "6-11  class Cart extends Base implements Iterable<Line>" "  8       method add(sku: string, price: Cents, qty = 1)" "sed -n 'A,Bp' src/lib/cart.ts" -- o outline src/lib/cart.ts
expect "outline --depth 1 keeps the top level only" 0 "class Cart extends Base" "!method add" -- o outline src/lib/cart.ts --depth 1
expect "outline --kind method" 0 "method add" "!class Cart" -- o outline src/lib/cart.ts --kind method
expect "outline --limit says what is left out" 0 "+10 more symbol(s)" -- o outline src/lib/cart.ts --limit 2
expect_json "outline --json" '.imports | length == 2 and (.[0].to == ["src/lib/money.ts"])' -- o --json outline src/lib/cart.ts
expect "outline of a missing file" 1 "no such file" -- o outline src/nope.ts
mkdir -p "$tmp/py/pkg"
printf 'from os import (\n    path,\n    sep,\n)\nimport json\n\nclass Store:\n    def __init__(self):\n        self.items = []\n\n    def add(self, x):\n        return json.dumps(x)\n' > "$tmp/py/pkg/app.py"
expect "outline: a multi-line import is one statement from its first line" 0 "1-3    from os import (  {path, sep}" "5      import json" "  8-9      def __init__(self)" "  9        field self.items = []" -- \
  bash "$S/graph-query.sh" --root "$tmp/py" outline pkg/app.py
# outline scans the file afresh: a symbol added after the last build is listed
cp -R "$TS" "$tmp/fresh"; printf 'export function added() { return 1; }\n' >> "$tmp/fresh/src/lib/money.ts"
expect "outline sees edits made after the graph was built" 0 "function added()" -- bash "$S/graph-query.sh" --root "$tmp/fresh" outline src/lib/money.ts

# ------------------------------------------------------------------ graph-query: overview
expect "overview of a directory: contents, relations between its files, users" 0 "dir src/lib" "file src/lib/cart.ts  12 lines, 12 symbols" \
  "src/lib/pricing.ts -calls-> src/lib/cart.ts  x2" "external: npm/zod" "used by:" "src/ui  calls,imports" -- q overview src/lib
expect "overview of a class: members, relations inside, dependencies" 0 "class src/lib/cart.ts::Cart  src/lib/cart.ts:6-11" "method add:8" \
  "Cart.add (src/lib/cart.ts) -calls-> Cart.size (src/lib/cart.ts)" "Base (src/lib/cart.ts)  extends  x1" "quote (src/lib/pricing.ts)  calls" -- q overview src/lib/cart.ts::Cart
expect "overview of a file" 0 "file src/lib/cart.ts" "Cart (src/lib/cart.ts) -extends-> Base (src/lib/cart.ts)" "src/lib/money.ts  calls,imports  x3" -- q overview src/lib/cart.ts
expect_json "overview --json" '.inside | length > 0 and (.[0] | has("from") and has("to") and has("n"))' -- q --json overview src/lib
expect "overview of an unknown name" 1 "" -- q overview zzzz

# ------------------------------------------------------------------ graph-query: changes and view --changed
G_ID=(-c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false)
cp -R "$TS" "$tmp/chg"; rm -rf "$tmp/chg/.aastack"
(cd "$tmp/chg" && git init -q && git "${G_ID[@]}" add -A && git "${G_ID[@]}" commit -qm base)
ch() { bash "$S/graph-query.sh" --root "$tmp/chg" "$@"; }
expect "changes with a clean tree" 0 "0 file(s)" "no changes" -- ch changes
awk '{ if (NR == 6) sub(/Math.round\(x\)/, "Math.round(0 + x)"); print }' "$tmp/chg/src/lib/money.ts" > "$tmp/m.ts" && mv "$tmp/m.ts" "$tmp/chg/src/lib/money.ts"
printf 'export const NEW = 1;\n' > "$tmp/chg/src/lib/extra.ts"
expect "changes: the changed function, a new file, the impact and its files" 0 "src/lib/money.ts:6  roundCents" "src/lib/extra.ts  [new file]  NEW" \
  "impact (depth 3)" "src/lib/pricing.ts" "src/ui/Summary.tsx" "!.aastack" -- ch changes
expect_json "changes --json seeds" '.seeds | index("src/lib/money.ts::roundCents") != null' -- ch --json changes
(cd "$tmp/chg" && git "${G_ID[@]}" add -A && git "${G_ID[@]}" commit -qm two)
expect "changes against an older commit" 0 "src/lib/money.ts:6  roundCents" -- ch changes HEAD~1
expect "changes against a bad ref" 1 "not a commit" -- ch changes nope
printf '\nexport const touched = 2;\n' >> "$tmp/chg/src/lib/cart.ts"
expect "changes rebuilds a graph older than the changed files" 0 "rebuilding" "src/lib/cart.ts:13-14" "touched" -- ch changes
expect "view --changed draws the changed symbols" 0 "flowchart LR" "touched :14" "classDef seed" -- ch view --changed

# ------------------------------------------------------------------ graph-query: view
expect "view as Mermaid: grouped by file, seeds marked, guessed edges dashed" 0 "flowchart LR" 'subgraph g0["src/lib/cart.ts"]' 'n0["Cart :6"]' \
  "-->|extends|" "-.->|calls?|" "class n0 seed" -- q view Cart
expect "view --format text" 0 "* src/lib/cart.ts::Cart  class  src/lib/cart.ts:6-11" "Cart -extends-> Base" -- q view Cart --format text
expect "view --level file merges relations per pair" 0 '["cart.ts"]' "|calls,imports x3|" -- q view src/lib --level file
expect "view of a directory at symbol level shows its symbols" 0 "roundCents :6" "quote :6" -- q view src/lib
expect "view --limit says what is hidden" 0 "more node(s) not shown" -- q view Cart --limit 2
expect "view --direction out" 0 "Base :4" "!demo :11" -- q view Cart --direction out
expect_json "view --json" '(.nodes | length) <= 30 and (.edges | all(has("from") and has("to") and has("relation")))' -- q --json view quote --depth 2
expect "view needs names" 1 "usage" -- q view
expect "view of an ambiguous name" 2 "" -- q view size

# ------------------------------------------------------------------ graph-serve
if command -v curl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  mkdir -p "$tmp/site/.aastack/out" "$tmp/site/docs/proposals" "$tmp/viewer"
  cp "$tmp/g.json" "$tmp/site/.aastack/out/graph.json"
  printf '{"format": "aastack.proposal/v1", "id": "P-0001"}\n' > "$tmp/site/docs/proposals/P-0001-coupon.json"
  printf '{}\n' > "$tmp/site/docs/proposals/P-0001.review.json"
  printf '<!doctype html><title>placeholder viewer</title>\n' > "$tmp/viewer/index.html"
  port=$((18000 + RANDOM % 1000))
  url=$(AA_VIEWER_DIR="$tmp/viewer" bash "$S/graph-serve.sh" --root "$tmp/site" --port "$port" --background 2>"$tmp/serve.err") || true
  case "$url" in
    "http://127.0.0.1:"*"/.aastack/out/viewer/index.html?graph=/.aastack/out/graph.json&proposals=/docs/proposals/P-0001-coupon.json&reviews=/docs/proposals/P-0001.review.json")
      pass=$((pass + 1)) ;;
    *) bad "graph-serve prints the viewer URL" "$url $(cat "$tmp/serve.err")" ;;
  esac
  if [[ -n "$url" ]] && curl -fsS "$url" 2>/dev/null | grep -q "placeholder viewer"; then pass=$((pass + 1)); else bad "graph-serve serves the viewer"; fi
  base=${url%%/.aastack/*}
  if [[ -n "$url" ]] && curl -fsS "$base/.aastack/out/graph.json" 2>/dev/null | jq -e '.format == "aastack.graph/v1"' >/dev/null; then pass=$((pass + 1)); else bad "graph-serve serves the graph"; fi
  pid=""; [[ -f "$tmp/site/.aastack/out/serve.pid" ]] && read -r pid _ < "$tmp/site/.aastack/out/serve.pid"
  expect "graph-serve --stop" 0 "stopped server" -- bash "$S/graph-serve.sh" --root "$tmp/site" --stop
  if [[ -n "$pid" ]]; then
    i=0; while kill -0 "$pid" 2>/dev/null && ((i < 30)); do sleep 0.1; i=$((i + 1)); done
    if kill -0 "$pid" 2>/dev/null; then bad "server $pid still running after --stop"; kill "$pid" 2>/dev/null || true; else pass=$((pass + 1)); fi
  else
    bad "graph-serve wrote no pid file"
  fi
else
  echo "skip graph-serve tests (needs curl and python3)"
fi

echo "graph tools: $pass passed, $fail failed"
((fail == 0))
