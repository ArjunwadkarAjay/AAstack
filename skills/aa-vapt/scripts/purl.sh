#!/usr/bin/env bash
# purl.sh — parse and build package URLs (PURL, ECMA-427).
#
# Usage:
#   purl.sh parse <purl>...      one JSON object per purl: {type,namespace,name,version,qualifiers,subpath}
#   purl.sh build <json>         JSON object (or '-' for stdin) -> canonical purl string
#   purl.sh base <purl>          purl without version, qualifiers and subpath
#   purl.sh name <purl>          name as the ecosystem writes it (@scope/x, group:artifact, vendor/x)
# Percent-decoding (UTF-8 aware) on parse, percent-encoding on build; ':' is never encoded.
# Type rules applied: type lowercased; pypi names lowercased with '_' -> '-';
# github, bitbucket, composer and hex names lowercased.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

cmd="${1:-}"; shift || true
case "$cmd" in
  -h|--help|"") vapt_usage "$0"; exit 0 ;;
esac
aa_need jq
(($# > 0)) || aa_die "purl.sh $cmd: missing argument (see --help)"
case "$cmd" in
  parse) for p in "$@"; do vapt_jq -cn --arg p "$p" 'include "vapt"; $p | purl_parse' || aa_die "invalid purl: $p"; done ;;
  build) if [[ "$1" == - ]]; then vapt_jq -r 'include "vapt"; purl_build'; else vapt_jq -rn --argjson o "$1" 'include "vapt"; $o | purl_build'; fi ;;
  base) for p in "$@"; do vapt_jq -rn --arg p "$p" 'include "vapt"; $p | purl_base'; done ;;
  name) for p in "$@"; do vapt_jq -rn --arg p "$p" 'include "vapt"; $p | purl_parse | purl_display'; done ;;
  *) aa_die "unknown purl.sh command: $cmd (parse|build|base|name)" ;;
esac
