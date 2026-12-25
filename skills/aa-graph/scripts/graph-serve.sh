#!/usr/bin/env bash
# graph-serve.sh — serve a repository and the static graph viewer over HTTP on 127.0.0.1.
#
# Usage: graph-serve.sh [--port P] [--root DIR] [--background] [--stop] [--no-build]
#   --port P       first port to try (default 8765; the next free one up to P+20 is used)
#   --root DIR     repository to serve (default: git top-level of the current directory)
#   --background   start the server in the background, print its URL, record its PID in .aastack/out/serve.pid
#   --stop         stop the background server recorded in .aastack/out/serve.pid
#   --no-build     do not build .aastack/out/graph.json when it is missing
# Prints the viewer URL, for example
#   http://127.0.0.1:8765/.aastack/out/viewer/index.html?graph=/.aastack/out/graph.json&proposals=/docs/proposals/P-0001.json
# Proposals are the docs/proposals/*.json files; saved reviews (*.review.json) go in reviews=,
# so the viewer restores their decisions.
# When the viewer (skills/aa-graph/viewer) is outside the repository, as for a plugin install, it is copied
# into <root>/.aastack/out/viewer/ so that one server serves the viewer, the graph and the proposals.
# Server: python3 -m http.server, else ruby (webrick), php -S or busybox httpd; it listens on 127.0.0.1 only.
# The viewer also works without a server: open viewer/index.html and pick the files.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

usage() { awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; }
val() { [[ $# -ge 2 && -n "$2" ]] || aa_die "$1 needs a value (see --help)"; }

port=8765; root=""; background=false; stop=false; build=true
while (($#)); do
  case "$1" in
    --port) val "$@"; [[ "$2" =~ ^[0-9]+$ ]] || aa_die "--port needs a number"; port="$2"; shift 2 ;;
    --root) val "$@"; root="$2"; shift 2 ;;
    --background) background=true; shift ;;
    --stop) stop=true; shift ;;
    --no-build) build=false; shift ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
if [[ -n "$root" ]]; then [[ -d "$root" ]] || aa_die "not a directory: $root"; root=$(aa_abspath "$root"); else root=$(aa_root .); fi
out=$(aa_out "$root")
pidfile="$out/serve.pid"

# ------------------------------------------------------------------ stop
if $stop; then
  [[ -f "$pidfile" ]] || aa_die "no background server recorded in $pidfile"
  read -r pid oldport < "$pidfile" || true
  [[ "$pid" =~ ^[0-9]+$ ]] || aa_die "bad pid file $pidfile"
  if kill -0 "$pid" 2>/dev/null; then kill "$pid" && aa_ok "stopped server $pid (port ${oldport:-?})"
  else aa_warn "server $pid is not running"; fi
  rm -f "$pidfile"
  exit 0
fi

# ------------------------------------------------------------------ what to serve
case "$out" in "$root"/*) ;; *) aa_die "AA_OUT ($out) is outside $root; the server can only serve files under the root" ;; esac
graph="$out/graph.json"
if [[ ! -f "$graph" ]]; then
  if $build; then
    aa_info "building the code graph of $root"
    "$HERE/graph-build.sh" "$root" --out "$graph" --quiet >/dev/null || aa_die "graph build failed"
  else
    aa_warn "no graph at $graph; the viewer will ask for one"
  fi
fi

viewer="${AA_VIEWER_DIR:-$SKILL/viewer}"
[[ -f "$viewer/index.html" ]] || aa_die "viewer not found: $viewer/index.html"
viewer=$(aa_abspath "$viewer")
case "$viewer/" in
  "$root"/*) vpath="${viewer#"$root"/}" ;;           # the viewer is inside the repository: serve it in place
  *) mkdir -p "$out/viewer"; cp -R "$viewer/." "$out/viewer/"; vpath="${out#"$root"/}/viewer" ;;
esac

uri_path() { # repo-relative path -> /percent/encoded/path
  jq -rn --arg p "$1" '"/" + ($p | split("/") | map(@uri) | join("/"))'
}
query="graph=$(uri_path "${graph#"$root"/}")"
props=""; reviews=""
if [[ -d "$root/docs/proposals" ]]; then
  for f in "$root"/docs/proposals/*.json; do
    [[ -f "$f" ]] || continue
    case "$f" in
      *.review.json) reviews="${reviews:+$reviews,}$(uri_path "${f#"$root"/}")" ;;
      *) props="${props:+$props,}$(uri_path "${f#"$root"/}")" ;;
    esac
  done
fi
[[ -n "$props" ]] && query="$query&proposals=$props"
[[ -n "$reviews" ]] && query="$query&reviews=$reviews"

# ------------------------------------------------------------------ server
busy() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
p=$port
while busy "$p"; do
  p=$((p + 1)); ((p <= port + 20)) || aa_die "no free port in $port..$((port + 20))"
done
port=$p
url="http://127.0.0.1:$port/$vpath/index.html?$query"

serve() { # exec the first available server (exec, so a background job's PID is the server's)
  if command -v python3 >/dev/null 2>&1; then
    exec python3 -m http.server "$port" --bind 127.0.0.1 --directory "$root"
  elif command -v ruby >/dev/null 2>&1 && ruby -e 'require "webrick"' 2>/dev/null; then
    exec ruby -run -e httpd -- --bind-address=127.0.0.1 --port="$port" "$root"
  elif command -v php >/dev/null 2>&1; then
    exec php -S "127.0.0.1:$port" -t "$root"
  elif command -v busybox >/dev/null 2>&1; then
    exec busybox httpd -f -p "127.0.0.1:$port" -h "$root"
  fi
  aa_die "no HTTP server found: install python3 (or ruby with webrick, php, busybox)"
}

if $background; then
  if [[ -f "$pidfile" ]]; then
    read -r oldpid oldport < "$pidfile" || true
    if [[ "$oldpid" =~ ^[0-9]+$ ]] && kill -0 "$oldpid" 2>/dev/null; then
      aa_die "a server is already running (pid $oldpid, port ${oldport:-?}); stop it with: graph-serve.sh --stop"
    fi
  fi
  serve > "$out/serve.log" 2>&1 &
  pid=$!
  i=0
  until busy "$port"; do
    kill -0 "$pid" 2>/dev/null || aa_die "the server exited: $(tail -n 3 "$out/serve.log" 2>/dev/null | tr '\n' ' ')"
    i=$((i + 1)); ((i < 100)) || { kill "$pid" 2>/dev/null || true; aa_die "the server did not start on port $port"; }
    sleep 0.1
  done
  printf '%s %s\n' "$pid" "$port" > "$pidfile"
  aa_ok "serving $root on port $port (pid $pid; stop with: graph-serve.sh --stop)"
  printf '%s\n' "$url"
else
  aa_ok "serving $root on http://127.0.0.1:$port (Ctrl-C to stop)"
  printf '%s\n' "$url"
  serve
fi
