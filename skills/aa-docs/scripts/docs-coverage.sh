#!/usr/bin/env bash
# docs-coverage.sh — level-1 documentation coverage (doc comments on exported symbols) from the code graph.
#
# Usage: docs-coverage.sh [options]
#   --root DIR      repository (default: git top level of the current directory)
#   --graph FILE    code graph (default: <root>/.aastack/out/graph.json)
#   --build         build the graph first (aastack graph build)
#   --min PCT       exit 1 when the overall coverage is below PCT (e.g. 80)
#   --list          print the undocumented symbols as "file:line kind name" (summary goes to stderr)
#   --all           count every symbol, not only the exported ones
#   --kinds LIST    only these node kinds, comma separated (e.g. class,interface,function,method)
#   --depth N       roll directories up to N path segments (default: the full directory)
#   --format F      text (default) | json
#   -h, --help      show this help
#
# A symbol is a graph node with the fields "exported" and "doc" (aa-graph sets them: exported
# follows each language's visibility rules, doc is true when a doc comment or docstring sits
# where the language puts it). Coverage = documented / counted, by language and by directory.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
root="."; graph=""; build=false; min=""; list=false; all=false; kinds=""; depth=0; format=text
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --build) build=true; shift ;;
    --min) min="${2%\%}"; shift 2 ;;
    --list) list=true; shift ;;
    --all) all=true; shift ;;
    --kinds) kinds="$2"; shift 2 ;;
    --depth) depth="$2"; shift 2 ;;
    --format) format="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
case "$format" in text|json) ;; *) aa_die "--format must be text or json" 2 ;; esac
num_re='^[0-9]+([.][0-9]+)?$'
[[ -z "$min" || "$min" =~ $num_re ]] || aa_die "--min takes a percentage such as 80" 2
int_re='^[0-9]+$'
[[ "$depth" =~ $int_re ]] || aa_die "--depth takes a number" 2
aa_need jq awk
root=$(aa_root "$root")
[[ -n "$graph" ]] || graph="${AA_OUT:-$root/.aastack/out}/graph.json"
if $build; then "$HERE/../../aa-graph/scripts/graph-build.sh" "$root" --out "$graph" --quiet >/dev/null; fi
[[ -f "$graph" ]] || aa_die "no code graph at $graph (run: aastack graph build, or pass --graph FILE or --build)" 2
aa_tmpdir tmp

jq --argjson all "$all" --arg kinds "$kinds" --argjson depth "$depth" '
  def pct(d; t): if t == 0 then 100 else (((d * 1000 / t) + 0.5) | floor) / 10 end;
  def dirof: split("/") | .[:-1] | (if $depth > 0 then .[:$depth] else . end) | if length == 0 then "." else join("/") end;
  def stats: {total: length, documented: (map(select(.doc)) | length)} | . + {coverage: pct(.documented; .total)};
  ($kinds | split(",") | map(select(length > 0))) as $ks
  | [ .nodes[]
      | select(has("doc") and has("exported") and ((.implicit // false) | not))
      | select($all or .exported == true)
      | select(($ks | length) == 0 or (.kind as $k | $ks | any(. == $k)))
      | {language: (.language // "unknown"), path: (.path // (.id | split("::")[0])), line: (.line // 0),
         kind, name, doc: (.doc == true)} ] as $s
  | ($s | stats) + {
      scope: (if $all then "all symbols" else "exported symbols" end),
      byLanguage: ($s | group_by(.language) | map({language: .[0].language} + stats) | sort_by(-.total, .language)),
      byDirectory: ($s | map(. + {dir: (.path | dirof)}) | group_by(.dir) | map({directory: .[0].dir} + stats) | sort_by(.coverage, .directory)),
      undocumented: ($s | map(select(.doc | not)) | sort_by(.path, .line) | map({path, line, kind, name, language}))
    }' "$graph" > "$tmp/summary.json"

total=$(jq -r '.total' "$tmp/summary.json"); documented=$(jq -r '.documented' "$tmp/summary.json")
coverage=$(jq -r '.coverage' "$tmp/summary.json"); scope=$(jq -r '.scope' "$tmp/summary.json")
headline=$(awk -v d="$documented" -v t="$total" -v c="$coverage" -v s="$scope" 'BEGIN {
  if (t == 0) printf "Level-1 docs coverage: no %s in the graph\n", s
  else printf "Level-1 docs coverage of %s: %d of %d documented (%.1f%%)\n", s, d, t, c }')

table() { # jq path to an array, label key
  jq -r --arg key "$2" "$1"' | .[] | [.[$key], .documented, .total, .coverage] | @tsv' "$tmp/summary.json" |
    awk -F '\t' -v label="$3" '
      { n++; L[n] = $1; D[n] = $2; T[n] = $3; C[n] = $4; if (length($1) > w) w = length($1) }
      END {
        if (n == 0) exit
        if (length(label) > w) w = length(label)
        f = "  %-" w "s  %10s  %7s  %8s\n"
        printf f, label, "Documented", "Total", "Coverage"
        for (i = 1; i <= n; i++) printf "  %-" w "s  %10d  %7d  %7.1f%%\n", L[i], D[i], T[i], C[i]
      }'
}

if [[ "$format" == json ]]; then
  cat "$tmp/summary.json"
elif $list; then
  jq -r '.undocumented[] | "\(.path):\(.line) \(.kind) \(.name)"' "$tmp/summary.json"
  aa_info "$headline"
else
  printf '%s\n' "$headline"
  if ((total > 0)); then
    printf '\n'; table '.byLanguage' language Language
    printf '\n'; table '.byDirectory' directory Directory
    undoc=$((total - documented))
    if ((undoc > 0)); then printf '\n%d undocumented: list them with --list.\n' "$undoc"; fi
  fi
fi

if [[ -n "$min" ]]; then
  if awk -v c="$coverage" -v m="$min" 'BEGIN { exit !(c + 0 < m + 0) }'; then
    aa_warn "docs coverage ${coverage}% is below --min ${min}%"
    exit 1
  fi
fi
exit 0
