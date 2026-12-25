#!/usr/bin/env bash
# propose-new.sh — start a change proposal from the template and print its path.
#
# Usage: propose-new.sh --title TITLE [options]
#   --title T          what the change does, e.g. "Coupon codes at checkout" (required)
#   --id P-NNNN        proposal id (default: the next free id in docs/proposals)
#   --requirement ID   EARS requirement the change serves (repeatable), e.g. CART-004
#   --use-case ID      use case it serves (repeatable), e.g. UC-CART-02
#   --root DIR         repository (default: git top-level of the current directory)
#   --dir DIR          proposals directory (default: <root>/docs/proposals)
#   --stdout           print the proposal instead of writing it
#   --force            overwrite an existing file
#
# Fills id, title, created (UTC date), author ($AA_AUTHOR, else "coding-agent"), base.rev (HEAD) and base.graph
# (when <root>/.aastack/out/graph.json exists). Every {{placeholder}} left is an error for propose-validate.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,16p' "$0"; }
title=""; id=""; root=""; dir=""; stdout=false; force=false; reqs=(); ucs=()
while (($#)); do
  case "$1" in
    --title) title="$2"; shift 2 ;;
    --id) id="$2"; shift 2 ;;
    --requirement|--req) reqs+=("$2"); shift 2 ;;
    --use-case) ucs+=("$2"); shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --dir) dir="$2"; shift 2 ;;
    --stdout) stdout=true; shift ;;
    --force) force=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
[[ -n "$title" ]] || { usage >&2; exit 2; }
aa_need jq
root=$(ap_root "$root")
[[ -n "$dir" ]] || dir="$root/docs/proposals"
[[ -n "$id" ]] || id=$(ap_next_id "$dir")
[[ "$id" =~ ^P-[0-9]{4,}$ ]] || aa_die "id must look like P-0001: $id" 2
for r in ${reqs[@]+"${reqs[@]}"}; do [[ "$r" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || aa_die "not an EARS id: $r" 2; done
slug=$(ap_slug "$title"); [[ -n "$slug" ]] || slug=proposal

rev=$(cd "$root" && aa_rev); [[ "$rev" != none ]] || rev=""
graph=$(ap_default_graph "$root"); [[ -z "$graph" ]] || graph="${graph#"$root"/}"
reqjson=$(printf '%s\n' ${reqs[@]+"${reqs[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')
ucjson=$(printf '%s\n' ${ucs[@]+"${ucs[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')

doc=$(jq --arg id "$id" --arg title "$title" --arg date "$(aa_now | cut -c1-10)" --arg author "${AA_AUTHOR:-coding-agent}" \
  --arg rev "$rev" --arg graph "$graph" --argjson reqs "$reqjson" --argjson ucs "$ucjson" '
  walk(if type == "string" then
         {"{{ID}}": $id, "{{TITLE}}": $title, "{{DATE}}": $date, "{{AUTHOR}}": $author, "{{REV}}": $rev, "{{GRAPH}}": $graph}[.] // .
       else . end)
  | .intent.requirements = $reqs | .intent.use_cases = $ucs
  | .plan.tests[0].verifies = $reqs
  | if $rev == "" then del(.base.rev) else . end
  | if $graph == "" then del(.base.graph) else . end' "$SKILL/templates/proposal.json")

if $stdout; then printf '%s\n' "$doc"; exit 0; fi
dest="$dir/$id-$slug.json"
[[ ! -e "$dest" ]] || $force || aa_die "$dest exists (use --force)"
mkdir -p "$dir"
printf '%s\n' "$doc" > "$dest"
printf '%s\n' "$dest"
