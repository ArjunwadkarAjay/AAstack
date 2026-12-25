# proposal.jq — shared definitions for aa-propose. Use with: jq -L skills/aa-propose/lib 'include "proposal"; ...'
#
# Sections: vocabularies · ids · CodeAtlas import (normalize) · PDL (parse, lint, targets) · graph lookups.

# ---------------------------------------------------------------- vocabularies
def ops: ["add", "modify", "remove", "move", "rename", "add_edge", "remove_edge"];
def node_ops: ["add", "modify", "remove", "move", "rename"];
def edge_ops: ["add_edge", "remove_edge"];
def statuses: ["draft", "review", "accepted", "rejected", "implemented", "superseded"];
def test_levels: ["unit", "integration", "e2e"];
# Relations the AST graph extracts (aastack.graph/v1); others cannot be checked by propose-check.
def graph_relations: ["imports", "calls", "instantiates", "renders", "extends", "implements", "depends_on"];
def block_keywords: ["IF", "ELSE IF", "ELSE", "FOR EACH", "WHILE", "TRY", "CATCH", "FINALLY"];
def pdl_keywords: ["ELSE IF", "FOR EACH", "IF", "ELSE", "WHILE", "TRY", "CATCH", "FINALLY", "SET", "CALL", "NEW", "RETURN", "RAISE", "EMIT"];
# CodeAtlas relation names (codeatlas.proposal/v1), for the importer.
def ca_relations: ["calls", "renders", "instantiates", "injects", "throws", "extends", "implements", "overrides", "uses_type",
  "reads", "writes", "uses", "decorated_by", "imports", "exports", "depends_on", "http_calls", "messages", "tested_by"];

# A planned relation is satisfied by any of these graph relations (a call to a class is drawn as instantiates,
# a JSX use as renders, extends vs implements depends on the target's kind). null: not checkable.
def rel_equiv($r): {calls: ["calls", "instantiates", "renders"], instantiates: ["instantiates", "calls"],
  renders: ["renders", "calls", "instantiates"], extends: ["extends", "implements"], implements: ["implements", "extends"],
  imports: ["imports"], depends_on: ["depends_on"]}[$r] // null;

