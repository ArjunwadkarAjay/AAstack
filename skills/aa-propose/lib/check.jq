# check.jq — conformance of an implementation to its proposal.
# Args: --slurpfile prop P.json --slurpfile diff D.json (aastack.graph-diff/v1)
#       --slurpfile base B.json --slurpfile head H.json (aastack.graph/v1)
# Output: aastack.conformance/v1 {proposal, base, head, score, counts, changes: [...], unplanned: [...], ok}
#
# Status per change:
#   done     add: in head, not in base, kind matches | modify: in both and changed (hunk / signature / span)
#            remove: gone from head | move, rename: old id gone, new id present | edge ops: edge present / gone
#   partial  done, but planned PDL relations (CALL -> calls, NEW -> instantiates) are missing, or the kind differs
#   missing  not done
#   stale    the proposal does not match the base (added node already there, modified node absent, ...)
#   n/a      cannot be checked from the AST graph (relation it does not extract)
# Unplanned: changed non-test symbols no change covers, and new edges no change plans (see references/conformance.md).
include "proposal";

def re_escape: gsub("(?<c>[.*+?^${}()|\\[\\]\\\\/])"; "\\\(.c)");
def names_in($text; $name): ($name | length) > 0 and ($text | test("(^|[^A-Za-z0-9_$])" + ($name | re_escape) + "($|[^A-Za-z0-9_$])"));

