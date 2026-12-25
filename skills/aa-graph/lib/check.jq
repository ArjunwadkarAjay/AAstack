# check.jq — graph-check.sh: architecture tests over an aastack.graph/v1 document.
#
#   jq -r -f check.jq --argjson cfg CONFIG --argjson opt OPTIONS --arg format text|json|github graph.json
#   $cfg   layers.json: {layers, rules, order, limits, cycles, failOn} (all optional)
#   $opt   command-line overrides: {failOn, maxFanOut, maxFanIn, maxUnresolved, relations}
# Prints the report; exits 1 (halt_error) when a violation belongs to a failing category.
# Works with jq 1.6 and later.

# ------------------------------------------------------------------ globs
# ** any depth, * one path segment, ? one character. A pattern without wildcards also matches below it.
def glob_re:
  gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\\(.c)") as $e
  | if ($e | test("[*?]")) | not then "^" + $e + "(/.*)?$"
    else $e
      | gsub("/\\*\\*$"; "\u0001") | gsub("\\*\\*/"; "\u0002") | gsub("\\*\\*"; "\u0003")
      | gsub("\\*"; "[^/]*") | gsub("\\?"; "[^/]")
      | gsub("\u0001"; "(/.*)?") | gsub("\u0002"; "(.*/)?") | gsub("\u0003"; ".*")
      | "^" + . + "$"
    end;
def as_list: if . == null then [] elif type == "array" then . else [.] end;
def is_ext_id: startswith("ext:") or startswith("std:");

# ------------------------------------------------------------------ loops
# until/2 keeps every intermediate state alive (its fork points pin them), which exhausts memory on
# long loops. foreach and reduce move their state, so updates happen in place.
def loop(done; step): first(foreach range(0; infinite) as $_ (.; if done then . else step end; select(done)));

