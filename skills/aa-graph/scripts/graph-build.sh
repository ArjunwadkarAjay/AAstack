#!/usr/bin/env bash
# graph-build.sh — build the code graph of a repository with ast-grep (bash + jq only).
#
# Usage: graph-build.sh [root] [options]
#   --out FILE       output file (default: <root>/.aastack/out/graph.json)
#   --std            keep standard-library modules (node:fs, os, fmt, ...) as nodes
#   --langs LIST     only these ast-grep languages, comma separated (default: all found)
#   --keep-facts     also write facts.jsonl next to the output (debugging rules)
#   --only PATH      scan only this file (repeatable; repo-relative). Every file is still listed, so
#                    imports resolve; calls into unscanned files do not (graph-query outline uses it)
#   --quiet          no progress output
#   AASTACK_GRAPH_MAX_LINE=N  files with a line longer than N characters (minified bundles, generated
#                    data) are listed as files but not scanned (default 20000)
#
# What it records: repo, packages (manifests), directories, files, classes / interfaces /
# structs / enums / traits / types, functions, methods, fields, module variables and constants,
# and the relations contains (via `parent`), imports, calls, instantiates, renders, extends,
# implements and depends_on (manifest dependencies), each with a confidence tier:
#   local | import | scoped | unique | ambiguous | external | resolved | manifest
# Extraction rules ("packs") are plain ast-grep YAML in skills/aa-graph/packs/; a repository can
# add or override rules in .aastack/graph-packs/ (same file format, same rule ids replace ours).
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

root=""; out=""; std=false; langs=""; keep=false; quiet=false; only=()
while (($#)); do
  case "$1" in
    --out) out="$2"; shift 2 ;;
    --std) std=true; shift ;;
    --langs) langs="$2"; shift 2 ;;
    --keep-facts) keep=true; shift ;;
    --only) [[ -n "${2:-}" ]] || aa_die "--only needs a path"; only+=("${2#./}"); shift 2 ;;
    --quiet) quiet=true; shift ;;
    -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) root="$1"; shift ;;
  esac
done
log() { $quiet || aa_info "$@"; }

aa_need jq git awk
aa_sg_init
# An explicit root is used as given (it may be a sub-directory of a larger checkout).
if [[ -n "$root" ]]; then [[ -d "$root" ]] || aa_die "not a directory: $root"; root=$(aa_abspath "$root"); else root=$(aa_root .); fi
[[ -n "$out" ]] || out="$(aa_out "$root")/graph.json"
mkdir -p "$(dirname "$out")"
aa_tmpdir tmp
t0=$(date +%s)

