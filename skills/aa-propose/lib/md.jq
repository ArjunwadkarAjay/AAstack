# md.jq — a proposal as Markdown for review in a pull request or a document.
# Args: --slurpfile review R.json (aastack.review/v1, or a file holding null)
#       --slurpfile ears E.json   ([{id, text, ...}] or null)
include "proposal";

def cell: tostring | gsub("\\|"; "\\|") | gsub("\n"; " ");
def code: "`" + (tostring | gsub("`"; "'")) + "`";
def bullets: map("- " + tostring);
def opt($label; $v): if ($v // "") == "" or $v == [] then empty else "**\($label):** \($v)" end;
def icon: {accept: "✅ accepted", reject: "❌ rejected", comment: "💬 comment"}[.] // .;
def target:
  if .node then (.node | code) + (if .to then " → " + (.to | code) else "" end) + (if .kind then " (\(.kind))" else "" end)
  else (.edge.from | code) + " " + (.edge.relation // "?") + " " + (.edge.to | code) end;

(. | normalize) as $p
| ($review[0] // null) as $R
| ($ears[0] // []) as $E
| (if $R == null then {} else ($R.decisions // []) | map({key: (.seq | tostring), value: .}) | from_entries end) as $dec
| ($p | ordered_changes) as $changes
| [
    "# \($p.id // "P-????") — \($p.title // "")", "",
    ([ "**Status:** \($p.status // "?")",
       (if $p.author then "**Author:** \($p.author)" else empty end),
       (if $p.created then "**Created:** \($p.created)" else empty end),
       (if $p.base.rev then "**Base:** \($p.base.rev | code)" else empty end) ] | join(" · ")), "",
    (if $p.imported_from then "> Imported from \($p.imported_from.format // "?") \($p.imported_from.id // ""): embedded code is kept in `legacy_code` and not shown here.", "" else empty end),
    (if $R != null then
       ([$R.decisions[]? | .decision] | group_by(.) | map("\(length) \(.[0])") | join(", ")) as $counts
       | "> **Review**\(if $R.reviewer then " by \($R.reviewer)" else "" end)\(if $R.reviewed then ", \($R.reviewed)" else "" end): \(if $counts == "" then "no decisions" else $counts end) of \($changes | length) change(s).\(if $R.summary then " " + ($R.summary | gsub("\n"; " ")) else "" end)", ""
     else empty end),
    "## Intent", "",
    ($p.intent.summary // ""), "",
    (if ($p.intent.why // "") != "" then "**Why.** " + $p.intent.why, "" else empty end),
    (if (($p.intent.requirements // []) | length) > 0 then
       "**Requirements**", "",
       (($p.intent.requirements // [])[] | tostring | . as $r
        | (first($E[]? | select(.id == $r) | .text) // null) as $t
        | "- **\($r)**" + (if $t then " — " + $t else "" end)), ""
     else empty end),
    (if (($p.intent.use_cases // []) | length) > 0 then "**Use cases:** " + ($p.intent.use_cases | join(", ")), "" else empty end),
    (if (($p.intent.non_goals // []) | length) > 0 then "**Not in scope**", "", ($p.intent.non_goals | bullets[]), "" else empty end),
    "## Plan", "",
    (if ($p.plan.approach // "") != "" then $p.plan.approach, "" else empty end),
    (($p.plan.steps // []) | to_entries[] | .value as $s
     | "\(.key + 1). **\($s.id) \($s.title // "")**" + (if ($s.detail // "") != "" then " — " + $s.detail else "" end)),
    "",
    (if (($p.plan.risks // []) | length) > 0 then
       "### Risks", "", "| Risk | Mitigation |", "|---|---|",
       (($p.plan.risks // [])[] | if type == "string" then "| \(cell) | |" else "| \(.risk // "" | cell) | \(.mitigation // "" | cell) |" end), ""
     else empty end),
    (if (($p.plan.tests // []) | length) > 0 then
       "### Tests", "", "| ID | Level | Given | When | Then | Verifies |", "|---|---|---|---|---|---|",
       (($p.plan.tests // [])[] | "| \(.id // "") | \(.level // "") | \(.given // "" | cell) | \(.when // "" | cell) | \(.then // "" | cell) | \((.verifies // []) | join(", ")) |"), ""
     else empty end),
    (if ($p.plan.rollout // "") != "" then "**Rollout.** " + $p.plan.rollout, "" else empty end),
    (if (($p.plan.open_questions // []) | length) > 0 then "### Open questions", "", ($p.plan.open_questions | bullets[]), "" else empty end),
    "## Changes", "",
    "| Seq | Step | Op | Target |\(if $R != null then " Review |" else "" end)", "|---|---|---|---|\(if $R != null then "---|" else "" end)",
    ($changes[] | "| \(.seq // "") | \(.step // "") | \(.op // "") | \(target | cell) |\(if $R != null then " \(($dec[(.seq | tostring)].decision // "—") | icon) |" else "" end)"),
    "",
    ($changes[] | . as $c | ($dec[($c.seq | tostring)] // null) as $d
     | "### \($c.seq // "?"). \($c.op) \(target)", "",
       (if $c.step then "Step \($c.step)" + (first(($p.plan.steps // [])[] | select(.id == $c.step) | " — " + (.title // "")) // "") + ".", "" else empty end),
       (if ($c.rationale // "") != "" then $c.rationale, "" else empty end),
       (if $c.lld.signature then "**Signature:** " + ($c.lld.signature | code), "" else empty end),
       (if (($c.lld.requires // []) | length) > 0 then "**Requires**", "", ($c.lld.requires | bullets[]), "" else empty end),
       (if (($c.lld.ensures // []) | length) > 0 then "**Ensures**", "", ($c.lld.ensures | bullets[]), "" else empty end),
       (if (($c.lld.raises // []) | length) > 0 then "**Raises**", "", ($c.lld.raises | bullets[]), "" else empty end),
       (if (($c.lld.pdl // []) | length) > 0 then "```pdl", ($c.lld.pdl[] | tostring), "```", "" else empty end),
       (if ($c.lld.notes // "") != "" then "**Notes.** " + $c.lld.notes, "" else empty end),
       (if $c.legacy_code then "_Embedded code from the import is omitted (\($c.legacy_code | tostring | length) characters); describe the behaviour in PDL._", "" else empty end),
       (if $d != null then "> **Review: \($d.decision | icon)**" + (if ($d.comment // "") != "" then " — " + ($d.comment | gsub("\n"; " ")) else "" end), "" else empty end))
  ]
| .[]
