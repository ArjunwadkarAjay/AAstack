#!/usr/bin/env bash
# vapt-repo.sh — source repository, latest version and changelog of a package (purl-repo.sh).
set -eo pipefail
exec bash "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/purl-repo.sh" "$@"
