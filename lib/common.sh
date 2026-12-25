#!/usr/bin/env bash
# AAstack shared helpers. Source this file from every script:
#   . "$(dirname "${BASH_SOURCE[0]}")/../../../lib/common.sh"
#
# Provides logging, tool checks, the ast-grep command, repository paths and
# the file-extension -> ast-grep language map used by every skill.

# shellcheck disable=SC2034  # variables are used by the scripts that source this file

AA_VERSION="0.1.0"

# Directory of the AAstack checkout (this file lives in <AA_HOME>/lib).
AA_HOME="${AA_HOME:-$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

if [[ -t 2 && -z "${NO_COLOR:-}" ]]; then
  _aa_c_red=$'\033[31m'; _aa_c_yel=$'\033[33m'; _aa_c_grn=$'\033[32m'; _aa_c_dim=$'\033[2m'; _aa_c_off=$'\033[0m'
else
  _aa_c_red=""; _aa_c_yel=""; _aa_c_grn=""; _aa_c_dim=""; _aa_c_off=""
fi

# Print an error and exit. Usage: aa_die "message" [exit-code]
aa_die()  { printf '%saastack: %s%s\n' "$_aa_c_red" "$1" "$_aa_c_off" >&2; exit "${2:-1}"; }
# Print a warning to stderr.
aa_warn() { printf '%swarning: %s%s\n' "$_aa_c_yel" "$*" "$_aa_c_off" >&2; }
# Print progress information to stderr (keeps stdout clean for data).
aa_info() { printf '%s%s%s\n' "$_aa_c_dim" "$*" "$_aa_c_off" >&2; }
# Print a success line to stderr.
aa_ok()   { printf '%s%s%s\n' "$_aa_c_grn" "$*" "$_aa_c_off" >&2; }

# Fail unless every named command is on PATH. Usage: aa_need jq git
aa_need() {
  local missing=() c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing+=("$c"); done
  ((${#missing[@]} == 0)) || aa_die "missing required tool(s): ${missing[*]} (run: aastack doctor)"
}

# Resolve the ast-grep command into the array AA_SG.
# Order: $AA_SG_BIN, ast-grep, sg (only if it really is ast-grep), npx @ast-grep/cli.
# Note: on many Linux systems `sg` is the shadow-utils "switch group" tool.
aa_sg_init() {
  if [[ -n "${AA_SG_BIN:-}" ]]; then AA_SG=("$AA_SG_BIN"); return 0; fi
  if command -v ast-grep >/dev/null 2>&1; then AA_SG=(ast-grep); return 0; fi
  if command -v sg >/dev/null 2>&1 && sg --version 2>/dev/null | grep -qi 'ast-grep'; then AA_SG=(sg); return 0; fi
  if command -v npx >/dev/null 2>&1; then
    aa_warn "ast-grep not found on PATH; using 'npx --yes @ast-grep/cli' (slow). Install: npm i -g @ast-grep/cli"
    AA_SG=(npx --yes @ast-grep/cli); return 0
  fi
  aa_die "ast-grep is required: npm i -g @ast-grep/cli | pip install ast-grep-cli | cargo install ast-grep --locked | brew install ast-grep"
}

# Repository root: git top-level of $1 (default: current directory), else the directory itself.
aa_root() {
  local d="${1:-.}"
  (cd "$d" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || (cd "$d" && pwd)
}

# Output directory for generated files (graph, SBOM, reports). Usage: aa_out <root> [subdir]
aa_out() {
  local root="$1" sub="${2:-}" dir
  dir="${AA_OUT:-$root/.aastack/out}${sub:+/$sub}"
  mkdir -p "$dir"
  printf '%s\n' "$dir"
}

# Map a file path to its ast-grep language id (empty when none).
aa_lang_of() {
  local f ext
  f=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  case "$f" in
    *.d.ts) printf 'TypeScript'; return ;;
  esac
  ext="${f##*.}"
  case "$ext" in
    ts|mts|cts) printf 'TypeScript' ;;
    tsx) printf 'Tsx' ;;
    js|jsx|mjs|cjs) printf 'JavaScript' ;;
    py|pyi) printf 'Python' ;;
    go) printf 'Go' ;;
    java) printf 'Java' ;;
    kt|kts) printf 'Kotlin' ;;
    cs) printf 'CSharp' ;;
    rs) printf 'Rust' ;;
    rb|rake|gemspec) printf 'Ruby' ;;
    php) printf 'Php' ;;
    swift) printf 'Swift' ;;
    c|h) printf 'C' ;;
    cc|cpp|cxx|hpp|hh|hxx|ipp) printf 'Cpp' ;;
    scala|sc) printf 'Scala' ;;
    lua) printf 'Lua' ;;
    ex|exs) printf 'Elixir' ;;
    hs) printf 'Haskell' ;;
    sh|bash|zsh|ksh) printf 'Bash' ;;
    dart) printf 'Dart' ;;
    sol) printf 'Solidity' ;;
    nix) printf 'Nix' ;;
    tf|tfvars|hcl) printf 'Hcl' ;;
    html|htm) printf 'Html' ;;
    css) printf 'Css' ;;
    json) printf 'Json' ;;
    yml|yaml) printf 'Yaml' ;;
    *) printf '' ;;
  esac
}

# The 27 language ids understood by ast-grep 0.51 (TypeScript and Tsx are separate grammars).
AA_ALL_LANGS=(Bash C Cpp CSharp Css Dart Elixir Go Haskell Hcl Html Java JavaScript Json Kotlin Lua Nix Php Python Ruby Rust Scala Solidity Swift Tsx TypeScript Yaml)

# Directories never worth indexing or scanning.
AA_PRUNE_DIRS=(.git .hg .svn node_modules bower_components vendor dist build out target .next .nuxt .venv venv env __pycache__ .mypy_cache .pytest_cache .tox .gradle .idea .vscode .aastack coverage .terraform .dart_tool Pods DerivedData)

# List files under a root, relative paths, one per line.
# Uses git (tracked + untracked, honouring .gitignore) when possible, else find with prune list.
aa_list_files() {
  local root="$1"
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$root" ls-files -co --exclude-standard 2>/dev/null | grep -v -E '(^|/)\.aastack/' || true
  else
    local args=() d
    for d in "${AA_PRUNE_DIRS[@]}"; do args+=(-name "$d" -o); done
    (cd "$root" && find . \( "${args[@]}" -false \) -prune -o -type f -print | sed 's|^\./||')
  fi
}

# ISO-8601 UTC timestamp.
aa_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# Short git revision of a root, or "none".
aa_rev() { git -C "$1" rev-parse --short HEAD 2>/dev/null || printf 'none'; }

# Make a temporary directory that is removed when the calling shell exits.
# Usage: aa_tmpdir VAR   (sets VAR; never call it inside $(...), the trap would fire at once)
AA_TMP_DIRS=()
aa_tmpdir() {
  local __aa_var="$1" __aa_t
  __aa_t=$(mktemp -d "${TMPDIR:-/tmp}/aastack.XXXXXX") || aa_die "cannot create temp dir"
  AA_TMP_DIRS+=("$__aa_t")
  trap 'rm -rf "${AA_TMP_DIRS[@]}"' EXIT
  printf -v "$__aa_var" '%s' "$__aa_t"
}

# Absolute path of a file or directory.
aa_abspath() {
  if [[ -d "$1" ]]; then (cd "$1" && pwd); else printf '%s/%s\n' "$(cd "$(dirname "$1")" && pwd)" "$(basename "$1")"; fi
}
