#!/usr/bin/env bash
# docs.sh — mutation test of the docs drift check: break the code or the docs on purpose and count how
# many breaks docs-check catches.
#
# Usage: docs.sh [--mutate] [--fixture DIR] [--checker CMD] [--checker-args "ARGS"] [--only NAME] [--json OUT] [--list]
#   --mutate            run the mutation test (the default; accepted for symmetry with EVALUATION.md)
#   --fixture DIR       code + docs tree to mutate (default eval/fixtures/docs-drift)
#   --checker CMD       checker to run inside the mutated copy (default skills/aa-docs/scripts/docs-check.sh)
#   --checker-args A    extra arguments (default "--no-trace"); --format json is always added and the
#                       JSON diagnostics are compared when the checker emits them
#   --only NAME         run one mutation; --list prints the mutations
#   --json OUT          default eval/runs/aspects/docs.json
#
# Every mutation runs on a fresh copy (a git repo). It is "caught" when the checker reports a new
# error that the pristine copy does not have (strict), or a new error or warning (lenient). Without
# JSON output, caught = the exit status turns non-zero. The pristine copy must check clean of errors.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

MUTATIONS="rename-cited-symbol delete-test-file break-ears-sentence drop-cockburn-field orphan-domain-file duplicate-ears-id wrong-id-prefix remove-mermaid line-citation-out-of-range broken-link"
fixture="$EVAL_HOME/fixtures/docs-drift"; checker="$AASTACK_HOME/skills/aa-docs/scripts/docs-check.sh"
cargs="--no-trace"; only=""; json=""
while (($#)); do
  case "$1" in
    --fixture) fixture="$2"; shift 2 ;;
    --checker) checker="$2"; shift 2 ;;
    --checker-args) cargs="$2"; shift 2 ;;
    --only) only="$2"; shift 2 ;;
    --json) json="$2"; shift 2 ;;
    --list) printf '%s\n' $MUTATIONS; exit 0 ;;
    --mutate) shift ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
aa_need jq git awk sed
[[ -d "$fixture" ]] || aa_die "fixture not found: $fixture"
[[ -f "$checker" || -x "$checker" ]] || aa_die "checker not found: $checker"
[[ -n "$json" ]] || json="$EVAL_RUNS/aspects/docs.json"
mkdir -p "$(dirname "$json")"
aa_tmpdir tmp

# edit FILE AWK-PROGRAM : rewrite a file in place through awk (portable, no sed -i)
edit() { awk "$2" "$1" > "$1.tmp" && mv "$1.tmp" "$1"; }
replace() { # FILE OLD NEW (literal, every occurrence)
  awk -v o="$2" -v n="$3" '{ out = ""; s = $0; while ((i = index(s, o)) > 0) { out = out substr(s, 1, i - 1) n; s = substr(s, i + length(o)) } print out s }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}
mutate() { # NAME DIR
  local d="$2"
  case "$1" in
    rename-cited-symbol)        replace "$d/src/cart/cart.ts" applyDiscount redeemCoupon ;;           # code drifts, docs still cite it
    delete-test-file)           rm -f "$d/tests/cart.test.ts" ;;                                     # "Verified by" now dangles
    break-ears-sentence)        replace "$d/docs/ears/cart.md" "When the shopper adds a product, the cart service shall add one line with the given quantity." "The cart adds products quickly." ;;
    drop-cockburn-field)        edit "$d/docs/app-flows/cart.md" '!/\*\*Primary actor:\*\*/' ;;
    orphan-domain-file)         sed -e 's/CART/PAY/g' -e 's/Cart/Payments/g' "$d/docs/ears/cart.md" > "$d/docs/ears/payments.md" ;;
    duplicate-ears-id)          replace "$d/docs/ears/cart.md" "| CART-003 |" "| CART-001 |" ;;
    wrong-id-prefix)            replace "$d/docs/ears/cart.md" "| CART-002 |" "| PAY-002 |" ;;
    remove-mermaid)             edit "$d/docs/c4-l1-context.md" '/^```mermaid/ { skip = 1; next } skip && /^```/ { skip = 0; next } !skip' ;;
    line-citation-out-of-range) replace "$d/docs/app-flows/cart.md" "src/cart/cart.ts:22" "src/cart/cart.ts:999" ;;
    broken-link)                replace "$d/docs/terms.md" "[ears/cart.md](ears/cart.md)" "[ears/cart.md](ears/carts.md)" ;;
    *) aa_die "unknown mutation $1" ;;
  esac
}
fresh() { # DIR: copy of the fixture as a committed git repo
  rm -rf "$1"; mkdir -p "$1"; cp -R "$fixture/." "$1/"
  (cd "$1" && git init -q . && git add -A && git -c user.email=eval@example.invalid -c user.name=aastack-eval commit -q -m fixture)
}
run_checker() { # DIR OUTJSON -> prints exit status
  local st=0
  # shellcheck disable=SC2086  # checker args are split on purpose
  (cd "$1" && bash "$checker" $cargs --format json) > "$2" 2> "$2.err" || st=$?
  printf '%s' "$st"
}
diag_keys() { # JSON -> "severity|file|rule|message" lines (line numbers left out: edits shift them)
  jq -r '(.diagnostics // [])[] | [.severity, .file, .rule, .message] | map(tostring) | join("|")' "$1" 2>/dev/null | LC_ALL=C sort -u
}

