#!/usr/bin/env bash
# vapt-reach.sh — where does first-party code use a package? (graph.json, ast-grep fallback)
#
# Usage: vapt-reach.sh [--root DIR] [--findings FILE] [--graph FILE] [--purl PURL]... [--no-astgrep] [--out FILE]
#   default inputs: <out>/vapt/findings.json and <out>/graph.json (aastack graph build)
#   --purl PURL   check these packages instead of the findings (prints JSON, writes nothing)
# For each package: {base, purl, name, ecosystem, status, ext_ids[], sites[{file, from, line, relation,
#   members[], confidence, source}], members[], files[], declared_in[{dir, version, scope}], via[], source}
# status: called (members of the package are used), imported, declared (manifest only),
#         not_found, unknown (no graph and no fallback match possible).
# via: for a transitive package, the reach status of the direct dependencies that pull it in.
# Matching graph `ext:` nodes uses their purl first, then per-ecosystem name rules (Python import
# names, Go module prefixes, Maven group -> Java package prefixes are heuristic: confidence "heuristic").
# This is first-party evidence only: a library can still call its own vulnerable code internally.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; findings=""; graph=""; purls=(); astgrep=true; out=""
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --findings) findings="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --purl) purls+=("$2"); shift 2 ;;
    --no-astgrep) astgrep=false; shift ;;
    --out) out="$2"; shift 2 ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
aa_need jq
root=$(aa_root "$root"); od=$(aa_out "$root" vapt)
[[ -n "$findings" ]] || findings="$od/findings.json"
[[ -n "$graph" ]] || graph="$(aa_out "$root")/graph.json"
aa_tmpdir tmp

