#!/usr/bin/env node
// unit.js — tests of the viewer's pure modules (graph, layout, pdl, proposal) under Node.
// Usage: node unit.js --graph TS_FIXTURE_GRAPH.json
'use strict';
const fs = require('fs'), path = require('path');
const VIEWER = path.resolve(__dirname, '../../viewer');
['graph.js', 'layout.js', 'pdl.js', 'proposal.js'].forEach(f => require(path.join(VIEWER, f)));
const AA = globalThis.AA, { synth } = require('./synth.js');
const arg = k => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : null; };
const graphFile = arg('--graph');
if (!graphFile) { console.error('usage: unit.js --graph ts-graph.json'); process.exit(2); }
let pass = 0, fail = 0;
const ok = (c, m) => { if (c) pass++; else { fail++; console.log('  not ok - ' + m); } };
const eq = (a, b, m) => ok(JSON.stringify(a) === JSON.stringify(b), `${m}: got ${JSON.stringify(a)}, want ${JSON.stringify(b)}`);
const json = JSON.parse(fs.readFileSync(graphFile, 'utf8'));
const G = new AA.Graph(json);

// hierarchy and visibility
eq(G.rootId, '.', 'root');
eq(G.kids('.').filter(k => ['src', '@external', 'package.json'].indexOf(k) >= 0), ['src', '@external', 'package.json'], 'root children in kind order');
eq(G.visibleUnder('src/lib', new Set()), ['src/lib/cart.ts', 'src/lib/money.ts', 'src/lib/pricing.ts'], 'children of src/lib');
eq(G.visibleUnder('src', new Set(['src/lib'])).slice(0, 3), ['src/lib/cart.ts', 'src/lib/money.ts', 'src/lib/pricing.ts'], 'expanded in place');
// roll-up
const vis = G.visibleUnder('src/lib', new Set()), R = G.rollup(vis, { focus: 'src/lib' });
const n = (a, b) => (R.edges.find(e => e.from === a && e.to === b) || { n: 0 }).n;
eq(n('src/lib/pricing.ts', 'src/lib/cart.ts'), 4, 'pricing -> cart rolled up');
eq(n('src/lib/pricing.ts', 'src/lib/money.ts'), 3, 'pricing -> money rolled up');
eq(n('src/lib/cart.ts', 'src/lib/money.ts'), 2, 'cart -> money rolled up');
eq(n('src/ui', 'src/lib/pricing.ts'), 4, 'boundary src/ui -> pricing');
eq(n('src/lib/cart.ts', 'ext:npm/zod'), 2, 'external package stands for itself');
eq(R.boundary.slice().sort(), ['ext:npm/zod', 'src/ui'], 'boundary nodes');
const pc = R.edges.find(e => e.from === 'src/lib/pricing.ts' && e.to === 'src/lib/cart.ts');
eq(Object.keys(pc.rel).sort().map(k => k + pc.rel[k]), ['calls2', 'imports1', 'instantiates1'], 'relation breakdown');
// filters hide subtrees
const noExt = id => !/^(ext:|@external)/.test(id);
eq(G.rollup(vis, { focus: 'src/lib', acceptNode: noExt }).boundary, ['src/ui'], 'hidden externals drop their edges');
// impact
const imp = G.impact('src/lib/money.ts::roundCents');
eq(imp.size, 9, 'impact size');
eq(imp.get('src/ui/legacy.js::helper'), 4, 'impact distance of helper');
eq(imp.get('src/lib/pricing.ts::quote'), 2, 'impact distance of quote');
// search
eq(G.search('roundCents')[0].id, 'src/lib/money.ts::roundCents', 'search exact');
eq(G.search('rcents')[0].id, 'src/lib/money.ts::roundCents', 'search fuzzy');
eq(G.search('cart')[0].id, 'src/lib/cart.ts::Cart', 'search ranks the class first');
// ego
ok(G.ego('src/lib/pricing.ts::quote').indexOf('src/lib/money.ts::formatCents') > 0, 'neighbourhood of quote');
// graphs without parents get them from ids
const flat = new AA.Graph({ nodes: [{ id: 'a' }, { id: 'a/b.ts' }, { id: 'a/b.ts::f' }], edges: [] });
eq(flat.parent('a/b.ts::f'), 'a/b.ts', 'implied parent');