# ------------------------------------------------------------------ 1. files and languages
log "listing files in $root"
aa_list_files "$root" | LC_ALL=C sort -u > "$tmp/all.txt"
# Language by extension (mirrors aa_lang_of); extensionless files are checked for a shell shebang.
awk '
function lang(p,   f, b, e) {
  f = tolower(p); b = f; sub(/^.*\//, "", b)
  if (f ~ /\.d\.ts$/) return "TypeScript"
  if (index(b, ".") == 0) return "?"
  e = b; sub(/^.*\./, "", e)
  if (e ~ /^(ts|mts|cts)$/) return "TypeScript"; if (e == "tsx") return "Tsx"
  if (e ~ /^(js|jsx|mjs|cjs)$/) return "JavaScript"; if (e ~ /^(py|pyi)$/) return "Python"
  if (e == "go") return "Go"; if (e == "java") return "Java"; if (e ~ /^(kt|kts)$/) return "Kotlin"
  if (e == "cs") return "CSharp"; if (e == "rs") return "Rust"; if (e ~ /^(rb|rake|gemspec)$/) return "Ruby"
  if (e == "php") return "Php"; if (e == "swift") return "Swift"; if (e ~ /^(c|h)$/) return "C"
  if (e ~ /^(cc|cpp|cxx|hpp|hh|hxx|ipp)$/) return "Cpp"; if (e ~ /^(scala|sc)$/) return "Scala"
  if (e == "lua") return "Lua"; if (e ~ /^(ex|exs)$/) return "Elixir"; if (e == "hs") return "Haskell"
  if (e ~ /^(sh|bash|zsh|ksh)$/) return "Bash"; if (e == "dart") return "Dart"; if (e == "sol") return "Solidity"
  if (e == "nix") return "Nix"; if (e ~ /^(tf|tfvars|hcl)$/) return "Hcl"; if (e ~ /^(html|htm)$/) return "Html"
  if (e == "css") return "Css"; if (e == "json") return "Json"; if (e ~ /^(yml|yaml)$/) return "Yaml"
  return ""
}
{ print lang($0) "\t" $0 }' "$tmp/all.txt" > "$tmp/lang0.tsv"

: > "$tmp/shebang.txt"
# Split on the first tab by hand: `IFS=$'\t' read` would strip the empty language field of
# unknown-extension files (tab is IFS whitespace) and shift the path into the language column.
while IFS= read -r line; do
  l=${line%%$'\t'*}; p=${line#*$'\t'}
  if [[ "$l" == "?" ]]; then
    if [[ -f "$root/$p" && -r "$root/$p" ]] && head -c 80 "$root/$p" 2>/dev/null | head -n 1 | grep -qE '^#!.*\b(ba|z|k)?sh\b'; then
      printf 'Bash\t%s\n' "$p"; printf '%s\n' "$p" >> "$tmp/shebang.txt"
    else printf '\t%s\n' "$p"; fi
  else printf '%s\t%s\n' "$l" "$p"; fi
done < "$tmp/lang0.tsv" > "$tmp/lang.tsv"

if [[ -n "$langs" ]]; then
  awk -F'\t' -v keep=",$langs," 'index(keep, "," $1 ",") > 0' "$tmp/lang.tsv" > "$tmp/src.tsv"
else
  awk -F'\t' '$1 != "" && $1 != "Json" && $1 != "Yaml"' "$tmp/lang.tsv" > "$tmp/src.tsv"
fi
if ((${#only[@]} > 0)); then
  printf '%s\n' "${only[@]}" > "$tmp/only.txt"
  awk -F'\t' 'NR == FNR { keep[$0] = 1; next } keep[$2]' "$tmp/only.txt" "$tmp/src.tsv" > "$tmp/src.keep" && mv "$tmp/src.keep" "$tmp/src.tsv"
fi
cut -f2 "$tmp/src.tsv" | grep -v '^$' > "$tmp/src.txt" || true
nsrc=$(wc -l < "$tmp/src.txt" | tr -d ' ')
log "$(wc -l < "$tmp/all.txt" | tr -d ' ') files, $nsrc source files"

# Minified or generated files (a bundle is one line of megabytes) are listed but not scanned:
# ast-grep's JSON repeats the whole source line in every match, so one such file can take more
# memory than the machine has, and there is nothing in it to navigate.
maxline=${AASTACK_GRAPH_MAX_LINE:-20000}
if ((nsrc > 0)); then
  (cd "$root" && tr '\n' '\0' < "$tmp/src.txt" | xargs -0 awk -v max="$maxline" 'length($0) > max { print FILENAME; nextfile }' 2>/dev/null) \
    | LC_ALL=C sort -u > "$tmp/minified.txt" || true
  if [[ -s "$tmp/minified.txt" ]]; then
    awk 'NR == FNR { skip[$0] = 1; next } !skip[$0]' "$tmp/minified.txt" "$tmp/src.txt" > "$tmp/src.keep" && mv "$tmp/src.keep" "$tmp/src.txt"
    awk -F'\t' 'NR == FNR { skip[$0] = 1; next } !skip[$2]' "$tmp/minified.txt" "$tmp/src.tsv" > "$tmp/src.keep" && mv "$tmp/src.keep" "$tmp/src.tsv"
    nsrc=$(wc -l < "$tmp/src.txt" | tr -d ' ')
    log "not scanning $(wc -l < "$tmp/minified.txt" | tr -d ' ') minified or generated file(s) with a line over $maxline characters: $(head -n 3 "$tmp/minified.txt" | tr '\n' ' ')"
  fi
fi

# Line counts of source files (awk over batches; empty files have no count).
: > "$tmp/loc.tsv"
if ((nsrc > 0)); then
  (cd "$root" && tr '\n' '\0' < "$tmp/src.txt" | xargs -0 awk 'FNR == 1 && NR > 1 { print n "\t" f } { n = FNR; f = FILENAME } END { if (NR > 0) print n "\t" f }' 2>/dev/null) > "$tmp/loc.tsv" || true
fi
jq -Rn --rawfile langs "$tmp/lang.tsv" --rawfile loc "$tmp/loc.tsv" '
  ($loc | split("\n") | map(select(length > 0) | split("\t") | {key: .[1], value: (.[0] | tonumber)}) | from_entries) as $l
  | $langs | split("\n") | map(select(length > 0) | split("\t") | {p: .[1], lang: (if .[0] == "" then null else .[0] end), loc: $l[.[1]]})' > "$tmp/files.json"

# ------------------------------------------------------------------ 2. packs (validated per grammar, cached)
lid() { # language id -> short rule-id code
  case "$1" in TypeScript) echo ts ;; Tsx) echo tsx ;; JavaScript) echo js ;; Python) echo py ;; Go) echo go ;;
    Java) echo java ;; Kotlin) echo kt ;; CSharp) echo cs ;; Rust) echo rs ;; Ruby) echo rb ;; Php) echo php ;;
    Swift) echo swift ;; C) echo c ;; Cpp) echo cpp ;; Scala) echo scala ;; Lua) echo lua ;; Elixir) echo ex ;;
    Haskell) echo hs ;; Bash) echo sh ;; Dart) echo dart ;; Solidity) echo sol ;; Html) echo html ;;
    *) printf '%s' "$1" | tr '[:upper:]' '[:lower:]' ;; esac
}
ext_for() { # language id -> file extension for validation
  case "$1" in TypeScript) echo ts ;; Tsx) echo tsx ;; JavaScript) echo js ;; Python) echo py ;; Go) echo go ;;
    Java) echo java ;; Kotlin) echo kt ;; CSharp) echo cs ;; Rust) echo rs ;; Ruby) echo rb ;; Php) echo php ;;
    Swift) echo swift ;; C) echo c ;; Cpp) echo cpp ;; Scala) echo scala ;; Lua) echo lua ;; Elixir) echo ex ;;
    Haskell) echo hs ;; Bash) echo sh ;; Dart) echo dart ;; Solidity) echo sol ;; Html) echo html ;; *) echo txt ;; esac
}
pack_files=("$SKILL"/packs/*.yml)
if compgen -G "$root/.aastack/graph-packs/*.yml" >/dev/null; then pack_files+=("$root"/.aastack/graph-packs/*.yml); fi
key=$( { "${AA_SG[@]}" --version; cat "$HERE/graph-build.sh" "${pack_files[@]}"; } | git hash-object --stdin)
cache="${XDG_CACHE_HOME:-$HOME/.cache}/aastack/packs/$key"
if [[ ! -f "$cache/.done" ]]; then
  log "validating extraction rules for each grammar (cached in $cache)"
  final_cache="$cache"; cache="$tmp/packs"; mkdir -p "$cache"
  for pf in "${pack_files[@]}"; do
    primary=$(awk '/^language:[ \t]*/ {print $2; exit}' "$pf")
    [[ -n "$primary" ]] || continue
    also=$(awk '/^# aa-also:/ {sub(/^# aa-also:[ \t]*/, ""); print; exit}' "$pf")
    pcode=$(lid "$primary")
    : > "$tmp/ok.txt"; : > "$tmp/bad.txt"
    for L in $primary $also; do
      code=$(lid "$L"); mkdir -p "$cache/$L"
      : > "$tmp/empty.$(ext_for "$L")"
      # split into documents; rewrite language and id prefix
      awk -v L="$L" -v P="aag-$pcode-" -v C="aag-$code-" -v dir="$tmp/docs" '
        BEGIN { n = 1; system("mkdir -p " dir); f = dir "/" n ".yml" }
        /^---[ \t]*$/ { close(f); n++; f = dir "/" n ".yml"; next }
        { line = $0
          if (line ~ /^language:/) line = "language: " L
          if (line ~ /^id:/) { sub(P, C, line) }
          print line > f }' "$pf"
      for doc in "$tmp"/docs/*.yml; do
        grep -q '^id:' "$doc" || { rm -f "$doc"; continue; }
        rid=$(awk '/^id:/ {print $2; exit}' "$doc")
        set +e; "${AA_SG[@]}" scan -r "$doc" "$tmp/empty.$(ext_for "$L")" >/dev/null 2>"$tmp/err.txt"; rc=$?; set -e
        suffix=${rid#aag-"$code"-}
        if ((rc == 0 || rc == 1)); then mv "$doc" "$cache/$L/$rid.yml"; printf '%s\n' "$suffix" >> "$tmp/ok.txt"; else
          why=$(grep -v '^[[:space:]]*$' "$tmp/err.txt" | tr -s ' \n' ' ' | cut -c1-300)
          printf '%s\t%s\t%s\n' "$suffix" "$L" "$why" >> "$tmp/bad.txt"
          [[ "${AA_DEBUG:-}" == 1 ]] && aa_warn "$L: dropped $rid: $why"
          rm -f "$doc"
        fi
      done
      rmdir "$tmp/docs" 2>/dev/null || true
    done
    # A rule that is valid in none of its grammars is a bug in the pack: say so.
    while IFS=$'\t' read -r suffix L why; do
      grep -qxF "$suffix" "$tmp/ok.txt" || aa_warn "$(basename "$pf"): rule aag-$pcode-$suffix is invalid in every grammar ($L: $why)"
    done < <(LC_ALL=C sort -u -t$'\t' -k1,1 "$tmp/bad.txt")
  done
  touch "$cache/.done"
  # Publish the validated packs atomically; keep the temp copy if another run won the race.
  mkdir -p "$(dirname "$final_cache")"
  if mv "$cache" "$final_cache" 2>/dev/null; then cache="$final_cache"; fi
fi

# ------------------------------------------------------------------ 3. ast-grep scan -> facts
present=$(cut -f1 "$tmp/src.tsv" | LC_ALL=C sort -u)
{
  echo "ruleDirs:"
  for L in $present; do [[ -d "$cache/$L" ]] && compgen -G "$cache/$L/*.yml" >/dev/null && echo "  - $cache/$L"; done
  if [[ -s "$tmp/shebang.txt" ]]; then
    echo "languageGlobs:"; echo "  bash:"
    # languageGlobs match file names, not paths: list the basenames (deduplicated).
    while IFS= read -r p; do printf '%s\n' "${p##*/}"; done < "$tmp/shebang.txt" | LC_ALL=C sort -u \
      | while IFS= read -r b; do printf '    - "%s"\n' "$b"; done
  fi
} > "$tmp/sgconfig.yml"

