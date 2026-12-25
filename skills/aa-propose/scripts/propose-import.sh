#!/usr/bin/env bash
# propose-import.sh — convert a CodeAtlas proposal (codeatlas.proposal/v1) to aastack.proposal/v1.
#
# Usage: propose-import.sh FILE [options]
#   --out FILE    write the converted proposal to FILE (default: stdout)
#   --write       save it as <root>/docs/proposals/<id>-<slug>.json and print the path
#   --id ID       proposal id (default: the next free id in <root>/docs/proposals)
#   --graph G     graph used to add the files that added symbols need (default: <root>/.aastack/out/graph.json)
#   --root DIR    repository (default: git top-level of the current directory)
#   --force       overwrite an existing file with --write
#
# Mapping: add_node / modify_node / remove_node / move_node and the <verb>_<category> forms become add / modify /
# remove / move; edges keep their relation; test nodes become plan.tests; plan.testing lines become tests; risks
# become {risk, mitigation}. Embedded code (code.diff, before / after) moves to legacy_code: it is shown as
# omitted and ignored by propose-check. Describe each such change's behaviour in lld.pdl afterwards.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,16p' "$0"; }
file=""; out=""; write=false; id=""; graph=""; root=""; force=false
while (($#)); do
  case "$1" in
    --out) out="$2"; shift 2 ;;
    --write) write=true; shift ;;
    --id) id="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --force) force=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) [[ -z "$file" ]] || aa_die "one proposal at a time" 2; file="$1"; shift ;;
  esac
done
[[ -n "$file" ]] || { usage >&2; exit 2; }
[[ -z "$out" ]] || ! $write || aa_die "use --out or --write, not both" 2
aa_need jq
ap_check_json "$file"
fmt=$(jq -r '.format // ""' "$file")
case "$fmt" in
  codeatlas.proposal/v1) ;;
  aastack.proposal/v1) aa_die "$file is already aastack.proposal/v1" ;;
  *) aa_die "$file is not a CodeAtlas proposal (format: ${fmt:-none})" ;;
esac
root=$(ap_root "$root")
dir="$root/docs/proposals"
aa_tmpdir tmp

[[ -n "$id" ]] || id=$(ap_next_id "$dir")
[[ "$id" =~ ^P-[0-9]{4,}$ ]] || aa_die "id must look like P-0001: $id" 2
[[ -n "$graph" ]] || graph=$(ap_default_graph "$root")
if [[ -n "$graph" ]]; then [[ -f "$graph" ]] || aa_die "no such graph: $graph"; cp "$graph" "$tmp/graph.json"
else echo null > "$tmp/graph.json"; aa_warn "no graph: files that added symbols need are not added (propose-validate --graph lists them)"; fi

ap_jq --arg id "$id" --arg today "$(aa_now | cut -c1-10)" --arg author "${AA_AUTHOR:-coding-agent}" \
  --slurpfile graph "$tmp/graph.json" '
  include "proposal";
  normalize
  | .id = $id | .created = (.created // $today | tostring | .[0:10]) | .author = (.author // $author)
  # CodeAtlas creates the file of an added symbol implicitly; aastack adds it explicitly, before its first symbol.
  | ($graph[0]) as $G
  | (if $G == null then {} else ($G.nodes | map({key: .id, value: true}) | from_entries) end) as $exists
  | ([.changes[] | select(.op == "add") | .node]) as $addedIds
  | if $G == null then . else
      .changes |= (sort_by(.seq // 1000000000) | reduce .[] as $c ({out: [], done: []};
          (if $c.op == "add" and (($c.node // "") | contains("::")) then ($c.node | file_of) else null end) as $f
          | if $f != null and ($exists[$f] | not) and (($addedIds | index($f)) == null) and ((.done | index($f)) == null)
            then .out += [{step: $c.step, op: "add", node: $f, kind: "file", rationale: "File of the added symbols (added by propose-import)."}, $c]
                 | .done += [$f]
            else .out += [$c] end) | .out
        | to_entries | map(.value + {seq: (.key + 1)}))
    end' "$file" > "$tmp/out.json" \
  || aa_die "conversion failed"

n_code=$(jq '[.changes[] | select(.legacy_code != null)] | length' "$tmp/out.json")
n_rel=$(jq '[.changes[] | select(.edge.relation != null and ((.edge.relation | IN("imports","calls","instantiates","renders","extends","implements","depends_on")) | not))] | length' "$tmp/out.json")
((n_code == 0)) || aa_warn "$n_code change(s) carried embedded code: moved to legacy_code; write lld.signature and lld.pdl for them"
((n_rel == 0)) || aa_warn "$n_rel edge(s) use relations the AST graph does not extract (propose-check reports them as n/a)"
aa_warn "tests are free text: rewrite them as given / when / then and link the EARS requirements (intent.requirements, verifies)"

if $write; then
  slug=$(ap_slug "$(jq -r '.title' "$tmp/out.json")"); [[ -n "$slug" ]] || slug=proposal
  dest="$dir/$id-$slug.json"
  [[ ! -e "$dest" ]] || $force || aa_die "$dest exists (use --force)"
  mkdir -p "$dir"; cp "$tmp/out.json" "$dest"; printf '%s\n' "$dest"
elif [[ -n "$out" ]]; then
  cp "$tmp/out.json" "$out"; printf '%s\n' "$out"
else
  cat "$tmp/out.json"
fi
