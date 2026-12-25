# impact.jq — what depends on the nodes a proposal changes: the reverse closure over calls, instantiates, renders,
# extends, implements (and imports for files and for removed / moved / renamed symbols).
# Args: --slurpfile graph G.json --argjson depth N
#       --slurpfile ears E.json   ([{id, verified_by, file, line}] or null)
#       --slurpfile tests T.json  ({path: text} of the affected test files; {} on the first pass)
# Output: aastack.impact/v1
include "proposal";

# Entries of a "Verified by" cell, split like aa-docs does: on ";" and <br>, back-ticked lists, comma-separated paths.
def vb_entries:
  gsub("<[bB][rR]\\s*/?>"; ";") | split(";") | map(sub("^\\s+"; "") | sub("\\s+$"; "")) | map(select(length > 0))
  | map(if test("^`[^`]+`(\\s*,\\s*`[^`]+`)+$") then [scan("`([^`]+)`") | .[0]]
        else gsub("`"; "") | (split(",") | map(sub("^\\s+"; "") | sub("\\s+$"; ""))) as $cp
             | if ($cp | length) > 1 and ($cp | all(test("^\\S+$") and test("[/.]"))) then $cp else [.] end
        end) | flatten;
def vb_ref:
  if test("^(tbd\\.?|todo|n/?a|none|-+|—|–|\\?)?$"; "i") then {type: "tbd"}
  elif test("^manual"; "i") then {type: "manual"}
  elif contains("::") then {type: "test", file: (split("::")[0] | ltrimstr("./")), name: (split("::")[1:] | join("::"))}
  elif test("^\\S+:[0-9]+(-[0-9]+)?$") then {type: "file", file: (sub(":[0-9]+(-[0-9]+)?$"; "") | ltrimstr("./"))}
  elif test("^\\S+$") and (test("/") or test("\\.[A-Za-z0-9]+$")) then {type: "file", file: ltrimstr("./")}
  else {type: "name", name: .} end;
def same_file($ref; $path): $ref == $path or (($ref | contains("/")) | not) and ($path | split("/")[-1]) == $ref;

($prop[0] | normalize) as $p | $graph[0] as $G | ($G | gindex) as $gi
| ($p | ordered_changes) as $changes
# Seeds: modified nodes; removed, moved and renamed nodes with everything inside them; sources of removed edges.
| [ $changes[]
    | if (.op // "") == "modify" then {id: .node, op, seq, members: false}
      elif ((.op // "") | IN("remove", "move", "rename")) then {id: .node, op, seq, members: true}
      elif .op == "remove_edge" then {id: .edge.from, op, seq, members: false}
      else empty end
    | select(.id != null) ] as $planned
| [ $planned[] | select($gi.byId[.id] == null) | .id ] as $unknown
| [ $planned[] | . as $s | select($gi.byId[$s.id] != null)
    | ([$s.id] + (if $s.members then [$gi.ids[] | select(. != $s.id and is_within($s.id))] else [] end))[]
    | {id: ., op: $s.op, seq: $s.seq, member: (. != $s.id), file: (. | file_of)} ] | unique_by(.id) as $seeds
| ([$seeds[] | select(.op != "modify") | .file] | unique) as $brokenFiles
# Incoming edges by target.
| ($G.edges | map(select(.relation | IN("calls", "instantiates", "renders", "extends", "implements", "imports")))
   | group_by(.to) | map({key: .[0].to, value: map({from, relation})}) | from_entries) as $rin
| def incoming($n):
    ($rin[$n] // [])[] | select(.relation != "imports" or ($n | contains("::") | not))
    , (if ($n | contains("::")) and (($brokenFiles | index($n | file_of)) != null) and ($n | IN($seeds[].id))
       then ($rin[$n | file_of] // [])[] | select(.relation == "imports") else empty end);
  ($seeds | map({key: .id, value: {distance: 0, via: null}}) | from_entries) as $seen0
| {frontier: [$seeds[].id], seen: $seen0, d: 0}
| until(.d >= $depth or (.frontier | length) == 0;
    . as $s
    | ([ $s.frontier[] as $n | incoming($n) | select($s.seen[.from] == null) | {id: .from, via: {node: $n, relation: .relation}} ]
       | unique_by(.id)) as $next
    | $s | .seen += ($next | map({key: .id, value: {distance: ($s.d + 1), via: .via}}) | from_entries)
    | .frontier = [$next[].id] | .d += 1)
| .seen as $seen
| [ $seen | to_entries[] | select(.value.distance > 0) | $gi.byId[.key] as $n
    | {id: .key, kind: ($n.kind // null), distance: .value.distance, via: .value.via, path: ($n.path // (.key | file_of)),
       line: ($n.line // null), test: ((.key | file_of) | is_test_path)} ] | sort_by([.distance, .id]) as $dependents
| ([$seeds[].file] + [$dependents[] | .path | select(. != null)] | unique) as $paths
| [ $paths[] as $f
    | {path: $f, test: ($f | is_test_path),
       distance: ([$seeds[] | select(.file == $f) | 0] + [$dependents[] | select(.path == $f) | .distance] | min),
       symbols: ([$dependents[] | select(.path == $f)] | length),
       seeds: ([$seeds[] | select(.file == $f)] | length)} ] | sort_by([.distance, .path]) as $files
| [ $files[] | select(.test) | .path ] as $testFiles
# Requirements: the proposal's own, then EARS rows verified by an affected test or cited by one.
| ($ears[0] // []) as $E | ($tests[0] // {}) as $T
| [ ( ($p.intent.requirements // [])[] | tostring | . as $r
      | {id: $r, why: "planned", detail: "listed in intent.requirements"} + (first($E[] | select(.id == $r) | {file, line, verified_by}) // {}) ),
    ( $E[] as $row | ($row.verified_by | vb_entries | map(vb_ref)) as $refs
      | ( [ $refs[] | select(.type == "file" or .type == "test") | .file as $rf | $testFiles[] | select(same_file($rf; .)) ]
          + [ $refs[] | select(.type == "name" or .type == "test") | .name as $nm | $testFiles[] | select(($T[.] // "") | contains($nm)) ]
        | unique) as $hit
      | select(($hit | length) > 0)
      | {id: $row.id, why: "verified by an affected test", detail: ($hit | join(", ")), file: $row.file, line: $row.line, verified_by: $row.verified_by} ),
    ( $testFiles[] as $tf | ($T[$tf] // "") as $txt | $E[] | select(.id as $id | $txt | contains($id))
      | {id, why: "cited by an affected test", detail: $tf, file, line, verified_by} ) ]
  | group_by(.id) | map({id: .[0].id, why: (map(.why) | unique), detail: (map(.detail) | unique | join("; ")),
                         file: (map(.file // empty) | first), line: (map(.line // empty) | first), verified_by: (map(.verified_by // empty) | first)})
  as $requirements
| {format: "aastack.impact/v1",
   proposal: {id: ($p.id // null), title: ($p.title // null)},
   graph: {rev: ($G.meta.rev // null), generatedAt: ($G.meta.generatedAt // null)},
   depth: $depth,
   seeds: $seeds, unknown: $unknown,
   dependents: $dependents, files: $files,
   tests: {files: $testFiles, symbols: [$dependents[] | select(.test) | .id]},
   requirements: $requirements,
   summary: {seeds: ($seeds | length), dependents: ($dependents | length), files: ($files | length),
             tests: ($testFiles | length), requirements: ($requirements | length), unknown: ($unknown | length)}}
