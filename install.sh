#!/usr/bin/env bash
# install.sh — install the AAstack command line and, optionally, its skills without the plugin system.
#
# Usage: ./install.sh [--prefix DIR] [--skills user|project] [--deps] [--uninstall]
#   (default)         link bin/aastack into ~/.local/bin (or --prefix DIR) and run `aastack doctor`
#   --skills user     link skills/aa-* into ~/.claude/skills (use instead of the Claude Code plugin)
#   --skills project  link skills/aa-* into ./.claude/skills of the current directory
#   --deps            install ast-grep (npm, pip, brew or cargo, whichever exists) and trivy
#   --uninstall       remove the links this script created
# The recommended way inside Claude Code is the plugin:
#   /plugin install aastack --marketplace ArjunwadkarAjay/AAstack
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
prefix="$HOME/.local/bin"; skills=""; deps=false; uninstall=false
while (($#)); do
  case "$1" in
    --prefix) prefix="$2"; shift 2 ;;
    --skills) skills="$2"; shift 2 ;;
    --deps) deps=true; shift ;;
    --uninstall) uninstall=true; shift ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

skills_dir=""
case "$skills" in
  "") ;;
  user) skills_dir="$HOME/.claude/skills" ;;
  project) skills_dir="$PWD/.claude/skills" ;;
  *) echo "--skills must be user or project" >&2; exit 1 ;;
esac

if $uninstall; then
  [[ -L "$prefix/aastack" ]] && rm -f "$prefix/aastack" && echo "removed $prefix/aastack"
  for d in "$HERE"/skills/aa-*; do
    for base in "$HOME/.claude/skills" "$PWD/.claude/skills"; do
      l="$base/$(basename "$d")"
      [[ -L "$l" ]] && rm -f "$l" && echo "removed $l"
    done
  done
  exit 0
fi

if $deps; then
  if ! command -v ast-grep >/dev/null 2>&1; then
    if command -v npm >/dev/null 2>&1; then npm install -g @ast-grep/cli
    elif command -v pip3 >/dev/null 2>&1; then pip3 install --user ast-grep-cli
    elif command -v brew >/dev/null 2>&1; then brew install ast-grep
    elif command -v cargo >/dev/null 2>&1; then cargo install ast-grep --locked
    else echo "cannot install ast-grep: need npm, pip3, brew or cargo" >&2; exit 1; fi
  fi
  if ! command -v trivy >/dev/null 2>&1 && [[ -f "$HERE/skills/aa-vapt/scripts/vapt-install.sh" ]]; then
    bash "$HERE/skills/aa-vapt/scripts/vapt-install.sh" || echo "trivy install failed (only aa-vapt needs it)" >&2
  fi
fi

mkdir -p "$prefix"
ln -sfn "$HERE/bin/aastack" "$prefix/aastack"
echo "linked $prefix/aastack -> $HERE/bin/aastack"
case ":$PATH:" in *":$prefix:"*) ;; *) echo "note: add $prefix to your PATH" ;; esac

if [[ -n "$skills_dir" ]]; then
  mkdir -p "$skills_dir"
  for d in "$HERE"/skills/aa-*; do
    ln -sfn "$d" "$skills_dir/$(basename "$d")"
    echo "linked $skills_dir/$(basename "$d")"
  done
  echo "note: without the plugin, the edit hook is not active; see README (Hook without the plugin)."
fi

"$HERE/bin/aastack" doctor || true
