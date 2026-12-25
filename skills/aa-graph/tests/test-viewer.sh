#!/usr/bin/env bash
# test-viewer.sh — test the static graph viewer (skills/aa-graph/viewer).
#
# Usage: test-viewer.sh [-h|--help]
#   1. builds the TypeScript fixture's graph and this repository's graph into a temporary folder;
#   2. node tests/viewer/unit.js: graph model, roll-up, impact, search, layouts, PDL, proposals, reviews;
#   3. node tests/viewer/smoke.js: headless Chromium (Playwright) drives the page from file://.
# Skips (exit 0) when node, or for step 3 playwright, is missing.
# AA_VIEWER_SHOTS=DIR keeps the screenshots (deviceScaleFactor 1) and the saved review there.
set -eo pipefail
case "${1:-}" in -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
REPO=$(cd -P "$SKILL/../.." && pwd)

if ! command -v node >/dev/null 2>&1; then echo "SKIP test-viewer: node is not installed"; exit 0; fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/aa-viewer.XXXXXX")
cleanup() { case "$tmp" in */aa-viewer.*) rm -rf "$tmp" ;; esac; }
trap cleanup EXIT

bash "$SKILL/scripts/graph-build.sh" "$SKILL/tests/fixtures/typescript" --out "$tmp/ts-graph.json" --quiet >/dev/null
bash "$SKILL/scripts/graph-build.sh" "$REPO" --out "$tmp/repo-graph.json" --quiet >/dev/null

node "$HERE/viewer/unit.js" --graph "$tmp/ts-graph.json"

if ! (cd "$HERE/viewer" && node -e "require('playwright')") >/dev/null 2>&1; then
  echo "SKIP test-viewer (browser part): playwright is not installed (npm i -g playwright)"; exit 0
fi
shots="${AA_VIEWER_SHOTS:-$tmp/shots}"
node "$HERE/viewer/smoke.js" --ts-graph "$tmp/ts-graph.json" --repo-graph "$tmp/repo-graph.json" --shots "$shots"
