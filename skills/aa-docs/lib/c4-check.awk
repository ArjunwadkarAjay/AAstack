# c4-check.awk: check the C4 pages (docs-check stage).
#
#   awk -v OFS="$US" -f c4-check.awk docs/c4-l1-context.md docs/c4-l2-containers.md
#
# Each page needs a ```mermaid block whose diagram is a flowchart (or graph); the experimental
# C4Context / C4Container syntax renders in few places. Under the diagram there should be a
# legend and an element table. Mermaid front matter (--- ... ---) and %% lines are skipped.
# Output: severity, file, line, rule (c4-mermaid | c4-fence | c4-syntax | c4-legend | c4-elements), message.

function finish() {
  if (file == "") return
  if (incode) print "error", file, fence, "c4-fence", "code fence opened here is never closed"
  if (nmer == 0) print "error", file, 1, "c4-mermaid", "no ```mermaid diagram on this C4 page"
  else {
    if (!legend) print "warning", file, merline, "c4-legend", "no legend under the diagram (say what each shape and colour means)"
    if (!table) print "warning", file, merline, "c4-elements", "no element table under the diagram (name, kind, description, technology)"
  }
}
FNR == 1 { finish(); file = FILENAME; nmer = 0; incode = 0; inmer = 0; legend = 0; table = 0; merline = 0 }
{
  l = $0
  if (l ~ /^[ \t]*(```|~~~)/) {
    if (!incode) {
      incode = 1; fence = FNR; lang = l; sub(/^[ \t]*(```|~~~)[ \t]*/, "", lang); lang = tolower(lang)
      if (lang ~ /^mermaid/) { nmer++; inmer = 1; first = 0; fm = 0; if (!merline) merline = FNR }
    } else { incode = 0; inmer = 0 }
    next
  }
  if (incode) {
    if (inmer && !first) {
      t = l; sub(/^[ \t]+/, "", t)
      if (t == "---") { fm = !fm; next }
      if (fm || t == "" || t ~ /^%%/) next
      first = 1; t = tolower(t)
      if (t ~ /^c4(context|container|component|dynamic|deployment)/)
        print "warning", file, FNR, "c4-syntax", "experimental Mermaid C4 syntax; draw C4 with a flowchart (see references/c4.md)"
      else if (t !~ /^(flowchart|graph)([ \t]|$)/)
        print "warning", file, FNR, "c4-syntax", "the diagram is not a flowchart; C4 pages use flowchart LR or TB"
    }
    next
  }
  if (nmer > 0 && tolower(l) ~ /legend/) legend = 1
  if (nmer > 0 && l ~ /^[ \t]*\|/) table = 1
}
END { finish() }