# Package list: [{purl, base, ecosystem, name, introduced_by[]}]
if ((${#purls[@]})); then
  printf '%s\n' "${purls[@]}" | vapt_jq -Rn 'include "vapt"; [inputs | select(. != "") | (purl_parse) as $p | {purl: ., base: purl_base, ecosystem: $p.type, name: ($p | purl_display), introduced_by: []}]' > "$tmp/pk.json"
else
  [[ -f "$findings" ]] || aa_die "no findings: $findings (run: aastack vapt scan)"
  vapt_jq 'include "vapt";
    def label_base($eco): sub("@[^@/]*$"; "") as $n
      | (if $eco == "maven" then ($n | split(":") | {type: $eco, namespace: .[0], name: .[1]})
         elif ($n | test("/")) then ($n | {type: $eco, namespace: sub("/[^/]*$"; ""), name: sub("^.*/"; "")})
         else {type: $eco, namespace: null, name: $n} end) | purl_build;
    [.findings[] | . as $f | {purl, base: (.purl | purl_base), ecosystem, name, introduced_by: [.introduced_by[] | label_base($f.ecosystem)]}]
    | (map({purl, base, ecosystem, name}) + [.[] | .ecosystem as $e | .introduced_by[] | {purl: ., base: ., ecosystem: $e, name: (purl_parse | purl_display), introduced_by: []}]) as $all
    | (group_by(.base) | map({key: .[0].base, value: ([.[].introduced_by[]] | unique)}) | from_entries) as $intro
    | $all | unique_by(.base) | map(. + {introduced_by: ($intro[.base] // [])})' "$findings" > "$tmp/pk.json"
fi
if [[ -f "$graph" ]]; then cp "$graph" "$tmp/graph.json"; have_graph=true
else echo '{"nodes":[],"edges":[]}' > "$tmp/graph.json"; have_graph=false; aa_info "no graph at $graph (aastack graph build); using the ast-grep fallback"; fi

# ast-grep fallback: import sites for packages without a graph match.
echo '[]' > "$tmp/ag.json"
if $astgrep; then
  aa_sg_init
  vapt_jq -c 'include "vapt";
    def esc: gsub("(?<c>[.\\\\+*?^$()\\[\\]{}|/-])"; "\\\(.c)");
    def pymod: {"pyyaml": "yaml", "pillow": "PIL", "scikit-learn": "sklearn", "beautifulsoup4": "bs4", "python-dateutil": "dateutil",
                "pyjwt": "jwt", "pycryptodome": "Crypto", "pyopenssl": "OpenSSL", "protobuf": "google\\.protobuf", "attrs": "attr",
                "python-dotenv": "dotenv", "opencv-python": "cv2", "gitpython": "git", "python-jose": "jose", "python-multipart": "multipart",
                "pyzmq": "zmq", "mysqlclient": "MySQLdb", "psycopg2-binary": "psycopg2", "pyserial": "serial", "msgpack-python": "msgpack"}[.]
                // (gsub("-"; "_") | esc);
    def r($id; $lang; $kind; $re): {id: $id, language: $lang, rule: {kind: $kind, regex: $re}};
    .[] | . as $k | ($k.purl | purl_parse) as $p | ($p | purl_display) as $n
    | (if $k.ecosystem == "npm" then
         ($n | esc) as $e
         | [r("imp"; "TypeScript"; "import_statement"; "[\u0027\"]\($e)(/[^\u0027\"]*)?[\u0027\"]"), r("imp"; "Tsx"; "import_statement"; "[\u0027\"]\($e)(/[^\u0027\"]*)?[\u0027\"]"),
            r("imp"; "JavaScript"; "import_statement"; "[\u0027\"]\($e)(/[^\u0027\"]*)?[\u0027\"]"),
            r("req"; "JavaScript"; "call_expression"; "^(require|import)\\(\\s*[\u0027\"]\($e)(/[^\u0027\"]*)?[\u0027\"]"),
            r("req"; "TypeScript"; "call_expression"; "^(require|import)\\(\\s*[\u0027\"]\($e)(/[^\u0027\"]*)?[\u0027\"]")]
       elif $k.ecosystem == "pypi" then ($p.name | pymod) as $m
         | [r("imp"; "Python"; "import_statement"; "^import\\s+(.*[ ,])?\($m)(\\.|\\s|,|$)"), r("from"; "Python"; "import_from_statement"; "^from\\s+\($m)(\\.|\\s)")]
       elif $k.ecosystem == "golang" then [r("imp"; "Go"; "import_spec"; "\"\($n | esc)(/[^\"]*)?\"")]
       elif $k.ecosystem == "cargo" then [r("use"; "Rust"; "use_declaration"; "^(pub(\\([^)]*\\))?\\s+)?use\\s+(::)?\($p.name | gsub("-"; "_") | esc)(::|;|\\s|\\{)")]
       elif $k.ecosystem == "maven" then ($p.namespace // "" | esc) as $g
         | [r("imp"; "Java"; "import_declaration"; "^import\\s+(static\\s+)?\($g)\\."), r("imp"; "Kotlin"; "import_header"; "^import\\s+\($g)\\."), r("imp"; "Scala"; "import_declaration"; "^import\\s+\($g)\\.")]
       elif $k.ecosystem == "nuget" then [r("use"; "CSharp"; "using_directive"; "^using\\s+(static\\s+)?\($p.name | esc)(\\.|;|\\s)")]
       elif $k.ecosystem == "gem" then [r("req"; "Ruby"; "call"; "^require\\s*\\(?\\s*[\u0027\"](\($p.name | esc)|\($p.name | gsub("-"; "/") | esc))(/[^\u0027\"]*)?[\u0027\"]")]
       elif $k.ecosystem == "composer" then [r("use"; "Php"; "namespace_use_declaration"; "(?i)^use\\s+(function\\s+|const\\s+)?\\\\?\(($p.namespace // $p.name) | gsub("-"; "") | esc)\\\\")]
       else [] end) as $rules
    | select($rules | length > 0)
    | {base: $k.base, rules: $rules}' "$tmp/pk.json" > "$tmp/agq.jsonl"
  : > "$tmp/ag.jsonl"
  while IFS= read -r q; do
    base=$(jq -r .base <<<"$q")
    jq -c '.rules[]' <<<"$q" | while IFS= read -r rule; do
      "${AA_SG[@]}" scan --inline-rules "$rule" --json=stream "$root" 2>/dev/null \
        | jq -c --arg b "$base" '{base: $b, file: .file, line: (.range.start.line + 1), text: (.text | .[0:160])}' >> "$tmp/ag.jsonl" || true
    done
  done < "$tmp/agq.jsonl"
  jq -s --arg root "$root/" 'map(.file |= ltrimstr($root) | .file |= ltrimstr("./")) | unique_by([.base, .file, .line])' "$tmp/ag.jsonl" > "$tmp/ag.json"
fi

vapt_jq -n --slurpfile pk "$tmp/pk.json" --slurpfile g "$tmp/graph.json" --slurpfile ag "$tmp/ag.json" --argjson hg "$have_graph" '
  include "vapt";
  def norm: ascii_downcase | gsub("[-_.]+"; "-");
  def segs: split("/");
  def prefix_of($a; $b): ($a | segs) as $x | ($b | segs) as $y | ($x | length) <= ($y | length) and $y[0:($x | length)] == $x;
  ($g[0].nodes // [] | map(select((.id | startswith("ext:"))))) as $ext
  | ($g[0].edges // []) as $E
  | def match_ext($k):
      ($k.purl | purl_parse) as $p | ($p | purl_display) as $n
      | [ $ext[] | (.id | sub("^ext:"; "") | split("/")) as $s | ($s[0]) as $eco | ($s[1:] | join("/")) as $rest
          | (if (.purl // "") != "" and ((.purl | purl_base) == $k.base) then "exact"
             elif $eco != $k.ecosystem and ($eco != "jvm" or $k.ecosystem != "maven") then null
             elif $k.ecosystem == "npm" or $k.ecosystem == "pub" or $k.ecosystem == "luarocks" then (if $rest == $n then "exact" else null end)
             elif $k.ecosystem == "pypi" or $k.ecosystem == "cargo" then (if ($rest | norm) == ($p.name | norm) then "exact" else null end)
             elif $k.ecosystem == "golang" then (if $rest == $n then "exact" elif prefix_of($rest; $n) or prefix_of($n; $rest) then "prefix" else null end)
             elif $k.ecosystem == "maven" then
               (if $eco == "maven" and $rest == (($p.namespace // "") + "/" + $p.name) then "exact"
                elif $eco == "jvm" and ($p.namespace // "") != "" and (($rest | split(".")) as $a | ($p.namespace | split(".")) as $b
                     | ($a | length) > 1 and (($b[0:($a | length)] == $a) or ($a[0:($b | length)] == $b))) then "heuristic" else null end)
             elif $k.ecosystem == "nuget" then (if ($rest | ascii_downcase) == ($p.name | ascii_downcase) then "exact"
                                                elif ($p.name | ascii_downcase | startswith(($rest | ascii_downcase) + ".")) then "heuristic" else null end)
             elif $k.ecosystem == "gem" or $k.ecosystem == "hex" then (if ($rest | ascii_downcase | gsub("[-_/]"; "")) == ($p.name | ascii_downcase | gsub("[-_/]"; "")) then "exact" else null end)
             elif $k.ecosystem == "composer" then (if $rest == ($p.namespace + "/" + $p.name) then "exact" elif $rest == ($p.namespace // "") then "heuristic" else null end)
             elif $k.ecosystem == "swift" then (if ($rest | ascii_downcase | gsub("[-_]"; "")) == ($p.name | ascii_downcase | sub("^swift-"; "") | gsub("[-_]"; "")) then "heuristic" else null end)
             else (if ($rest | ascii_downcase) == ($p.name | ascii_downcase) then "exact" else null end) end) as $m
          | select($m != null) | {id, m: $m} ];
  def file_of: split("::")[0];
  ([ $pk[0][] as $k
     | match_ext($k) as $hits | ($hits | map(.id)) as $ids
     | ([ $E[] | select(.to as $t | $ids | index($t) != null) ]) as $in
     | ([ $in[] | select(.relation != "depends_on")
          | {file: (.from | file_of), from, line: (.line // null), relation, members: (.members // []), count: (.count // 1),
             confidence: (if ($hits | map(select(.m == "heuristic")) | length) > 0 then "heuristic" else (.confidence // "external") end), source: "graph"} ]
        + [ $ag[0][] | select(.base == $k.base) | {file, from: .file, line, relation: "imports", members: [], count: 1, confidence: "syntactic", source: "ast-grep", text} ]
        | unique_by([.file, .from, .relation, .line])) as $sites
     | ([ $in[] | select(.relation == "depends_on") | {dir: .from, version: (.version // null), scope: (.scope // null)} ]) as $decl
     | {base: $k.base, purl: $k.purl, name: $k.name, ecosystem: $k.ecosystem, ext_ids: $ids,
        status: (if any($sites[]; .relation != "imports") then "called"
                 elif ($sites | length) > 0 then "imported"
                 elif ($decl | length) > 0 then "declared"
                 elif $hg or ($ag[0] | length) >= 0 then "not_found" else "unknown" end),
        sites: $sites, members: ([$sites[].members[]] | unique), files: ([$sites[].file] | unique), declared_in: $decl,
        introduced_by: $k.introduced_by, source: (if $hg then "graph" else "ast-grep" end)} ]) as $res
  | ($res | map({key: .base, value: .status}) | from_entries) as $st
  | $res | map(. + {via: [.introduced_by[] | {base: ., status: ($st[.] // "unknown")}]} | del(.introduced_by))' > "$tmp/reach.json"

if ((${#purls[@]})); then cat "$tmp/reach.json"; exit 0; fi
[[ -n "$out" ]] || out="$od/reach.json"
cp "$tmp/reach.json" "$out"
jq -r 'map("\(.name): \(.status)\(if (.via | length) > 0 then " (via " + (.via | map("\(.base | sub("^pkg:[^/]+/"; "")) \(.status)") | join(", ")) + ")" else "" end)") | .[]' "$out" | while IFS= read -r l; do aa_info "$l"; done
printf '%s\n' "$out"
