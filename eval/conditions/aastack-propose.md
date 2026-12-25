<!-- aastack-propose ablation: proposal first, then implement, then conformance. -->
Work proposal-first with AAstack (aa-propose skill; a code graph is at `.aastack/out/graph.json`):
1. Write a short proposal with `aastack propose new`: intent, the changed graph nodes, and for each change an LLD (typed signature, requires/ensures, PDL pseudocode). Validate it with `aastack propose validate`.
2. Implement it.
3. Run `aastack propose check` and resolve any planned-but-missing or unplanned change.
Keep the proposal under `.aastack/` so it is not part of your source change.
