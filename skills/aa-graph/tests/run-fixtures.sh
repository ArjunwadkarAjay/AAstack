#!/usr/bin/env bash
# run-fixtures.sh — build the graph of each fixture and check it against the fixture's expect.txt.
#
# Usage: run-fixtures.sh [fixture ...]     (default: every directory in tests/fixtures/)
#   -k, --keep DIR   keep the built graphs in DIR (for debugging)
#   -v, --verbose    print the graph-build log
# A fixture is tests/fixtures/<name>/ with source files and an expect.txt (format: tests/lib/expect.jq).
# Exit status: 0 when every assertion of every fixture holds, 1 otherwise.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

keep=""; verbose=false; sel=()
while (($#)); do
  case "$1" in
    -k|--keep) keep="$2"; shift 2 ;;
    -v|--verbose) verbose=true; shift ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) sel+=("$1"); shift ;;
  esac
done
aa_need jq
if ((${#sel[@]} == 0)); then
  for d in "$HERE"/fixtures/*/; do [[ -d "$d" ]] && sel+=("$(basename "$d")"); done
fi
aa_tmpdir tmp
out="${keep:-$tmp}"; mkdir -p "$out"

failed=0
for name in "${sel[@]}"; do
  dir="$HERE/fixtures/$name"
  [[ -d "$dir" ]] || { aa_warn "no fixture $name"; failed=$((failed + 1)); continue; }
  [[ -f "$dir/expect.txt" ]] || { aa_warn "$name: no expect.txt, skipped"; continue; }
  if $verbose; then
    "$HERE/../scripts/graph-build.sh" "$dir" --out "$out/$name.json" --keep-facts >/dev/null || { aa_warn "$name: graph build failed"; failed=$((failed + 1)); continue; }
  elif ! "$HERE/../scripts/graph-build.sh" "$dir" --out "$out/$name.json" --quiet >/dev/null 2>"$tmp/$name.err"; then
    aa_warn "$name: graph build failed"; cat "$tmp/$name.err" >&2; failed=$((failed + 1)); continue
  fi
  # Warnings from the build (for example a rule that is invalid in every grammar) count as failures.
  if [[ -s "$tmp/$name.err" ]]; then cat "$tmp/$name.err" >&2; failed=$((failed + 1)); fi
  jq -r --rawfile exp "$dir/expect.txt" -f "$HERE/lib/expect.jq" "$out/$name.json" > "$tmp/$name.res"
  score=$(head -n 1 "$tmp/$name.res")
  if [[ $(wc -l < "$tmp/$name.res") -gt 1 ]]; then
    printf 'FAIL %-12s %s\n' "$name" "$score"; tail -n +2 "$tmp/$name.res" | sed 's/^/     /'
    failed=$((failed + 1))
  else
    printf 'ok   %-12s %s\n' "$name" "$score"
  fi
done
((failed == 0))
