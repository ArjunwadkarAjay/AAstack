# diff.jq — compare two aastack.graph/v1 graphs (base -> head).
#
# Usage: jq -n -f diff.jq --slurpfile base BASE.json --slurpfile head HEAD.json --slurpfile hunks HUNKS.json
#   $hunks  [{old, new, a, b, c, d}] from `git diff -U0`: old/new path ("" for /dev/null),
#           old start a and count b, new start c and count d (counts may be 0).
#
# Output: aastack.graph-diff/v1
#   nodes.added / nodes.removed   whole node objects (by id)
#   nodes.changed                 [{id, kind, reasons, before, after}] for ids present in both graphs, where
#                                 reasons ⊆ [kind, parent, signature, span, hunk]:
#                                   span  the symbol's line count changed
#                                   hunk  a hunk's new-side lines intersect its head span, or its old-side lines
#                                         intersect its base span (files: any hunk touches the file)
#   edges.added / edges.removed   by (from, relation, to)
# Line shifts alone (code inserted above a symbol) are not changes: spans are compared through the hunks.

def span: [.line, (.endLine // .line)];
def symbolic: .path != null and .line != null;
def overlaps($r): .[0] <= $r[1] and $r[0] <= .[1];
def ekey: "\(.from)|\(.relation)|\(.to)";
def meta_of: (.meta // {}) | {name, rev, branch, dirty, generatedAt};

$base[0] as $B
| $head[0] as $H
| (($hunks[0] // []) | map(select(type == "object"))) as $hk
| ($B.nodes | map({key: .id, value: .}) | from_entries) as $bn
| ($H.nodes | map({key: .id, value: .}) | from_entries) as $hn
# Changed line ranges per path: new side (head lines) and old side (base lines).
| (reduce ($hk[] | select(.new != "" and .d > 0)) as $h ({}; .[$h.new] += [[$h.c, ($h.c + $h.d - 1)]])) as $newR
| (reduce ($hk[] | select(.old != "" and .b > 0)) as $h ({}; .[$h.old] += [[$h.a, ($h.a + $h.b - 1)]])) as $oldR
| (reduce ($hk[] | select(.new != "")) as $h ({}; .[$h.new] = true)) as $touchedNew
| (reduce ($hk[] | select(.old != "")) as $h ({}; .[$h.old] = true)) as $touchedOld
| ($H.nodes | map(select($bn[.id] == null))) as $added
| ($B.nodes | map(select($hn[.id] == null))) as $removed
| [ $H.nodes[] | select($bn[.id] != null)
    | . as $a | $bn[$a.id] as $b
    | [ (if $a.kind != $b.kind then "kind" else empty end),
        (if $a.parent != $b.parent then "parent" else empty end),
        (if ($a.signature // null) != ($b.signature // null) then "signature" else empty end),
        (if ($a | symbolic) and ($b | symbolic)
              and ((($a.endLine // $a.line) - $a.line) != (($b.endLine // $b.line) - $b.line)) then "span" else empty end),
        (if ($a | symbolic) and ($b | symbolic) then
           (if any(($newR[$a.path] // [])[]; overlaps($a | span)) or any(($oldR[$b.path] // [])[]; overlaps($b | span))
            then "hunk" else empty end)
         elif $a.kind == "file" and (($touchedNew[$a.id] // false) or ($touchedOld[$b.id] // false)) then "hunk"
         else empty end) ] as $reasons
    | select($reasons | length > 0)
    | {id: $a.id, kind: $a.kind, reasons: $reasons,
       before: ($b | {kind, parent, signature, line, endLine}),
       after: ($a | {kind, parent, signature, line, endLine})} ] as $changed
| ($B.edges | map({key: ekey, value: true}) | from_entries) as $be
| ($H.edges | map({key: ekey, value: true}) | from_entries) as $he
| ($H.edges | map(select($be[ekey] | not))) as $eadd
| ($B.edges | map(select($he[ekey] | not))) as $erem
| {format: "aastack.graph-diff/v1",
   base: ($B | meta_of),
   head: ($H | meta_of),
   summary: {nodesAdded: ($added | length), nodesRemoved: ($removed | length), nodesChanged: ($changed | length),
             edgesAdded: ($eadd | length), edgesRemoved: ($erem | length), hunks: ($hk | length)},
   nodes: {added: $added, removed: $removed, changed: $changed},
   edges: {added: $eadd, removed: $erem}}
