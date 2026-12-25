# expand.jq — file adjacency of the code graph: "fileA<TAB>fileB<TAB>weight" in both directions, for
# internal files joined by imports / calls / instantiates / extends / implements / renders edges.
(.nodes | map({key: .id, value: (if .kind == "file" then .id elif .path then .path else null end)}) | from_entries) as $fileOf
| [ .edges[] | select(.relation as $r | ["imports","calls","instantiates","extends","implements","renders"] | index($r))
    | {a: $fileOf[.from], b: $fileOf[.to], w: (.count // 1)} | select(.a != null and .b != null and .a != .b) ]
| (. + map({a: .b, b: .a, w})) | group_by([.a, .b])
| map("\(.[0].a)\t\(.[0].b)\t\(map(.w) | add)") | .[]
