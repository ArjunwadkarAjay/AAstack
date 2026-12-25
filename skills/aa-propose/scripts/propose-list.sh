#!/usr/bin/env bash
# propose-list.sh — list the change proposals of a repository with their status and review.
#
# Usage: propose-list.sh [options]
#   --root DIR     repository (default: git top-level of the current directory)
#   --dir DIR      proposals directory (default: <root>/docs/proposals)
#   --status S     only proposals with this status (draft, review, accepted, rejected, implemented, superseded)
#   --json         print JSON: [{id, status, title, file, changes, requirements, review}]
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,8p' "$0"; }
root=""; dir=""; status=""; json=false
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --dir) dir="$2"; shift 2 ;;
    --status) status="$2"; shift 2 ;;
    --json) json=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
aa_need jq
if [[ -z "$dir" ]]; then root=$(ap_root "$root"); dir="$root/docs/proposals"; fi
aa_tmpdir tmp

: > "$tmp/rows.jsonl"
if [[ -d "$dir" ]]; then
  for f in "$dir"/*.json; do
    [[ -f "$f" ]] || continue
    case "$f" in *.review.json) continue ;; esac
    jq -e 'type == "object" and ((.format // "") | test("proposal/v1$"))' "$f" >/dev/null 2>&1 || continue
    rv=$(ap_review_for "$f")
    if [[ -n "$rv" ]]; then cp "$rv" "$tmp/review.json"; else echo null > "$tmp/review.json"; fi
    ap_jq -c --arg file "${f#"${root:+$root/}"}" --slurpfile review "$tmp/review.json" 'include "proposal";
      .id as $rawId | normalize
      | {id: (.id // $rawId // null), status: (.status // null), title: (.title // ""), file: $file, format: (.imported_from.format // "aastack.proposal/v1"),
         changes: ((.changes // []) | length), requirements: (.intent.requirements // []),
         review: ($review[0] | if . == null then null
                   else {reviewer: (.reviewer // null), reviewed: (.reviewed // null),
                         accept: ([.decisions[]? | select(.decision == "accept")] | length),
                         reject: ([.decisions[]? | select(.decision == "reject")] | length),
                         comment: ([.decisions[]? | select(.decision == "comment")] | length)} end)}' "$f" >> "$tmp/rows.jsonl"
  done
fi
jq -s --arg status "$status" 'map(select($status == "" or .status == $status)) | sort_by(.id // "")' "$tmp/rows.jsonl" > "$tmp/rows.json"

if $json; then cat "$tmp/rows.json"; exit 0; fi
if [[ "$(jq length "$tmp/rows.json")" == 0 ]]; then aa_info "no proposals in $dir${status:+ with status $status}"; exit 0; fi
jq -r '
  def pad($n): tostring | . + (" " * $n) | .[0:$n];
  "ID       STATUS       CHANGES  REVIEW            TITLE",
  (.[] | "\(.id // "?" | pad(8)) \(.status // "?" | pad(12)) \(.changes | tostring | pad(8)) "
         + "\(if .review then "\(.review.accept) ok \(.review.reject) no \(.review.comment) note" else "-" end | pad(17)) "
         + "\(.title)\(if (.requirements | length) > 0 then " [" + (.requirements | join(", ")) + "]" else "" end)"
         + "\(if .format != "aastack.proposal/v1" then " (CodeAtlas)" else "" end)\n         \(.file)")' "$tmp/rows.json"