: > "$tmp/facts.jsonl"
if grep -q '^  - ' "$tmp/sgconfig.yml" && ((nsrc > 0)); then
  log "scanning $nsrc files with ast-grep"
  set +e
  (cd "$root" && tr '\n' '\0' < "$tmp/src.txt" | xargs -0 -n 500 "${AA_SG[@]}" scan -c "$tmp/sgconfig.yml" --include-metadata --json=stream 2>"$tmp/scan.err") \
    | jq -c -f "$SKILL/lib/facts.jq" > "$tmp/facts.jsonl"
  set -e
  if grep -qE '^Error' "$tmp/scan.err" 2>/dev/null; then aa_warn "ast-grep: $(grep -m1 -A3 '^Error' "$tmp/scan.err" | tr '\n' ' ')"; fi
fi
log "$(wc -l < "$tmp/facts.jsonl" | tr -d ' ') facts"

# ------------------------------------------------------------------ 4. manifests
"$HERE/manifests.sh" "$root" --files "$tmp/all.txt" > "$tmp/manifests.json" 2>/dev/null || echo '[]' > "$tmp/manifests.json"

# ------------------------------------------------------------------ 5. graph
name=$(basename "$root")
branch=$(git -C "$root" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
dirty=false; [[ -n "$(git -C "$root" status --porcelain 2>/dev/null | head -1)" ]] && dirty=true
meta=$(jq -n --arg name "$name" --arg root "$root" --arg rev "$(aa_rev "$root")" --arg branch "$branch" \
  --arg at "$(aa_now)" --arg gen "aastack graph-build $AA_VERSION" --arg sg "$("${AA_SG[@]}" --version 2>/dev/null)" --argjson dirty "$dirty" \
  '{name: $name, root: $root, rev: $rev, branch: $branch, dirty: $dirty, generatedAt: $at, generator: $gen, engine: $sg}')
opts=$(jq -n --argjson std "$std" '{std: $std}')
jq -s -f "$SKILL/lib/graph.jq" \
  --slurpfile files "$tmp/files.json" --slurpfile manifests "$tmp/manifests.json" \
  --argjson meta "$meta" --argjson opts "$opts" "$tmp/facts.jsonl" \
  | jq '.meta += {elapsedSeconds: '"$(( $(date +%s) - t0 ))"'}' > "$tmp/graph.json" 2>"$tmp/jq.err" \
  || { cat "$tmp/jq.err" >&2; aa_die "graph assembly failed"; }
mv "$tmp/graph.json" "$out"
$keep && cp "$tmp/facts.jsonl" "$(dirname "$out")/facts.jsonl"
$quiet || jq -r '.meta.counts | "graph: \(.nodes) nodes, \(.edges) edges (\(.symbols) symbols in \(.files) files; unresolved refs \(.unresolvedRefs)/\(.refs))"' "$out" >&2
$quiet || aa_ok "wrote $out"
printf '%s\n' "$out"
