<!-- aastack-docs ablation: intent docs + graph. -->
AAstack intent docs are scaffolded in `docs/` (aa-docs skill) and a code graph is at `.aastack/out/graph.json`.
Before you change code, state the expected behaviour of the fix as one EARS requirement (for example "When <trigger>, the <system> shall <response>.") in the matching `docs/ears/<domain>.md` file, adding the domain with `aastack docs add-domain` if needed. Finish with `aastack docs check`. The docs files and `.aastack/` are not part of the source change the issue needs.
