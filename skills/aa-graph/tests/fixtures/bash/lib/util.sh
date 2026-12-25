#!/usr/bin/env bash
readonly DEFAULT_REGION="eu-west-1"
cache_dir=""

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  printf '%s' "${s%"${s##*[![:space:]]}"}"
}

function region_or_default {
  local r
  r=$(trim "$1")
  [[ -n "$r" ]] && printf '%s' "$r" || printf '%s' "$DEFAULT_REGION"
}
