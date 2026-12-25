#!/usr/bin/env bash
# vapt-purl.sh — parse, build or normalise package URLs (purl.sh).
set -eo pipefail
exec bash "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/purl.sh" "$@"