// layout
const boxes = vis.concat(R.boundary).map(id => ({ id, w: 120, h: 40 })), les = R.edges.map(e => ({ from: e.from, to: e.to, weight: e.w }));
for (const kind of ['layered', 'force']) {
  const A = AA.layout[kind](boxes, les, { seed: 7 }), B = AA.layout[kind](boxes, les, { seed: 7 });
  eq(JSON.stringify([...A.pos]), JSON.stringify([...B.pos]), kind + ' is deterministic');
  const p = [...A.pos.values()];
  ok(p.length === boxes.length && p.every(q => isFinite(q.x) && isFinite(q.y)), kind + ' places every node');
  let overlap = 0;
  for (let i = 0; i < p.length; i++) for (let j = i + 1; j < p.length; j++) if (Math.abs(p[i].x - p[j].x) < 120 && Math.abs(p[i].y - p[j].y) < 40) overlap++;
  eq(overlap, 0, kind + ' has no overlaps');
}
const L = AA.layout.layered(boxes, les);
ok(L.pos.get('src/ui').y < L.pos.get('src/lib/pricing.ts').y && L.pos.get('src/lib/pricing.ts').y < L.pos.get('src/lib/money.ts').y, 'layered: callers above callees');
const cyc = AA.layout.layered([{ id: 'a', w: 50, h: 20 }, { id: 'b', w: 50, h: 20 }], [{ from: 'a', to: 'b' }, { from: 'b', to: 'a' }]);
eq(cyc.reversed.size, 1, 'a cycle reverses one edge');

// PDL
const prop = JSON.parse(fs.readFileSync(path.join(__dirname, 'sample-proposal.json'), 'utf8'));
const q = AA.pdl.parse(prop.changes[3].lld.pdl);
eq(q.tree.items.map(x => x.type), ['try', 'stmt', 'stmt'], 'quote PDL top level');
eq(q.tree.items[0].items[0].type, 'if', 'IF inside TRY');
ok(q.tree.items[0].items[0].elseItems.length === 1 && q.tree.items[0].catches[0].err === 'InvalidCoupon', 'ELSE and CATCH attached');
eq(q.refs.map(r => r.target), ['Cart.applyCoupon', 'Cart.subtotal', 'computeTax', 'formatCents'], 'quote references');
eq(q.warnings, [], 'quote PDL is clean');
const a = AA.pdl.parse(prop.changes[2].lld.pdl);
eq(a.tree.items[1].branches.length, 2, 'ELSE IF is a branch');
const bad = AA.pdl.parse(['ELSE:', '  RETURN 1', 'IF x:', 'SET y = 2', '    deep']);
ok(bad.warnings.some(w => /without a matching IF/.test(w.msg)) && bad.warnings.some(w => /empty block/.test(w.msg)) && bad.warnings.some(w => /indentation/.test(w.msg)), 'PDL warnings: ' + JSON.stringify(bad.warnings));
eq(AA.pdl.refsIn('SET x = NEW ext:npm/zod.object(a) + CALL f(b).'), [{ kind: 'new', target: 'ext:npm/zod.object' }, { kind: 'call', target: 'f' }], 'refs in expressions');

// proposal overlay
const P = AA.proposal.normalize(prop), ov = AA.proposal.overlay(P, G);
eq(ov.nodes.map(x => x.id), ['src/lib/coupons.ts', 'src/lib/coupons.ts::findCoupon', 'src/lib/cart.ts::Cart.applyCoupon'], 'ghost nodes');
eq(ov.marks.get('src/lib/pricing.ts::quote').op, 'modify', 'modify mark');
const pe = ov.edges.map(e => `${e.from}>${e.to}:${e._proposal}`).sort();
eq(pe, ['src/lib/cart.ts::Cart.applyCoupon>src/lib/cart.ts::Cart.subtotal:call', 'src/lib/cart.ts::Cart.applyCoupon>src/lib/coupons.ts::findCoupon:call',
  'src/lib/cart.ts::Cart.applyCoupon>src/lib/money.ts::roundCents:call', 'src/lib/pricing.ts::quote>src/lib/cart.ts::Cart.applyCoupon:call',
  'src/ui/Summary.tsx::Summary>src/lib/coupons.ts::findCoupon:add'], 'proposed edges');
