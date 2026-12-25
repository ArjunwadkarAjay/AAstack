#!/usr/bin/env bash
# sg-hook.sh — Claude Code PostToolUse hook (Edit|Write|MultiEdit): check the edited file against the
# project's ast-grep rules and feed error-severity findings back to Claude.
#
# Input: the hook JSON on stdin (tool_input.file_path; project dir from $CLAUDE_PROJECT_DIR or .cwd).
# Does nothing (exit 0) unless the project root has sgconfig.yml, the file exists inside the project,
# its language is one ast-grep knows, and a native ast-grep binary is installed (never npx: too slow).
# Error findings: a compact list on stderr and exit 2, which Claude Code shows to Claude.
# Warnings and hints: exit 0 (they are reported by `aastack sg check`, not here).
# Any internal failure exits 0 so a broken hook never blocks editing. Set AA_HOOK=off to disable.
#
# Wiring (hooks/hooks.json):  "command": "bash \"${CLAUDE_PLUGIN_ROOT}/skills/aa-structure/scripts/sg-hook.sh\""
set -eo pipefail
trap 'exit 0' ERR
case "${1:-}" in -h|--help) sed -n '2,12p' "$0"; exit 0 ;; esac
[[ "${AA_HOOK:-}" == off ]] && exit 0
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh" || exit 0
command -v jq >/dev/null 2>&1 || exit 0

input=$(cat || true)
[[ -n "$input" ]] || exit 0
file=$(printf '%s' "$input" | jq -r '.tool_input.file_path // .tool_input.path // empty' 2>/dev/null || true)
[[ -n "$file" ]] || exit 0
proj="${CLAUDE_PROJECT_DIR:-}"
[[ -n "$proj" ]] || proj=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null || true)
[[ -n "$proj" && -d "$proj" ]] || proj=$(pwd)

# The project root holds sgconfig.yml (the project dir itself, else its git top level).
root=""
if [[ -f "$proj/sgconfig.yml" ]]; then root=$(cd "$proj" && pwd)
else
  top=$(git -C "$proj" rev-parse --show-toplevel 2>/dev/null || true)
  [[ -n "$top" && -f "$top/sgconfig.yml" ]] && root="$top"
fi
[[ -n "$root" ]] || exit 0

case "$file" in /*) ;; *) file="$proj/$file" ;; esac
[[ -f "$file" ]] || exit 0
file="$(cd "$(dirname "$file")" && pwd)/$(basename "$file")"
case "$file" in "$root"/*) rel="${file#"$root"/}" ;; *) exit 0 ;; esac
case "$rel" in .aastack/*|.git/*|node_modules/*|*/node_modules/*) exit 0 ;; esac
[[ -n "$(aa_lang_of "$rel")" ]] || exit 0

# Native ast-grep only.
if [[ -z "${AA_SG_BIN:-}" ]] && ! command -v ast-grep >/dev/null 2>&1 \
   && ! { command -v sg >/dev/null 2>&1 && sg --version 2>/dev/null | grep -qi ast-grep; }; then exit 0; fi
aa_sg_init

cd "$root"
out=$("${AA_SG[@]}" scan -c sgconfig.yml --json=stream --include-metadata "$rel" 2>/dev/null) || {
  rc=$?; ((rc == 1)) || exit 0
}
[[ -n "$out" ]] || exit 0
report=$(printf '%s\n' "$out" | jq -r -s '
  map(select((.severity // "") | ascii_downcase == "error"))
  | sort_by(.range.start.line)
  | .[:20][]
  | "\(.file):\(.range.start.line + 1) \(.ruleId): \(.message)"
    + (if (.metadata.standard // "") != "" then "\n    standard: \(.metadata.standard)" else "" end)
    + (if (.note // "") != "" then "\n    fix: \(.note)" else "" end)
' 2>/dev/null || true)
[[ -n "$report" ]] || exit 0
n=$(printf '%s\n' "$out" | jq -s 'map(select((.severity // "") | ascii_downcase == "error")) | length' 2>/dev/null || echo "?")
{
  printf 'AAstack rules: %s error finding(s) in %s. Fix them before moving on (rules live in .aastack/rules):\n' "$n" "$rel"
  printf '%s\n' "$report"
} >&2
exit 2
