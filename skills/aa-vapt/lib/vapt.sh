#!/usr/bin/env bash
# vapt.sh — shared helpers for the aa-vapt scripts. Source it after lib/common.sh:
#   . "$HERE/../../../lib/common.sh"; . "$HERE/../lib/vapt.sh"
#
# Provides: vapt_jq (jq with lib/vapt.jq loaded), vapt_http / vapt_download (curl with a cache,
# an offline switch and service base URLs that can point at mirrors), vapt_sha256, vapt_uuid.
#
# Environment:
#   AA_OFFLINE=1          never touch the network (cache and local inputs only)
#   AA_VAPT_CACHE=DIR     HTTP cache (default ~/.cache/aastack/vapt)
#   AA_VAPT_TTL=MIN       cache lifetime in minutes (default 1440)
#   AA_VAPT_NO_CACHE=1    bypass the cache
#   AA_HTTP_TIMEOUT=SEC   per request timeout (default 30)
#   GITHUB_TOKEN          sent to the GitHub API only (raises the rate limit)
#   AA_<SERVICE>_URL      base URL of each service, listed below (mirrors, proxies, tests)

VAPT_LIB="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAPT_UA="aastack-vapt/${AA_VERSION:-0.1.0}"
VAPT_CACHE="${AA_VAPT_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/aastack/vapt}"

: "${AA_OSV_URL:=https://api.osv.dev}"
: "${AA_OSV_BUCKET_URL:=https://osv-vulnerabilities.storage.googleapis.com}"
: "${AA_DEPSDEV_URL:=https://api.deps.dev}"
: "${AA_ECOSYSTEMS_URL:=https://packages.ecosyste.ms}"
: "${AA_EPSS_URL:=https://api.first.org/data/v1/epss}"
: "${AA_KEV_URL:=https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json}"
: "${AA_GITHUB_API:=https://api.github.com}"
: "${AA_GITHUB_RAW:=https://raw.githubusercontent.com}"
: "${AA_NPM_REGISTRY:=https://registry.npmjs.org}"
: "${AA_PYPI_URL:=https://pypi.org}"
: "${AA_CRATES_URL:=https://crates.io}"
: "${AA_CRATES_STATIC:=https://static.crates.io}"
: "${AA_GOPROXY_URL:=https://proxy.golang.org}"
: "${AA_MAVEN_URL:=https://repo1.maven.org/maven2}"
: "${AA_RUBYGEMS_URL:=https://rubygems.org}"
: "${AA_PACKAGIST_URL:=https://packagist.org}"
: "${AA_NUGET_URL:=https://api.nuget.org}"
: "${AA_PUB_URL:=https://pub.dev}"
: "${AA_HEX_URL:=https://hex.pm}"
: "${AA_HACKAGE_URL:=https://hackage.haskell.org}"
: "${AA_COCOAPODS_TRUNK:=https://trunk.cocoapods.org}"
: "${AA_COCOAPODS_CDN:=https://cdn.cocoapods.org}"
: "${AA_TRIVY_RELEASES:=https://github.com/aquasecurity/trivy/releases}"

# jq with the shared module. Programs start with: include "vapt";
vapt_jq() { jq -L "$VAPT_LIB" "$@"; }

vapt_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d' ' -f1
  else cksum | tr ' ' '-'; fi
}
vapt_file_sha256() { vapt_sha256 < "$1"; }

# Random version-4 UUID.
vapt_uuid() {
  local h
  if command -v uuidgen >/dev/null 2>&1; then uuidgen | tr 'A-Z' 'a-z'; return 0; fi
  h=$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')
  printf '%s-%s-4%s-a%s-%s\n' "${h:0:8}" "${h:8:4}" "${h:13:3}" "${h:17:3}" "${h:20:12}"
}

_vapt_fresh() { [[ -n "$(find "$1" -mmin "-${AA_VAPT_TTL:-1440}" 2>/dev/null)" ]]; }

