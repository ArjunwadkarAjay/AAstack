// synth.js — a synthetic aastack.graph/v1 of a given size, for the viewer's performance checks.
// pkg0 holds 600 files, more than one page (400) of nodes; edges join random symbols.
'use strict';
function rng(seed) {
  let a = seed >>> 0;
  return () => { a = (a + 0x6D2B79F5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
function synth(opts) {
  opts = opts || {};
  const N = opts.nodes || 20000, E = opts.edges || 50000, rnd = rng(opts.seed || 1), dirs = 12;
  const nodes = [{ id: '.', kind: 'repo', name: 'synthetic', parent: null }], files = [], symbols = [];
  for (let d = 0; d < dirs; d++) nodes.push({ id: 'pkg' + d, kind: 'dir', name: 'pkg' + d, parent: '.' });
  const F = Math.min(1500, Math.floor(N / 10));
  for (let f = 0; f < F; f++) {
    const d = f < 600 ? 0 : 1 + (f % (dirs - 1)), id = `pkg${d}/file${f}.ts`;
    nodes.push({ id, kind: 'file', name: `file${f}.ts`, parent: 'pkg' + d, path: id, language: 'TypeScript' });
    files.push(id);
  }
  for (let s = 0; nodes.length < N; s++) {
    const file = files[s % files.length], id = `${file}::sym${s}`;
    nodes.push({ id, kind: s % 7 ? 'function' : 'class', name: 'sym' + s, parent: file, path: file, line: 1 + (s % 300), endLine: 4 + (s % 300), language: 'TypeScript', signature: `function sym${s}()`, exported: s % 3 !== 0, doc: s % 5 === 0 });
    symbols.push(id);
  }
  const rels = ['calls', 'calls', 'calls', 'imports', 'instantiates', 'extends', 'renders'], confs = ['local', 'import', 'scoped', 'unique', 'ambiguous'];
  const edges = [];
  while (edges.length < E) {
    const a = symbols[Math.floor(rnd() * symbols.length)], b = symbols[Math.floor(rnd() * symbols.length)];
    if (a !== b) edges.push({ from: a, to: b, relation: rels[edges.length % rels.length], confidence: confs[edges.length % confs.length], count: 1 });
  }
  return { format: 'aastack.graph/v1', meta: { name: 'synthetic', generator: 'tests/viewer/synth.js', counts: { nodes: nodes.length, edges: edges.length } }, nodes, edges };
}
module.exports = { synth };
