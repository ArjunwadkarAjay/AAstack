# validate.jq — check a proposal: shape, references, the graph ids it names, and its PDL.
# Input: the proposal (aastack.proposal/v1, or codeatlas.proposal/v1 read leniently).
# Args:  --slurpfile graph G.json (a file holding null when there is no graph)
#        --argjson ears ["CART-001", ...] or null       --argjson opts {maxDepth, maxLines}
# Output: {id, title, format, findings: [{level: error|warning|info, where, message}], counts}
include "proposal";

def finding($level; $where; $message): {level: $level, where: $where, message: $message};
def nonempty_string: type == "string" and length > 0;
def where_change: "changes[seq \(.seq // "?")]";

. as $raw
| ($raw.format // null) as $fmt
| ($fmt == "codeatlas.proposal/v1") as $legacy
| ($raw | if $legacy then normalize else . end) as $p
# A decided proposal describes the graph at base.rev, not today's: its ids are not checked against the current graph.
| ((($p.status // "") | IN("implemented", "superseded", "rejected")) and ($graph[0] != null)) as $historic
| (if $historic then null else ($graph[0] // null) end) as $G
| (if $G == null then empty_index else ($G | gindex) end) as $gi
| ($p | ordered_changes) as $changes
| ($p | added_map) as $added
| ([($p.plan.steps // [])[] | .id] ) as $stepIds
| (($p.intent.requirements // []) | map(tostring)) as $reqs
| ($opts.maxDepth // 4) as $maxDepth | ($opts.maxLines // 25) as $maxLines
# CodeAtlas creates missing parent files of added symbols implicitly; aastack proposals add them explicitly.
| (if $legacy then [$changes[] | select(.op == "add" and ((.node // "") | contains("::"))) | .node | file_of] | unique
   else [] end) as $impliedFiles
| def in_graph($id): $G != null and $gi.byId[$id] != null;
  def known($id): in_graph($id) or $added[$id] != null or ($impliedFiles | index($id)) != null;
  def suggest($id):
    ($id | short_name) as $n
    | [($gi.byName[$n] // [])[] | select(. != $id)] | .[0:3]
    | if length > 0 then " (did you mean \(join(", "))?)" else "" end;
  def parent_ok($id; $seq):
    ($id | parent_of) as $par
    | $par == null or $par == "." or in_graph($par)
      or (($added[$par] // null) as $a | $a != null and (($a.seq // 0) < ($seq // 1000000000)));
  [
    # ------------------------------------------------------------ format and header
    (if $fmt == null then finding("error"; "format"; "format is missing (expected aastack.proposal/v1)")
     elif $legacy then finding("info"; "format"; "codeatlas.proposal/v1 read leniently: embedded code is ignored by propose-check; convert it with propose-import and describe the behaviour in PDL")
     elif $fmt != "aastack.proposal/v1" then finding("error"; "format"; "unknown format \($fmt)")
     else empty end),
    (if $legacy then empty
     elif ($p.id | nonempty_string | not) then finding("error"; "id"; "id is missing")
     elif ($p.id | test("^P-[0-9]{4,}$") | not) then finding("warning"; "id"; "id \($p.id) does not look like P-0001")
     else empty end),
    (if ($p.title | nonempty_string | not) then finding("error"; "title"; "title is missing") else empty end),
    (if (($p.status // "") | IN(statuses[]) | not) then finding("error"; "status"; "status must be one of \(statuses | join(", "))") else empty end),
    (if ($p.created != null) and (($p.created | tostring) | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}") | not) then finding("warning"; "created"; "created should be an ISO date (YYYY-MM-DD)") else empty end),
    (if (($p.base.rev // "") | tostring | length) == 0 then finding("warning"; "base.rev"; "base.rev is missing: propose-check will need --base REV") else empty end),
    (if $legacy then empty else
       ($raw | keys[] | select(IN("format", "id", "title", "status", "created", "author", "base", "intent", "plan", "changes",
                                  "imported_from", "supersedes", "superseded_by", "labels", "links") | not)
        | finding("warning"; .; "unknown top-level field \(.)")) end),
    # ------------------------------------------------------------ placeholders left from the template
    ([$raw | paths(type == "string") as $path | {path: $path, v: ($raw | getpath($path))} | select(.v | test("\\{\\{.*\\}\\}"))]
       | .[0:10][] | finding("error"; (.path | map(tostring) | join(".")); "unfilled template placeholder: \(.v)")),
    # ------------------------------------------------------------ intent
    (if ($p.intent | type) != "object" then finding("error"; "intent"; "intent is missing")
     else
       (if ($p.intent.summary | nonempty_string | not) then finding("error"; "intent.summary"; "intent.summary is missing") else empty end),
       (if ($legacy | not) and ($p.intent.why | nonempty_string | not) then finding("warning"; "intent.why"; "intent.why is missing: say what problem or rule makes this necessary") else empty end),
       (if ($legacy | not) and ($reqs | length) == 0 then finding("warning"; "intent.requirements"; "no EARS requirement is linked (docs/ears/*.md)") else empty end),
       ($reqs[] | select(test("^[A-Z][A-Z0-9]{1,9}-[0-9]{2,4}$") | not) | finding("error"; "intent.requirements"; "\(.) is not an EARS id like CART-004")),
       (($p.intent.use_cases // [])[] | tostring | select(test("^UC-[A-Z][A-Z0-9]{1,9}-[0-9]{2,3}$") | not) | finding("warning"; "intent.use_cases"; "\(.) is not a use-case id like UC-CART-02")),
       (if $ears != null then ($reqs[] | select(. as $r | $ears | index($r) | not)
          | finding("warning"; "intent.requirements"; "\(.) is not in docs/ears: add it there when implementing")) else empty end)
     end),
    # ------------------------------------------------------------ plan
    (if ($p.plan | type) != "object" then finding("error"; "plan"; "plan is missing")
     else
       (($p.plan.steps // []) | to_entries[] | .key as $k | .value
        | (if (.id | nonempty_string | not) then finding("error"; "plan.steps[\($k)]"; "step without an id")
           elif (.title | nonempty_string | not) then finding("warning"; "plan.steps[\($k)]"; "step \(.id) has no title")
           else empty end)),
       ($stepIds | group_by(.)[] | select(length > 1) | finding("error"; "plan.steps"; "duplicate step id \(.[0])")),
       (($p.plan.risks // [])[] | if type == "string" then finding("warning"; "plan.risks"; "write risks as {risk, mitigation}: \(.)")
                                  elif (.mitigation | nonempty_string | not) and ($legacy | not) then finding("warning"; "plan.risks"; "risk without a mitigation: \(.risk // "?")")
                                  else empty end),
       (($p.plan.tests // []) | to_entries[] | .key as $k | .value as $t
        | (if ($t.id | nonempty_string | not) then finding("error"; "plan.tests[\($k)]"; "test without an id") else empty end),
          (if (($t.level // "") | IN(test_levels[]) | not) then finding("error"; "plan.tests[\($k)]"; "test \($t.id // "?") level must be unit, integration or e2e") else empty end),
          (if $legacy then empty else
             (["given", "when", "then"][] as $f | select(($t[$f] | nonempty_string) | not)
              | finding("warning"; "plan.tests[\($k)].\($f)"; "test \($t.id // "?") has no '\($f)'")) end),
          (($t.verifies // [])[] | tostring | select(. as $v | $reqs | index($v) | not)
             | finding("warning"; "plan.tests[\($k)].verifies"; "test \($t.id // "?") verifies \(.), which intent.requirements does not list"))),
       ([($p.plan.tests // [])[] | .id | select(. != null)] | group_by(.)[] | select(length > 1) | finding("error"; "plan.tests"; "duplicate test id \(.[0])")),
       ($reqs[] | select(. as $r | [($p.plan.tests // [])[] | (.verifies // [])[]] | index($r) | not)
          | finding("warning"; "plan.tests"; "requirement \(.) has no test in plan.tests")),
       (if $legacy and (($p.plan.tests // []) | length) > 0 then
          finding("info"; "plan.tests"; "imported tests are free text: rewrite them as given / when / then with verifies") else empty end)
     end),
    # ------------------------------------------------------------ changes
    (if ($p.changes | type) != "array" then finding("error"; "changes"; "changes must be an array")
     elif ($p.changes | length) == 0 then finding(if $p.status == "draft" then "warning" else "error" end; "changes"; "no changes")
     else empty end),
    ([$changes[] | .seq | select(. != null)] | group_by(.)[] | select(length > 1) | finding("error"; "changes"; "duplicate seq \(.[0])")),
    ($changes[] | . as $c | where_change as $w
     | (if ($c.seq | type) != "number" or $c.seq < 1 or ($c.seq | floor) != $c.seq then finding("error"; $w; "seq must be a positive integer") else empty end),
       (if (($c.op // "") | IN(ops[]) | not) then finding("error"; $w; "unknown op '\($c.op // "")' (one of \(ops | join(", ")))") else empty end),
       (if $c.step == null then finding("warning"; $w; "not linked to a plan step")
        elif ($stepIds | index($c.step)) == null then finding("error"; $w; "step \($c.step) is not in plan.steps") else empty end),
       (if ($c.rationale | nonempty_string | not) and ($legacy | not) then finding("warning"; $w; "no rationale") else empty end),
       # node ops
       (if (($c.op // "") | IN(node_ops[])) then
          (if ($c.node | nonempty_string | not) then finding("error"; $w; "\($c.op) needs node")
           else
             (if $c.op == "add" and ($c.kind | nonempty_string | not) then finding("error"; $w; "add needs kind") else empty end),
             (if ($c.op | IN("move", "rename")) and ($c.to | nonempty_string | not) then finding("error"; $w; "\($c.op) needs to (the new id)")
              elif ($c.op | IN("move", "rename")) and $c.to == $c.node then finding("error"; $w; "to is the same as node") else empty end),
             (if $G == null then empty
              elif $c.op == "add" then
                (if in_graph($c.node) then finding("error"; $w; "\($c.node) already exists in the graph (modify it instead)")
                 elif (parent_ok($c.node; $c.seq) | not) then
                   (if (($c.kind // "") | IN("file", "dir", "folder", "directory")) then finding("warning"; $w; "directory \($c.node | parent_of) will be created")
                    elif $legacy and (($impliedFiles | index($c.node | parent_of)) != null) then
                      finding("warning"; $w; "file \($c.node | parent_of) is created implicitly (CodeAtlas); aastack proposals add it explicitly")
                    else finding("error"; $w; "parent \($c.node | parent_of) of \($c.node) does not exist: add it in an earlier change") end)
                 else empty end)
              elif (in_graph($c.node) | not) then finding("error"; $w; "unknown node \($c.node)\(suggest($c.node))")
              elif ($c.op | IN("move", "rename")) and ($c.to | nonempty_string) then
                (if in_graph($c.to) then finding("error"; $w; "\($c.to) already exists")
                 elif (parent_ok($c.to; $c.seq) | not) and ($c.to | contains("::")) then finding("error"; $w; "parent \($c.to | parent_of) of \($c.to) does not exist")
                 else empty end)
              else empty end)
           end)
        else empty end),
       # edge ops
       (if (($c.op // "") | IN(edge_ops[])) then
          (if ($c.edge | type) != "object" or ($c.edge.from | nonempty_string | not) or ($c.edge.to | nonempty_string | not)
           then finding("error"; $w; "\($c.op) needs edge {from, to, relation}")
           elif ($c.edge.relation // null) == null then finding("error"; $w; "edge needs a relation")
           elif (($c.edge.relation) | IN(graph_relations[]) | not) then
             (if ($c.edge.relation | IN(ca_relations[])) then finding("warning"; $w; "relation \($c.edge.relation) is not extracted by the AST graph: propose-check reports it as n/a")
              else finding("error"; $w; "unknown relation \($c.edge.relation)") end)
           elif $G == null then empty
           else
             (($c.edge | lift_edge) as $e | ($G.edges | edge_keys) as $ek
              | (if (known($c.edge.from) | not) then finding("error"; $w; "unknown edge source \($c.edge.from)") else empty end),
                (if (known($c.edge.to) | not) then finding("error"; $w; "unknown edge target \($c.edge.to)") else empty end),
                (if $c.op == "remove_edge" and ($e | edge_in($ek) | not) then finding("error"; $w; "no such edge: \($e.from) \($e.relation) \($e.to)") else empty end),
                (if $c.op == "add_edge" and ($e | edge_in($ek)) then finding("warning"; $w; "edge already exists: \($e.from) \($e.relation) \($e.to)") else empty end))
           end)
        else empty end),
       # LLD and PDL
       (($c.kind // ($gi.byId[$c.node // ""].kind) // "") as $k
        | if ($c.op | IN("add", "modify")) and ($k | IN("function", "method")) then
            (if ($c.lld.signature | nonempty_string | not) then finding(if $legacy then "info" else "warning" end; "\($w).lld"; "no signature for the \($k)") else empty end),
            (if ($c.lld.pdl | type) != "array" or ($c.lld.pdl | length) == 0 then finding(if $legacy then "info" else "warning" end; "\($w).lld"; "no PDL: describe how the \($k) behaves") else empty end)
          else empty end),
       (if $c.lld.pdl != null and (($c.lld.pdl | tostring) | contains("{{") | not) then
          (($c.lld.pdl | pdl_lint($maxDepth; $maxLines))[] | finding(.level; "\($w).lld.pdl:\(.line)"; .message)),
          (($c | change_edges($gi; $added))[] as $e
           | if $e.status == "ambiguous" then finding("warning"; "\($w).lld.pdl"; "\($e.target) is ambiguous: \($e.to | join(", ")); write the full id")
             elif $e.status == "unresolved" and ($G != null) then finding("warning"; "\($w).lld.pdl"; "\($e.target) is neither in the graph nor added by this proposal")
             elif $e.status == "resolved" and (($added[$e.to[0]].seq // 0) > ($c.seq // 0)) then
               finding("warning"; "\($w).lld.pdl"; "\($e.target) is added later (seq \($added[$e.to[0]].seq)): add it first in the review order")
             else empty end),
          (($c.lld.pdl | pdl_raises)[] as $r
           | select(($c.lld.raises // []) | map(tostring) | any(contains($r)) | not)
           | finding("warning"; "\($w).lld.raises"; "PDL raises \($r) but lld.raises does not list it"))
        else empty end)
    ),
    ([$changes[] | select(.legacy_code != null)] | length) as $lc
    | (if $lc > 0 then finding("info"; "changes"; "\($lc) change(s) carry embedded code (legacy_code): kept for reference, ignored by propose-check") else empty end),
    (if $historic then finding("info"; "graph"; "status \($p.status): ids are not checked against the current graph (propose-check --base \($p.base.rev // "REV") compares the implementation)")
     elif $G == null then finding("info"; "graph"; "no graph: node ids and CALL targets were not checked (build one: aastack graph build)") else empty end)
  ] as $findings
| {id: ($p.id // $raw.id // null), title: ($p.title // null), format: $fmt, findings: $findings,
   counts: {errors: ([$findings[] | select(.level == "error")] | length),
            warnings: ([$findings[] | select(.level == "warning")] | length),
            infos: ([$findings[] | select(.level == "info")] | length)}}