# vapt_http METHOD URL [BODY] [ACCEPT]
# Prints the body. Returns 0 on 2xx, 4 on 404/410, 2 when offline or unreachable, 1 otherwise.
vapt_http() {
  local method="$1" url="$2" body="${3:-}" accept="${4:-application/json}" key file code
  local -a hdr
  hdr=(-H "Accept: $accept")
  key=$(printf '%s %s %s' "$method" "$url" "$body" | vapt_sha256)
  file="$VAPT_CACHE/http/${key:0:2}/$key"
  if [[ -z "${AA_VAPT_NO_CACHE:-}" ]]; then
    if [[ -f "$file" ]] && _vapt_fresh "$file"; then cat "$file"; return 0; fi
    if [[ -f "$file.miss" ]] && [[ -n "$(find "$file.miss" -mmin -60 2>/dev/null)" ]]; then return 4; fi
  fi
  [[ "${AA_OFFLINE:-0}" == 1 ]] && return 2
  mkdir -p "$(dirname "$file")"
  case "$url" in "$AA_GITHUB_API"/*) [[ -n "${GITHUB_TOKEN:-}" ]] && hdr+=(-H "Authorization: Bearer $GITHUB_TOKEN") ;; esac
  if [[ "$method" == POST ]]; then
    code=$(curl -sS -L --max-time "${AA_HTTP_TIMEOUT:-30}" -A "$VAPT_UA" "${hdr[@]}" -H 'Content-Type: application/json' \
      --data-binary "$body" -o "$file.part" -w '%{http_code}' "$url" 2>/dev/null) || code=000
  else
    code=$(curl -sS -L --max-time "${AA_HTTP_TIMEOUT:-30}" -A "$VAPT_UA" "${hdr[@]}" \
      -o "$file.part" -w '%{http_code}' "$url" 2>/dev/null) || code=000
  fi
  case "$code" in
    2??) mv "$file.part" "$file"; rm -f "$file.miss"; cat "$file"; return 0 ;;
    404|410) rm -f "$file.part"; : > "$file.miss"; return 4 ;;
    000) rm -f "$file.part"; return 2 ;;
    *) rm -f "$file.part"; [[ -n "${AA_VAPT_DEBUG:-}" ]] && aa_warn "HTTP $code for $url"; return 1 ;;
  esac
}
vapt_get() { vapt_http GET "$@"; }

# vapt_download URL DEST — binary download through the cache. Same return codes as vapt_http.
vapt_download() {
  local url="$1" dest="$2" key file code
  key=$(printf 'DL %s' "$url" | vapt_sha256)
  file="$VAPT_CACHE/dl/${key:0:2}/$key"
  if [[ -f "$file" && -z "${AA_VAPT_NO_CACHE:-}" ]]; then cp "$file" "$dest"; return 0; fi
  [[ "${AA_OFFLINE:-0}" == 1 ]] && return 2
  mkdir -p "$(dirname "$file")"
  code=$(curl -sS -L --max-time "${AA_HTTP_TIMEOUT:-120}" -A "$VAPT_UA" -o "$file.part" -w '%{http_code}' "$url" 2>/dev/null) || code=000
  case "$code" in
    2??) mv "$file.part" "$file"; cp "$file" "$dest"; return 0 ;;
    404|410) rm -f "$file.part"; return 4 ;;
    000) rm -f "$file.part"; return 2 ;;
    *) rm -f "$file.part"; return 1 ;;
  esac
}

# Percent-encode one URL path segment or query value.
vapt_urlenc() { jq -rn --arg s "$1" '$s | @uri'; }

# Usage text: the comment block at the top of a script (after the shebang, up to the first non-comment line).
vapt_usage() { awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$1"; }

# Project test command(s) detected from files in <root>, one per line.
vapt_test_commands() {
  local r="$1" pm
  if [[ -f "$r/package.json" ]] && jq -e '.scripts.test // empty' "$r/package.json" >/dev/null 2>&1; then
    pm=npm; [[ -f "$r/pnpm-lock.yaml" ]] && pm=pnpm; [[ -f "$r/yarn.lock" ]] && pm=yarn; [[ -f "$r/bun.lock" || -f "$r/bun.lockb" ]] && pm=bun
    echo "$pm test"
  fi
  if [[ -f "$r/pyproject.toml" || -f "$r/pytest.ini" || -f "$r/setup.cfg" || -f "$r/tox.ini" || -d "$r/tests" ]] && ls "$r"/*.py "$r"/pyproject.toml "$r"/requirements*.txt >/dev/null 2>&1; then
    if [[ -f "$r/poetry.lock" ]]; then echo "poetry run pytest"; elif [[ -f "$r/uv.lock" ]]; then echo "uv run pytest"; else echo "pytest"; fi
  fi
  [[ -f "$r/go.mod" ]] && echo "go test ./..."
  [[ -f "$r/Cargo.toml" ]] && echo "cargo test"
  [[ -f "$r/pom.xml" ]] && echo "mvn -q test"
  if [[ -f "$r/build.gradle" || -f "$r/build.gradle.kts" ]]; then if [[ -f "$r/gradlew" ]]; then echo "./gradlew test"; else echo "gradle test"; fi; fi
  ls "$r"/*.sln "$r"/*.csproj "$r"/*.fsproj >/dev/null 2>&1 && echo "dotnet test"
  if [[ -f "$r/composer.json" ]]; then if jq -e '.scripts.test // empty' "$r/composer.json" >/dev/null 2>&1; then echo "composer test"; else echo "vendor/bin/phpunit"; fi; fi
  if [[ -f "$r/Gemfile" ]]; then if [[ -d "$r/spec" ]]; then echo "bundle exec rspec"; else echo "bundle exec rake test"; fi; fi
  [[ -f "$r/mix.exs" ]] && echo "mix test"
  if [[ -f "$r/pubspec.yaml" ]]; then if grep -q 'sdk: flutter' "$r/pubspec.yaml"; then echo "flutter test"; else echo "dart test"; fi; fi
  [[ -f "$r/Package.swift" ]] && echo "swift test"
  ls "$r"/*.cabal >/dev/null 2>&1 && echo "cabal test"
  return 0
}
