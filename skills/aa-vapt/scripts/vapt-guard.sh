#!/usr/bin/env bash
# vapt-guard.sh — check packages exist and are not typosquats before adding them (dep-guard.sh).
set -eo pipefail
exec bash "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/dep-guard.sh" "$@"