# ------------------------------------------------------------------ Tarjan's strongly connected components
# $adj: {vertex: [successor, ...]}. Returns the components with more than one vertex.
# Iterative, on integer vertex ids, with explicit stacks (st, cs/ci) indexed by counters (sp, cp).
# Each step pushes a root, examines one edge or pops a vertex: at most 2V + E + 1 steps.
def scc($adj):
  ([($adj | keys[]), ($adj[][])] | unique) as $vs
  | ($vs | length) as $n
  | (reduce range(0; $n) as $i ({}; .[$vs[$i]] = $i)) as $ix
  | [$vs[] | [($adj[.] // [])[] | $ix[.]]] as $succ
  | ([$succ[] | length] | add // 0) as $m
  | reduce range(0; 2 * $n + $m + 1) as $_ (
      {c: 0, next: 0, idx: [], low: [], on: [], pos: [], st: [], sp: 0, cs: [], ci: [], cp: 0, out: []};
      if .cp == 0 then
        ([limit(1; range(.next; $n) as $j | select(.idx[$j] == null) | $j)] | if length > 0 then .[0] else $n end) as $s
        | if $s >= $n then .next = $n
          else .next = $s + 1
            | .idx[$s] = .c | .low[$s] = .c | .c = .c + 1
            | .pos[$s] = .sp | .st[.sp] = $s | .sp = .sp + 1 | .on[$s] = true
            | .cs[0] = $s | .ci[0] = 0 | .cp = 1
          end
      else
        (.cp - 1) as $t
        | .cs[$t] as $v
        | .ci[$t] as $i
        | if $i < ($succ[$v] | length) then
            $succ[$v][$i] as $w
            | .ci[$t] = $i + 1
            | if .idx[$w] == null then
                .idx[$w] = .c | .low[$w] = .c | .c = .c + 1
                | .pos[$w] = .sp | .st[.sp] = $w | .sp = .sp + 1 | .on[$w] = true
                | .cs[.cp] = $w | .ci[.cp] = 0 | .cp = .cp + 1
              elif .on[$w] then .low[$v] = ([.low[$v], .idx[$w]] | min)
              else . end
          else
            (if .low[$v] == .idx[$v] then
               .pos[$v] as $p
               | [range($p; .sp) as $j | .st[$j]] as $comp
               | .sp = $p
               | reduce $comp[] as $x (.; .on[$x] = false)
               | if ($comp | length) > 1 then .out[.out | length] = [$comp[] | $vs[.]] else . end
             else . end)
            | .cp = $t
            | if $t > 0 then .cs[$t - 1] as $u | .low[$u] = ([.low[$u], .low[$v]] | min) else . end
          end
      end)
  | .out;

# Shortest cycle through $s inside one component: [$s, ..., $s]. Breadth-first, one level per step.
def cycle_through($s; $adj; $members):
  ($members | map({key: ., value: true}) | from_entries) as $in
  | {prev: {}, frontier: [$s], found: null}
  | loop(.found != null or (.frontier | length) == 0;
      ([.frontier[] as $f | ($adj[$f] // [])[] | select($in[.] // false) | {w: ., f: $f}]) as $cand
      | ([limit(1; $cand[] | select(.w == $s) | .f)] | if length > 0 then .[0] else null end) as $hit
      | if $hit != null then .found = $hit
        else
          reduce $cand[] as $c (.nf = [];
            if $c.w == $s or .prev[$c.w] != null then . else .prev[$c.w] = $c.f | .nf[.nf | length] = $c.w end)
          | .frontier = .nf
        end)
  | if .found == null then $members + [$s]
    else . as $st | ([$st.found | recurse(if . == $s then empty else $st.prev[.] end)] | reverse) + [$s] end;

# ------------------------------------------------------------------ main
. as $g
| if ($g.format // "") != "aastack.graph/v1" then ("aastack: not an aastack.graph/v1 document\n" | halt_error(2)) else . end
| (reduce $g.nodes[] as $n ({}; .[$n.id] = $n)) as $by
| def file_of($x): ($by[$x]) as $m
    | if $m == null then $x elif $m.kind == "file" then $x elif $m.path then $m.path else $x end;
  def dir_of($x): ($by[$x]) as $m
    | if $m == null then $x elif ($m.kind | IN("dir", "package", "repo")) then $x
      elif $m.kind == "file" then ($m.parent // ".") else dir_of($m.path // ".") end;
  ($opt.relations // $cfg.relations // ["imports", "calls", "instantiates", "renders", "extends", "implements"]) as $rels
| ($rels | map({key: ., value: true}) | from_entries) as $rs
| ($opt.confidence // $cfg.confidence // null) as $confs
| (if $confs == null then null else ($confs | map({key: ., value: true}) | from_entries) end) as $cs
| ($opt.failOn // $cfg.failOn // ["cycles", "layers", "fan-out", "fan-in", "unresolved"]) as $failOn
| ($cfg.limits // {}) as $lim
| ($opt.maxFanOut // $lim.maxFanOut // null) as $maxOut
| ($opt.maxFanIn // $lim.maxFanIn // null) as $maxIn
| ($opt.maxUnresolved // $lim.maxUnresolved // null) as $maxUnres

# ---------------------------------------------------------------- file-level dependencies
# Symbol edges are lifted to their files; targets stay files, package dirs (Go, Java) or externals.
| [ $g.edges[] | select($rs[.relation] // false) | select($cs == null or ($cs[.confidence] // false))
    | {from: file_of(.from), to: file_of(.to), relation, line: (.line // null)}
    | select(.from != .to and ($by[.from].kind // "") == "file") ] as $deps0
| ($deps0 | group_by([.from, .to])
   | map({from: .[0].from, to: .[0].to, relations: (map(.relation) | unique), line: (map(.line // empty) | min // null)})) as $deps

# ---------------------------------------------------------------- cycles
| ($cfg.cycles // {}) as $cyc
| ($cyc.levels // ["file", "dir", "package"]) as $levels
| ($cyc.relations // ["imports"]) as $crels
| ([$cyc.ignore | as_list | .[] | glob_re]) as $ignore
| def ignored($p): any($ignore[]; . as $re | $p | test($re));
  def pkg_of($x): first(($x | recurse($by[.].parent // empty)) | select(($by[.].kind // "") == "package" or (($by[.].kind // "") == "repo" and $by[.].packageName != null))) // null;
  [ $deps[] | select(any(.relations[]; . as $r | $crels | index([$r]) != null))
    | select((.to | is_ext_id) | not) | select((ignored(.from) or ignored(.to)) | not) ] as $cdeps
| ([ if ($levels | index(["file"])) != null then
       {level: "file", edges: [$cdeps[] | select(($by[.to].kind // "") == "file") | {from, to, line}]} else empty end,
     if ($levels | index(["dir"])) != null then
       {level: "dir", edges: [$cdeps[] | {from: dir_of(.from), to: dir_of(.to), line, file: .from}]} else empty end,
     if ($levels | index(["package"])) != null and any($g.nodes[]; .kind == "package") then
       {level: "package", edges: [$cdeps[] | {from: pkg_of(.from), to: pkg_of(.to), line, file: .from} | select(.from != null and .to != null)]}
     else empty end ]
   | map(.level as $lv
       | (.edges | map(select(.from != .to))) as $es
       | ($es | group_by(.from) | map({key: .[0].from, value: (map(.to) | unique)}) | from_entries) as $adj
       | ($es | group_by([.from, .to]) | map({key: "\(.[0].from)|\(.[0].to)", value: .[0]}) | from_entries) as $first
       | scc($adj)[] | select(length > 1)
       | (sort | .[0]) as $s
       | cycle_through($s; $adj; .) as $path
       | ($first["\($path[0])|\($path[1])"]) as $e0
       | {category: "cycles", rule: "\($lv)-cycle", level: $lv, members: sort, cycle: $path,
          file: ($e0.file // $e0.from), line: ($e0.line // null),
          message: (($path | length - 1) as $len
            | (if $len > 12 then $path[0:10] + ["... \($len - 11) more"] + [$path[$len]] else $path end | join(" -> ")) as $txt
            | if $len == length then "\($lv) cycle (\($len) \($lv)s): \($txt)"
              else "\($lv) cycle group of \(length) \($lv)s; shortest cycle through \($s) (\($len) \($lv)s): \($txt)" end)})) as $cycleViolations

# ---------------------------------------------------------------- layers
| ($cfg.layers // []) as $layers
| ($layers | map({name, res: (.paths | as_list | map(glob_re))})) as $lres
| def layer_of($p): first($lres[] | select(any(.res[]; . as $re | $p | test($re))) | .name) // null;
  ($cfg.order // null) as $order
| ($cfg.rules // []) as $rules
| ([$deps[] | .from, .to] | unique | map(select(is_ext_id | not)) | map({key: ., value: layer_of(.)}) | from_entries) as $layerOf
| def ext_names($x): [($by[$x].purl // empty), $x, ($x | sub("^(ext|std):"; ""))] | map(gsub("%40"; "@"));
  def ext_match($pat; $names): ($pat | gsub("%40"; "@")) as $p
    | any($names[]; . as $nm
        | if ($p | test("[*?]")) then ($nm | test($p | glob_re))
          else $nm == $p or ($nm | startswith($p + "@")) or ($nm | startswith($p + "/")) end);
  def at($d): {file: $d.from, line: ($d.line // null), from: $d.from, to: $d.to};
  [ $deps[] | . as $d
    | ($layerOf[$d.from]) as $lf
    | select($lf != null)
    | if ($d.to | is_ext_id) then
        ext_names($d.to) as $names
        | ($rules[] | select(.from == $lf)) as $r
        | if ($r.denyExternal != null) and any($r.denyExternal | as_list | .[]; . as $p | ext_match($p; $names)) then
            at($d) + {category: "layers", rule: "denyExternal", fromLayer: $lf,
                      message: "\($d.from) (layer \($lf)) uses \($names[0]): denied for layer \($lf)"}
          elif ($r.allowExternal != null) and (any($r.allowExternal | as_list | .[]; . as $p | ext_match($p; $names)) | not) then
            at($d) + {category: "layers", rule: "allowExternal", fromLayer: $lf,
                      message: "\($d.from) (layer \($lf)) uses \($names[0]): not in allowExternal of layer \($lf)"}
          else empty end
      else
        ($layerOf[$d.to]) as $lt
        | select($lt != null and $lt != $lf)
        | ( ($rules[] | select(.from == $lf)
             | if ((.deny | as_list) | index([$lt])) != null then
                 at($d) + {category: "layers", rule: "deny", fromLayer: $lf, toLayer: $lt,
                           message: "\($d.from) (layer \($lf)) depends on \($d.to) (layer \($lt)): layer \($lf) must not depend on \($lt)"}
               elif .allow != null and ((.allow | as_list | index([$lt])) == null) then
                 at($d) + {category: "layers", rule: "allow", fromLayer: $lf, toLayer: $lt,
                           message: "\($d.from) (layer \($lf)) depends on \($d.to) (layer \($lt)): layer \($lf) may only depend on \(.allow | as_list | join(", "))"}
               else empty end),
            ( if $order != null and ($order | index([$lf])) != null and ($order | index([$lt])) != null
                 and ($order | index([$lt])) < ($order | index([$lf])) then
                at($d) + {category: "layers", rule: "order", fromLayer: $lf, toLayer: $lt,
                          message: "\($d.from) (layer \($lf)) depends on \($d.to) (layer \($lt)): layer order is \($order | join(" > ")); a layer may only depend on layers after it"}
              else empty end) )
      end ]
  | unique_by([.from, .to, .rule]) as $layerViolations

# ---------------------------------------------------------------- coupling
| ($deps | group_by(.from) | map({file: .[0].from, n: (map(.to) | unique | length)}) | sort_by([-.n, .file])) as $fanOut
| ($deps | map(select((.to | is_ext_id) | not)) | group_by(.to) | map({file: .[0].to, n: (map(.from) | unique | length)}) | sort_by([-.n, .file])) as $fanIn
| (if $maxOut != null then [$fanOut[] | select(.n > $maxOut)
     | {category: "fan-out", rule: "maxFanOut", file, line: null, value: .n, limit: $maxOut,
        message: "\(.file) depends on \(.n) files/modules (limit \($maxOut))"}] else [] end) as $fanOutViolations
| (if $maxIn != null then [$fanIn[] | select(.n > $maxIn)
     | {category: "fan-in", rule: "maxFanIn", file, line: null, value: .n, limit: $maxIn,
        message: "\(.n) files depend on \(.file) (limit \($maxIn))"}] else [] end) as $fanInViolations

# ---------------------------------------------------------------- unresolved imports
| ([$g.nodes[] | select(.kind == "file") | (.unresolvedImports // []) | length] | add // 0) as $unres
| ([$g.edges[] | select(.relation == "imports")] | length) as $resolvedImports
| (if ($unres + $resolvedImports) > 0 then $unres / ($unres + $resolvedImports) else 0 end) as $ratio
| (if $maxUnres != null and $ratio > $maxUnres then
     [{category: "unresolved", rule: "maxUnresolved", file: null, line: null, value: $ratio, limit: $maxUnres,
       message: "\($unres) of \($unres + $resolvedImports) imports are unresolved (\(($ratio * 1000 | floor) / 10)%, limit \(($maxUnres * 1000 | floor) / 10)%)",
       files: [$g.nodes[] | select((.unresolvedImports // []) | length > 0) | {file: .id, imports: .unresolvedImports}][0:20]}]
   else [] end) as $unresViolations

# ---------------------------------------------------------------- report
| ($cycleViolations + $layerViolations + $fanOutViolations + $fanInViolations + $unresViolations
   | map(. + {failing: (.category as $c | $failOn | index([$c]) != null)})) as $violations
| ([$violations[] | select(.failing)] | length) as $nfail
| {format: "aastack.graph-check/v1",
   graph: {name: ($g.meta.name // null), rev: ($g.meta.rev // null), files: ([$g.nodes[] | select(.kind == "file")] | length), dependencies: ($deps | length)},
   ok: ($nfail == 0), failOn: $failOn,
   config: {layers: ($layers | length), rules: ($rules | length), order: $order, maxFanOut: $maxOut, maxFanIn: $maxIn, maxUnresolved: $maxUnres, relations: $rels, confidence: $confs, cycleLevels: $levels},
   stats: {cycles: ($cycleViolations | length), layers: ($layerViolations | length), fanOutTop: $fanOut[0:5], fanInTop: $fanIn[0:5],
           unresolvedImports: $unres, imports: $resolvedImports, unresolvedRatio: $ratio},
   violations: $violations} as $report
| def gh_data: tostring | gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
  def gh_prop: gh_data | gsub(":"; "%3A") | gsub(","; "%2C");
  def status($cat; $n): if $n == 0 then "[ok]  " elif ($failOn | index([$cat])) != null then "[FAIL]" else "[warn]" end;
  (if $format == "json" then $report
   elif $format == "github" then
     ($violations[]
      | "::\(if .failing then "error" else "warning" end) \([(if .file then "file=" + (.file | gh_prop) else empty end), (if .line then "line=\(.line)" else empty end), "title=" + ("graph-check " + .category | gh_prop)] | join(","))::\(.message | gh_data)"),
     "graph-check: \(if $report.ok then "passed" else "failed" end) (\($violations | length) violation(s), \($nfail) failing)"
   else
     "graph-check \($report.graph.name // "?") @ \($report.graph.rev // "?"): \($report.graph.files) files, \($report.graph.dependencies) file dependencies",
     "\(status("cycles"; $cycleViolations | length)) cycles: \($cycleViolations | length) (levels: \($levels | join(", ")))",
     ($cycleViolations[] | "         \(.message)"),
     (if ($layers | length) == 0 then "[--]   layers: no layers configured (.aastack/layers.json)"
      else "\(status("layers"; $layerViolations | length)) layers: \($layerViolations | length) violation(s) (\($layers | length) layers, \($rules | length) rules\(if $order then ", order " + ($order | join(" > ")) else "" end))" end),
     ($layerViolations[] | "         \(.file)\(if .line then ":\(.line)" else "" end)  [\(.rule)] \(.message)"),
     (if $maxOut == null then "[--]   fan-out: no limit (highest: \([$fanOut[0:3][] | "\(.file) \(.n)"] | join(", ")))"
      else "\(status("fan-out"; $fanOutViolations | length)) fan-out: \($fanOutViolations | length) file(s) above \($maxOut)" end),
     ($fanOutViolations[] | "         \(.message)"),
     (if $maxIn == null then "[--]   fan-in: no limit (highest: \([$fanIn[0:3][] | "\(.file) \(.n)"] | join(", ")))"
      else "\(status("fan-in"; $fanInViolations | length)) fan-in: \($fanInViolations | length) file(s) above \($maxIn)" end),
     ($fanInViolations[] | "         \(.message)"),
     (if $maxUnres == null then "[--]   unresolved imports: \($unres) of \($unres + $resolvedImports) (\(($ratio * 1000 | floor) / 10)%), no limit"
      else "\(status("unresolved"; $unresViolations | length)) unresolved imports: \($unres) of \($unres + $resolvedImports) (\(($ratio * 1000 | floor) / 10)%), limit \(($maxUnres * 1000 | floor) / 10)%" end),
     ($unresViolations[] | "         \(.message)", (.files[0:5][] | "           \(.file): \(.imports | join(", "))")),
     (if $report.ok then "result: passed\(if ($violations | length) > 0 then " (\($violations | length) warning(s))" else "" end)"
      else "result: FAILED - \($nfail) failing violation(s): \([$violations[] | select(.failing) | .category] | group_by(.) | map("\(.[0]) \(length)") | join(", "))" end)
   end),
  (if $report.ok then empty else ("" | halt_error(1)) end)
