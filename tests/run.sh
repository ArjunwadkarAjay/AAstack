#!/usr/bin/env bash
# tests/run.sh — repository lints plus every test suite (skills/*/tests/run.sh, eval/tests/run.sh).
# Usage: tests/run.sh [--lint-only]
set -eo pipefail
ROOT=$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
lint_only=false; [[ "${1:-}" == --lint-only ]] && lint_only=true
failed=0
fail() { echo "FAIL: $*"; failed=$((failed + 1)); }
section() { printf '\n=== %s\n' "$1"; }

scripts() { { echo bin/aastack; echo install.sh; find skills eval tests lib -name '*.sh' -type f 2>/dev/null; } | LC_ALL=C sort -u; }

section "bash syntax"
while IFS= read -r f; do bash -n "$f" 2>/dev/null || fail "syntax: $f"; done < <(scripts)

section "bash 3.2 portability"
# Non-comment lines only; this file is excluded because it names the patterns.
pat='\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)\}|declare -A|local -A|typeset -A|\bmapfile\b|\breadarray\b|sed -i|find .* -printf|readlink -f|xargs -r|grep -[a-zA-Z]*P|&>>'
while IFS= read -r f; do
  [[ "$f" == tests/run.sh ]] && continue
  hits=$(grep -nE "$pat" "$f" | grep -vE '^[0-9]+:[[:space:]]*#' || true)
  [[ -z "$hits" ]] || { fail "portability: $f"; printf '%s\n' "$hits" | head -5; }
done < <(scripts)

section "executable scripts"
while IFS= read -r f; do [[ -x "$f" ]] || fail "not executable: $f"; done < <(scripts | grep -E '(^bin/|/scripts/|^install\.sh$)')

section "manifests and skills"
v=$(sed -n 's/^AA_VERSION="\(.*\)"/\1/p' lib/common.sh)
[[ "$(jq -r .version .claude-plugin/plugin.json)" == "$v" ]] || fail "plugin.json version != $v"
[[ "$(jq -r '.plugins[0].version' .claude-plugin/marketplace.json)" == "$v" ]] || fail "marketplace.json version != $v"
jq -e .hooks hooks/hooks.json >/dev/null || fail "hooks/hooks.json"
for s in skills/aa-*/; do
  n=$(basename "$s"); m="$s/SKILL.md"
  [[ -f "$m" ]] || { fail "$n: no SKILL.md"; continue; }
  head -n 1 "$m" | grep -qx -- '---' || fail "$n: SKILL.md has no frontmatter"
  awk 'NR>1 && /^---$/ {exit} /^name:/ {print $2}' "$m" | grep -qx "$n" || fail "$n: frontmatter name"
  awk 'NR>1 && /^---$/ {exit} /^description:/ {f=1} END {exit !f}' "$m" || fail "$n: frontmatter description"
done

if ! $lint_only; then
  for t in skills/*/tests/run.sh eval/tests/run.sh; do
    [[ -f "$t" ]] || continue
    section "$t"
    bash "$t" || fail "$t"
  done
fi

echo
((failed == 0)) && echo "all passed" || { echo "$failed failure(s)"; exit 1; }
