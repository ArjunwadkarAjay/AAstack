#!/usr/bin/env bash
# docs-adr.sh — create the next architecture decision record (Nygard format) in docs/adr/.
#
# Usage: docs-adr.sh --title TITLE [options]
#   --title TITLE        the decision as a short noun phrase, e.g. "Use PostgreSQL for orders"
#   --status STATUS      Proposed (default), Accepted, Deprecated, Superseded
#   --supersedes NUMBER  the record this one replaces (adds a link under Status)
#   --root DIR           repository (default: git top level of the current directory)
#   --docs DIR           docs folder (default: <root>/docs)
#   -h, --help           show this help
#
# Writes docs/adr/NNNN-<title-in-kebab-case>.md with the next free number and prints its path.
# Add the decision to the Key decisions table of docs/architecture.md when it is accepted.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/docs-common.sh
. "$HERE/../lib/docs-common.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
root="."; docs=""; title=""; status="Proposed"; supersedes=""
while (($#)); do
  case "$1" in
    --title) title="$2"; shift 2 ;;
    --status) status="$2"; shift 2 ;;
    --supersedes) supersedes="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --docs) docs="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
title=$(docs_trim "$title")
[[ -n "$title" ]] || aa_die "--title is required (see --help)" 2
root=$(aa_root "$root")
[[ -n "$docs" ]] || docs="$root/docs"
mkdir -p "$docs/adr"
last=$(ls "$docs/adr" | awk '/^[0-9][0-9][0-9][0-9]-.*\.md$/ { n = substr($0, 1, 4) + 0; if (n > m) m = n } END { print m + 0 }')
num=$((last + 1))
nnnn=$(printf '%04d' "$num")
slug=$(docs_slug "$title")
page="$docs/adr/$nnnn-$slug.md"
[[ ! -e "$page" ]] || aa_die "$page exists"
int_re='^[0-9]+$'
if [[ -n "$supersedes" ]]; then
  [[ "$supersedes" =~ $int_re ]] || aa_die "--supersedes takes an ADR number" 2
  old=$(printf '%04d' "$((10#${supersedes}))")
  target=$(ls "$docs/adr" | awk -v p="$old-" 'index($0, p) == 1 { print; exit }')
  [[ -n "$target" ]] || aa_die "no ADR numbered $old in $docs/adr"
  status="$status"$'\n\n'"Supersedes [ADR $((10#$old))]($target)."
fi
docs_render "$DOCS_TEMPLATES/adr.md" "$page" "NUMBER=$num" "TITLE=$title" "STATUS=$status" "DATE=$(date -u +%Y-%m-%d)"
aa_ok "wrote ${page#"$root"/}"
printf '%s\n' "${page#"$root"/}"