eq(ov.warnings, [], 'no overlay warnings');
const O = G.withOverlay(ov.nodes, ov.edges, ov.edgeMarks);
eq(O.parent('src/lib/cart.ts::Cart.applyCoupon'), 'src/lib/cart.ts::Cart', 'ghost method under its class');
eq(O.parent('src/lib/coupons.ts'), 'src/lib', 'ghost file under its dir');
ok(O.impact('src/lib/coupons.ts::findCoupon').has('src/ui/Summary.tsx::Summary'), 'impact follows proposed edges');
const unres = AA.proposal.overlay(AA.proposal.normalize({ format: 'aastack.proposal/v1', id: 'P-9', changes: [{ seq: 1, op: 'modify', node: 'src/lib/pricing.ts::quote', lld: { pdl: ['CALL nowhere()', 'CALL size()'] } }] }), G);
ok(unres.warnings.some(w => /nowhere is not in the graph/.test(w.msg)) && unres.warnings.some(w => /size is ambiguous/.test(w.msg)), 'unresolved and ambiguous targets warn');
// codeatlas
const CA = AA.proposal.normalize(JSON.parse(fs.readFileSync(path.join(__dirname, 'sample-codeatlas.json'), 'utf8')));
eq([CA.legacy, CA.changes.map(c => c.op)], [true, ['add', 'modify', 'add_edge', 'remove']], 'codeatlas ops');
eq(CA.changes[0].kind, 'function', 'codeatlas add_function kind');
const cov = AA.proposal.overlay(CA, G);
eq(cov.marks.get('src/lib/pricing.ts::demo').op, 'remove', 'codeatlas remove mark');
eq(AA.proposal.initialDecisions(CA).get(4), { decision: 'accept', comment: '' }, 'codeatlas review field');
// reviews round trip
const review = { decisions: new Map([[1, { decision: 'accept', comment: '' }], [3, { decision: 'comment', comment: 'needs a test' }]]) };
const RJ = AA.proposal.reviewJson(P, review), back = AA.proposal.readReview(JSON.parse(JSON.stringify(RJ)));
eq([RJ.format, RJ.proposal, RJ.decisions], ['aastack.review/v1', 'P-0001', [{ seq: 1, decision: 'accept' }, { seq: 3, decision: 'comment', comment: 'needs a test' }]], 'review json');
eq([...back.decisions], [[1, { decision: 'accept', comment: '' }], [3, { decision: 'comment', comment: 'needs a test' }]], 'review read back');
// the aa-propose examples, when present
for (const f of ['P-0001-coupon.json', 'codeatlas-proposal.json']) {
  const p = path.resolve(__dirname, '../../../aa-propose/examples', f);
  if (!fs.existsSync(p)) continue;
  const X = AA.proposal.normalize(JSON.parse(fs.readFileSync(p, 'utf8'))), xo = AA.proposal.overlay(X, G);
  ok(X.changes.length > 0 && xo.nodes.length > 0, 'aa-propose example ' + f);
  if (!X.legacy) eq(xo.warnings, [], 'aa-propose example ' + f + ' has no warnings');
}

// performance: 20k nodes / 50k edges
const big = synth({ nodes: 20000, edges: 50000 }), t0 = Date.now(), BG = new AA.Graph(JSON.parse(JSON.stringify(big)));
const t1 = Date.now(), bv = BG.visibleUnder('pkg0', new Set()), br = BG.rollup(bv, { focus: 'pkg0' }), t2 = Date.now();
BG.search('sym1234'); const t3 = Date.now();
eq([BG.nodes.length, BG.edges.length, bv.length], [20000, 50000, 600], 'synthetic graph size');
ok(t1 - t0 < 1500, `graph build ${t1 - t0} ms`);
ok(t2 - t1 < 500, `roll-up ${t2 - t1} ms`);
ok(t3 - t2 < 200, `search ${t3 - t2} ms`);
console.log(`viewer unit: ${pass} passed, ${fail} failed (20k graph: build ${t1 - t0} ms, roll-up ${t2 - t1} ms, search ${t3 - t2} ms)`);
process.exit(fail ? 1 : 0);
