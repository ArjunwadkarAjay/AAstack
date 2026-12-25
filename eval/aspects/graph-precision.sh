#!/usr/bin/env bash
# graph-precision.sh — how right are aa-graph's edges? Scores calls/instantiates/imports edges against
# a SCIP index (compiler-grade symbol resolution) and reports precision/recall per confidence tier.
#
# Usage: graph-precision.sh --repo DIR --lang typescript|python [options]
#   --repo DIR          the repository to index (needed unless both --graph and --scip-json are given)
#   --lang L            typescript (also JavaScript projects) | python
#   --oracle scip       the oracle (only SCIP for now)
#   --graph FILE        use this aa-graph graph.json (default: build one with graph-build.sh)
#   --scip-json FILE    use this `scip print --json` output (default: index the repo, see below)
#   --scip-index FILE   use this index.scip and convert it with `scip print --json`
#   --json OUT          summary JSON (default eval/runs/aspects/graph-precision-<repo>.json)
#
# Oracle tools (install once; none are needed with --scip-json):
#   npm i -g @sourcegraph/scip-typescript   # scip-typescript index [--infer-tsconfig]; run npm install first
#   npm i -g @sourcegraph/scip-python       # scip-python index . --project-name NAME
#   scip CLI (github.com/sourcegraph/scip/releases) for `scip print --json index.scip`
# Caveats: SCIP does not mark calls apart from other references, so a "correct" aa call edge means
# SCIP saw some reference from the same enclosing symbol to the same definition; recall counts
# function references that are not calls (callbacks). Re-exports make aa import edges point to the
# barrel file while SCIP points to the defining file.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

repo=""; lang=""; oracle=scip; graph=""; scip_json=""; scip_index=""; json=""
while (($#)); do
  case "$1" in
    --repo) repo="$2"; shift 2 ;;
    --lang) lang="$2"; shift 2 ;;
    --oracle) oracle="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --scip-json) scip_json="$2"; shift 2 ;;
    --scip-index) scip_index="$2"; shift 2 ;;
    --json) json="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
[[ "$oracle" == scip ]] || aa_die "only --oracle scip is supported"
case "$lang" in typescript|python) ;; "") [[ -n "$scip_json" ]] || aa_die "--lang typescript|python is required" ;; *) aa_die "unsupported --lang $lang" ;; esac
[[ -n "$repo" || ( -n "$graph" && -n "$scip_json" ) ]] || aa_die "--repo DIR is required unless --graph and --scip-json are both given"
aa_need jq
aa_tmpdir tmp
name=$(basename "${repo:-graph}")
[[ -n "$json" ]] || json="$EVAL_RUNS/aspects/graph-precision-$(ev_slug "$name").json"
mkdir -p "$(dirname "$json")"

if [[ -z "$graph" ]]; then
  graph="$tmp/graph.json"
  aa_info "building aa-graph of $repo"
  bash "$AASTACK_HOME/skills/aa-graph/scripts/graph-build.sh" "$repo" --out "$graph" --quiet || aa_die "graph-build failed"
fi

if [[ -z "$scip_json" ]]; then
  if [[ -z "$scip_index" ]]; then
    scip_index="$tmp/index.scip"
    case "$lang" in
      typescript) command -v scip-typescript >/dev/null 2>&1 || aa_die "scip-typescript not found (npm i -g @sourcegraph/scip-typescript)"
                  args=(); [[ -f "$repo/tsconfig.json" ]] || args=(--infer-tsconfig)
                  (cd "$repo" && scip-typescript index ${args[@]+"${args[@]}"} --output "$scip_index") || aa_die "scip-typescript failed" ;;
      python)     command -v scip-python >/dev/null 2>&1 || aa_die "scip-python not found (npm i -g @sourcegraph/scip-python)"
                  (cd "$repo" && scip-python index . --project-name "$name" --output "$scip_index") || aa_die "scip-python failed" ;;
    esac
  fi
  command -v scip >/dev/null 2>&1 || aa_die "scip CLI not found (github.com/sourcegraph/scip/releases) to convert $scip_index"
  scip_json="$tmp/scip.json"
  scip print --json "$scip_index" > "$scip_json" || aa_die "scip print --json failed"
fi

jq --slurpfile scip "$scip_json" -f "$HERE/lib/scip-score.jq" "$graph" \
  | jq --arg lang "$lang" --arg repo "$repo" '. + {lang: $lang, repo: $repo}' > "$json"
jq -r '
  def p: if . == null then "–" else ((. * 1000 | round) / 10 | tostring) + "%" end;
  "| edges | aa edges | oracle edges | precision | recall |", "|---|---:|---:|---:|---:|",
  "| calls | \(.calls.aa_edges) | \(.calls.oracle_edges) | \(.calls.precision | p) | \(.calls.recall | p) |",
  "| instantiates | \(.instantiates.aa_edges) | – | \(.instantiates.precision | p) | – |",
  "| imports (\(.imports.oracle_basis)) | \(.imports.aa_edges) | \(.imports.oracle_edges) | \(.imports.precision | p) | \(.imports.recall | p) |",
  "", "| calls by confidence | aa edges | precision |", "|---|---:|---:|",
  (.calls_by_confidence | to_entries[] | "| \(.key) | \(.value.aa_edges) | \(.value.precision | p) |")' "$json"
aa_ok "details: $json"
