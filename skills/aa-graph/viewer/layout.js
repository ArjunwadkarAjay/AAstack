/* AAstack viewer — layout.js
 *
 * Two layouts over [{id, w, h}] nodes and [{from, to, weight}] edges, both deterministic:
 *  - layered: cycle breaking (DFS back edges reversed), longest-path layering pulled towards
 *    successors, barycentric crossing reduction, x placement by isotonic regression (keeps the
 *    order, puts each node as close as possible to the mean of its neighbours), wide layers wrap,
 *    unconnected nodes go to a grid underneath;
 *  - force: Fruchterman–Reingold from a seeded start, gravity, then overlap removal.
 * Result: { pos: Map id -> {x, y} (centres), reversed: Set "from\u0001to", bounds }.
 * No DOM access.
 */
(function (global) {
  'use strict';
  var AA = global.AA = global.AA || {};

  function mulberry32(seed) {
    var a = seed >>> 0;
    return function () {
      a = (a + 0x6D2B79F5) >>> 0;
      var t = a;
      t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  function bounds(nodes, xs, ys) {
    if (!nodes.length) return { minX: 0, minY: 0, maxX: 0, maxY: 0 };
    var b = { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity };
    for (var i = 0; i < nodes.length; i++) {
      var w2 = nodes[i].w / 2, h2 = nodes[i].h / 2;
      if (xs[i] - w2 < b.minX) b.minX = xs[i] - w2;
      if (xs[i] + w2 > b.maxX) b.maxX = xs[i] + w2;
      if (ys[i] - h2 < b.minY) b.minY = ys[i] - h2;
      if (ys[i] + h2 > b.maxY) b.maxY = ys[i] + h2;
    }
    return b;
  }

  function result(nodes, xs, ys, reversed, extra) {
    var pos = new Map();
    for (var i = 0; i < nodes.length; i++) pos.set(nodes[i].id, { x: xs[i], y: ys[i] });
    var r = { pos: pos, reversed: reversed || new Set(), bounds: bounds(nodes, xs, ys) };
    if (extra) for (var k in extra) r[k] = extra[k];
    return r;
  }

  /** Positions for a row: keeps the order and minimum gaps, least squares to `desired` (PAVA). */
  function placeRow(ws, desired, gap) {
    var n = ws.length, i;
    if (!n) return [];
    var c = new Array(n);
    c[0] = 0;
    for (i = 1; i < n; i++) c[i] = c[i - 1] + (ws[i - 1] + ws[i]) / 2 + gap;
    var bv = [], bw = [], bn = [];
    for (i = 0; i < n; i++) {
      bv.push(desired[i] - c[i]); bw.push(1); bn.push(1);
      while (bv.length > 1 && bv[bv.length - 2] > bv[bv.length - 1]) {
        var v2 = bv.pop(), w2 = bw.pop(), n2 = bn.pop(), v1 = bv.pop(), w1 = bw.pop(), n1 = bn.pop();
        bv.push((v1 * w1 + v2 * w2) / (w1 + w2)); bw.push(w1 + w2); bn.push(n1 + n2);
      }
    }
    var out = new Array(n), k = 0;
    for (var b = 0; b < bv.length; b++) for (var m = 0; m < bn[b]; m++) { out[k] = bv[b] + c[k]; k++; }
    return out;
  }

  // ------------------------------------------------------------------------------------ layered
  function layered(nodes, edges, opts) {
    opts = opts || {};
    var gapX = opts.gapX || 26, gapY = opts.gapY || 84, rowGap = opts.rowGap || 30, maxRow = opts.maxRowWidth || 2400;
    var n = nodes.length, idx = new Map(), i, j, v, w;
    for (i = 0; i < n; i++) idx.set(nodes[i].id, i);
    var succ = [], pred = [];
    for (i = 0; i < n; i++) { succ.push([]); pred.push([]); }
    var seen = new Set();
    for (i = 0; i < edges.length; i++) {
      var a = idx.get(edges[i].from), b = idx.get(edges[i].to);
      if (a == null || b == null || a === b) continue;
      var key = a + ',' + b;
      if (seen.has(key)) continue;
      seen.add(key); succ[a].push(b); pred[b].push(a);
    }

    // 1. Break cycles: DFS from likely sources, reverse the back edges.
    var state = new Uint8Array(n), dag = [], dagPred = [], reversed = new Set(), visit = [], rank = new Int32Array(n);
    for (i = 0; i < n; i++) { dag.push([]); dagPred.push([]); }
    var starts = [];
    for (i = 0; i < n; i++) starts.push(i);
    starts.sort(function (x, y) { return (pred[x].length - succ[x].length) - (pred[y].length - succ[y].length) || x - y; });
    for (var si = 0; si < starts.length; si++) {
      var s0 = starts[si];
      if (state[s0]) continue;
      var stack = [s0], iter = [0];
      state[s0] = 1; rank[s0] = visit.length; visit.push(s0);
      while (stack.length) {
        v = stack[stack.length - 1];
        var p = iter[iter.length - 1];
        if (p < succ[v].length) {
          iter[iter.length - 1] = p + 1;
          w = succ[v][p];
          if (state[w] === 1) { reversed.add(nodes[v].id + '\u0001' + nodes[w].id); dag[w].push(v); dagPred[v].push(w); }
          else {
            dag[v].push(w); dagPred[w].push(v);
            if (state[w] === 0) { state[w] = 1; rank[w] = visit.length; visit.push(w); stack.push(w); iter.push(0); }
          }
        } else { state[v] = 2; stack.pop(); iter.pop(); }
      }
    }

    // 2. Longest-path layering, then pull each node down next to its nearest successor.
    var indeg = new Int32Array(n), layer = new Int32Array(n), topo = [], q = [];
    for (i = 0; i < n; i++) { indeg[i] = dagPred[i].length; if (!indeg[i]) q.push(i); }
    q.sort(function (x, y) { return rank[x] - rank[y]; });
    for (var hq = 0; hq < q.length; hq++) {
      v = q[hq]; topo.push(v);
      for (j = 0; j < dag[v].length; j++) {
        w = dag[v][j];
        if (layer[w] < layer[v] + 1) layer[w] = layer[v] + 1;
        if (--indeg[w] === 0) q.push(w);
      }
    }
    for (i = topo.length - 1; i >= 0; i--) {
      v = topo[i];
      if (!dag[v].length) continue;
      var m = Infinity;
      for (j = 0; j < dag[v].length; j++) if (layer[dag[v][j]] < m) m = layer[dag[v][j]];
      if (m - 1 > layer[v]) layer[v] = m - 1;
    }

    // 3. Layers in DFS order; unconnected nodes aside.
    var iso = [], maxL = -1;
    for (i = 0; i < n; i++) {
      if (!succ[i].length && !pred[i].length) iso.push(i);
      else if (layer[i] > maxL) maxL = layer[i];
    }
    var layers = [];
    for (i = 0; i <= maxL; i++) layers.push([]);
    for (i = 0; i < visit.length; i++) { v = visit[i]; if (succ[v].length || pred[v].length) layers[layer[v]].push(v); }
    iso.sort(function (x, y) { return x - y; });

    // 4. Crossing reduction: alternate barycentre sweeps.
    var posIn = new Float64Array(n);
    var setPos = function (L) { for (var t = 0; t < L.length; t++) posIn[L[t]] = L.length > 1 ? t / (L.length - 1) : 0.5; };
    layers.forEach(setPos);
    var sweep = function (down) {
      for (var l = down ? 1 : layers.length - 2; down ? l < layers.length : l >= 0; l += down ? 1 : -1) {
        var L = layers[l], bc = new Map();
        for (var t = 0; t < L.length; t++) {
          var x = L[t], nb = down ? dagPred[x] : dag[x], s = 0;
          for (var u = 0; u < nb.length; u++) s += posIn[nb[u]];
          bc.set(x, nb.length ? s / nb.length : posIn[x]);
        }
        L.sort(function (x1, x2) { return bc.get(x1) - bc.get(x2) || posIn[x1] - posIn[x2]; });
        setPos(L);
      }
    };
    for (var it = 0; it < 8; it++) sweep(it % 2 === 0);

    // 5. Rows (wide layers wrap) and coordinates.
    var rows = [];
    layers.forEach(function (L, l) {
      var cur = [], width = 0;
      L.forEach(function (x) {
        var wx = nodes[x].w;
        if (cur.length && width + gapX + wx > maxRow) { rows.push({ items: cur, layer: l }); cur = []; width = 0; }
        width += (cur.length ? gapX : 0) + wx; cur.push(x);
      });
      if (cur.length) rows.push({ items: cur, layer: l });
    });
    var xs = new Float64Array(n), ys = new Float64Array(n), bottom = 0, prevLayer = -1;
    rows.forEach(function (row, r) {
      var hmax = 0, total = 0;
      row.items.forEach(function (x) { hmax = Math.max(hmax, nodes[x].h); total += nodes[x].w; });
      total += gapX * (row.items.length - 1);
      var top = r === 0 ? 0 : bottom + (row.layer === prevLayer ? rowGap : gapY);
      var cx = -total / 2;
      row.items.forEach(function (x) { xs[x] = cx + nodes[x].w / 2; ys[x] = top + hmax / 2; cx += nodes[x].w + gapX; });
      bottom = top + hmax; prevLayer = row.layer;
    });
    // x refinement: move towards neighbours, keeping order and gaps.
    for (it = 0; it < 6; it++) {
      var down = it % 2 === 0, seq = down ? rows : rows.slice().reverse();
      seq.forEach(function (row) {
        var ws = [], des = [];
        row.items.forEach(function (x) {
          var nb = down ? dagPred[x] : dag[x];
          if (!nb.length) nb = down ? dag[x] : dagPred[x];
          var s = 0;
          for (var u = 0; u < nb.length; u++) s += xs[nb[u]];
          ws.push(nodes[x].w); des.push(nb.length ? s / nb.length : xs[x]);
        });
        var placed = placeRow(ws, des, gapX);
        row.items.forEach(function (x, t) { xs[x] = placed[t]; });
      });
    }

    // 6. Unconnected nodes: a grid under the drawing.
    if (iso.length) {
      var minX = Infinity, maxX = -Infinity;
      for (i = 0; i < n; i++) if (succ[i].length || pred[i].length) { minX = Math.min(minX, xs[i] - nodes[i].w / 2); maxX = Math.max(maxX, xs[i] + nodes[i].w / 2); }
      var avg = 0;
      iso.forEach(function (x) { avg += nodes[x].w + gapX; });
      var target = Math.max(isFinite(maxX) ? maxX - minX : 0, Math.sqrt(iso.length) * (avg / iso.length) * 1.3, 600);
      var x0 = isFinite(minX) ? (minX + maxX) / 2 - target / 2 : -target / 2, gx = x0, rowH = 0;
      var gy = rows.length ? bottom + gapY : 0;
      iso.forEach(function (x) {
        var wx = nodes[x].w;
        if (gx > x0 && gx + wx > x0 + target) { gx = x0; gy += rowH + rowGap; rowH = 0; }
        xs[x] = gx + wx / 2; ys[x] = gy + nodes[x].h / 2;
        gx += wx + gapX; rowH = Math.max(rowH, nodes[x].h);
      });
    }
    return result(nodes, xs, ys, reversed, { layers: maxL + 1, isolated: iso.length });
  }

  // ------------------------------------------------------------------------------------ force
  function force(nodes, edges, opts) {
    opts = opts || {};
    var n = nodes.length, rnd = mulberry32(opts.seed || 7), i, j;
    var xs = new Float64Array(n), ys = new Float64Array(n);
    if (!n) return result(nodes, xs, ys);
    var idx = new Map();
    for (i = 0; i < n; i++) idx.set(nodes[i].id, i);
    var es = [];
    edges.forEach(function (e) {
      var a = idx.get(e.from), b = idx.get(e.to);
      if (a != null && b != null && a !== b) es.push([a, b, 1 + Math.log(1 + (e.weight || 1)) * 0.5]);
    });
    var avgW = 0;
    nodes.forEach(function (nd) { avgW += nd.w; });
    avgW /= n;
    var k = Math.max(120, avgW * 0.95), k2 = k * k, R = k * Math.sqrt(n) * 0.75 + 1;
    for (i = 0; i < n; i++) { var ang = rnd() * Math.PI * 2, rad = R * Math.sqrt(rnd()); xs[i] = Math.cos(ang) * rad; ys[i] = Math.sin(ang) * rad * 0.7; }
    var dx = new Float64Array(n), dy = new Float64Array(n);
    var iters = n <= 60 ? 420 : n <= 200 ? 320 : n <= 500 ? 220 : 140;
    var t = R / 2, cool = (t - 1) / iters, grid = n > 500, cell = 3 * k;

    function repulse(a, b) {
      var ddx = xs[a] - xs[b], ddy = ys[a] - ys[b], d2 = ddx * ddx + ddy * ddy;
      if (d2 < 0.01) { ddx = rnd() - 0.5; ddy = rnd() - 0.5; d2 = 0.5; }
      var f = k2 / d2;
      dx[a] += ddx * f; dy[a] += ddy * f; dx[b] -= ddx * f; dy[b] -= ddy * f;
    }
    for (var it = 0; it < iters; it++) {
      dx.fill(0); dy.fill(0);
      if (!grid) {
        for (i = 0; i < n; i++) for (j = i + 1; j < n; j++) repulse(i, j);
      } else {
        // Large graphs: repulsion only between nodes in neighbouring grid cells.
        var cells = new Map();
        for (i = 0; i < n; i++) {
          var key = Math.floor(xs[i] / cell) + ',' + Math.floor(ys[i] / cell);
          var c = cells.get(key); if (!c) cells.set(key, c = []); c.push(i);
        }
        cells.forEach(function (list, key) {
          var parts = key.split(','), cx = +parts[0], cy = +parts[1];
          for (var ox = -1; ox <= 1; ox++) for (var oy = -1; oy <= 1; oy++) {
            var other = cells.get((cx + ox) + ',' + (cy + oy));
            if (!other) continue;
            for (var p = 0; p < list.length; p++) for (var q2 = 0; q2 < other.length; q2++) if (list[p] < other[q2]) repulse(list[p], other[q2]);
          }
        });
      }
      for (var e = 0; e < es.length; e++) {
        var a = es[e][0], b = es[e][1];
        var ddx = xs[a] - xs[b], ddy = ys[a] - ys[b], d = Math.sqrt(ddx * ddx + ddy * ddy) + 0.01, fa = d / k * es[e][2];
        dx[a] -= ddx * fa; dy[a] -= ddy * fa; dx[b] += ddx * fa; dy[b] += ddy * fa;
      }
      for (i = 0; i < n; i++) {
        dx[i] -= xs[i] * 0.035; dy[i] -= ys[i] * 0.05;        // gravity (flatter than tall)
        var len = Math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
        if (len > 0) { var lim = Math.min(len, t) / len; xs[i] += dx[i] * lim; ys[i] += dy[i] * lim; }
      }
      t = Math.max(1, t - cool);
    }
    // Overlap removal: push apart along the axis of least overlap.
    for (var pass = 0; pass < 60; pass++) {
      var moved = false;
      for (i = 0; i < n; i++) for (j = i + 1; j < n; j++) {
        var ox2 = (nodes[i].w + nodes[j].w) / 2 + 16 - Math.abs(xs[i] - xs[j]);
        if (ox2 <= 0) continue;
        var oy2 = (nodes[i].h + nodes[j].h) / 2 + 14 - Math.abs(ys[i] - ys[j]);
        if (oy2 <= 0) continue;
        moved = true;
        if (ox2 < oy2) { var sx = (xs[i] < xs[j] ? -1 : 1) * ox2 / 2; xs[i] += sx; xs[j] -= sx; }
        else { var sy = (ys[i] < ys[j] ? -1 : 1) * oy2 / 2; ys[i] += sy; ys[j] -= sy; }
      }
      if (!moved) break;
    }
    return result(nodes, xs, ys);
  }

  AA.layout = { layered: layered, force: force, placeRow: placeRow, mulberry32: mulberry32 };
})(typeof window !== 'undefined' ? window : globalThis);
