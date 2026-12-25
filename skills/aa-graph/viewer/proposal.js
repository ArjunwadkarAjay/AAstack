/* AAstack viewer — proposal.js
 *
 * Proposals on the graph.
 *  normalize(json)     aastack.proposal/v1 (intent + plan + changes with LLD) or the older
 *                      codeatlas.proposal/v1 (plan + changes with embedded code) -> one shape
 *  overlay(P, graph)   ghost nodes, proposed edges (explicit and from PDL CALL/NEW), marks on
 *                      changed nodes, resolution of every PDL reference, warnings
 *  reviewJson / readReview   aastack.review/v1
 * No DOM access.
 */
(function (global) {
  'use strict';
  var AA = global.AA = global.AA || {};

  var CA_RELATIONS = ['calls', 'renders', 'instantiates', 'injects', 'throws', 'extends', 'implements', 'overrides',
    'uses_type', 'reads', 'writes', 'uses', 'decorated_by', 'imports', 'exports', 'depends_on', 'http_calls', 'messages', 'tested_by'];
  var OP_RANK = { remove: 5, move: 4, rename: 4, add: 3, modify: 2, target: 1 };

  function arr(x) { return Array.isArray(x) ? x : (x == null || x === '' ? [] : [x]); }
  function str(x) { return x == null ? '' : (typeof x === 'object' ? JSON.stringify(x) : String(x)); }
  function num(x) { var n = Number(x); return isFinite(n) && n > 0 ? Math.floor(n) : 0; }
  function baseName(id) { return AA.graphUtil ? AA.graphUtil.baseName(id) : String(id).split('/').pop(); }

  // ---------------------------------------------------------------------------------- normalize
  function normalize(json) {
    var fmt = json && json.format;
    if (fmt !== 'aastack.proposal/v1' && fmt !== 'codeatlas.proposal/v1') throw new Error('not a proposal (format: ' + (fmt || 'none') + ')');
    var P = fmt === 'codeatlas.proposal/v1' ? fromCodeAtlas(json) : fromAAstack(json);
    // Review order: by seq; changes without one follow in file order and get the next numbers.
    P.changes.forEach(function (c, i) { c._index = i; });
    P.changes.sort(function (a, b) { return (a.seq || Infinity) - (b.seq || Infinity) || a._index - b._index; });
    var used = {}, max = 0;
    P.changes.forEach(function (c) { if (c.seq && !used[c.seq]) { used[c.seq] = true; max = Math.max(max, c.seq); } else if (c.seq) c._dup = true; });
    P.changes.forEach(function (c) {
      if (!c.seq || c._dup) {
        var was = c.seq; c.seq = ++max; used[c.seq] = true;
        P.warnings.push(was ? 'duplicate seq ' + was + ' renumbered to ' + c.seq : 'change without seq numbered ' + c.seq);
      }
    });
    // Step -> its changes (by seq); CodeAtlas steps list change ids.
    var byChangeId = {};
    P.changes.forEach(function (c) { if (c.id) byChangeId[c.id] = c.seq; });
    P.plan.steps.forEach(function (s) {
      var seqs = [];
      P.changes.forEach(function (c) { if (c.step && c.step === s.id) seqs.push(c.seq); });
      (s.changes || []).forEach(function (cid) { var q = byChangeId[cid]; if (q && seqs.indexOf(q) < 0) seqs.push(q); });
      s.seqs = seqs.sort(function (a, b) { return a - b; });
    });
    return P;
  }

  function fromAAstack(j) {
    var intent = j.intent || {}, plan = j.plan || {};
    return {
      kind: 'aastack', legacy: false, format: j.format, id: str(j.id) || 'proposal', title: str(j.title) || str(j.id) || 'Untitled proposal',
      status: str(j.status) || 'draft', created: str(j.created), author: str(j.author),
      base: { rev: str(j.base && j.base.rev), graph: str(j.base && j.base.graph), branch: str(j.base && j.base.branch) },
      intent: {
        summary: str(intent.summary), why: str(intent.why), approach: str(intent.approach),
        requirements: arr(intent.requirements).map(str), use_cases: arr(intent.use_cases).map(str), non_goals: arr(intent.non_goals).map(str)
      },
      plan: {
        steps: arr(plan.steps).map(function (s, i) {
          return typeof s === 'string' ? { id: 'S' + (i + 1), title: s, detail: '' } : { id: str(s.id) || 'S' + (i + 1), title: str(s.title), detail: str(s.detail), changes: arr(s.changes).map(str) };
        }),
        risks: arr(plan.risks).map(function (r) { return typeof r === 'string' ? { risk: r, mitigation: '' } : { risk: str(r.risk), mitigation: str(r.mitigation) }; }),
        tests: arr(plan.tests).map(function (t, i) {
          if (typeof t === 'string') return { id: 'T' + (i + 1), text: t, verifies: [] };
          return { id: str(t.id) || 'T' + (i + 1), level: str(t.level), given: str(t.given), when: str(t.when), then: str(t.then), text: str(t.text), verifies: arr(t.verifies).map(str) };
        }),
        rollout: str(plan.rollout), open_questions: arr(plan.open_questions).map(str), alternatives: arr(plan.alternatives).map(str)
      },
      changes: arr(j.changes).map(changeAA), warnings: [], source: j
    };
  }

  function changeAA(c) {
    c = c || {};
    var op = str(c.op);
    var map = { add_node: 'add', modify_node: 'modify', update: 'modify', remove_node: 'remove', delete: 'remove', move_node: 'move' };
    if (map[op]) op = map[op];
    var nodeObj = c.node && typeof c.node === 'object' ? c.node : null;
    return {
      id: str(c.id), seq: num(c.seq), step: str(c.step), op: op,
      node: nodeObj ? str(nodeObj.id) : str(c.node || c.target), kind: str(c.kind || (nodeObj && nodeObj.kind)),
      to: str(c.to || c.new_id), toParent: str(c.new_parent),
      edge: c.edge ? { from: str(c.edge.from), to: str(c.edge.to), relation: str(c.edge.relation) || 'calls' } : null,
      rationale: str(c.rationale), lld: lldOf(c.lld), code: null, patch: null, review: '', raw: c
    };
  }

  function lldOf(l) {
    if (!l || typeof l !== 'object') return null;
    return {
      signature: str(l.signature), requires: arr(l.requires).map(str), ensures: arr(l.ensures).map(str), raises: arr(l.raises).map(str),
      pdl: Array.isArray(l.pdl) ? l.pdl.map(str) : (typeof l.pdl === 'string' ? l.pdl.split(/\r?\n/) : []), notes: str(l.notes)
    };
  }

  function fromCodeAtlas(j) {
    var plan = j.plan || {}, base = j.base || {};
    return {
      kind: 'codeatlas', legacy: true, format: j.format, id: str(j.id) || 'proposal', title: str(j.title) || str(j.id) || 'Untitled proposal',
      status: str(j.status) || 'draft', created: str(j.created), author: str(j.author),
      base: { rev: str(base.index_rev || base.rev), graph: '', branch: str(base.branch) },
      intent: { summary: str(plan.summary), why: str(plan.motivation), approach: str(plan.approach), requirements: [], use_cases: [], non_goals: arr(plan.out_of_scope).map(str) },
      plan: {
        steps: arr(plan.steps).map(function (s, i) {
          return typeof s === 'string' ? { id: 's' + (i + 1), title: s, detail: '', changes: [] } : { id: str(s.id) || 's' + (i + 1), title: str(s.title), detail: str(s.detail), changes: arr(s.changes).map(str) };
        }),
        risks: arr(plan.risks).map(function (r) { return typeof r === 'string' ? { risk: r, mitigation: '' } : { risk: str(r.risk || r.text), mitigation: str(r.mitigation) }; }),
        tests: arr(plan.testing).map(function (t, i) { return { id: 'T' + (i + 1), text: str(t), verifies: [] }; }),
        rollout: str(plan.rollout), open_questions: arr(plan.open_questions).map(str), alternatives: arr(plan.alternatives).map(str)
      },
      changes: arr(j.changes).map(changeCA), warnings: [], source: j
    };
  }

  function changeCA(c) {
    c = c || {};
    var op = str(c.op), verb, cat, m = /^(add|update|modify|delete|remove|move)_(.+)$/.exec(op);
    if (m) { verb = m[1]; cat = m[2]; } else { verb = op; cat = 'node'; }
    if (verb === 'update') verb = 'modify';
    if (verb === 'delete') verb = 'remove';
    var nodeObj = c.node && typeof c.node === 'object' ? c.node : null;
    var out = {
      id: str(c.id), seq: num(c.seq), step: str(c.step), op: '', node: '', kind: '', to: '', toParent: '', edge: null,
      rationale: str(c.rationale), lld: null, code: c.code && typeof c.code === 'object' ? c.code : null,
      patch: c.patch && typeof c.patch === 'object' ? c.patch : null, review: str(c.review), raw: c
    };
    if (cat === 'edge' || CA_RELATIONS.indexOf(cat) >= 0) {
      var e = c.edge || {};
      out.op = verb === 'remove' ? 'remove_edge' : 'add_edge';
      out.edge = { from: str(e.from), to: str(e.to), relation: str(e.relation) || (cat === 'edge' ? 'calls' : cat) };
    } else {
      out.op = verb;
      out.node = nodeObj ? str(nodeObj.id) : str(c.target);
      out.kind = str((nodeObj && nodeObj.kind) || (cat !== 'node' ? cat : ''));
      if (verb === 'move') out.toParent = str(c.new_parent);
      var sig = (out.patch && out.patch.signature) || (nodeObj && nodeObj.signature);
      if (sig || (nodeObj && nodeObj.doc)) out.lld = { signature: str(sig), requires: [], ensures: [], raises: [], pdl: [], notes: str(nodeObj && nodeObj.doc) };
    }
    return out;
  }

  // ---------------------------------------------------------------------------------- overlay
  function overlay(P, graph) {
    var rootId = graph ? graph.rootId : '.';
    var ghosts = new Map(), ghostList = [], marks = new Map(), pedges = [], warnings = [], edgeMarks = new Map();
    var refs = new Map(), parsed = new Map(), proposedSeen = new Set();
    function warn(seq, msg) { warnings.push({ seq: seq, msg: msg }); }
    function exists(id) { return (graph && graph.has(id)) || ghosts.has(id); }
    function kindOf(id) { var n = graph && graph.get(id); return n ? n.kind : (ghosts.get(id) || {}).kind; }
    function guessKind(id) {
      if (id === '@external') return 'external';
      if (/^(ext|std):/.test(id)) return 'module';
      var i = id.indexOf('::');
      if (i >= 0) return id.slice(i + 2).indexOf('.') > 0 ? 'method' : 'function';
      return /\.[A-Za-z0-9]+$/.test(baseName(id)) ? 'file' : 'dir';
    }
    function nameOf(id) {
      if (id === '@external') return 'external packages';
      var i = id.indexOf('::');
      if (i >= 0) { var r = id.slice(i + 2), d = r.lastIndexOf('.'); return d > 0 ? r.slice(d + 1) : r; }
      if (/^(ext|std):/.test(id)) return id.replace(/^(ext|std):[^\/]*\//, '');
      return baseName(id);
    }
    function parentFor(id) {
      var p = AA.graphUtil ? AA.graphUtil.impliedParent(id, rootId) : rootId;
      return p == null || p === id ? rootId : p;
    }
    function ensure(id, kind, how, seq, depth) {
      if (!id || exists(id)) return id;
      if ((depth || 0) > 40) return id;
      var parent = parentFor(id);
      if (!exists(parent)) ensure(parent, guessKind(parent), 'implied', seq, (depth || 0) + 1);
      var g = { id: id, kind: kind || guessKind(id), name: nameOf(id), parent: parent, _ghost: how, _seq: seq };
      if (/^ext:/.test(id)) { var mm = /^ext:([^\/]+)\/(.+)$/.exec(id); if (mm) { g.ecosystem = mm[1]; g.purl = 'pkg:' + mm[1] + '/' + mm[2]; } }
      ghosts.set(id, g); ghostList.push(g);
      return id;
    }
    function mark(id, op, seq) {
      if (!id) return;
      var mk = marks.get(id);
      if (!mk) marks.set(id, mk = { op: op, ops: [], seqs: [] });
      mk.ops.push(op); mk.seqs.push(seq);
      if ((OP_RANK[op] || 0) > (OP_RANK[mk.op] || 0)) mk.op = op;
    }
    var edgeIndex = null;
    function findEdges(from, to, relation) {
      if (!graph) return [];
      if (!edgeIndex) { edgeIndex = new Map(); graph.edges.forEach(function (e, i) { var k = e.from + '\u0001' + e.to; var l = edgeIndex.get(k); if (!l) edgeIndex.set(k, l = []); l.push(i); }); }
      return (edgeIndex.get(from + '\u0001' + to) || []).filter(function (i) { return !relation || graph.edges[i].relation === relation; });
    }
    function propose(e) {
      var k = e.from + '\u0001' + e.to + '\u0001' + e.relation + '\u0001' + e._proposal;
      if (proposedSeen.has(k)) return;
      proposedSeen.add(k); pedges.push(e);
    }

    // 1. Node and edge operations.
    P.changes.forEach(function (c) {
      var s = c.seq;
      switch (c.op) {
        case 'add':
          if (!c.node) { warn(s, 'add: no node id'); break; }
          if (graph && graph.has(c.node)) warn(s, 'add: ' + c.node + ' already exists in the graph');
          else {
            ensure(c.node, c.kind || guessKind(c.node), 'add', s);
            var gn = ghosts.get(c.node);
            if (gn) { gn._ghost = 'add'; if (c.kind) gn.kind = c.kind; if (c.lld && c.lld.signature) gn.signature = c.lld.signature; }
          }
          mark(c.node, 'add', s);
          break;
        case 'modify': case 'remove':
          if (!c.node) { warn(s, c.op + ': no node id'); break; }
          if (!exists(c.node)) { warn(s, c.op + ': ' + c.node + ' is not in the graph'); ensure(c.node, c.kind || guessKind(c.node), 'missing', s); }
          mark(c.node, c.op, s);
          break;
        case 'move': case 'rename':
          if (!c.node) { warn(s, c.op + ': no node id'); break; }
          if (!exists(c.node)) { warn(s, c.op + ': ' + c.node + ' is not in the graph'); ensure(c.node, guessKind(c.node), 'missing', s); }
          var target = c.to || c.toParent;
          if (!target) { warn(s, c.op + ': no target ("to")'); mark(c.node, c.op, s); break; }
          ensure(target, c.toParent ? guessKind(target) : (kindOf(c.node) || guessKind(target)), 'target', s);
          propose({ from: c.node, to: target, relation: 'moves', confidence: 'proposed', count: 1, _proposal: 'move', _seq: s });
          mark(c.node, c.op, s); mark(target, 'target', s);
          break;
        case 'add_edge': case 'remove_edge':
          if (!c.edge || !c.edge.from || !c.edge.to) { warn(s, c.op + ': needs edge.from and edge.to'); break; }
          [c.edge.from, c.edge.to].forEach(function (x) {
            if (exists(x)) return;
            var ext = /^(ext|std):/.test(x);
            if (!ext) warn(s, c.op + ': ' + x + ' is not in the graph');
            ensure(x, guessKind(x), ext ? 'implied' : 'missing', s);
          });
          if (c.op === 'add_edge') {
            if (graph && findEdges(c.edge.from, c.edge.to, c.edge.relation).length) warn(s, 'add_edge: the edge already exists');
            propose({ from: c.edge.from, to: c.edge.to, relation: c.edge.relation || 'calls', confidence: 'proposed', count: 1, _proposal: 'add', _seq: s });
          } else {
            var hits = findEdges(c.edge.from, c.edge.to, c.edge.relation);
            if (hits.length) hits.forEach(function (i) { edgeMarks.set(i, 'remove'); });
            else { warn(s, 'remove_edge: no such edge in the graph'); propose({ from: c.edge.from, to: c.edge.to, relation: c.edge.relation || 'calls', confidence: 'proposed', count: 1, _proposal: 'remove', _seq: s }); }
          }
          break;
        default:
          warn(s, 'unknown op "' + c.op + '"');
      }
    });

    // 2. PDL: parse, resolve every CALL / NEW, propose the edges that do not exist yet.
    //    Same rules as aa-propose (lib/proposal.jq resolve_target): a graph or proposed id; ext:/std:
    //    targets by their module prefix; Type.member by id suffix; a bare name or receiver.member by
    //    the last name. One match resolves, several are ambiguous.
    function created() {
      return ghostList.filter(function (g) { return g._ghost === 'add' || g._ghost === 'target'; });
    }
    function resolveTarget(t) {
      if (exists(t)) return { status: 'ok', id: t };
      if (/^(ext|std):/.test(t)) {
        var mod = graph ? graph.externalFor(t) : null;
        return mod ? { status: 'ok', id: mod } : { status: 'unresolved' };
      }
      if (t.indexOf('::') >= 0) return { status: 'unresolved' };
      var parts = t.split('.'), cands = [];
      if (parts.length >= 2 && /^[A-Z]/.test(parts[0])) {
        var sfx = '::' + t;
        if (graph) cands = graph.byMemberPath(t).slice();
        created().forEach(function (g) { if (g.id.slice(-sfx.length) === sfx && cands.indexOf(g.id) < 0) cands.push(g.id); });
      } else {
        var name = parts[parts.length - 1];
        if (graph) cands = graph.byName(name).slice();
        created().forEach(function (g) { if (g.id.indexOf('::') >= 0 && g.name === name && cands.indexOf(g.id) < 0) cands.push(g.id); });
      }
      if (cands.length === 1) return { status: 'ok', id: cands[0] };
      if (cands.length > 1) return { status: 'ambiguous', candidates: cands };
      return { status: 'unresolved' };
    }
    P.changes.forEach(function (c) {
      if (!c.lld || !c.lld.pdl || !c.lld.pdl.length || !AA.pdl) return;
      var res = AA.pdl.parse(c.lld.pdl);
      parsed.set(c.seq, res);
      res.warnings.forEach(function (w) { warn(c.seq, 'PDL line ' + w.line + ': ' + w.msg); });
      var src = (c.op === 'add' || c.op === 'modify') ? c.node : '';   // as aa-propose: edges for add / modify
      var list = [];
      res.refs.forEach(function (r) {
        var t = resolveTarget(r.target);
        var item = { kind: r.kind, target: r.target, line: r.line, status: t.status, id: t.id || null, candidates: t.candidates || [] };
        list.push(item);
        if (t.status !== 'ok') {
          warn(c.seq, (r.kind === 'new' ? 'NEW ' : 'CALL ') + r.target + (t.status === 'ambiguous' ? ' is ambiguous (' + t.candidates.length + ' matches)' : ' is not in the graph or the proposal'));
          return;
        }
        if (!src || t.id === src) return;
        var rel = r.kind === 'new' ? 'instantiates' : 'calls';
        if (graph && graph.hasEdge(src, t.id, rel)) { item.existing = true; return; }
        propose({ from: src, to: t.id, relation: rel, confidence: 'proposed', count: 1, _proposal: r.kind === 'new' ? 'new' : 'call', _seq: c.seq });
      });
      refs.set(c.seq, list);
    });

    return { nodes: ghostList, edges: pedges, edgeMarks: edgeMarks, marks: marks, warnings: warnings, refs: refs, parsed: parsed, resolve: resolveTarget };
  }

  // ---------------------------------------------------------------------------------- reviews
  function initialDecisions(P) {
    var m = new Map();
    P.changes.forEach(function (c) {
      if (c.review === 'accepted') m.set(c.seq, { decision: 'accept', comment: '' });
      else if (c.review === 'rejected') m.set(c.seq, { decision: 'reject', comment: '' });
    });
    return m;
  }

  function reviewJson(P, review) {
    var decisions = [];
    P.changes.forEach(function (c) {
      var d = review.decisions.get(c.seq);
      if (!d || (!d.decision && !d.comment)) return;
      var o = { seq: c.seq, decision: d.decision || 'comment' };
      if (d.comment) o.comment = d.comment;
      decisions.push(o);
    });
    var out = { format: 'aastack.review/v1', proposal: P.id };
    if (review.reviewer) out.reviewer = review.reviewer;
    out.reviewed = new Date().toISOString();
    out.decisions = decisions;
    if (review.summary) out.summary = review.summary;
    return out;
  }

  function readReview(j) {
    if (!j || j.format !== 'aastack.review/v1') throw new Error('not a review (format: ' + (j && j.format || 'none') + ')');
    if (!j.proposal) throw new Error('review without "proposal"');
    var m = new Map();
    arr(j.decisions).forEach(function (d) {
      var s = num(d && d.seq);
      if (s && /^(accept|reject|comment)$/.test(d.decision)) m.set(s, { decision: d.decision, comment: str(d.comment) });
    });
    return { proposal: str(j.proposal), reviewer: str(j.reviewer), summary: str(j.summary), reviewed: str(j.reviewed), decisions: m };
  }

  function progress(P, review) {
    var p = { total: P.changes.length, done: 0, accept: 0, reject: 0, comment: 0 };
    P.changes.forEach(function (c) {
      var d = review && review.decisions.get(c.seq);
      if (!d || !d.decision) return;
      if (d.decision === 'accept' || d.decision === 'reject') p.done++;
      p[d.decision]++;
    });
    return p;
  }

  AA.proposal = { normalize: normalize, overlay: overlay, reviewJson: reviewJson, readReview: readReview, initialDecisions: initialDecisions, progress: progress };
})(typeof window !== 'undefined' ? window : globalThis);
