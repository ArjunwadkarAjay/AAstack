#!/usr/bin/env bash
# sg-search.sh — structural code search (ast-grep) with grep-like output: file:line: text
#
# Usage: sg-search.sh [-l LANG] -p 'PATTERN' [paths...]
#        sg-search.sh --kind KIND -l LANG [paths...]            every node of a kind
#        sg-search.sh --rule FILE [paths...]                     a YAML rule file
#        sg-search.sh --inline-rule 'YAML' [paths...]            a rule given inline (needs id/language/rule)
#   -C N        show N lines of context around each match
#   --json      JSON array: [{file, line, column, endLine, endColumn, text, vars}] (1-based lines)
#   --max N     stop after N matches
# Examples:
#   sg-search.sh -l TypeScript -p 'fetch($URL, $$$)' src
#   sg-search.sh -l Python -p 'def $F($$$): $$$' --json
# Exit 0 also when nothing matches ("no matches" on stderr); 2 on a bad pattern or rule.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

lang=""; pat=""; kind=""; rulef=""; inline=""; ctx=0; json=false; max=""; paths=()
while (($#)); do
  case "$1" in
    -l|--lang) lang="$2"; shift 2 ;;
    -p|--pattern) pat="$2"; shift 2 ;;
    -k|--kind) kind="$2"; shift 2 ;;
    --rule) rulef="$2"; shift 2 ;;
    --inline-rule) inline="$2"; shift 2 ;;
    -C|--context) ctx="$2"; shift 2 ;;
    --json) json=true; shift ;;
    --max) max="$2"; shift 2 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) paths+=("$1"); shift ;;
  esac
done
aa_need jq
aa_sg_init
((${#paths[@]})) || paths=(.)
args=(--json=stream)
[[ -n "$max" ]] && args+=(--max-results "$max")
if [[ -n "$rulef" ]]; then cmd=(scan -r "$rulef")
elif [[ -n "$inline" ]]; then cmd=(scan --inline-rules "$inline")
elif [[ -n "$kind" ]]; then
  [[ -n "$lang" ]] || aa_die "--kind needs -l LANG" 2
  cmd=(scan --inline-rules "$(printf 'id: sg-search\nlanguage: %s\nrule:\n  kind: %s\n' "$lang" "$kind")")
elif [[ -n "$pat" ]]; then
  cmd=(run -p "$pat")
  [[ -n "$lang" ]] && cmd+=(-l "$lang")
else aa_die "give -p PATTERN, --kind KIND, --rule FILE or --inline-rule YAML (see --help)" 2
fi
aa_tmpdir tmp
rc=0
"${AA_SG[@]}" "${cmd[@]}" "${args[@]}" "${paths[@]}" > "$tmp/out" 2> "$tmp/err" || rc=$?
if ((rc != 0 && rc != 1)) || { ((rc == 1)) && grep -q '^Error' "$tmp/err" && ! grep -q 'error(s) found in code' "$tmp/err"; }; then
  cat "$tmp/err" >&2; exit 2
fi
if [[ ! -s "$tmp/out" ]]; then
  $json && echo '[]'
  aa_info "no matches"; exit 0
fi
if $json; then
  jq -s 'map({file, line: (.range.start.line + 1), column: (.range.start.column + 1),
    endLine: (.range.end.line + 1), endColumn: (.range.end.column + 1), text,
    vars: ((.metaVariables.single // {}) | map_values(.text))} + (if .ruleId then {ruleId} else {} end))' "$tmp/out"
  exit 0
fi
if ((ctx == 0)); then
  jq -r '(.lines | split("\n")) as $l | "\(.file):\(.range.start.line + 1): \($l[0] | sub("^\\s+"; ""))" +
    (if ($l | length) > 1 then "  …(+\(($l | length) - 1) lines)" else "" end)' "$tmp/out"
  exit 0
fi
# With context: print the matched lines and N lines around them, grep style (file:N: match, file-N- context).
jq -r '[.file, .range.start.line + 1, .range.end.line + 1] | @tsv' "$tmp/out" | while IFS=$'\t' read -r f s e; do
  awk -v f="$f" -v s="$s" -v e="$e" -v c="$ctx" 'NR >= s - c && NR <= e + c {
      if (NR >= s && NR <= e) printf "%s:%d: %s\n", f, NR, $0; else printf "%s-%d- %s\n", f, NR, $0 }
    NR > e + c { exit }' "$f"
  echo "--"
done
