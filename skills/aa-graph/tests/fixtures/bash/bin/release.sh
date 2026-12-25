#!/usr/bin/env bash
# release.sh — tag and publish.
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$HERE/../lib/log.sh"
. "$HERE/../lib/util.sh"

# Publish one region.
publish() {
  log_info "publishing to $(region_or_default "$1")"
}

publish "${1:-}" || log_die "publish failed"
