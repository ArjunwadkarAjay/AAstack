#!/usr/bin/env bash
# propose-md.sh — render a proposal (and its review) as Markdown for a pull request, an issue or a document.
#
# Usage: propose-md.sh FILE [options]
#   --review R    review to show next to each change (default: <id>.review.json beside FILE, when it exists)
#   --no-review   do not show a review
#   --root DIR    repository whose docs/ears/*.md give the requirement text (default: git top-level)
#   --out FILE    write the Markdown to FILE as well as stdout
#
# The PDL of each change is printed in a ```pdl block; embedded code of an imported CodeAtlas proposal is left out.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,10p' "$0"; }
file=""; review=""; noreview=false; root=""; out=""
while (($#)); do
  case "$1" in
    --review) review="$2"; shift 2 ;;
    --no-review) noreview=true; shift ;;
    --root) root="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) [[ -z "$file" ]] || aa_die "one proposal at a time" 2; file="$1"; shift ;;
  esac
done
[[ -n "$file" ]] || { usage >&2; exit 2; }
aa_need jq awk
ap_check_json "$file"
aa_tmpdir tmp
if [[ -n "$root" ]]; then root=$(ap_root "$root"); else root=$(aa_root "$(dirname "$file")" 2>/dev/null || true); fi

if $noreview; then review=""; elif [[ -z "$review" ]]; then review=$(ap_review_for "$file"); fi
if [[ -n "$review" ]]; then
  ap_check_json "$review"
  jq -e '.format == "aastack.review/v1"' "$review" >/dev/null || aa_warn "$review is not an aastack.review/v1 file"
  pid=$(jq -r '.id // empty' "$file"); rid=$(jq -r '.proposal // empty' "$review")
  [[ -z "$pid" || -z "$rid" || "$pid" == "$rid" ]] || aa_warn "review $review is for $rid, not $pid"
  cp "$review" "$tmp/review.json"
else
  echo null > "$tmp/review.json"
fi
if [[ -n "$root" ]]; then ap_ears_json "$root" > "$tmp/ears.json"; else echo null > "$tmp/ears.json"; fi

ap_jq -r -f "$SKILL/lib/md.jq" --slurpfile review "$tmp/review.json" --slurpfile ears "$tmp/ears.json" "$file" > "$tmp/out.md" 2>"$tmp/jq.err" \
  || { cat "$tmp/jq.err" >&2; aa_die "rendering failed"; }
cat "$tmp/out.md"
[[ -z "$out" ]] || cp "$tmp/out.md" "$out"
exit 0
