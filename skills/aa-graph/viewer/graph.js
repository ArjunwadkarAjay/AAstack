/* AAstack viewer — graph.js
 *
 * The graph model for aastack.graph/v1 (codeatlas.index/v1 also loads: same node and edge shape).
 * Indexes are built once: the hierarchy from `parent`, edge adjacency, search keys. The view then
 * asks questions of it: which nodes are visible under a focus, how edges between hidden descendants
 * roll up to visible ancestors, a node's neighbours, the reverse impact closure, fuzzy search.
 *
 * No DOM access: this file also runs under Node (tests/viewer/unit.js).
 */
(function (global) {
  'use strict';
  var AA = global.AA = global.AA || {};
  var EMPTY = [];

  var KIND_RANK = {
    repo: 0, package: 1, dir: 2, external: 3, std: 3, file: 4, module: 5, namespace: 5,
    class: 6, struct: 6, record: 6, object: 6, contract: 6, component: 6, interface: 7, trait: 7, protocol: 7,
    enum: 8, type: 9, function: 10, method: 11, constructor: 11, test: 11, field: 12, property: 12,
    variable: 13, constant: 14
  };
  // Relations followed backwards by the impact closure ("who is affected if this changes").
  var IMPACT_RELATIONS = ['calls', 'imports', 'extends', 'implements', 'instantiates', 'renders'];
  // Default "test code" path pattern (the viewer lets the user edit it).
  var TEST_RE = /(^|\/)(tests?|__tests__|specs?|testdata|fixtures?)(\/|$)|[._-](test|spec)s?\.[A-Za-z0-9]+$|_test\.go$|(^|\/)test_[^\/]*\.py$|Tests?\.(java|kt|cs|swift|scala)$/;

  var perf = (global.performance && global.performance.now) ? function () { return global.performance.now(); } : function () { return Date.now(); };

  function kindRank(k) { var r = KIND_RANK[k]; return r == null ? 20 : r; }
  function cmpStr(a, b) { return a < b ? -1 : a > b ? 1 : 0; }
  function shallow(o) { var c = {}; for (var k in o) if (Object.prototype.hasOwnProperty.call(o, k)) c[k] = o[k]; return c; }
  function push(map, key, val) { var a = map.get(key); if (!a) map.set(key, a = []); a.push(val); }

  /** Last segment of an id: "src/a.ts::Cart.add" -> "Cart.add" -> name part; "src/lib" -> "lib". */
  function baseName(id) {
    var s = String(id), i = s.lastIndexOf('::');
    if (i >= 0) s = s.slice(i + 2);
    var j = s.lastIndexOf('/');
    return j >= 0 ? s.slice(j + 1) : s;
  }

  /** Parent id implied by an id alone (used when a graph has no `parent` fields, and for proposals). */
  function impliedParent(id, rootId) {
    if (/^ext:/.test(id)) return '@external';
    if (/^std:/.test(id)) return '@std';
    if (id === '@external' || id === '@std') return rootId;
    var i = id.indexOf('::');
    if (i >= 0) {
      var file = id.slice(0, i), rest = id.slice(i + 2), dot = rest.lastIndexOf('.');
      return dot > 0 ? file + '::' + rest.slice(0, dot) : file;
    }
    var s = id.lastIndexOf('/');
    return s > 0 ? id.slice(0, s) : (id === rootId ? null : rootId);
  }

  function isTestPath(p, re) { return !!p && (re || TEST_RE).test(p); }

  // ------------------------------------------------------------------------------------ Graph
  function Graph(data) {
    if (!data || typeof data !== 'object' || !Array.isArray(data.nodes)) throw new Error('not a graph: no "nodes" array');
    var t0 = perf();
    this.format = data.format || '';
    this.meta = data.meta || {};

    var byId = new Map(), nodes = [], src = data.nodes, i, n, id, hasParents = false;
    for (i = 0; i < src.length; i++) {
      n = src[i];
      if (!n || n.id == null || n.synthetic) continue;
      id = String(n.id);
      if (byId.has(id)) continue;                       // first definition wins
      if (n.id !== id || n.kind == null || n.name == null) {
        n = shallow(n); n.id = id;
        if (n.kind == null) n.kind = 'node';
        if (n.name == null) n.name = baseName(id);
      }
      if (n.parent != null) hasParents = true;
      byId.set(id, n); nodes.push(n);
    }

    // Hierarchy. Graphs without `parent` fields get one derived from the id scheme.
    var parentOf = new Map(), children = new Map(), roots = [];
    var implied = !hasParents && nodes.length > 1;
    var rootGuess = byId.has('.') ? '.' : null;
    for (i = 0; i < nodes.length; i++) {
      n = nodes[i];
      var p = implied ? impliedParent(n.id, rootGuess) : (n.parent == null ? null : String(n.parent));
      if (p !== null && p !== n.id && byId.has(p)) { parentOf.set(n.id, p); push(children, p, n.id); }
      else roots.push(n.id);
    }
    // Parent cycles leave nodes unreachable from any root: cut them loose.
    var reached = new Set();
    var bfs = function (start) {
      var q = [start], h = 0;
      while (h < q.length) {
        var x = q[h++];
        if (reached.has(x)) continue;
        reached.add(x);
        var ch = children.get(x);
        if (ch) for (var k = 0; k < ch.length; k++) q.push(ch[k]);
      }
    };
    for (i = 0; i < roots.length; i++) bfs(roots[i]);
    if (reached.size < nodes.length) {
      for (i = 0; i < nodes.length; i++) {
        id = nodes[i].id;
        if (reached.has(id)) continue;
        var pp = parentOf.get(id);
        if (pp != null) { var arr = children.get(pp); arr.splice(arr.indexOf(id), 1); parentOf.delete(id); }
        roots.push(id); bfs(id);
      }
    }
    var rootId;
    if (roots.length === 1) rootId = roots[0];
    else {
      rootId = '\u2302';                                // "⌂": synthetic root over several roots
      var rn = { id: rootId, kind: 'repo', name: this.meta.name || 'graph', parent: null, synthetic: true };
      byId.set(rootId, rn); nodes.push(rn);
      children.set(rootId, roots.slice());
      for (i = 0; i < roots.length; i++) parentOf.set(roots[i], rootId);
    }

    // Search keys (lower case) and sibling order: kind, then name.
    var index = new Map(), nameLower = new Array(nodes.length), idLower = new Array(nodes.length);
    for (i = 0; i < nodes.length; i++) {
      n = nodes[i]; index.set(n.id, i);
      nameLower[i] = String(n.name).toLowerCase(); idLower[i] = n.id.toLowerCase();
    }
    var sortKids = function (a, b) {
      var na = byId.get(a), nb = byId.get(b);
      return kindRank(na.kind) - kindRank(nb.kind) || cmpStr(nameLower[index.get(a)], nameLower[index.get(b)]) || cmpStr(a, b);
    };
    children.forEach(function (list) { list.sort(sortKids); });

    // Depth and subtree size (top-down order, then bottom-up sums).
    var order = [rootId], depth = new Map(), size = new Map();
    depth.set(rootId, 0);
    for (var h = 0; h < order.length; h++) {
      var ch = children.get(order[h]);
      if (!ch) continue;
      for (var k = 0; k < ch.length; k++) { depth.set(ch[k], depth.get(order[h]) + 1); order.push(ch[k]); }
    }
    for (i = order.length - 1; i >= 0; i--) {
      var sz = 1, cc = children.get(order[i]);
      if (cc) for (k = 0; k < cc.length; k++) sz += size.get(cc[k]) || 1;
      size.set(order[i], sz);
    }

    // Edges and adjacency. Edges whose endpoints are not nodes are dropped (and counted).
    var edges = [], out = new Map(), inc = new Map(), dropped = 0, es = Array.isArray(data.edges) ? data.edges : EMPTY;
    var stats = { kinds: {}, languages: {}, relations: {}, confidences: {} };
    for (i = 0; i < es.length; i++) {
      var e = es[i];
      if (!e || e.from == null || e.to == null) { dropped++; continue; }
      var f = String(e.from), t = String(e.to);
      if (!byId.has(f) || !byId.has(t)) { dropped++; continue; }
      if (e.from !== f || e.to !== t) { e = shallow(e); e.from = f; e.to = t; }
      var ei = edges.length;
      edges.push(e); push(out, f, ei); push(inc, t, ei);
      if (!e._proposal) {
        var r = e.relation || 'related', c = e.confidence || 'unknown';
        stats.relations[r] = (stats.relations[r] || 0) + 1;
        stats.confidences[c] = (stats.confidences[c] || 0) + 1;
      }
    }
    for (i = 0; i < nodes.length; i++) {
      n = nodes[i];
      if (n.synthetic || n._ghost) continue;
      stats.kinds[n.kind] = (stats.kinds[n.kind] || 0) + 1;
      if (n.language) stats.languages[n.language] = (stats.languages[n.language] || 0) + 1;
    }

    this.byId = byId; this.nodes = nodes; this.index = index;
    this.parentOf = parentOf; this.children = children; this.rootId = rootId;
    this.depth = depth; this.size = size;
    this.edges = edges; this.out = out; this.inc = inc; this.droppedEdges = dropped;
    this.nameLower = nameLower; this.idLower = idLower;
    this.stats = stats; this.impliedParents = implied;
    this.buildMs = perf() - t0;
  }

  Graph.prototype.get = function (id) { return this.byId.get(id); };
  Graph.prototype.has = function (id) { return this.byId.has(id); };
  Graph.prototype.parent = function (id) { var p = this.parentOf.get(id); return p == null ? null : p; };
  Graph.prototype.kids = function (id) { return this.children.get(id) || EMPTY; };
  Graph.prototype.isContainer = function (id) { return this.kids(id).length > 0; };
  Graph.prototype.outEdges = function (id) { return this.out.get(id) || EMPTY; };
  Graph.prototype.inEdges = function (id) { return this.inc.get(id) || EMPTY; };

  /** Ids from the root down to `id` (inclusive). */
  Graph.prototype.ancestors = function (id) {
    var list = [], cur = id, guard = 0;
    while (cur != null && guard++ < 100000) { list.push(cur); cur = this.parentOf.get(cur); }
    return list.reverse();
  };

  /** `id` and everything below it, depth-first, in sibling order. */
  Graph.prototype.descendants = function (id) {
    var list = [], stack = [id];
    while (stack.length) {
      var x = stack.pop(); list.push(x);
      var ch = this.children.get(x);
      if (ch) for (var i = ch.length - 1; i >= 0; i--) stack.push(ch[i]);
    }
    return list;
  };

  Graph.prototype.isAncestorOf = function (a, b) {
    var cur = this.parentOf.get(b);
    while (cur != null) { if (cur === a) return true; cur = this.parentOf.get(cur); }
    return false;
  };

  /** True when the node and all its ancestors pass `accept` (filters hide whole subtrees). */
  Graph.prototype.acceptedChain = function (id, accept) {
    if (!accept) return this.has(id);
    var cur = id;
    while (cur != null) { if (!accept(cur)) return false; cur = this.parentOf.get(cur); }
    return true;
  };

  /**
   * The nodes drawn under a focus: its children, where an expanded child is replaced by its own
   * (recursively expanded) children. Nodes rejected by `accept` are left out with their subtrees.
   * A leaf focus shows itself.
   */
  Graph.prototype.visibleUnder = function (focus, expanded, accept) {
    var self = this, list = [];
    (function walk(id) {
      var ch = self.children.get(id);
      if (!ch) return;
      for (var i = 0; i < ch.length; i++) {
        var c = ch[i];
        if (accept && !accept(c)) continue;
        if (expanded && expanded.has(c) && self.isContainer(c)) walk(c);
        else list.push(c);
      }
    })(focus);
    if (!list.length && this.has(focus)) list.push(focus);
    return list;
  };

  /**
   * Roll edges up to the visible nodes.
   *   visible: ids drawn
   *   opts.acceptNode(id), opts.acceptEdge(edge): filters
   *   opts.focus: in the tree view, endpoints outside the focused subtree are represented by a
   *     "boundary" node: the branch they hang from next to the focus path (an external package
   *     stands for itself). opts.boundary === false drops those edges instead.
   * Returns { edges: [{key, from, to, n, w, rel, conf, proposal, items}], boundary: [ids by weight],
   *           map: function (id) -> drawn id | null }.
   */
  Graph.prototype.rollup = function (visible, opts) {
    opts = opts || {};
    var self = this, vis = new Set(visible), memo = new Map();
    var accept = opts.acceptNode, acceptEdge = opts.acceptEdge, maxItems = opts.maxItems || 200;
    var useBoundary = opts.focus != null && opts.boundary !== false;
    var focusPath = useBoundary ? new Set(this.ancestors(opts.focus)) : null;

    function up(id) {
      var hit = memo.get(id);
      if (hit !== undefined) return hit;
      var path = [], cur = id, res = null, keep = -1;
      while (cur != null) {
        hit = memo.get(cur);
        if (hit !== undefined) { res = hit; keep = path.length - 1; break; }
        if (accept && !accept(cur)) { path.push(cur); res = null; keep = path.length - 1; break; }
        if (vis.has(cur)) { res = cur; keep = path.length - 1; break; }
        if (useBoundary && focusPath.has(cur)) {
          // `cur` is on the focus path: the endpoint lies outside the focused subtree.
          if (!path.length) { res = null; keep = -1; break; }   // the endpoint is an ancestor of the focus
          var top = path.length - 1, rep = top, topNode = self.byId.get(path[top]);
          // An external package stands for itself rather than for the "@external" container.
          if (topNode && (topNode.kind === 'external' || topNode.kind === 'std') && top > 0) rep = top - 1;
          res = path[rep]; keep = rep;
          break;
        }
        path.push(cur); cur = self.parentOf.get(cur);
      }
      if (cur == null) keep = path.length - 1;               // walked off the root: nothing stands for it
      for (var i = 0; i <= keep && i < path.length; i++) memo.set(path[i], res);
      return res;
    }

    var agg = new Map(), list = [], boundary = new Map();
    for (var i = 0; i < this.edges.length; i++) {
      var e = this.edges[i];
      if (acceptEdge && !acceptEdge(e)) continue;
      var a = up(e.from);
      if (a == null) continue;
      var b = up(e.to);
      if (b == null || a === b) continue;
      var va = vis.has(a), vb = vis.has(b);
      if (!va && !vb) continue;                                // between two outside nodes
      var pk = e._proposal || '';
      var key = a + '\u0001' + b + '\u0001' + pk;
      var g = agg.get(key);
      if (!g) { g = { key: key, from: a, to: b, n: 0, w: 0, rel: {}, conf: {}, proposal: pk || null, items: [] }; agg.set(key, g); list.push(g); }
      g.n++; g.w += e.count > 0 ? e.count : 1;
      var r = e.relation || 'related', c = e.confidence || 'unknown';
      g.rel[r] = (g.rel[r] || 0) + 1; g.conf[c] = (g.conf[c] || 0) + 1;
      if (g.items.length < maxItems) g.items.push(i);
      if (!va) boundary.set(a, (boundary.get(a) || 0) + 1);
      if (!vb) boundary.set(b, (boundary.get(b) || 0) + 1);
    }
    var bl = Array.from(boundary.keys()).sort(function (x, y) { return boundary.get(y) - boundary.get(x) || cmpStr(x, y); });
    return { edges: list, boundary: bl, map: up };
  };

  /** The node plus everything directly connected to it or to its descendants (outside its subtree). */
  Graph.prototype.ego = function (id, opts) {
    opts = opts || {};
    var self = this, accept = opts.acceptNode, acceptEdge = opts.acceptEdge, cap = opts.cap || 250;
    var inside = new Set(this.descendants(id)), weight = new Map();
    function add(o) {
      if (inside.has(o)) return;
      if (accept && !self.acceptedChain(o, accept)) return;
      weight.set(o, (weight.get(o) || 0) + 1);
    }
    inside.forEach(function (x) {
      var i, e, list = self.out.get(x);
      if (list) for (i = 0; i < list.length; i++) { e = self.edges[list[i]]; if (!acceptEdge || acceptEdge(e)) add(e.to); }
      list = self.inc.get(x);
      if (list) for (i = 0; i < list.length; i++) { e = self.edges[list[i]]; if (!acceptEdge || acceptEdge(e)) add(e.from); }
    });
    var nb = Array.from(weight.keys()), drop = new Set();
    // A neighbour that is an ancestor of another neighbour would swallow it in the roll-up: keep the deeper one.
    nb.forEach(function (o) {
      var cur = self.parentOf.get(o);
      while (cur != null) { if (weight.has(cur)) drop.add(cur); cur = self.parentOf.get(cur); }
    });
    nb = nb.filter(function (o) { return !drop.has(o); });
    nb.sort(function (a, b) { return weight.get(b) - weight.get(a) || cmpStr(a, b); });
    return [id].concat(nb.slice(0, cap));
  };

  /**
   * Reverse transitive closure ("who is affected if this changes"): BFS backwards over the impact
   * relations from the node and its descendants. Returns Map id -> distance (0 for the start set).
   */
  Graph.prototype.impact = function (id, relations) {
    var rel = {}, list = relations || IMPACT_RELATIONS;
    for (var r = 0; r < list.length; r++) rel[list[r]] = true;
    var dist = new Map(), q = [];
    var start = this.descendants(id);
    for (var i = 0; i < start.length; i++) { dist.set(start[i], 0); q.push(start[i]); }
    for (var h = 0; h < q.length; h++) {
      var x = q[h], d = dist.get(x), ins = this.inc.get(x);
      if (!ins) continue;
      for (var k = 0; k < ins.length; k++) {
        var e = this.edges[ins[k]];
        if (!rel[e.relation] || e._proposal === 'remove') continue;
        if (!dist.has(e.from)) { dist.set(e.from, d + 1); q.push(e.from); }
      }
    }
    return dist;
  };

  // ------------------------------------------------------------------------------------ search
  function fuzzy(s, q) {
    // q as a subsequence of s; fewer gaps and a shorter s score higher (1..100)
    var j = 0, gaps = 0, last = -1;
    for (var i = 0; i < s.length && j < q.length; i++) {
      if (s.charCodeAt(i) === q.charCodeAt(j)) { if (last >= 0 && i > last + 1) gaps++; last = i; j++; }
    }
    if (j < q.length) return 0;
    return Math.max(1, 100 - gaps * 12 - (s.length - q.length) / 3);
  }
  function score(name, id, q) {
    if (name === q) return 1000;
    if (name.lastIndexOf(q, 0) === 0) return 800 - Math.min(name.length - q.length, 100);
    var i = name.indexOf(q);
    if (i >= 0) return 600 - Math.min(i, 100);
    i = id.indexOf(q);
    if (i >= 0) return 400 - Math.min(i / 4, 100);
    var f = fuzzy(name, q);
    if (f > 0) return 200 + f;
    f = fuzzy(id, q);
    return f > 0 ? 50 + f / 2 : 0;
  }
  var SYMBOL_BONUS = { class: 12, interface: 10, function: 10, method: 8, type: 8, enum: 8, struct: 10, trait: 8, file: 6, constant: 4 };

  /** Fuzzy search over names and ids: [{id, score}] best first. */
  Graph.prototype.search = function (query, limit) {
    var q = String(query == null ? '' : query).trim().toLowerCase();
    if (!q) return [];
    var res = [], nodes = this.nodes;
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].synthetic) continue;
      var s = score(this.nameLower[i], this.idLower[i], q);
      if (s > 0) res.push({ id: nodes[i].id, score: s + (SYMBOL_BONUS[nodes[i].kind] || 0) });
    }
    res.sort(function (a, b) { return b.score - a.score || a.id.length - b.id.length || cmpStr(a.id, b.id); });
    return res.slice(0, limit || 20);
  };

  function symbolIndex(g) {
    if (!g._names) {
      var names = new Map(), paths = new Map(), ext = [];
      for (var i = 0; i < g.nodes.length; i++) {
        var n = g.nodes[i], k = n.id.indexOf('::');
        if (/^(ext|std):/.test(n.id)) ext.push(n.id);
        if (k < 0) continue;
        push(names, String(n.name), n.id);
        push(paths, n.id.slice(k + 2), n.id);
      }
      ext.sort(function (a, b) { return b.length - a.length; });
      g._names = names; g._paths = paths; g._ext = ext;
    }
  }
  /** Symbols named `name` ("roundCents", "subtotal"). */
  Graph.prototype.byName = function (name) { symbolIndex(this); return this._names.get(name) || EMPTY; };
  /** Symbols whose id ends in "::" + path ("Cart.subtotal"). */
  Graph.prototype.byMemberPath = function (path) { symbolIndex(this); return this._paths.get(path) || EMPTY; };
  /** The external / std module a target such as "ext:npm/zod.object" belongs to (longest prefix). */
  Graph.prototype.externalFor = function (t) {
    symbolIndex(this);
    for (var i = 0; i < this._ext.length; i++) if (t.lastIndexOf(this._ext[i] + '.', 0) === 0) return this._ext[i];
    return null;
  };

  /** True when an edge from -> to with that relation exists. */
  Graph.prototype.hasEdge = function (from, to, relation) {
    var list = this.out.get(from);
    if (!list) return false;
    for (var i = 0; i < list.length; i++) {
      var e = this.edges[list[i]];
      if (e.to === to && (!relation || e.relation === relation) && !e._proposal) return true;
    }
    return false;
  };

  /**
   * A new graph: this one plus proposed nodes and edges. `edgeMarks` (Map edge index -> mark) tags
   * existing edges, e.g. 'remove' for an edge a proposal deletes.
   */
  Graph.prototype.withOverlay = function (extraNodes, extraEdges, edgeMarks) {
    var edges = this.edges;
    if (edgeMarks && edgeMarks.size) {
      edges = edges.map(function (e, i) { var m = edgeMarks.get(i); if (!m) return e; var c = shallow(e); c._proposal = m; return c; });
    }
    var self = this, nodes = this.nodes.filter(function (n) { return !n.synthetic; });
    // A graph whose hierarchy was derived from ids: write it down, or the ghosts' explicit parents
    // would switch the new graph to `parent` fields and orphan every other node.
    if (this.impliedParents) nodes = nodes.map(function (n) { var c = shallow(n); c.parent = self.parentOf.get(n.id) || null; return c; });
    var g = new Graph({ format: this.format, meta: this.meta, nodes: nodes.concat(extraNodes || EMPTY), edges: edges.concat(extraEdges || EMPTY) });
    g.base = this;
    return g;
  };

  AA.Graph = Graph;
  AA.graphUtil = {
    kindRank: kindRank, baseName: baseName, impliedParent: impliedParent, isTestPath: isTestPath,
    TEST_RE: TEST_RE, IMPACT_RELATIONS: IMPACT_RELATIONS, score: score, cmpStr: cmpStr
  };
})(typeof window !== 'undefined' ? window : globalThis);