($prop[0] | normalize) as $p
| $diff[0] as $d | $base[0] as $B | $head[0] as $H
| ($B | gindex) as $bi | ($H | gindex) as $hi
| ($d.nodes.changed | map({key: .id, value: .}) | from_entries) as $chg
| ($B.edges | edge_keys) as $bek | ($H.edges | edge_keys) as $hek
| ($p | ordered_changes) as $changes
| ($p | added_map) as $added
| def node_status($c):
    if $c.op == "add" then
      if $bi.byId[$c.node] != null then {status: "stale", notes: ["already existed at the base revision"]}
      elif $hi.byId[$c.node] == null then {status: "missing", notes: ["not found in the head graph"]}
      elif ($c.kind != null) and (kind_ok($c.kind; $hi.byId[$c.node].kind) | not) then
        {status: "partial", notes: ["found as a \($hi.byId[$c.node].kind), planned as a \($c.kind)"]}
      else {status: "done", notes: []} end
    elif $c.op == "modify" then
      if $bi.byId[$c.node] == null then {status: "stale", notes: ["not in the base graph"]}
      elif $hi.byId[$c.node] == null then {status: "missing", notes: ["no longer in the head graph (removed or renamed?)"]}
      elif $chg[$c.node] != null then {status: "done", notes: ["changed: " + ($chg[$c.node].reasons | join(", "))]}
      else {status: "missing", notes: ["no change in its lines or signature"]} end
    elif $c.op == "remove" then
      if $bi.byId[$c.node] == null then {status: "stale", notes: ["not in the base graph"]}
      elif $hi.byId[$c.node] == null then {status: "done", notes: []}
      else {status: "missing", notes: ["still in the head graph"]} end
    elif ($c.op == "move" or $c.op == "rename") then
      if $bi.byId[$c.node] == null then {status: "stale", notes: ["not in the base graph"]}
      elif ($hi.byId[$c.node] == null) and ($hi.byId[$c.to // ""] != null) then {status: "done", notes: []}
      elif $hi.byId[$c.to // ""] == null then {status: "missing", notes: ["\($c.to // "?") not found in the head graph"]}
      else {status: "missing", notes: ["\($c.node) is still in the head graph"]} end
    elif ($c.op == "add_edge" or $c.op == "remove_edge") then
      ($c.edge // {} | lift_edge) as $e
      | if rel_equiv($e.relation) == null then {status: "n/a", notes: ["relation \($e.relation) is not extracted by the AST graph"]}
        elif $c.op == "add_edge" then
          (if ($e | edge_in($bek)) then {status: "stale", notes: ["edge already existed at the base revision"]}
           elif ($e | edge_in($hek)) then {status: "done", notes: []}
           else {status: "missing", notes: ["edge not found in the head graph"]} end)
        else
          (if ($e | edge_in($bek) | not) then {status: "stale", notes: ["edge not in the base graph"]}
           elif ($e | edge_in($hek)) then {status: "missing", notes: ["edge still in the head graph"]}
           else {status: "done", notes: []} end)
        end
    else {status: "n/a", notes: ["unknown op \($c.op)"]} end;
  def norm_shape: if . == null then null else {name, params} end;
  [ $changes[] | . as $c
    | node_status($c) as $s
    | [ ($c | change_edges($hi; $added))[] as $pe
        | if $pe.status == "unresolved" then $pe + {check: "unverified"}
          else $pe + {check: (if any($pe.to[]; {from: $c.node, to: ., relation: $pe.relation} | edge_in($hek)) then "present" else "missing" end)}
          end ] as $planned
    | [ $planned[] | select(.check == "missing") ] as $miss
    | (if ($s.status == "done") and (($miss | length) > 0) then
         {status: "partial", notes: ($s.notes + ["missing planned " + ($miss | map("\(.relation) \(.target)") | join(", "))])}
       else $s end) as $s2
    | ($hi.byId[$c.node // ""].signature // null) as $actualSig
    | (if ($c.lld.signature // null) != null and $actualSig != null and ($c.op | IN("add", "modify")) then
         (($c.lld.signature | sig_shape | norm_shape) == ($actualSig | sig_shape | norm_shape)) as $m
         | {signature: {planned: $c.lld.signature, actual: $actualSig, matches: $m}}
       else {} end) as $sig
    | {seq: ($c.seq // null), step: ($c.step // null), op: $c.op, node: ($c.node // null), to: ($c.to // null), edge: ($c.edge // null),
       kind: ($c.kind // $hi.byId[$c.node // ""].kind // $bi.byId[$c.node // ""].kind // null),
       status: $s2.status,
       notes: ($s2.notes + (if ($sig.signature.matches // true) | not then ["signature differs from the plan (planned \($sig.signature.planned), found \($sig.signature.actual))"] else [] end)),
       planned: $planned} + $sig ]
  as $results
# ---------------------------------------------------------------- unplanned work
# A node op covers the node and everything inside it; an edge op covers its two endpoints only; a changed node
# that contains a covered node (the class of an added method, the file of a modified function) is expected too.
| ([$changes[] | select((.op // "") | IN(node_ops[])) | (.node, .to) | select(type == "string")] | unique) as $covering
| ([$changes[] | (.edge.from, .edge.to) | select(type == "string")] | unique) as $endpoints
| ([($covering + $endpoints)[] | ancestors_of[]] | unique) as $containers
| def planned_id($id): any($covering[]; . as $m | $id | is_within($m)) or ($endpoints | index($id)) != null;
  def countable: (.id | contains("::")) and ((.implicit // false) | not) and ((.id | file_of) | is_test_path | not)
    and (planned_id(.id) | not) and (.change != "changed" or (.id as $i | $containers | index($i)) == null);
  ( [ ($d.nodes.added[] | {id, kind, change: "added", implicit}),
      ($d.nodes.removed[] | {id, kind, change: "removed", implicit}),
      ($d.nodes.changed[] | {id, kind, change: "changed", reasons, implicit: ($hi.byId[.id].implicit // false)}) ]
    | map(select(countable)) ) as $cand
  # Report an unplanned new or removed class once, not each of its members.
| ($cand | map(select(.change != "changed") | .id)) as $whole
| ([ $cand[] | . as $u | select(any($whole[]; . as $w | $w != $u.id and ($u.id | is_within($w))) | not) | del(.implicit) ]) as $unplanned
# ---------------------------------------------------------------- unplanned edges
# Planned: explicit add_edge, PDL CALL / NEW, RAISE targets, and targets the change's LLD names. Imports are implied by
# a planned edge between the two files. Edges from inside a covered container without a change of their own are covered.
| ([ $changes[] | select(.op == "add_edge") | .edge | lift_edge ]
   + [ $results[] | select(.node != null) | .node as $n | .planned[] | .relation as $r | .to[] | {from: $n, to: ., relation: $r} ]
   + [ $changes[] | select(.node != null and .lld.pdl != null) | .node as $n
       | (.lld.pdl | pdl_raises)[] as $e | resolve_target($e; $hi; $added) | select(.status == "resolved")
       | {from: $n, to: .ids[0], relation: "instantiates"} ]) as $plannedEdges
| ($changes | map(select(.node != null) | {key: .node, value: ((.lld // {}) | tostring)}) | from_entries) as $lldText
| ([$unplanned[].id]) as $unplannedIds
| def planned_edge($e):
    any($plannedEdges[]; .from == $e.from and .to == $e.to and (((rel_equiv(.relation) // [.relation]) | index($e.relation)) != null))
    or (if $e.relation == "imports" then
          any($plannedEdges[]; (.from | file_of) == $e.from and (.to | file_of) == ($e.to | file_of) and (.from | file_of) != (.to | file_of))
        else false end)
    or (($lldText[$e.from] // null) as $t | $t != null and names_in($t; ($e.to | short_name)));
  def covered_inside($id): ($lldText[$id] == null) and any($covering[]; . as $m | $id != $m and ($id | is_within($m)));
  [ $d.edges.added[]
    | select(.relation | IN(graph_relations[]))
    | select((.from | file_of) | is_test_path | not)
    | select(($hi.byId[.from].implicit // false) | not)
    | select(. as $e | any($unplannedIds[]; . as $u | $e.from | is_within($u)) | not)
    | select(. as $e | planned_edge($e) | not)
    | select(covered_inside(.from) | not)
    | {from, relation, to, source_changed: (.from as $f | ($chg[$f] != null) or any($d.nodes.added[]; .id == $f))} ]
  as $unplannedEdges
| ($results | map(select(.status != "n/a"))) as $countable
| def n($s): [$results[] | select(.status == $s)] | length;
  {format: "aastack.conformance/v1",
   proposal: {id: ($p.id // null), title: ($p.title // null), status: ($p.status // null)},
   base: $d.base, head: $d.head,
   score: (if ($countable | length) == 0 then null else ((n("done") / ($countable | length)) * 1000 | round / 1000) end),
   counts: {planned: ($countable | length), done: n("done"), partial: n("partial"), missing: n("missing"), stale: n("stale"),
            na: n("n/a"), unplanned: ($unplanned | length), unplanned_edges: ($unplannedEdges | length)},
   changes: $results,
   unplanned: $unplanned,
   unplanned_edges: $unplannedEdges,
   ok: ((n("partial") + n("missing") + n("stale") + ($unplanned | length) + ($unplannedEdges | length)) == 0)}
