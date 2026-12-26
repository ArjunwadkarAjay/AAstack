# query.jq — the commands of graph-query.sh over an aastack.graph/v1 document.
#
#   jq -r -f query.jq --arg cmd CMD --argjson args '["..."]' --argjson opt '{...}' graph.json
#   $cmd   find | node | callers | callees | impact | deps | path | stats | externals | orphans | context
#          | outline | overview | changes | view
#   $args  the command's positional arguments
#   $opt   {json, kind, lang, limit, depth, relations, eco, budget, imports, changes, base, direction,
#          level, format}
# Text output is for people and agents; with $opt.json the same data is printed as JSON.
# Exit status (halt_error): 1 no such node / no path, 2 ambiguous name (the candidates are listed).
# Works with jq 1.6 and later.

# ------------------------------------------------------------------ helpers
def callrels: ["calls", "instantiates", "renders"];
def is_ext: (.id // "") | (startswith("ext:") or startswith("std:"));
def is_ext_id: startswith("ext:") or startswith("std:");
def is_symbol: (((.kind // "") | IN("repo", "dir", "package", "file", "external")) or is_ext) | not;
def containerish: (.kind // "") | IN("file", "class", "interface", "struct", "enum", "trait", "impl", "object", "record",
                                     "protocol", "contract", "library", "extension", "module", "namespace", "type");
def spaces($n): if $n > 0 then [range(0; $n) | " "] | join("") else "" end;
def pad($n): tostring | . + spaces($n - length);
def loc: if .path then .path + (if .line then ":\(.line)" + (if (.endLine // .line) != .line then "-\(.endLine)" else "" end) else "" end) else "" end;
def is_test_path:
  test("(^|/)(tests?|__tests__|specs?|testing)/")
  or test("[._-](test|spec)s?\\.[A-Za-z0-9]+$")
  or test("(^|/)test_[^/]*\\.py$")
  or test("(Test|Tests|Spec|IT)\\.(java|kt|kts|scala|cs|swift|php|dart|groovy)$");
# "Name.member (path)" for symbols, the id otherwise.
def short_id: if test("::") then split("::")[1:] | join("::") else . end;
def list_line($items; $max):
  ($items | length) as $n
  | ($items[0:$max] | join(", ")) + (if $n > $max then ", … (+\($n - $max) more)" else "" end);

def nodes_by_id: reduce .nodes[] as $n ({}; .[$n.id] = $n);
def edges_out: reduce .edges[] as $e ({}; .[$e.from] += [$e]);
def edges_in: reduce .edges[] as $e ({}; .[$e.to] += [$e]);
def kids: reduce .nodes[] as $n ({}; if $n.parent != null then .[$n.parent] += [$n.id] else . end);
def descendants($id; $k): ($k[$id] // []) as $c | $c + [$c[] as $x | descendants($x; $k)[]];
def file_of($by; $x): ($by[$x]) as $m
  | if $m == null then $x elif $m.kind == "file" then $x elif $m.path then $m.path else $x end;

# until/2 keeps every intermediate state alive (its fork points pin them), which exhausts memory on
# long loops. foreach and reduce move their state, so updates happen in place.
def loop(done; step): first(foreach range(0; infinite) as $_ (.; if done then . else step end; select(done)));

# Breadth-first search from $seeds; nbrs maps a node id (its input) to neighbour objects {id, ...}.
# Returns the discovered nodes [{id, depth, via, ...neighbour fields}], each once, nearest first and
# sorted by id within a level; via is the first node of the previous level that reaches it.
def bfs($seeds; nbrs; $depth):
  {seen: (reduce $seeds[] as $s ({}; .[$s] = true)), frontier: $seeds, out: [], d: 0}
  | loop(.d >= $depth or (.frontier | length) == 0;
      .d as $d
      | ([.frontier[] as $f | $f | nbrs | . + {via: $f, depth: ($d + 1)}]) as $cand
      | reduce $cand[] as $c (.lvl = [];
          if .seen[$c.id] then . else .seen[$c.id] = true | .lvl[.lvl | length] = $c end)
      | .lvl = (.lvl | sort_by(.id))
      | .out = .out + .lvl
      | .frontier = [.lvl[] | .id]
      | .d = $d + 1)
  | .out;

# Shortest path from $a to $b following nbrs; [{from, to, relation, confidence}] or null.
def shortest($a; $b; nbrs):
  if $a == $b then [] else
    {prev: {($a): {prev: null}}, frontier: [$a], found: false}
    | loop(.found or (.frontier | length) == 0;
        ([.frontier[] as $f | $f | nbrs | {id, prev: $f, relation, confidence}]) as $cand
        | reduce $cand[] as $c (.nf = [];
            if .prev[$c.id] != null then . else .prev[$c.id] = ($c | del(.id)) | .nf[.nf | length] = $c.id end)
        | .found = (.prev[$b] != null)
        | .frontier = (.nf | sort))
    | if .found then
        . as $st
        | ([$b | recurse(if $st.prev[.].prev != null then $st.prev[.].prev else empty end)] | reverse) as $ids
        | [range(1; $ids | length) as $i
           | {from: $ids[$i - 1], to: $ids[$i], relation: $st.prev[$ids[$i]].relation, confidence: $st.prev[$ids[$i]].confidence}]
      else null end
  end;

# ------------------------------------------------------------------ name resolution
# Tiers, first non-empty wins: exact id; partial path ("cart.ts::Cart.add", "lib/cart.ts");
# symbol name or qualified name ("add", "Cart.add"); file/dir name; external module name or purl.
def candidates($q):
  . as $g
  | [ [ $g.nodes[] | select(.id == $q) ],
      [ $g.nodes[] | select((.id | endswith("/" + $q)) or (.kind == "file" and .path == $q)) ],
      [ $g.nodes[] | select(is_symbol and (.name == $q or (.id | endswith("::" + $q)))) ],
      [ $g.nodes[] | select((.kind | IN("file", "dir", "package")) and .name == $q) ],
      [ $g.nodes[] | select(is_ext and (.name == $q or .purl == $q)) ] ]
  | map(map(.id) | unique)
  | first(.[] | select(length > 0)) // [];
def resolve($q):
  candidates($q) as $c
  | if ($c | length) == 1 then $c[0]
    elif ($c | length) == 0 then ("aastack: no node matches '\($q)' (try: graph-query.sh find \($q))\n" | halt_error(1))
    else ("aastack: '\($q)' is ambiguous; use one of:\n" + ($c | map("  " + .) | join("\n")) + "\n" | halt_error(2)) end;

# ------------------------------------------------------------------ find
def cmd_find($q):
  ($q | ascii_downcase) as $lq
  | [ .nodes[]
      | select(.kind != "repo" and .kind != "external")
      | select(($opt.kind // null) == null or .kind == $opt.kind)
      | select(($opt.lang // null) == null or ((.language // "") | ascii_downcase) == ($opt.lang | ascii_downcase))
      | ((.name // "") | ascii_downcase) as $ln
      | (if .name == $q then 0 elif $ln == $lq then 1 elif ($ln | startswith($lq)) then 2
         elif ($ln | contains($lq)) then 3 elif (.id | ascii_downcase | contains($lq)) then 4 else null end) as $rank
      | select($rank != null)
      | {rank: $rank, kind, id, location: loc} + (if .signature then {signature} else {} end) ]
  | sort_by([.rank, (if .kind | IN("file", "dir", "package", "module") then 1 else 0 end), (.id | length), .id])
  | .[0:($opt.limit // 20)];
def text_find($r):
  if ($r | length) == 0 then "no matches"
  else
    ([$r[] | .kind | length] | max) as $kw
    | ([[$r[] | .id | length] | max, 70] | min) as $iw
    | $r[] | "\(.kind | pad($kw))  \(.id | pad($iw))  \(.location)\(if .signature then "  " + .signature else "" end)"
  end;

# ------------------------------------------------------------------ node
def cmd_node($id):
  nodes_by_id as $by | edges_out as $out | edges_in as $in | kids as $k
  | {node: $by[$id],
     children: (($k[$id] // []) | map($by[.] | {id, kind, name})),
     outgoing: (($out[$id] // []) | group_by(.relation) | map({relation: .[0].relation, edges: map(del(.from, .relation))})),
     incoming: (($in[$id] // []) | group_by(.relation) | map({relation: .[0].relation, edges: map(del(.to, .relation))}))};
def text_node($r):
  def cnt: if (.count // 1) > 1 then " x\(.count)" else "" end;
  $r.node as $n
  | "\($n.kind) \($n.id)",
    ($n | to_entries[] | select(.key | IN("id", "kind") | not) | select(.value != null)
     | "  \(.key | pad(16)) \(.value | if type == "string" then . else tojson end)"),
    (if ($r.children | length) > 0
     then "  children (\($r.children | length)): " + list_line([$r.children[] | "\(.kind) \(.name)"]; 40) else empty end),
    (if ($r.outgoing | length) > 0 then "  outgoing:" else empty end),
    ($r.outgoing[] | .relation as $rel | .edges[]
     | "    \($rel) -> \(.to)  [\(.confidence)]\(cnt)\(if .line then "  line \(.line)" else "" end)\(if .members then "  members: " + (.members | join(", ")) else "" end)\(if .version then "  version " + .version else "" end)"),
    (if ($r.incoming | length) > 0 then "  incoming:" else empty end),
    ($r.incoming[] | .relation as $rel | .edges[]
     | "    \($rel) <- \(.from)  [\(.confidence)]\(cnt)\(if .line then "  line \(.line)" else "" end)");

# ------------------------------------------------------------------ callers / callees
# A file or a class-like node stands for itself and everything it contains.
def call_seeds($id; $by; $k): if ($by[$id] | containerish) then [$id] + descendants($id; $k) else [$id] end;
def cmd_calls($id; $dir; $depth):
  nodes_by_id as $by | kids as $k
  | (reduce (.edges[] | select(.relation | IN(callrels[]))) as $e ({};
       if $dir == "in" then .[$e.to] += [{id: $e.from, relation: $e.relation, confidence: $e.confidence, line: ($e.line // null)}]
       else .[$e.from] += [{id: $e.to, relation: $e.relation, confidence: $e.confidence, line: ($e.line // null)}] end)) as $adj
  | call_seeds($id; $by; $k) as $seeds
  | bfs($seeds; ($adj[.] // [])[]; $depth) as $items
  | {target: $id, direction: (if $dir == "in" then "callers" else "callees" end), depth: $depth, seeds: $seeds,
     items: ($items | map(. + {location: (
       if $dir == "in" then (($by[.id].path // .id) + (if .line then ":\(.line)" else "" end))   # the call site
       else ($by[.id] | loc) end)}))};                                                          # the definition
def text_calls($r):
  ($r.items | group_by(.via) | map({key: .[0].via, value: .}) | from_entries) as $kids
  | def tree($x; $ind):
      ($kids[$x] // [])[]
      | "\(.depth) \($ind)\(.id)  \(.relation) [\(.confidence)]\(if .location != "" then "  " + .location else "" end)",
        tree(.id; $ind + "  ");
    "\($r.direction) of \($r.target) (depth \($r.depth); \($r.items | length) found)",
    (if ($r.items | length) == 0 then "  none" else empty end),
    ($r.seeds[] as $s
     | if $s == $r.target then tree($s; "")
       elif (($kids[$s] // []) | length) > 0 then "  via \($s)", tree($s; "  ")
       else empty end);

# ------------------------------------------------------------------ impact
# Reverse transitive closure from exactly $seeds (a file seed does not stand for its symbols here).
def impact_core($seeds; $depth; $rels):
  . as $g | nodes_by_id as $by
  | ($rels | map({key: ., value: true}) | from_entries) as $rs
  | (reduce ($g.edges[] | select($rs[.relation])) as $e ({};
       .[$e.to] += [{id: $e.from, relation: $e.relation, confidence: $e.confidence}])) as $radj
  # File-level imports point at files (or Go/Java package dirs): a symbol is reached through its file.
  | def nb: . as $x
      | (($radj[$x] // [])[]),
        (if ($rs.imports // false) and ($by[$x].kind // "") != "file" and ($by[$x].path // null) != null
         then (($radj[$by[$x].path] // [])[] | select(.relation == "imports")) else empty end);
    bfs($seeds; nb; $depth)
  | map(. + {file: file_of($by; .id)}) as $items
  | ($items | map(.file) | unique) as $files
  | {symbols: [$items[] | select($by[.id] | is_symbol) | {id, depth, via, relation, confidence, file}],
     files: [$items | group_by(.file)[]
             | {file: .[0].file, test: (.[0].file | is_test_path), symbols: [.[] | select(.id != .file) | .id | short_id]}],
     tests: [$files[] | select(is_test_path)]};
def cmd_impact($id; $depth; $rels):
  nodes_by_id as $by | kids as $k
  | impact_core([$id] + descendants($id; $k); $depth; $rels) as $r
  | {target: $id, depth: $depth, relations: $rels, changed: ([$id] | map(file_of($by; .)) | unique)} + $r;
def text_impact($r):
  "impact of \($r.target) (depth \($r.depth); \($r.relations | join(", ")))",
  "\($r.files | length) file(s), \($r.symbols | length) symbol(s), \($r.tests | length) test file(s) affected",
  (if ($r.files | length) == 0 then "  nothing depends on it" else empty end),
  (([[$r.files[] | .file | length] | max, 60] | min) as $w
   | $r.files[] | "  \(.file | pad($w))\(if .test then "  [test]" else "" end)  \(list_line(.symbols; 12))"),
  (if ($r.symbols | length) > 0 then "symbols:" else empty end),
  ($r.symbols[] | "  \(.depth) \(.id)  \(.relation) -> \(.via | short_id) [\(.confidence)]");

# ------------------------------------------------------------------ deps
def cmd_deps($id):
  . as $g | nodes_by_id as $by
  | $by[$id] as $n
  | (if ($n.kind | IN("file", "dir", "package", "repo")) then $id elif $n.path then $n.path else $id end) as $scope
  | ($by[$scope].kind) as $skind
  | ([$g.nodes[] | select(.kind == "file" and ($scope == "." or .id == $scope or (.id | startswith($scope + "/")))) | .id]
     | map({key: ., value: true}) | from_entries) as $inScope
  | def inside($x): file_of($by; $x) as $f
      | ($inScope[$f] // false)
        or ($skind != "file" and (($f | is_ext_id) | not)
            and ($scope == "." or $f == $scope or ($f | startswith($scope + "/"))));
    def pkg_of($x): first(($x | recurse($by[.].parent // empty)) | select($by[.].packageName != null)) // null;
    [ $g.edges[] | select(.relation == "imports" and inside(.from) and (inside(.to) | not)) ] as $out
  | [ $g.edges[] | select(.relation == "imports" and (inside(.from) | not) and inside(.to)) ] as $in
  | [ $g.edges[] | select((.to | is_ext_id) and .relation != "depends_on" and inside(.from)) ] as $ext
  | (if $skind == "file" then pkg_of($scope) else ($scope | if $by[.].packageName != null then . else pkg_of(.) end) end) as $pkg
  | {target: $id, scope: $scope, kind: $skind, package: $pkg,
     imports: ($out | group_by(.to) | map({to: .[0].to, confidence: .[0].confidence, from: (map(.from) | unique), line: (map(.line // empty) | min // null)})),
     importedBy: ($in | group_by(.from) | map({from: .[0].from, to: (map(.to) | unique), line: (map(.line // empty) | min // null)})),
     externals: ($ext | group_by(.to) | map({module: .[0].to, purl: ($by[.[0].to].purl // null), relations: (map(.relation) | unique),
                                             members: (map(.members // []) | add // [] | unique), users: (map(.from) | unique)})),
     declared: (if $pkg then [$g.edges[] | select(.relation == "depends_on" and .from == $pkg)
                              | {module: .to, version: (.version // null), scope: (.scope // null)}] else [] end)};
def text_deps($r):
  "deps of \($r.scope) (\($r.kind)\(if $r.package then "; package " + $r.package else "" end))",
  "imports (\($r.imports | length)):",
  ($r.imports[] | "  \(.to)  [\(.confidence)]\(if $r.kind != "file" then "  from " + list_line(.from; 4) else "" end)"),
  "imported by (\($r.importedBy | length)):",
  ($r.importedBy[] | "  \(.from)\(if .line then "  line \(.line)" else "" end)\(if $r.kind != "file" then "  -> " + list_line(.to; 4) else "" end)"),
  "external modules (\($r.externals | length)):",
  ($r.externals[] | "  \(.module)\(if .purl then "  " + .purl else "" end)  \(.relations | join(","))\(if (.members | length) > 0 then "  members: " + list_line(.members; 10) else "" end)"),
  (if $r.package then "declared dependencies of \($r.package) (\($r.declared | length)):" else empty end),
  ($r.declared[] | "  \(.module)\(if .version then "  " + .version else "" end)\(if .scope then " (" + .scope + ")" else "" end)");

# ------------------------------------------------------------------ path
def cmd_path($a; $b):
  . as $g | nodes_by_id as $by | kids as $k
  | (reduce $g.edges[] as $e ({}; .[$e.from] += [{id: $e.to, relation: $e.relation, confidence: $e.confidence}])) as $adj
  | shortest($a; $b; ($adj[.] // [])[]) as $p1
  | if $p1 != null then {from: $a, to: $b, via: "edges", hops: $p1}
    else
      # Allow stepping between a symbol and its container (file or class), in both directions.
      shortest($a; $b;
        . as $x
        | (($adj[$x] // [])[]),
          (if ($by[$x] | is_symbol) and $by[$x].parent != null then {id: $by[$x].parent, relation: "in", confidence: "contains"} else empty end),
          (if ($by[$x].kind // "") == "file" or ($by[$x] | is_symbol) then (($k[$x] // [])[] | {id: ., relation: "contains", confidence: "contains"}) else empty end)
      ) as $p2
      | {from: $a, to: $b, via: (if $p2 != null then "edges+containment" else "none" end), hops: $p2}
    end;
def text_path($r):
  if $r.hops == null then ("no path from \($r.from) to \($r.to)\n" | halt_error(1))
  else
    "path \($r.from) -> \($r.to) (\($r.hops | length) hop(s)\(if $r.via != "edges" then ", using containment" else "" end))",
    "  \($r.from)",
    ($r.hops[] | "    --\(.relation) [\(.confidence)]--> \(.to)")
  end;

# ------------------------------------------------------------------ stats
def cmd_stats:
  . as $g | nodes_by_id as $by
  | [$g.edges[] | select((.relation | IN(callrels[])) and ((.to | is_ext_id) | not))] as $ce
  | [$g.edges[] | select(.relation == "imports" and (($by[.to].kind // "") | IN("file", "dir", "package")))] as $ie
  | def top($es; key; other): $es | group_by(key) | map({id: (.[0] | key), n: (map(other) | unique | length)}) | sort_by([-.n, .id]) | .[0:10];
    ($g.meta.counts // {}) as $c
  | {meta: ($g.meta | del(.counts)), counts: $c,
     guessedEdges: ([$g.edges[] | select(.confidence | IN("unique", "ambiguous", "scoped"))] | length),
     fanOutSymbols: top($ce; .from; .to), fanInSymbols: top($ce; .to; .from),
     fanOutFiles: top($ie; .from; .to), fanInFiles: top($ie; .to; .from)};
def text_stats($r):
  def kv: to_entries | map("\(.key) \(.value)") | join(", ");
  def tops: map("\(.id | short_id) \(.n)") | join(", ");
  $r.counts as $c
  | "graph \($r.meta.name // "?") @ \($r.meta.rev // "?") (\($r.meta.branch // "-")\(if $r.meta.dirty then ", dirty" else "" end)), \($r.meta.generatedAt // "?"), \($r.meta.generator // "?"), \($r.meta.engine // "?")",
    "nodes \($c.nodes // 0)  edges \($c.edges // 0)  files \($c.files // 0)  symbols \($c.symbols // 0)  refs \($c.refs // 0) (unresolved \($c.unresolvedRefs // 0)\(if ($c.refs // 0) > 0 then ", \((($c.unresolvedRefs // 0) * 1000 / $c.refs | floor) / 10)%" else "" end))",
    "languages:  \($c.languages // {} | kv)",
    "kinds:      \($c.byKind // {} | kv)",
    "relations:  \($c.byRelation // {} | kv)",
    "confidence: \($c.byConfidence // {} | kv)\(if ($c.edges // 0) > 0 then "  (name-based guesses: \($r.guessedEdges) = \(($r.guessedEdges * 1000 / $c.edges | floor) / 10)%)" else "" end)",
    "top fan-out (symbols): \($r.fanOutSymbols | tops)",
    "top fan-in  (symbols): \($r.fanInSymbols | tops)",
    "top fan-out (files):   \($r.fanOutFiles | tops)",
    "top fan-in  (files):   \($r.fanInFiles | tops)";

# ------------------------------------------------------------------ externals
def cmd_externals:
  . as $g
  | (reduce ($g.edges[] | select(.to | is_ext_id)) as $e ({}; .[$e.to] += [$e])) as $into
  | [ $g.nodes[] | select(is_ext) | select(($opt.eco // null) == null or .ecosystem == $opt.eco)
      | . as $m | ($into[$m.id] // []) as $es
      | [$es[] | select(.relation == "depends_on")] as $decl
      | [$es[] | select(.relation != "depends_on")] as $use
      | {id, name, ecosystem: (.ecosystem // null), purl: (.purl // null),
         declared: ($decl | map({in: .from, version: (.version // null), scope: (.scope // null)})),
         users: ($use | map(.from) | unique),
         files: ($use | map(.from | split("::")[0]) | unique),
         relations: ($use | map(.relation) | unique),
         members: ($use | map(.members // []) | add // [] | unique),
         status: (if ($use | length) == 0 then "declared-not-imported"
                  elif ($decl | length) == 0 and (.id | startswith("ext:")) then "imported-not-declared"
                  else "ok" end)} ]
  | sort_by(.id);
def text_externals($r):
  "external modules (\($r | length))",
  ($r[] |
    "  \(.id)\(if .purl then "  " + .purl else "" end)",
    (if (.users | length) > 0 then "    used by \(.files | length) file(s), \(.users | length) node(s): \(list_line([.users[] | short_id]; 6))" else empty end),
    (if (.members | length) > 0 then "    members: \(list_line(.members; 12))" else empty end),
    (if (.declared | length) > 0 then "    declared: " + ([.declared[] | "\(.in) \(.version // "")\(if .scope then " (" + .scope + ")" else "" end)"] | join("; ")) else empty end),
    (if .status == "declared-not-imported" then "    note: declared but never imported (a tool, type package or plugin?)"
     elif .status == "imported-not-declared" then "    note: imported but not declared in any manifest"
     else empty end));

# ------------------------------------------------------------------ orphans
def entry_name: test("^(main|Main|init|setup|teardown|constructor|__init__|__main__|handler|default|App)$")
  or test("^(test|Test)") or test("(Test|Tests|Spec)$") or test("^__.+__$");
def entry_file:
  (split("/")[-1] | test("^(index|main|app|server|cli|__init__|__main__|setup|manage|conftest|mod|lib|build|gulpfile|gruntfile|webpack|vite|rollup|jest|vitest|babel|eslint|prettier|tailwind|postcss|next|nuxt|svelte|astro|Program|Startup)(\\.|$)"; "i"))
  or test("(^|/)(bin|scripts|cmd|examples?|tools|migrations|docs)/")
  or test("\\.d\\.ts$") or test("\\.config\\.[A-Za-z]+$");
def import_langs: ["TypeScript", "Tsx", "JavaScript", "Python", "Java", "Kotlin", "Scala", "CSharp", "Rust", "Php", "Ruby",
                   "Swift", "Dart", "Lua", "Elixir", "Haskell", "C", "Cpp", "Solidity", "Go"];
def cmd_orphans:
  . as $g | nodes_by_id as $by
  | (reduce $g.edges[] as $e ({}; .[$e.to] += [$e.from])) as $inc
  | ([$g.edges[] | select(.relation | IN("extends", "implements")) | .from] | map({key: ., value: true}) | from_entries) as $hasBase
  # A file is "used" when anything outside it points at it, at one of its symbols, or at its package dir.
  | (reduce ($g.edges[] | select(.relation != "depends_on")) as $e ({};
       file_of($by; $e.to) as $t | file_of($by; $e.from) as $s | if $t != $s then .[$t] = true else . end)) as $used
  | {symbols: [ $g.nodes[]
        | select(.kind | IN("function", "method", "class", "struct", "enum", "interface", "trait"))
        | select(.exported == false and ((.implicit // false) | not))
        | select(((.path // "") | is_test_path) | not)
        | select((.name // "") | entry_name | not)
        | select(.kind != "method"
                 or ((($hasBase[.parent] // false) | not) and ($by[.parent].externalBases == null)
                     and (($by[.parent].kind // "") != "interface")))
        | . as $n
        | select(([($inc[$n.id] // [])[] | select(. != $n.id)] | length) == 0)
        | {id, kind, location: loc} ],
     files: [ $g.nodes[]
        | select(.kind == "file" and ((.language // "") | IN(import_langs[])))
        | select((.path | is_test_path or entry_file) | not)
        | select((($used[.id] // false) or ($used[.parent] // false)) | not)
        | {id, language} ]};
def text_orphans($r):
  "unreferenced symbols: unexported, nothing points at them (\($r.symbols | length)):",
  ($r.symbols[] | "  \(.kind) \(.id)  \(.location)"),
  "files nothing imports or uses (\($r.files | length)):",
  ($r.files[] | "  \(.id)  (\(.language))"),
  "note: a heuristic. Dynamic calls, reflection, framework entry points and re-exports are invisible to the graph;",
  "      confirm with sg-search or by reading the code before deleting anything.";

# ------------------------------------------------------------------ context
def cmd_context($id; $budget):
  . as $g | nodes_by_id as $by | edges_out as $out | edges_in as $in | kids as $k
  | $by[$id] as $n
  | (([($budget / 6 | floor), 4] | max)) as $per
  | def nm($x): ($by[$x]) as $m
      | if $m == null then $x
        elif ($m | is_symbol) then ($x | short_id) + (if $m.path and $m.path != $n.path then " (" + $m.path + ")" else "" end)
        else $x end;
    def rel_items($es; key): [$es[] | "\(nm(key))\(if .relation != "calls" then " " + .relation else "" end) [\(.confidence)]"] | unique;
    def member_line($m): "\($m.kind) \($m.name)\(if $m.line then " (\($m.line)\(if ($m.endLine // $m.line) != $m.line then "-\($m.endLine)" else "" end))" else "" end)";
    (if $n.kind == "file" then
       [ "file \($n.id) (\($n.language // "?")\(if $n.loc then ", \($n.loc) lines" else "" end))",
         ( [($out[$id] // [])[] | select(.relation == "imports") | .to] | unique ) as $imp
         | (if ($imp | length) > 0 then "imports: " + list_line($imp; $per * 2) else empty end),
         ( [($in[$id] // [])[] | select(.relation == "imports") | .from] | unique ) as $by_
         | (if ($by_ | length) > 0 then "imported by: " + list_line($by_; $per * 2) else empty end),
         "symbols:",
         ( ($k[$id] // []) | map($by[.]) | sort_by(.line // 0)[]
           | . as $s
           | "  " + member_line($s)
             + (if $s.signature then "  " + ($s.signature | .[0:100]) else "" end)
             + ( [($k[$s.id] // [])[] | $by[.].name] as $mem
                 | if ($mem | length) > 0 then "  {" + list_line($mem; 12) + "}" else "" end) ) ]
     else
       ($out[$id] // []) as $o | ($in[$id] // []) as $i
       | [ "\($n.kind) \($n.id)\(if $n.language then " (" + $n.language + ")" else "" end)",
           (if $n.path then "at \($n | loc)\(if $n.exported != null then "  exported: \($n.exported)  doc: \($n.doc)" else "" end)" else empty end),
           (if $n.parent and ($by[$n.parent] | is_symbol) then "in \($by[$n.parent].kind) \($n.parent | short_id)" else empty end),
           (if $n.signature then "signature: \($n.signature)" else empty end),
           (if $n.purl then "purl: \($n.purl)" else empty end),
           ( [$o[] | select(.relation | IN("extends", "implements")) | "\(.relation) \(nm(.to))"] + [($n.externalBases // [])[] | "extends \(.) (external)"] ) as $bases
           | (if ($bases | length) > 0 then "bases: " + ($bases | join(", ")) else empty end),
           ( [($k[$id] // [])[] | $by[.]] ) as $mem
           | (if ($mem | length) > 0 then "members (\($mem | length)): " + list_line([$mem[] | "\(.kind) \(.name)"]; $per * 2) else empty end),
           ( rel_items([$o[] | select((.relation | IN(callrels[])) and ((.to | is_ext_id) | not))]; .to) ) as $calls
           | (if ($calls | length) > 0 then "calls (\($calls | length)): " + list_line($calls; $per) else empty end),
           ( rel_items([$i[] | select(.relation | IN(callrels[]) or . == "extends" or . == "implements")]; .from) ) as $callers
           | (if ($callers | length) > 0 then "used by (\($callers | length)): " + list_line($callers; $per) else empty end),
           ( [$o[] | select(.to | is_ext_id) | .to as $t | if (.members // [] | length) > 0 then (.members[] | "\($t | sub("^(ext|std):[^/]+/"; "")).\(.)") else ($t | sub("^(ext|std):[^/]+/"; "")) end] | unique ) as $ext
           | (if ($ext | length) > 0 then "uses external: " + list_line($ext; $per * 2) else empty end),
           ( if $n.path then [($out[$n.path] // [])[] | select(.relation == "imports") | .to] | unique else [] end ) as $fimp
           | (if ($fimp | length) > 0 then "file imports: " + list_line($fimp; $per * 2) else empty end) ]
     end) as $lines
  | {id: $id, kind: $n.kind, budget: $budget,
     lines: (if ($lines | length) > $budget
             then $lines[0:($budget - 1)] + ["… (+\(($lines | length) - $budget + 1) more lines; raise --budget)"]
             else $lines end)};
def text_context($r): $r.lines[];

# ------------------------------------------------------------------ outline
# The skeleton of one file: imports and every symbol with its exact lines and signature, nested, so a
# large file can be read by pointer (sed -n 'A,Bp') instead of whole. $imports: the file's import
# facts with the source text of their first line ({line, endLine, text}).
def depth_in($by; $file): . as $id
  | [$id | recurse(if . == $file then empty else ($by[.].parent // empty) end)] | length - 1;
def cmd_outline($path; $imports; $limit; $maxdepth):
  . as $g | nodes_by_id as $by
  | ($by[$path] // null) as $f
  | if $f == null then ("aastack: \($path) is not a source file the graph knows\n" | halt_error(1)) else . end
  | [$g.edges[] | select(.from == $path and .relation == "imports")] as $ie
  | [$g.nodes[] | select(.path == $path and .id != $path and is_symbol)
     | . + {depth: (.id | depth_in($by; $path))}
     | select($maxdepth == null or .depth <= $maxdepth)
     | select(($opt.kind // null) == null or .kind == $opt.kind)]
    | sort_by([.line // 0, .depth]) as $syms
  | {file: $path, language: ($f.language // null), lines: ($f.loc // null),
     imports: [$imports[] | . as $i
               | {line, endLine, text, names,
                  to: ([$ie[] | select(.line >= $i.line and .line <= $i.endLine) | .to] | unique)}],
     symbols: [$syms[0:$limit][] | {id, kind, name, line, endLine, depth, signature: (.signature // null),
                                    exported: (.exported // null), doc: (.doc // null)}],
     more: ([($syms | length) - $limit, 0] | max)};
def text_outline($r):
  def rng: if .endLine and .endLine != .line then "\(.line)-\(.endLine)" else "\(.line)" end;
  ([($r.imports[] | rng | length), ($r.symbols[] | rng | length), 3] | max) as $w
  | "\($r.file)  \($r.language // "?")\(if $r.lines then ", \($r.lines) lines" else "" end), \($r.imports | length) import(s), \($r.symbols | length + $r.more) symbol(s)",
    (if ($r.imports | length) > 0 then "imports" else empty end),
    ($r.imports[] | "  \(rng | pad($w))  \(.text)\(if .endLine != .line and (.names | length) > 0 then "  {" + list_line(.names; 6) + "}" else "" end)\(if (.to | length) > 0 then "  -> " + (.to | map(sub("^(ext|std):"; "")) | join(", ")) else "" end)"),
    (if ($r.symbols | length) > 0 then "symbols" else empty end),
    ($r.symbols[]
     | (.signature // "") as $sig | .name as $nm
     | "  \(rng | pad($w))  \(spaces(.depth * 2 - 2))"
       # the kind, unless the signature already says it (class Cart, def f, fn g, const X)
       + (if $sig != "" and ($sig | test("(^|\\s)(class|interface|struct|enum|trait|impl|type|function|def|defp|defmodule|fn|func|fun|sub|module|object|record|protocol|extension|namespace|contract|library|let|const|var|val|local)\\s"))
          then "" else .kind + " " end)
       + ((if $sig != "" and ($sig | contains($nm)) then $sig elif $sig != "" then "\($nm): \($sig)" else $nm end)
          | if length > 110 then .[0:109] + "…" else . end)
       + (if .exported == false then "  (private)" else "" end)),
    (if $r.more > 0 then "  … +\($r.more) more symbol(s): raise --limit, or narrow with --depth 1 / --kind K" else empty end),
    "read a part: sed -n 'A,Bp' \($r.file)";

# ------------------------------------------------------------------ overview
# What a directory, file or symbol holds, how its parts relate to each other, and what it depends on
# and is used by, aggregated: the step between `find` and reading code.
def cmd_overview($id; $limit):
  . as $g | nodes_by_id as $by | kids as $k
  | $by[$id] as $x
  | descendants($id; $k) as $mem
  | (reduce (($k[$id] // [])[]) as $c ({}; reduce ([$c] + descendants($c; $k))[] as $d (.; .[$d] = $c))) as $top
  | ($top + {($id): $id}) as $inside
  # the unit an outside endpoint is reported as: a directory's neighbours by directory, a file's by
  # file, a symbol's by symbol
  | def unit($y):
      if ($y | is_ext_id) then $y
      elif $x.kind == "dir" or $x.kind == "repo" then (file_of($by; $y)) as $f | ($by[$f].parent // $f)
      elif $x.kind == "file" then file_of($by; $y)
      else $y end;
    def agg(f): group_by(f) | map({key: (.[0] | f), n: (map(.count // 1) | add), relations: (map(.relation) | unique)})
      | sort_by([-.n, .key]);
    [$g.edges[] | select(.relation != "depends_on")] as $es
  | [$es[] | select($inside[.from] and $inside[.to])] as $inner
  | [$es[] | select($inside[.from] and ($inside[.to] | not))] as $outE
  | [$es[] | select(($inside[.from] | not) and $inside[.to])] as $inE
  | ($mem | map($by[.])) as $memNodes
  | {id: $id, kind: $x.kind, path: ($x.path // null), line: ($x.line // null), endLine: ($x.endLine // null),
     signature: ($x.signature // null),
     counts: ($memNodes | group_by(.kind) | map({key: .[0].kind, value: length}) | from_entries),
     lines: (if $x.kind == "file" then $x.loc else ([$memNodes[] | select(.kind == "file") | .loc // 0] | add) end),
     languages: ([$memNodes[] | select(.kind == "file" and .language != null and .language != "Json" and .language != "Yaml") | .language]
                 | group_by(.) | map({key: .[0], value: length}) | from_entries),
     contents: [($k[$id] // [])[] | $by[.]
                | {id, kind, name, line: (.line // null), endLine: (.endLine // null), signature: (.signature // null),
                   loc: (.loc // null), symbols: ([descendants(.id; $k)[] | select($by[.] | is_symbol)] | length)}]
               | sort_by([(if .kind == "dir" then 0 else 1 end), .line // 0, .id]),
     inside: ([$inner[] | select($top[.from] != $top[.to] and $top[.from] != null and $top[.to] != null)
               | {pair: [$top[.from], $top[.to]], relation, count}]
              | group_by([.pair, .relation]) | map({from: .[0].pair[0], to: .[0].pair[1], relation: .[0].relation, n: (map(.count // 1) | add)})
              | sort_by([-.n, .from, .to])),
     depends_on: ([$outE[] | select((.to | is_ext_id) | not) | . + {u: unit(.to)}] | agg(.u)),
     externals: ([$outE[] | select(.to | is_ext_id) | . + {u: .to}] | agg(.u)),
     used_by: ([$inE[] | . + {u: unit(.from)}] | agg(.u)),
     most_used: ([$inE[] | select($by[.to] | is_symbol)] | group_by(.to) | map({id: .[0].to, n: (map(.count // 1) | add)}) | sort_by([-.n, .id]) | .[0:$limit]),
     tests: ([$inE[] | file_of($by; .from) | select(is_test_path)] | unique),
     limit: $limit};
def text_overview($r):
  def more($a): if ($a | length) > $r.limit then "  … +\(($a | length) - $r.limit) more" else empty end;
  def kv: to_entries | map("\(.value) \(.key)") | join(", ");
  def nm: if test("::") then short_id + " (" + split("::")[0] + ")" else . end;
  def rng: if .line then ":\(.line)" + (if .endLine and .endLine != .line then "-\(.endLine)" else "" end) else "" end;
  "\($r.kind) \($r.id)\(if $r.path and $r.kind != "file" and $r.kind != "dir" then "  " + $r.path + ($r | rng) else "" end)",
  (if $r.signature then "signature: \($r.signature)" else empty end),
  "holds: \(if ($r.counts | length) > 0 then $r.counts | kv else "nothing" end)\(if $r.lines then "; \($r.lines) lines" else "" end)\(if ($r.languages | length) > 0 then "; " + ($r.languages | kv) else "" end)",
  (if ($r.contents | length) > 0 then "contents:" else empty end),
  ($r.contents[0:$r.limit][]
   | "  \(.kind) \(if .kind == "dir" or .kind == "file" then .id else .name end)\(rng)"
     + (if .loc then "  \(.loc) lines" else "" end)
     + (if .symbols > 0 and (.kind == "dir" or .kind == "file") then ", \(.symbols) symbols" elif .symbols > 0 then "  {\(.symbols) members}" else "" end)
     + (if .signature and .kind != "file" then "  " + (.signature | .[0:90]) else "" end)),
  more($r.contents),
  (if ($r.inside | length) > 0 then "relations inside (between its parts):" else empty end),
  ($r.inside[0:$r.limit][] | "  \(.from | nm) -\(.relation)-> \(.to | nm)\(if .n > 1 then "  x\(.n)" else "" end)"),
  more($r.inside),
  (if ($r.depends_on | length) > 0 then "depends on:" else empty end),
  ($r.depends_on[0:$r.limit][] | "  \(.key | nm)  \(.relations | join(","))  x\(.n)"),
  more($r.depends_on),
  (if ($r.externals | length) > 0 then "external: " + list_line([$r.externals[] | .key | sub("^(ext|std):"; "")]; $r.limit) else empty end),
  (if ($r.used_by | length) > 0 then "used by:" else empty end),
  ($r.used_by[0:$r.limit][] | "  \(.key | nm)  \(.relations | join(","))  x\(.n)"),
  more($r.used_by),
  (if ($r.most_used | length) > 0 then "most used from outside: " + list_line([$r.most_used[] | "\(.id | short_id) x\(.n)"]; $r.limit) else empty end),
  (if ($r.tests | length) > 0 then "tests reaching it: " + list_line($r.tests; $r.limit) else empty end);

# ------------------------------------------------------------------ changes
# $changes: [{path, status, ranges: [[a, b], ...]}] from `git diff -U0` (new-side lines). A range
# lands on the innermost symbols it touches, plus any symbol whose first line (header) it covers;
# a range inside no symbol (imports, top-level code) lands on the file.
def changed_seeds($changes):
  . as $g | nodes_by_id as $by
  | ([$g.nodes[] | select(.path != null and .line != null and is_symbol)] | group_by(.path) | map({key: .[0].path, value: .}) | from_entries) as $byPath
  | [$changes[] | . as $c
     | ($byPath[$c.path] // []) as $syms
     | {path: $c.path, status: ($c.status // "modified"), ranges: $c.ranges, known: ($by[$c.path] != null),
        symbols: ([$c.ranges[] as $rg
          | [$syms[] | select(.line <= $rg[1] and (.endLine // .line) >= $rg[0])] as $ov
          | ($ov | map(.id)) as $ids
          | $ov[]
          | . as $n
          | select(
              ($n.line >= $rg[0] and $n.line <= $rg[1])
              or ([$ov[] | select(.id != $n.id) | [.id | recurse($by[.].parent // empty; . != null)] | index($n.id)] | map(select(. != null)) | length) == 0)
          | .id] | unique),
        file_level: ([$c.ranges[] as $rg
          | [$syms[] | select(.line <= $rg[1] and (.endLine // .line) >= $rg[0])] | length == 0] | any)}];
def cmd_changes($changes; $base; $depth; $rels):
  changed_seeds($changes) as $ch
  | ([$ch[] | select(.known) | .symbols[], (if .file_level or (.symbols | length) == 0 then .path else empty end)] | unique) as $seeds
  | impact_core($seeds; $depth; $rels) as $imp
  | {base: $base, depth: $depth, relations: $rels, changed: $ch, seeds: $seeds} + $imp;
def text_changes($r):
  def rngs: map(if .[0] == .[1] then "\(.[0])" else "\(.[0])-\(.[1])" end) | join(",");
  "changes against \($r.base): \($r.changed | length) file(s), \([$r.changed[].symbols[]] | length) symbol(s) touched",
  (if ($r.changed | length) == 0 then "  no changes" else empty end),
  ($r.changed[]
   | "  \(.path)\(if .status == "modified" then ":" + (.ranges | rngs) else "  [" + .status + " file]" end)"
     + (if (.known | not) then "  (not in the graph)"
        else "  " + list_line([(.symbols[] | short_id), (if .file_level then "(file level)" else empty end)]; 8) end)),
  (if ($r.changed | length) > 0 then
     "impact (depth \($r.depth)): \($r.files | length) file(s), \($r.symbols | length) symbol(s), \($r.tests | length) test file(s)",
     (if ($r.files | length) == 0 then "  nothing else depends on the changed code" else empty end),
     (([[$r.files[] | .file | length] | max, 60] | min) as $w
      | $r.files[] | "  \(.file | pad($w))\(if .test then "  [test]" else "" end)  \(list_line(.symbols; 10))"),
     (if ($r.tests | length) > 0 then "tests to run: " + ($r.tests | join(" ")) else empty end)
   else empty end);

# ------------------------------------------------------------------ view (subgraph as Mermaid)
# A small slice of the graph around $seeds: the seeds (a file or class also brings its direct
# members), then `depth` hops along the chosen relations in the chosen direction, at most $max
# nodes, with every edge among the kept nodes. --level file folds symbols into their files.
def cmd_view($seeds0; $depth; $dir; $rels; $maxn; $level):
  . as $g | nodes_by_id as $by | kids as $k
  | ($rels | map({key: ., value: true}) | from_entries) as $rs
  | [$g.edges[] | select($rs[.relation] and ((.from | is_ext_id) | not) and ((.to | is_ext_id) | not))] as $es
  | (reduce $es[] as $e ({};
       (if $dir != "in" then .[$e.from] += [{id: $e.to}] else . end)
       | (if $dir != "out" then .[$e.to] += [{id: $e.from}] else . end))) as $adj
  # A directory stands for its files (file level) or their top-level symbols (symbol level). At symbol
  # level a file stands for its top-level symbols, and a class also brings its members. hl: drawn as a seed.
  | def expand($s):
      ($by[$s].kind // "") as $kd
      | if $kd == "dir" then
          (descendants($s; $k)[] | select($by[.].kind == "file")) as $f
          | if $level == "file" then {id: $f, hl: true} else (($k[$f] // [])[] | select($by[.] | is_symbol) | {id: ., hl: true}) end
        elif $level == "file" then {id: file_of($by; $s), hl: true}
        elif $kd == "file" then (($k[$s] // [])[] | select($by[.] | is_symbol) | {id: ., hl: true})
        elif ($by[$s] | containerish) then {id: $s, hl: true}, (($k[$s] // [])[] | select($by[.] | is_symbol) | {id: ., hl: false})
        else {id: $s, hl: true} end;
    ([$seeds0[] | expand(.)] | reduce .[] as $x ([]; if any(.[]; .id == $x.id) then . else . + [$x] end)) as $exp
  | ($exp | map(.id)) as $seeds
  | bfs($seeds; ($adj[.] // [])[]; $depth) as $found
  | ([$seeds[] | {id: ., depth: 0}] + $found) as $all
  | (if $level == "file" then [$all[] | .id = file_of($by; .id)] | group_by(.id) | map(min_by(.depth)) | sort_by(.depth)
     else $all end) as $cand
  | ($cand[0:$maxn] | map(.id)) as $keep
  | ($keep | map({key: ., value: true}) | from_entries) as $kset
  | ([$exp[] | select(.hl) | .id] | map({key: ., value: true}) | from_entries) as $seedset
  | [$es[]
     | (if $level == "file" then .from = file_of($by; .from) | .to = file_of($by; .to) else . end)
     | select($kset[.from] and $kset[.to] and .from != .to)]
    | group_by([.from, .to])
    | map({from: .[0].from, to: .[0].to, relation: (map(.relation) | unique | join(",")), n: (map(.count // 1) | add),
           guessed: (all(.[]; (.confidence // "") | IN("unique", "ambiguous")))}) as $edges
  | {seeds: $seeds0, depth: $depth, direction: $dir, level: $level, relations: $rels,
     nodes: [$keep[] | $by[.] as $n
             | {id: ., kind: ($n.kind // "?"), name: ($n.name // .), path: ($n.path // null), line: ($n.line // null),
                endLine: ($n.endLine // null), seed: ($seedset[.] // false)}],
     edges: $edges, hidden: ([($cand | length) - $maxn, 0] | max)};
def mermaid_label: tostring | gsub("\""; "#quot;") | gsub("<"; "#lt;") | gsub(">"; "#gt;");
def text_view_mermaid($r):
  ($r.nodes | to_entries | map({key: .value.id, value: "n\(.key)"}) | from_entries) as $nid
  | def nlabel:
      (if $r.level == "file" or .kind == "file" or .kind == "dir" then (.id | split("/")[-1])
       else (.id | short_id) end)
      + (if .line and $r.level != "file" then " :\(.line)" else "" end);
    def group: if $r.level == "file" then (.path // .id | if test("/") then sub("/[^/]*$"; "") else "." end) else (.path // "(other)") end;
    "flowchart LR",
    "%% aastack graph view: \($r.seeds | join(", ")) (depth \($r.depth), \($r.direction), \($r.level) level)",
    ($r.nodes | group_by(group) | to_entries[]
     | .key as $gi | .value as $ns
     | "  subgraph g\($gi)[\"\($ns[0] | group | mermaid_label)\"]",
       ($ns[] | "    \($nid[.id])[\"\(nlabel | mermaid_label)\"]"),
       "  end"),
    ($r.edges[]
     | "  \($nid[.from]) \(if .guessed then "-.->" else "-->" end)|\(.relation)\(if .guessed then "?" else "" end)\(if .n > 1 then " x\(.n)" else "" end)| \($nid[.to])"),
    (if any($r.nodes[]; .seed) then
       "  classDef seed fill:#fde68a,stroke:#b45309,stroke-width:2px",
       "  class \([$r.nodes[] | select(.seed) | $nid[.id]] | join(",")) seed"
     else empty end),
    (if $r.hidden > 0 then "%% \($r.hidden) more node(s) not shown: raise --limit, lower --depth or use --level file" else empty end);
def text_view_text($r):
  "view of \($r.seeds | join(", ")) (depth \($r.depth), \($r.direction), \($r.level) level): \($r.nodes | length) node(s), \($r.edges | length) edge(s)\(if $r.hidden > 0 then ", \($r.hidden) hidden" else "" end)",
  "nodes:",
  ($r.nodes[] | "  \(if .seed then "*" else " " end) \(.id)  \(.kind)\(if .path and .line then "  \(.path):\(.line)\(if .endLine and .endLine != .line then "-\(.endLine)" else "" end)" else "" end)"),
  (if ($r.edges | length) > 0 then "edges:" else empty end),
  ($r.edges[] | "  \(.from | short_id) -\(.relation)-> \(.to | short_id)\(if .n > 1 then " x\(.n)" else "" end)\(if .guessed then "  (guessed)" else "" end)");

# ------------------------------------------------------------------ main
if (.format // "") != "aastack.graph/v1" then ("aastack: not an aastack.graph/v1 document\n" | halt_error(1)) else . end
| ($opt.json // false) as $json
| def out($r; t): if $json then $r else ($r | t) end;
  if $cmd == "find" then cmd_find($args[0]) as $r | out($r; text_find($r))
  elif $cmd == "node" then resolve($args[0]) as $id | cmd_node($id) as $r | out($r; text_node($r))
  elif $cmd == "callers" then resolve($args[0]) as $id | cmd_calls($id; "in"; $opt.depth // 2) as $r | out($r; text_calls($r))
  elif $cmd == "callees" then resolve($args[0]) as $id | cmd_calls($id; "out"; $opt.depth // 2) as $r | out($r; text_calls($r))
  elif $cmd == "impact" then
    resolve($args[0]) as $id
    | cmd_impact($id; $opt.depth // 3; $opt.relations // ["calls", "instantiates", "renders", "imports", "extends", "implements"]) as $r
    | out($r; text_impact($r))
  elif $cmd == "deps" then resolve($args[0]) as $id | cmd_deps($id) as $r | out($r; text_deps($r))
  elif $cmd == "path" then
    resolve($args[0]) as $a | resolve($args[1]) as $b | cmd_path($a; $b) as $r
    | if $json then $r else text_path($r) end
  elif $cmd == "stats" then cmd_stats as $r | out($r; text_stats($r))
  elif $cmd == "externals" then cmd_externals as $r | out($r; text_externals($r))
  elif $cmd == "orphans" then cmd_orphans as $r | out($r; text_orphans($r))
  elif $cmd == "context" then resolve($args[0]) as $id | cmd_context($id; $opt.budget // 40) as $r | out($r; text_context($r))
  elif $cmd == "outline" then
    cmd_outline($args[0]; $opt.imports // []; $opt.limit // 300; $opt.depth // null) as $r | out($r; text_outline($r))
  elif $cmd == "overview" then resolve($args[0]) as $id | cmd_overview($id; $opt.limit // 12) as $r | out($r; text_overview($r))
  elif $cmd == "changes" then
    cmd_changes($opt.changes // []; $opt.base // "HEAD"; $opt.depth // 3;
                $opt.relations // ["calls", "instantiates", "renders", "imports", "extends", "implements"]) as $r
    | out($r; text_changes($r))
  elif $cmd == "view" then
    ($opt.level // "symbol") as $level
    | (if $opt.changes then
         changed_seeds($opt.changes) as $ch
         | [$ch[] | select(.known) | .symbols[], (if .file_level or (.symbols | length) == 0 then .path else empty end)] | unique
       else . as $g | [$args[] as $a | $g | resolve($a)] end) as $seeds
    | if ($seeds | length) == 0 then ("aastack: nothing to view (no changed symbols)\n" | halt_error(1)) else . end
    | cmd_view($seeds; $opt.depth // 1; $opt.direction // "both";
               $opt.relations // (if $level == "file" then ["imports", "calls", "instantiates", "renders", "extends", "implements"]
                                  else ["calls", "instantiates", "renders", "extends", "implements"] end);
               $opt.limit // 30; $level) as $r
    | if $json then $r elif ($opt.format // "mermaid") == "text" then text_view_text($r) else text_view_mermaid($r) end
  else ("aastack: unknown command '\($cmd)'\n" | halt_error(1)) end
