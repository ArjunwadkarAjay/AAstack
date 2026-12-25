#!/usr/bin/env bash
# sg-explain.sh — show the syntax tree of a code snippet, to find node kinds and field names for rules.
#
# Usage: sg-explain.sh -l LANG [--mode ast|cst|pattern|sexp] ['CODE' | -f FILE]
#   CODE comes from the argument, from -f FILE, or from stdin.
#   ast      named nodes with field names (default)      cst   every node, punctuation included
#   pattern  how ast-grep reads CODE as a pattern ($VARS) sexp  tree-sitter S-expression
# Example: sg-explain.sh -l TypeScript 'try { f() } catch (e) {}'
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

lang=""; mode=ast; code=""; file=""; have=false
while (($#)); do
  case "$1" in
    -l|--lang) lang="$2"; shift 2 ;;
    --mode) mode="$2"; shift 2 ;;
    -f|--file) file="$2"; shift 2 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" ;;
    *) code="$1"; have=true; shift ;;
  esac
done
case "$mode" in ast|cst|pattern|sexp) ;; *) aa_die "unknown --mode: $mode" ;; esac
if [[ -n "$file" ]]; then code=$(cat "$file"); have=true; [[ -n "$lang" ]] || lang=$(aa_lang_of "$file"); fi
$have || code=$(cat)
[[ -n "$lang" ]] || aa_die "-l LANG is required (e.g. TypeScript, Python, Go)"
[[ -n "$code" ]] || aa_die "no code given"
aa_sg_init
aa_tmpdir tmp
# Run in an empty folder so nothing is searched; the tree is printed on stderr. A snippet with several
# top-level statements is printed and then rejected as a pattern ("Multiple AST nodes"): that is fine here.
out=$(cd "$tmp" && "${AA_SG[@]}" run -l "$lang" -p "$code" --debug-query="$mode" . 2>&1 || true)
printf '%s\n' "$out" | awk '
  /^Debug / { show = 1; next }
  /^(Error|Help|See also):/ { show = 0; if ($0 ~ /^Error/) err = err $0 "\n"; next }
  /Multiple AST nodes/ { multi = 1; next }
  /^✖|^╰▻/ { if (!multi) err = err $0 "\n"; next }
  show { print }
  END { if (err != "" && !multi) printf "%s", err > "/dev/stderr" }'
