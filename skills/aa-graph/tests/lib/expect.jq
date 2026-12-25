# expect.jq — check a graph.json against the assertions of a fixture's expect.txt.
# Input: graph.json.  --rawfile exp expect.txt.  Output: "<passed>/<total>" then one line per failure.
#
# expect.txt, one assertion per line ('#' starts a comment):
#   node   <id> <kind>                      node exists with that kind
#   nonode <id>                             node does not exist
#   edge   <relation> <from> <to> [conf]    edge exists (and has that confidence tier)
#   noedge <relation> <from> <to>           edge does not exist
#   field  <id> <key> <json>                node field equals the JSON value, e.g. field a.ts::f doc true
#   count  <kind> <op> <n>                  number of nodes of a kind, op is one of == >= <=
($exp | split("\n") | to_entries
  | map({ln: (.key + 1), w: (.value | sub("#.*$"; "") | split(" ") | map(select(. != "")))})
  | map(select(.w | length > 0))) as $lines
| (.nodes | map({key: .id, value: .}) | from_entries) as $n
| (.edges | map({key: "\(.relation)|\(.from)|\(.to)", value: .}) | from_entries) as $e
| [ $lines[] | .ln as $ln | .w as $w
    | if $w[0] == "node" then
        (if ($n[$w[1]].kind // null) == $w[2] then "ok"
         else "line \($ln): want node \($w[1]) of kind \($w[2]), found \($n[$w[1]].kind // "none")" end)
      elif $w[0] == "nonode" then
        (if $n[$w[1]] == null then "ok" else "line \($ln): unexpected node \($w[1]) (\($n[$w[1]].kind))" end)
      elif $w[0] == "edge" then
        ($e["\($w[1])|\($w[2])|\($w[3])"]) as $x
        | (if $x == null then
             "line \($ln): missing edge \($w[1]) \($w[2]) -> \($w[3])"
             + ( [ $e[] | select(.from == $w[2] and .relation == $w[1]) | .to ] as $alt
                 | if ($alt | length) > 0 then " (has \($w[1]) to: \($alt | join(", ")))" else "" end )
           elif ($w[4] // null) != null and $x.confidence != $w[4] then
             "line \($ln): edge \($w[1]) \($w[2]) -> \($w[3]) has confidence \($x.confidence), want \($w[4])"
           else "ok" end)
      elif $w[0] == "noedge" then
        (if $e["\($w[1])|\($w[2])|\($w[3])"] == null then "ok"
         else "line \($ln): unexpected edge \($w[1]) \($w[2]) -> \($w[3])" end)
      elif $w[0] == "field" then
        (($w[3:] | join(" ") | fromjson) as $want
         | if $n[$w[1]] == null then "line \($ln): no node \($w[1])"
           elif $n[$w[1]][$w[2]] == $want then "ok"
           else "line \($ln): \($w[1]) .\($w[2]) is \($n[$w[1]][$w[2]] | tojson), want \($want | tojson)" end)
      elif $w[0] == "count" then
        ([ $n[] | select(.kind == $w[1]) ] | length) as $c | ($w[3] | tonumber) as $k
        | (if ($w[2] == "==" and $c == $k) or ($w[2] == ">=" and $c >= $k) or ($w[2] == "<=" and $c <= $k) then "ok"
           else "line \($ln): \($c) nodes of kind \($w[1]), want \($w[2]) \($k)" end)
      else "line \($ln): unknown assertion '\($w[0])'" end ]
| map(select(. != "ok")) as $fails
| "\(length - ($fails | length))/\(length)", $fails[]
