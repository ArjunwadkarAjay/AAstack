#!/usr/bin/env bash
# Logging helpers.

LOG_LEVEL=info

# Print an info line.
log_info() { printf '[info] %s\n' "$*"; }

# Print an error line and exit.
log_die() { log_info "fatal: $*"; exit 1; }