# Planned kind vs extracted kind.
def kind_ok($planned; $actual):
  $planned == $actual
  or ((({component: ["function", "class", "variable", "constant"], folder: ["dir"], directory: ["dir"],
         struct: ["class"], record: ["class"], trait: ["interface"], protocol: ["interface"], property: ["field"],
         attribute: ["field"], constructor: ["method"], const: ["constant"], var: ["variable"],
         type: ["type", "interface", "class", "enum"], module: ["module", "file"], package: ["package", "dir"],
         test: ["function", "method", "class"]}[$planned] // []) | index($actual)) != null);

# ---------------------------------------------------------------- ids
def file_of: if test("^(ext|std):") then . else split("::")[0] end;
def member_of: if contains("::") then (split("::")[1:] | join("::")) else null end;
def short_name: if contains("::") then (member_of | split(".")[-1]) else split("/")[-1] end;
# Parent id: file::A.b -> file::A -> file -> dir -> ... -> "."
def parent_of:
  if test("^ext:") then "@external"
  elif test("^std:") then "@std"
  elif . == "." or . == "@external" or . == "@std" or . == "" then null
  elif contains("::") then
    (split("::")[0]) as $f | (member_of | split(".")) as $m
    | if ($m | length) > 1 then $f + "::" + ($m[:-1] | join(".")) else $f end
  elif contains("/") then (split("/")[:-1] | join("/"))
  else "." end;
def ancestors_of: [limit(64; recurse(parent_of | select(. != null)))] | .[1:];
# True when the id is $m or lies inside it (member of a class, symbol of a file, file of a directory).
def is_within($m):
  . == $m or $m == "."
  or (($m | contains("::")) and startswith($m + "."))
  or startswith($m + "::") or startswith($m + "/");
# Test files by naming convention (most ecosystems).
def is_test_path:
  test("(^|/)(tests?|__tests__|specs?|e2e)/|[._-](test|spec)s?\\.[A-Za-z0-9]+$|(^|/)test_[^/]*\\.py$|_test\\.(go|py|rb|exs?|dart)$|Tests?\\.(java|kt|kts|cs|swift|scala|php|groovy)$|(^|/)conftest\\.py$");

# Changes in review order: by seq, then file order.
def ordered_changes: (.changes // []) | to_entries | sort_by([(.value.seq // 1000000000), .key]) | map(.value);
# Nodes the proposal creates: {id: {kind, seq}} (add, and the new id of move / rename).
def added_map:
  [ ordered_changes[]
    | if .op == "add" and (.node | type) == "string" then {key: .node, value: {kind: (.kind // null), seq: (.seq // null)}}
      elif (.op == "move" or .op == "rename") and (.to | type) == "string" then {key: .to, value: {kind: null, seq: (.seq // null)}}
      else empty end ] | from_entries;

# ---------------------------------------------------------------- CodeAtlas (codeatlas.proposal/v1) -> aastack
def ca_status: {draft: "draft", ready: "review", review: "review", approved: "accepted", accepted: "accepted",
  applied: "implemented", implemented: "implemented", rejected: "rejected"}[.] // "draft";
def ca_move_target($t; $np):
  if ($t | contains("::")) then
    ($t | short_name) as $n | if ($np | contains("::")) then $np + "." + $n else $np + "::" + $n end
  else $np + "/" + ($t | split("/")[-1]) end;
def ca_op_map:
  . as $c | ($c.op // "") as $op
  | if ($op | IN("add_node", "modify_node", "remove_node", "move_node", "add_edge", "remove_edge")) then
      {op: {add_node: "add", modify_node: "modify", remove_node: "remove", move_node: "move", add_edge: "add_edge", remove_edge: "remove_edge"}[$op],
       kind: ($c.node.kind // null), relation: ($c.edge.relation // null)}
    else
      (($op | capture("^(?<verb>add|update|delete|move)_(?<cat>.+)$")) // null) as $m
      | if $m == null then {op: $op, kind: null, relation: null}
        elif $m.cat == "node" then {op: {add: "add", update: "modify", delete: "remove", move: "move"}[$m.verb], kind: ($c.node.kind // null), relation: null}
        elif $m.cat == "edge" or ($m.cat | IN(ca_relations[])) then
          {op: (if $m.verb == "delete" then "remove_edge" else "add_edge" end), kind: null,
           relation: (if $m.cat == "edge" then ($c.edge.relation // null) else $m.cat end)}
        else {op: {add: "add", update: "modify", delete: "remove", move: "move"}[$m.verb], kind: ({folder: "dir"}[$m.cat] // $m.cat), relation: null}
        end
    end;
def from_codeatlas_change:
  . as $c | ca_op_map as $t | ($c.target // $c.node.id // null) as $node
  | {seq: ($c.seq // null), step: ($c.step // null), op: $t.op}
    + (if $t.op == "add_edge" or $t.op == "remove_edge" then
         {edge: {from: ($c.edge.from // null), to: ($c.edge.to // null), relation: ($t.relation // $c.edge.relation // null)}}
       else {node: $node} end)
    + (if $t.op == "add" then {kind: ($t.kind // "function")} else {} end)
    + (if $t.op == "move" then {to: (if $c.new_parent and $node then ca_move_target($node; $c.new_parent) else null end)} else {} end)
    + {rationale: ($c.rationale // null)}
    + (({signature: ($c.node.signature // $c.patch.signature // null), notes: ($c.node.doc // null)}
        | with_entries(select(.value != null))) as $l | if ($l | length) > 0 then {lld: $l} else {} end)
    + (if $c.code then {legacy_code: $c.code} else {} end)
    + (if $c.review then {legacy_review: $c.review} else {} end)
    + (if $c.id then {source_id: $c.id} else {} end);
def ca_test_from_text:
  (capture("^\\s*(?<l>unit|integration|e2e|end-to-end)\\s*:\\s*(?<t>.*)$"; "i") // {l: "unit", t: .}) as $m
  | {level: ({unit: "unit", integration: "integration", e2e: "e2e", "end-to-end": "e2e"}[$m.l | ascii_downcase] // "unit"),
     given: "", when: "", then: $m.t, verifies: []};
def from_codeatlas:
  . as $p
  | [($p.changes // [])[] | from_codeatlas_change] as $all
  | [$all[] | select(.op == "add" and .kind == "test")] as $testNodes
  | {format: "aastack.proposal/v1",
     id: (if (($p.id // "") | test("^P-[0-9]{4,}$")) then $p.id else null end),
     title: ($p.title // ""),
     status: (($p.status // "draft") | ca_status),
     created: ($p.created // null),
     author: ($p.author // null),
     base: ({rev: ($p.base.index_rev // $p.base.rev // null), branch: ($p.base.branch // null)} | with_entries(select(.value != null))),
     intent: {summary: ($p.plan.summary // ""), why: ($p.plan.motivation // ""), requirements: [], use_cases: [],
              non_goals: ($p.plan.out_of_scope // [])},
     plan: ({approach: ($p.plan.approach // null),
             steps: [($p.plan.steps // [])[] | {id, title, detail}],
             risks: [($p.plan.risks // [])[] | if type == "string" then {risk: ., mitigation: ""} else . end],
             tests: ([(($p.plan.testing // [])[] | ca_test_from_text),
                      ($testNodes[] | {level: "unit", given: "", when: "", then: (.lld.notes // .node), verifies: [], node: .node})]
                     | to_entries | map(.value + {id: ("T" + ((.key + 1) | tostring))})),
             alternatives: ($p.plan.alternatives // null),
             rollout: ($p.plan.rollout // ""),
             open_questions: ($p.plan.open_questions // [])} | with_entries(select(.value != null))),
     changes: [$all[] | select((.op == "add" and .kind == "test") | not)],
     imported_from: {format: ($p.format // null), id: ($p.id // null)}};
# Read any supported proposal as aastack.proposal/v1.
def normalize: if .format == "codeatlas.proposal/v1" then from_codeatlas else . end;

# ---------------------------------------------------------------- PDL
def pdl_kw: . as $t
  | [pdl_keywords[] as $k | select($t == $k or ($t | startswith($k + " ")) or ($t | startswith($k + ":")) or ($t | startswith($k + "("))) | $k]
  | .[0] // null;
# Lines -> [{n, raw, tab, indent, text, kw, opens}]
def pdl_lines:
  to_entries | map(
    (.value | tostring) as $s | (.key + 1) as $n
    | ($s | capture("^(?<sp>[ \t]*)").sp) as $lead
    | ($s[($lead | length):] | sub("\\s+$"; "")) as $t
    | {n: $n, raw: $s, tab: ($lead | contains("\t")), indent: ($lead | length), text: $t, kw: ($t | pdl_kw), opens: ($t | endswith(":"))});
def pdl_prev_sibling($L; $i):
  $L[$i].indent as $d
  | (first(range($i - 1; -1; -1) as $j | $L[$j] | select(.indent <= $d)) // null)
  | if . != null and .indent == $d then . else null end;
def pdl_next_sibling($L; $i):
  $L[$i].indent as $d
  | (first(range($i + 1; $L | length) as $j | $L[$j] | select(.indent <= $d)) // null)
  | if . != null and .indent == $d then . else null end;
# Lint one change's PDL. Output: [{level: error|warning, line, message}]
def pdl_lint($maxDepth; $maxLines):
  if type != "array" then [{level: "error", line: 0, message: "pdl must be an array of lines"}]
  else
    pdl_lines as $L | ($L | length) as $N
    | [ (if $N > $maxLines then {level: "warning", line: 0, message: "\($N) lines: keep a change's PDL within \($maxLines) lines (split the change)"} else empty end),
        ( range(0; $N) as $i | $L[$i] as $x
          | (if $i > 0 then $L[$i - 1] else null end) as $prev
          | ( (if $x.text == "" then {level: "error", message: "empty line"} else empty end),
              (if $x.tab then {level: "error", message: "tab in the indentation: indent with 2 spaces"} else empty end),
              (if ($x.indent % 2) != 0 then {level: "error", message: "indentation must be a multiple of 2 spaces"} else empty end),
              (if $i == 0 and $x.indent > 0 then {level: "error", message: "the first line must not be indented"} else empty end),
              (if $prev != null and $x.indent > $prev.indent then
                 (if ($prev.opens | not) then {level: "error", message: "unexpected indentation: the line above does not open a block"}
                  elif $x.indent != $prev.indent + 2 then {level: "error", message: "indent a block by exactly 2 spaces"}
                  else empty end)
               else empty end),
              (if $x.opens then
                 (if (($x.kw // "") | IN(block_keywords[]) | not) then
                    {level: "error", message: "a line ending in ':' must start with IF, ELSE IF, ELSE, FOR EACH, WHILE, TRY, CATCH or FINALLY"}
                  else empty end),
                 (if ($i == $N - 1) or ($L[$i + 1].indent <= $x.indent) then {level: "error", message: "empty block: indent the lines under '\($x.text)'"} else empty end)
               else empty end),
              (if (($x.kw // "") | IN(block_keywords[])) and ($x.opens | not) then {level: "error", message: "\($x.kw) must end with ':'"} else empty end),
              (if ($x.kw | IN("ELSE IF", "ELSE")) then
                 (pdl_prev_sibling($L; $i)) as $s
                 | if $s == null or (($s.kw // "") | IN("IF", "ELSE IF") | not) then {level: "error", message: "\($x.kw) must follow an IF or ELSE IF block at the same indentation"} else empty end
               else empty end),
              (if ($x.kw | IN("CATCH", "FINALLY")) then
                 (pdl_prev_sibling($L; $i)) as $s
                 | if $s == null or (($s.kw // "") | IN("TRY", "CATCH") | not) then {level: "error", message: "\($x.kw) must follow a TRY or CATCH block at the same indentation"} else empty end
               else empty end),
              (if $x.kw == "TRY" then
                 (pdl_next_sibling($L; $i)) as $s
                 | if $s == null or (($s.kw // "") | IN("CATCH", "FINALLY") | not) then {level: "error", message: "TRY needs a CATCH or FINALLY block"} else empty end
               else empty end),
              (if $x.kw == "FOR EACH" and ($x.text | test("^FOR EACH .+ IN .+") | not) then {level: "error", message: "write FOR EACH <item> IN <collection>:"} else empty end),
              (if ($x.kw | IN("IF", "ELSE IF", "WHILE")) and ($x.text | sub(":$"; "") | test("^(IF|ELSE IF|WHILE) .+") | not) then {level: "error", message: "\($x.kw) needs a condition"} else empty end),
              (if $x.kw == "ELSE" and $x.text != "ELSE:" then {level: "error", message: "write ELSE: alone (use ELSE IF <condition>: for a condition)"} else empty end),
              (if $x.kw == "SET" and ($x.text | test("^SET [^=]+ = .+") | not) then {level: "error", message: "write SET <name> = <value>"} else empty end),
              (if $x.kw == "RAISE" and ($x.text | test("^RAISE [A-Za-z_]") | not) then {level: "error", message: "RAISE needs the name of the error"} else empty end),
              ([$x.text | scan("\\b(CALL|NEW)\\s+([^\\s(),]+)(\\(?)")] | map(select(.[2] == "")) | .[]
                 | {level: "warning", message: "write \(.[0]) \(.[1])(<arguments>)"}),
              (if $x.kw == null and (
                    ($x.text | test("^(if|else if|else|for each|while|try|catch|finally|return|raise|emit|call)\\b"; "i"))
                    or ($x.text | test("^set \\S+ = "; "i")) or ($x.text | test("^new \\S+\\("; "i")))
               then {level: "warning", message: "PDL keywords are written in upper case"} else empty end),
              (if ($x.indent / 2) > $maxDepth then {level: "warning", message: "nested deeper than \($maxDepth) levels: split the change or name a helper"} else empty end),
              (if $x.text | test("[;{}]\\s*$|=>|===|!==|&&|\\|\\||\\+\\+") then {level: "warning", message: "looks like implementation code: write the step in domain language"} else empty end),
              (if ($x.kw | IN("ELSE IF", "ELSE", "CATCH", "FINALLY") | not) then
                 (pdl_prev_sibling($L; $i)) as $s
                 | if $s != null and (($s.kw // "") | IN("RETURN", "RAISE")) then {level: "warning", message: "unreachable: follows \($s.kw) at the same level"} else empty end
               else empty end)
            ) | . + {line: $x.n} ) ]
  end;
# CALL / NEW targets of a PDL block: [{kw, target}]
def pdl_targets:
  [ (if type == "array" then .[] else empty end) | tostring
    | [scan("\\b(CALL|NEW)\\s+([^\\s(),]+)")][] | {kw: .[0], target: (.[1] | sub("[.:;]+$"; ""))} ]
  | unique_by([.kw, .target]);
# Names after RAISE.
def pdl_raises: [ (if type == "array" then .[] else empty end) | tostring | ltrimstr(" ") | sub("^\\s+"; "")
                  | select(startswith("RAISE ")) | (capture("^RAISE (?<e>[A-Za-z_][\\w.]*)") | .e) ] | unique;

# ---------------------------------------------------------------- graph lookups
def gindex:
  (.nodes // []) as $n
  | {byId: ($n | map({key: .id, value: .}) | from_entries),
     byName: ($n | map(select(.id | contains("::"))) | group_by(.name) | map({key: (.[0].name | tostring), value: map(.id)}) | from_entries),
     ids: ($n | map(.id)),
     ext: ($n | map(select(.id | test("^(ext|std):"))) | map(.id))};
def empty_index: {byId: {}, byName: {}, ids: [], ext: []};
# Resolve a PDL target against a graph index and the proposal's added nodes.
# Forms: a graph id (file::Name, file::Type.member, ext:..., std:...), Type.member, receiver.member, bare name.
def resolve_target($t; $gi; $added):
  if ($gi.byId[$t] != null) or ($added[$t] != null) then {status: "resolved", ids: [$t]}
  elif ($t | test("^(ext|std):")) then
    ([$gi.ext[] | select(. as $e | $t | startswith($e + "."))] | sort_by(length) | reverse) as $c
    | if ($c | length) > 0 then {status: "resolved", ids: [$c[0]]} else {status: "unresolved", ids: []} end
  elif ($t | contains("::")) then {status: "unresolved", ids: []}
  else
    ($t | split(".")) as $parts
    | (if ($parts | length) >= 2 and ($parts[0] | test("^[A-Z]")) then
         ("::" + $t) as $sfx | [($gi.ids[] | select(endswith($sfx))), ($added | keys[] | select(endswith($sfx)))]
       else
         $parts[-1] as $name
         | [($gi.byName[$name] // [])[], ($added | keys[] | select(contains("::") and (short_name == $name)))]
       end) | unique
    | if length == 1 then {status: "resolved", ids: .} elif length > 1 then {status: "ambiguous", ids: .} else {status: "unresolved", ids: []} end
  end;
# Planned relations of a change from its PDL: [{relation, target, status, to: [ids]}]
def change_edges($gi; $added):
  if ((.op // "") | IN("add", "modify")) and (.lld.pdl | type) == "array" then
    [ (.lld.pdl | pdl_targets)[] as $t | resolve_target($t.target; $gi; $added) as $r
      | {relation: (if $t.kw == "NEW" then "instantiates" else "calls" end), target: $t.target, status: $r.status, to: $r.ids} ]
  else [] end;
# Edge key and imports lifted to files (the graph draws imports file -> file / module).
def lift_edge: if .relation == "imports" then {from: (.from | file_of), to: (.to | file_of), relation} else {from, to, relation} end;
def edge_keys: map({key: "\(.from)|\(.relation)|\(.to)", value: true}) | from_entries;
def edge_in($ek): . as $e | ((rel_equiv($e.relation) // [$e.relation]) | any(.[]; ($ek["\($e.from)|\(.)|\($e.to)"] // false)));
# "name(params)" shape of a signature, for a loose plan-vs-code comparison.
def sig_shape:
  ((capture("(?<n>[A-Za-z_$][\\w$]*)\\s*\\((?<p>[^)]*)\\)")) // null) as $m
  | if $m == null then null
    else {name: $m.n, params: ($m.p | split(",") | map(sub("^\\s+"; "") | select(. != "") | ((capture("^(?:\\.\\.\\.|\\*{1,2}|&)?(?<x>[A-Za-z_$][\\w$]*)") | .x) // .)))}
    end;