fresh "$tmp/pristine"
pst=$(run_checker "$tmp/pristine" "$tmp/pristine.json")
if ! jq -e . "$tmp/pristine.json" >/dev/null 2>&1; then pjson=false; else pjson=true; fi
if [[ "$pst" -ge 2 ]]; then
  aa_die "checker failed on the pristine fixture (exit $pst): $(head -c 400 "$tmp/pristine.json.err")"
fi
diag_keys "$tmp/pristine.json" > "$tmp/pristine.keys"
perr=$(grep -c '^error|' "$tmp/pristine.keys" || true)
[[ "$perr" == 0 && "$pst" == 0 ]] || aa_warn "pristine fixture has $perr error(s) (exit $pst); results compare against them"

: > "$tmp/rows.jsonl"
for m in $MUTATIONS; do
  [[ -z "$only" || "$m" == "$only" ]] || continue
  d="$tmp/m-$m"; fresh "$d"; mutate "$m" "$d"
  st=$(run_checker "$d" "$tmp/$m.json")
  diag_keys "$tmp/$m.json" > "$tmp/$m.keys"
  LC_ALL=C comm -13 "$tmp/pristine.keys" "$tmp/$m.keys" > "$tmp/$m.new"
  new_err=$(grep -c '^error|' "$tmp/$m.new" || true); new_any=$(grep -c . "$tmp/$m.new" || true)
  if $pjson; then
    strict=false; lenient=false
    [[ "$new_err" -gt 0 ]] && strict=true
    [[ "$new_any" -gt 0 ]] && lenient=true
  else
    strict=false; [[ "$st" != 0 && "$pst" == 0 ]] && strict=true; lenient=$strict
  fi
  rules=$(cut -d'|' -f3 "$tmp/$m.new" | LC_ALL=C sort -u | jq -R -s -c 'split("\n") | map(select(length > 0))')
  jq -n -c --arg m "$m" --argjson st "$st" --argjson s "$strict" --argjson l "$lenient" --argjson ne "$new_err" \
    --argjson na "$new_any" --argjson rules "$rules" \
    '{mutation: $m, exit_status: $st, caught: $s, caught_lenient: $l, new_errors: $ne, new_findings: $na, rules: $rules}' >> "$tmp/rows.jsonl"
  aa_info "$m: $( $strict && echo caught || echo MISSED ) ($new_err new errors; rules: $(printf '%s' "$rules" | tr -d '[]"'))"
done
[[ -s "$tmp/rows.jsonl" ]] || aa_die "no mutation ran (check --only)"
jq -s --arg checker "$checker" --argjson pristine_errors "$perr" '{format: "aastack.eval-aspect/v1", aspect: "docs-drift", checker: $checker,
  pristine_errors: $pristine_errors, mutations: length,
  detection_rate: ((map(select(.caught)) | length) / length), detection_rate_lenient: ((map(select(.caught_lenient)) | length) / length),
  missed: [.[] | select(.caught | not) | .mutation], per_mutation: .}' "$tmp/rows.jsonl" > "$json"
jq -r '"| mutation | caught | new errors | rules |", "|---|---|---:|---|",
  (.per_mutation[] | "| \(.mutation) | \(if .caught then "yes" elif .caught_lenient then "warning only" else "no" end) | \(.new_errors) | \(.rules | join(", ")) |"),
  "", "detection rate: \((.detection_rate * 1000 | round) / 10)% strict, \((.detection_rate_lenient * 1000 | round) / 10)% counting warnings"' "$json"
aa_ok "details: $json"
