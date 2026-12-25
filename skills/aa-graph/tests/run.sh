#!/usr/bin/env bash
# aa-graph test suite: language fixtures (run-fixtures.sh) and every tests/test-*.sh.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
failed=0
echo "== aa-graph: fixtures"
"$HERE/run-fixtures.sh" || failed=$((failed + 1))
for t in "$HERE"/test-*.sh; do
  [[ -f "$t" ]] || continue
  echo "== aa-graph: $(basename "$t")"
  bash "$t" || { echo "FAIL $(basename "$t")"; failed=$((failed + 1)); }
done
((failed == 0)) && echo "aa-graph: all passed" || { echo "aa-graph: $failed suite(s) failed"; exit 1; }
