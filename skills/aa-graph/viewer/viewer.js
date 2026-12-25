/* AAstack viewer — viewer.js
 *
 * The page. Loading: files (several at once, told apart by their "format"), drag and drop, a
 * repository folder (File System Access API: read-only until "Save review to folder"), and
 * ?graph=&proposals=&reviews= URLs when served over http. Graph view: drill-down through `parent`,
 * edges rolled up to what is drawn, layered and force layouts, pan and zoom, search, filters,
 * details, impact heat, neighbourhood. Proposal view: intent, plan, changes, the overlay on the
 * graph, the LLD with a Nassi–Shneiderman diagram, and the review (accept / reject / comment,
 * saved as aastack.review/v1).
 */
(function () {
  'use strict';
  const AA = window.AA;
  if (!AA || !AA.Graph || !AA.layout || !AA.pdl || !AA.proposal) {
    document.body.insertAdjacentHTML('afterbegin', '<p role="alert" style="padding:1em">The viewer could not start: one of its scripts did not load.</p>');
    return;
  }
  const U = AA.graphUtil;

  // ============================================================================ utilities
  const $ = (sel, root) => (root || document).querySelector(sel);
  const SVGNS = 'http://www.w3.org/2000/svg';
  const now = () => (window.performance && performance.now ? performance.now() : Date.now());
  const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
  const plural = (n, one, many) => n + ' ' + (n === 1 ? one : (many || one + 's'));
  const fmtMs = ms => ms < 1000 ? Math.round(ms) + ' ms' : (ms / 1000).toFixed(2) + ' s';
  const r1 = x => Math.round(x * 10) / 10;

  function h(tag, attrs) {
    const el = document.createElement(tag);
    if (attrs) for (const k in attrs) {
      const v = attrs[k];
      if (v == null || v === false) continue;
      if (k === 'class') el.className = v;
      else if (k === 'text') el.textContent = v;
      else if (k.slice(0, 2) === 'on' && typeof v === 'function') el.addEventListener(k.slice(2), v);
      else if (k === 'dataset') { for (const d in v) el.dataset[d] = v[d]; }
      else el.setAttribute(k, v === true ? '' : String(v));
    }
    for (let i = 2; i < arguments.length; i++) append(el, arguments[i]);
    return el;
  }
  function append(el, c) {
    if (c == null || c === false) return;
    if (Array.isArray(c)) { c.forEach(x => append(el, x)); return; }
    el.appendChild(typeof c === 'object' ? c : document.createTextNode(String(c)));
  }
  function s(tag, attrs, parent) {
    const el = document.createElementNS(SVGNS, tag);
    if (attrs) for (const k in attrs) { const v = attrs[k]; if (v != null && v !== false) el.setAttribute(k, String(v)); }
    if (parent) parent.appendChild(el);
    return el;
  }
  function clear(el) { while (el.firstChild) el.removeChild(el.firstChild); return el; }

  const ICONS = {
    check: 'M5 12.5 10 17l9-10', x: 'M6 6l12 12M18 6 6 18', prev: 'M15 5l-7 7 7 7', next: 'M9 5l7 7-7 7',
    download: 'M12 4v11m-5-5 5 5 5-5M5 20h14', folder: 'M3 6h6l2 2h10v11H3z', alert: 'M12 3 2 20h20zM12 9v5M12 17v.5',
    target: 'M12 4a8 8 0 1 0 .01 0zM12 8a4 4 0 1 0 .01 0z', open: 'M4 12h12m-5-5 5 5-5 5M20 4v16',
    expand: 'M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5', up: 'M12 19V6m-6 6 6-6 6 6', share: 'M6 10a2 2 0 1 0 .01 0M18 4a2 2 0 1 0 .01 0M18 16a2 2 0 1 0 .01 0M8 11l8-4M8 13l8 4',
    copy: 'M8 8h11v12H8zM5 16V4h11', close: 'M6 6l12 12M18 6 6 18', comment: 'M4 5h16v11H9l-5 4z'
  };
  function icon(name, cls) {
    const el = s('svg', { viewBox: '0 0 24 24', 'aria-hidden': 'true', focusable: 'false', class: 'ico' + (cls ? ' ' + cls : '') });
    s('path', { d: ICONS[name] || '' }, el);
    return el;
  }

  // Text widths for node sizes: one canvas context, memoized.
  const FONT = 'system-ui, -apple-system, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif';
  const NAME_FONT = '600 12px ' + FONT, CAP_FONT = '10.5px ' + FONT;
  const measure = document.createElement('canvas').getContext('2d');
  let widths = new Map();
  function textWidth(str, font) {
    const key = font + '\u0001' + str;
    let w = widths.get(key);
    if (w === undefined) {
      if (measure) { measure.font = font; w = measure.measureText(str).width; } else w = str.length * 7;
      if (widths.size > 60000) widths = new Map();
      widths.set(key, w);
    }
    return w;
  }
  function ellipsize(str, font, max) {
    if (textWidth(str, font) <= max) return str;
    let lo = 0, hi = str.length;
    while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (textWidth(str.slice(0, mid) + '\u2026', font) <= max) lo = mid; else hi = mid - 1; }
    return str.slice(0, lo) + '\u2026';
  }

  function toast(msg, level) {
    const box = $('#toasts');
    const t = h('div', { class: 'toast' + (level ? ' ' + level : '') }, msg);
    box.appendChild(t);
    while (box.children.length > 4) box.removeChild(box.firstChild);
    setTimeout(() => { t.classList.add('out'); setTimeout(() => t.remove(), 300); }, level === 'error' ? 8000 : 4000);
  }

  // A small, safe Markdown subset: paragraphs, "- " lists, **bold**, *em*, `code`.
  function md(text, cls) {
    const box = h('div', { class: 'md' + (cls ? ' ' + cls : '') });
    String(text || '').split(/\n\s*\n/).forEach(block => {
      const lines = block.split('\n').filter(l => l.trim());
      if (!lines.length) return;
      if (lines.every(l => /^\s*[-*]\s+/.test(l))) {
        const ul = h('ul');
        lines.forEach(l => ul.appendChild(inline(h('li'), l.replace(/^\s*[-*]\s+/, ''))));
        box.appendChild(ul);
      } else box.appendChild(inline(h('p'), lines.join(' ')));
    });
    return box;
  }
  function inline(el, text) {
    const re = /(\*\*[^*]+\*\*|`[^`]+`|\*[^*\s][^*]*\*)/g;
    let last = 0, m;
    while ((m = re.exec(text))) {
      if (m.index > last) el.appendChild(document.createTextNode(text.slice(last, m.index)));
      const t = m[0];
      if (t.slice(0, 2) === '**') el.appendChild(h('strong', null, t.slice(2, -2)));
      else if (t[0] === '`') el.appendChild(h('code', null, t.slice(1, -1)));
      else el.appendChild(h('em', null, t.slice(1, -1)));
      last = m.index + t.length;
    }
    if (last < text.length) el.appendChild(document.createTextNode(text.slice(last)));
    return el;
  }

  // ============================================================================ vocabulary
  const FAMILY = {
    repo: 'container', package: 'container', dir: 'container', external: 'container', std: 'container', namespace: 'container',
    file: 'file', module: 'module',
    class: 'class', struct: 'class', record: 'class', object: 'class', contract: 'class', component: 'class',
    interface: 'iface', trait: 'iface', protocol: 'iface', enum: 'type', type: 'type',
    function: 'func', method: 'func', constructor: 'func', test: 'func',
    field: 'field', property: 'field', variable: 'var', constant: 'var'
  };
  const FAMILY_LABEL = {
    container: 'repository / package / directory', file: 'file', module: 'external package', class: 'class / struct / component',
    iface: 'interface / trait', type: 'type / enum', func: 'function / method', field: 'field / property', var: 'variable / constant'
  };
  const family = k => FAMILY[k] || 'other';
  const RELATIONS = ['calls', 'imports', 'instantiates', 'renders', 'extends', 'implements', 'depends_on'];
  const relClass = r => RELATIONS.indexOf(r) >= 0 ? r : 'other';
  const relOrder = r => { const i = RELATIONS.indexOf(r); return i < 0 ? 99 : i; };
  const CONF_ORDER = ['local', 'import', 'resolved', 'manifest', 'external', 'scoped', 'unique', 'ambiguous'];
  const CONF_STYLE = { local: 'solid', import: 'solid', resolved: 'solid', manifest: 'solid', external: 'solid', scoped: 'dashed', unique: 'dashed', ambiguous: 'dotted' };
  const confStyle = c => CONF_STYLE[c] || 'solid';
  const confOrder = c => { const i = CONF_ORDER.indexOf(c); return i < 0 ? 99 : i; };
  const OP_LABEL = { add: 'add', modify: 'modify', remove: 'remove', move: 'move', rename: 'rename', add_edge: 'add edge', remove_edge: 'remove edge' };
  const OP_RANK = { remove: 5, move: 4, rename: 4, add: 3, modify: 2, target: 1 };
  const PAGE = 400, BOUNDARY_CAP = 40, EDGE_CAP = 3000, LABEL_EDGE_LIMIT = 400;
  const NODE_H = 40, PAD_R = 16, MIN_W = 84, MAX_W = 260;
  const padLeft = fam => fam === 'func' ? 18 : (fam === 'iface' || fam === 'type') ? 16 : 12;

  // ============================================================================ state
  function freshFilters() {
    return { kinds: new Set(), relations: new Set(), confidences: new Set(), languages: new Set(), hideExternal: false, hideTests: false };
  }
  const S = {
    base: null, G: null, source: '', nodeCount: 0,
    focus: null, expanded: new Set(), selected: null, selectedEdge: null, ego: null,
    layout: 'layered', limit: PAGE, filters: freshFilters(),
    impactOn: false, impact: null,
    proposals: [], active: -1, current: 0, overlayOn: true, pdlView: 'diagram', pendingReviews: new Map(),
    view: { x: 0, y: 0, k: 1 }, drawn: null, els: null,
    folder: null, timing: {}, renders: 0, ready: false
  };
  const el = {
    canvas: $('#canvas'), viewport: $('#viewport'), edges: $('#edges'), nodes: $('#nodes'), defs: $('#defs'),
    empty: $('#empty'), crumbs: $('#crumbs'), chips: $('#chips'),
    statusLeft: $('#status-left'), statusRight: $('#status-right'), statusCap: $('#status-cap'), showMore: $('#show-more'), showAll: $('#show-all'),
    search: $('#search'), results: $('#search-results'), details: $('#panel-details'), change: $('#panel-change'),
    plist: $('#proposal-list'), pdoc: $('#proposal-doc'), filters: $('#filters'), fileInput: $('#file-input'),
    layout: $('#layout'), impact: $('#impact'), zoomHint: $('#zoom-hint')
  };
  const activeEntry = () => (S.active >= 0 ? S.proposals[S.active] || null : null);
  const activeMarks = () => { const e = activeEntry(); return e && e.ov && S.overlayOn && S.base ? e.ov.marks : null; };

  // ============================================================================ loading
  function detect(json) {
    if (!json || typeof json !== 'object' || Array.isArray(json)) return null;
    const f = String(json.format || '');
    if (f === 'aastack.proposal/v1' || f === 'codeatlas.proposal/v1') return 'proposal';
    if (f === 'aastack.review/v1') return 'review';
    if (f === 'aastack.graph/v1' || f === 'codeatlas.index/v1') return 'graph';
    if (Array.isArray(json.nodes) && (!f || /graph|index/.test(f))) return 'graph';
    return null;
  }
  const TYPE_ORDER = { graph: 0, proposal: 1, review: 2 };

  /** items: [{name, text}] — graphs first, then proposals, then reviews; one render at the end. */
  function ingest(items, t0) {
    t0 = t0 == null ? now() : t0;
    const parsed = [];
    items.forEach(it => {
      let json;
      try { json = JSON.parse(it.text); } catch (err) { toast(`${it.name}: not valid JSON (${err.message})`, 'error'); return; }
      const type = detect(json);
      if (!type) { toast(`${it.name}: not a graph, proposal or review (format "${(json && json.format) || 'none'}")`, 'error'); return; }
      parsed.push({ name: it.name, json, type });
    });
    if (!parsed.length) return;
    parsed.sort((a, b) => TYPE_ORDER[a.type] - TYPE_ORDER[b.type]);
    const tParsed = now();
    let graphLoaded = false;
    const added = [];
    parsed.forEach(p => {
      try {
        if (p.type === 'graph') { setGraph(p.json, p.name); graphLoaded = true; }
        else if (p.type === 'proposal') added.push(addProposal(p.json, p.name));
        else addReview(p.json, p.name);
      } catch (err) { toast(`${p.name}: ${err.message}`, 'error'); }
    });
    let activated = false;
    if (added.length && activeEntry() === null) { S.active = S.proposals.indexOf(added[0]); S.current = 0; activated = true; }
    applyOverlay();
    if (graphLoaded) buildFilters();
    render({ fit: graphLoaded || activated });
    renderProposals();
    if (activated) goToChange(0, { reveal: true, tab: true });
    else { renderChange(); renderDetails(); }
    S.timing.parse = tParsed - t0;
    S.timing.total = now() - t0;
    if (graphLoaded) S.timing.graphTotal = S.timing.total;
    updateStatus();
    if (graphLoaded || added.length) announce(parsed);
  }
  function announce(parsed) {
    const n = { graph: 0, proposal: 0, review: 0 };
    parsed.forEach(p => n[p.type]++);
    const parts = [];
    if (n.graph) parts.push(`graph ${graphName()} (${plural(S.nodeCount, 'node')})`);
    if (n.proposal) parts.push(plural(n.proposal, 'proposal'));
    if (parts.length) toast('Loaded ' + parts.join(' and '));
  }

  function readFile(f) {
    if (f.text) return f.text();
    return new Promise((resolve, reject) => {
      const r = new FileReader();
      r.onload = () => resolve(r.result); r.onerror = () => reject(r.error); r.readAsText(f);
    });
  }
  function loadFiles(files) {
    const t0 = now(), list = Array.from(files || []);
    if (!list.length) return Promise.resolve();
    return Promise.all(list.map(f => readFile(f).then(text => ({ name: f.name, text }), err => { toast(`${f.name}: ${err.message}`, 'error'); return null; })))
      .then(items => ingest(items.filter(Boolean), t0));
  }

  function loadFromUrl() {
    if (!/^https?:$/.test(location.protocol)) return Promise.resolve();
    const q = new URLSearchParams(location.search), urls = [];
    ['graph', 'proposals', 'reviews', 'files'].forEach(k => q.getAll(k).forEach(v => v.split(',').forEach(u => { u = u.trim(); if (u) urls.push(u); })));
    if (!urls.length) return Promise.resolve();
    const t0 = now();
    return Promise.all(urls.map(u => fetch(u, { cache: 'no-store' })
      .then(r => { if (!r.ok) throw new Error(r.status + ' ' + r.statusText); return r.text(); })
      .then(text => ({ name: u, text }), err => { toast(`Could not load ${u}: ${err.message}`, 'error'); return null; })))
      .then(items => {
        ingest(items.filter(Boolean), t0);
        const focus = q.get('focus');
        if (focus && S.G && S.G.has(focus)) reveal(focus, { tab: true });
      });
  }

  // Repository folder: read .aastack/out/graph.json and docs/proposals/*.json (reviews included).
  async function getDir(dir, parts) {
    let d = dir;
    for (const p of parts) { try { d = await d.getDirectoryHandle(p); } catch (err) { return null; } }
    return d;
  }
  async function readIn(dir, parts, label) {
    const d = await getDir(dir, parts.slice(0, -1));
    if (!d) return null;
    try { const f = await (await d.getFileHandle(parts[parts.length - 1])).getFile(); return { name: label, text: await f.text() }; } catch (err) { return null; }
  }
  async function openFolder() {
    let dir;
    try { dir = await window.showDirectoryPicker({ id: 'aastack-repo', mode: 'read' }); }
    catch (err) { if (err && err.name !== 'AbortError') toast('Could not open the folder: ' + err.message, 'error'); return; }
    const t0 = now(), items = [];
    const graph = await readIn(dir, ['.aastack', 'out', 'graph.json'], '.aastack/out/graph.json');
    if (graph) items.push(graph);
    else toast(`${dir.name}: no .aastack/out/graph.json (build it with graph-build.sh)`, 'warn');
    const props = await getDir(dir, ['docs', 'proposals']);
    if (props) {
      const it = props.entries();
      for (let r = await it.next(); !r.done; r = await it.next()) {
        const name = r.value[0], handle = r.value[1];
        if (handle.kind !== 'file' || !/\.json$/i.test(name)) continue;
        try { items.push({ name: 'docs/proposals/' + name, text: await (await handle.getFile()).text() }); } catch (err) { toast(name + ': ' + err.message, 'error'); }
      }
    }
    S.folder = dir;
    ingest(items, t0);
    renderProposals();
  }

  // ============================================================================ graph and proposals
  function graphName() {
    const G = S.base;
    if (!G) return 'graph';
    return (G.meta && G.meta.name) || (G.get(G.rootId) || {}).name || 'graph';
  }
  function setGraph(json, name) {
    const t0 = now();
    const g = new AA.Graph(json);
    S.base = g; S.source = name || '';
    S.nodeCount = g.nodes.filter(n => !n.synthetic).length;
    S.focus = g.rootId; S.expanded.clear(); S.selected = null; S.selectedEdge = null; S.ego = null; S.impact = null;
    S.limit = PAGE; S.filters = freshFilters();
    S.timing.build = now() - t0;
    if (g.droppedEdges) toast(`${plural(g.droppedEdges, 'edge')} pointed at missing nodes and were skipped`, 'warn');
    document.title = graphName() + ' \u00b7 AAstack graph viewer';
    $('#graph-title').textContent = graphName();
    el.search.disabled = false;
  }
  function addProposal(json, name) {
    const P = AA.proposal.normalize(json);
    let entry = S.proposals.find(e => e.P.id === P.id);
    const initial = AA.proposal.initialDecisions(P);
    if (entry) {
      entry.P = P; entry.name = name;
      initial.forEach((v, k) => { if (!entry.review.decisions.has(k)) entry.review.decisions.set(k, v); });
    } else {
      entry = { P, name, review: { decisions: initial, reviewer: '', summary: '' }, saved: true, ov: null };
      S.proposals.push(entry);
    }
    const pending = S.pendingReviews.get(P.id);
    if (pending) { applyReview(entry, pending); S.pendingReviews.delete(P.id); }
    return entry;
  }
  function addReview(json) {
    const R = AA.proposal.readReview(json);
    const entry = S.proposals.find(e => e.P.id === R.proposal);
    if (entry) { applyReview(entry, R); toast(`Review of ${R.proposal} restored: ${plural(R.decisions.size, 'decision')}`); }
    else { S.pendingReviews.set(R.proposal, R); toast(`Review of ${R.proposal} kept until that proposal is loaded`); }
  }
  function applyReview(entry, R) {
    entry.review.decisions = new Map();
    R.decisions.forEach((v, k) => entry.review.decisions.set(k, { decision: v.decision, comment: v.comment || '' }));
    if (R.reviewer) entry.review.reviewer = R.reviewer;
    if (R.summary) entry.review.summary = R.summary;
    entry.saved = true;
  }
  /** The graph shown: the loaded one, plus the active proposal's overlay when it is on. */
  function applyOverlay() {
    const e = activeEntry();
    if (e) e.ov = S.base ? AA.proposal.overlay(e.P, S.base) : null;
    S.G = S.base && e && e.ov && S.overlayOn ? S.base.withOverlay(e.ov.nodes, e.ov.edges, e.ov.edgeMarks) : S.base;
    const G = S.G;
    if (G) {
      if (!G.has(S.focus)) S.focus = G.rootId;
      if (S.selected && !G.has(S.selected)) S.selected = null;
      if (S.ego && !G.has(S.ego)) S.ego = null;
      Array.from(S.expanded).forEach(x => { if (!G.has(x)) S.expanded.delete(x); });
    }
    S.selectedEdge = null; S.impact = null; updateImpact();
  }

  // Filters: a rejected node hides its whole subtree; edges filter by relation and confidence.
  const isExternal = n => n.kind === 'external' || n.kind === 'std' || /^(ext|std):/.test(n.id) || n.id === '@external' || n.id === '@std';
  const isTest = n => n.test === true || n.kind === 'test' || U.isTestPath(n.path || (n.id.indexOf('::') < 0 ? n.id : ''));
  function nodeAccept() {
    const f = S.filters, G = S.G;
    if (!G || (!f.kinds.size && !f.languages.size && !f.hideExternal && !f.hideTests)) return null;
    const cache = new Map(), root = G.rootId;
    return id => {
      let v = cache.get(id);
      if (v !== undefined) return v;
      const n = G.get(id);
      v = id === root || (!!n && !(f.kinds.size && f.kinds.has(n.kind)) && !(f.languages.size && n.language && f.languages.has(n.language)) &&
        !(f.hideExternal && isExternal(n)) && !(f.hideTests && isTest(n)));
      cache.set(id, v);
      return v;
    };
  }
  function edgeAccept() {
    const f = S.filters;
    if (!f.relations.size && !f.confidences.size) return null;
    return e => !(f.relations.size && f.relations.has(e.relation || 'related')) &&
      (!!e._proposal || !(f.confidences.size && f.confidences.has(e.confidence || 'unknown')));
  }
  function filterCount() {
    const f = S.filters;
    return f.kinds.size + f.relations.size + f.confidences.size + f.languages.size + (f.hideExternal ? 1 : 0) + (f.hideTests ? 1 : 0);
  }
  function filtersChanged() {
    S.limit = PAGE;
    render({ fit: true });
    renderDetails();
    $('#filter-count').textContent = filterCount() ? String(filterCount()) : '';
  }
  function resetFilters() { S.filters = freshFilters(); buildFilters(); filtersChanged(); }
  function buildFilters() {
    const box = clear(el.filters), G = S.base;
    if (!G) { box.appendChild(h('p', { class: 'muted' }, 'Load a graph to filter it.')); return; }
    const st = G.stats;
    box.appendChild(h('div', { class: 'filter-toggles' }, toggleBox('Hide external packages', 'hideExternal'), toggleBox('Hide tests', 'hideTests')));
    box.appendChild(filterGroup('Kinds', 'kinds', Object.keys(st.kinds).filter(k => k !== 'repo').sort((a, b) => U.kindRank(a) - U.kindRank(b) || U.cmpStr(a, b)), st.kinds, k => h('span', { class: 'kdot f-' + family(k), 'aria-hidden': 'true' })));
    box.appendChild(filterGroup('Relations', 'relations', Object.keys(st.relations).sort((a, b) => relOrder(a) - relOrder(b) || U.cmpStr(a, b)), st.relations, r => lineSwatch('rel-' + relClass(r))));
    box.appendChild(filterGroup('Confidence', 'confidences', Object.keys(st.confidences).sort((a, b) => confOrder(a) - confOrder(b)), st.confidences, c => lineSwatch('rel-other conf-' + confStyle(c))));
    const langs = Object.keys(st.languages).sort();
    if (langs.length) box.appendChild(filterGroup('Languages', 'languages', langs, st.languages));
    box.appendChild(h('button', { type: 'button', class: 'btn small', onclick: resetFilters }, 'Show everything'));
    $('#filter-count').textContent = filterCount() ? String(filterCount()) : '';
  }
  function toggleBox(label, key) {
    const cb = h('input', { type: 'checkbox', id: 'flt-' + key });
    cb.checked = S.filters[key];
    cb.addEventListener('change', () => { S.filters[key] = cb.checked; filtersChanged(); });
    return h('label', { class: 'check', for: 'flt-' + key }, cb, h('span', { class: 'check-label' }, label));
  }
  function filterGroup(title, key, values, counts, swatch) {
    const fs = h('fieldset', { class: 'filter-group' }, h('legend', null, title));
    const list = h('div', { class: 'filter-list' });
    const boxes = [];
    values.forEach((v, i) => {
      const id = `flt-${key}-${i}`;
      const cb = h('input', { type: 'checkbox', id, dataset: { value: v } });
      cb.checked = !S.filters[key].has(v);
      cb.addEventListener('change', () => { if (cb.checked) S.filters[key].delete(v); else S.filters[key].add(v); filtersChanged(); });
      boxes.push(cb);
      list.appendChild(h('label', { class: 'check', for: id }, cb, swatch ? swatch(v) : null, h('span', { class: 'check-label' }, v), h('span', { class: 'count' }, counts[v])));
    });
    const all = on => () => { values.forEach(v => { if (on) S.filters[key].delete(v); else S.filters[key].add(v); }); boxes.forEach(b => { b.checked = on; }); filtersChanged(); };
    fs.appendChild(h('div', { class: 'filter-actions' },
      h('button', { type: 'button', class: 'link-btn', onclick: all(true), 'aria-label': 'Show all ' + title.toLowerCase() }, 'all'), ' \u00b7 ',
      h('button', { type: 'button', class: 'link-btn', onclick: all(false), 'aria-label': 'Hide all ' + title.toLowerCase() }, 'none')));
    fs.appendChild(list);
    return fs;
  }
  function ensureFocusValid() {
    const G = S.G;
    if (!G) return;
    if (!G.has(S.focus)) S.focus = G.rootId;
    const accept = nodeAccept();
    if (!accept) return;
    let ok = G.rootId;
    for (const id of G.ancestors(S.focus)) { if (!accept(id)) break; ok = id; }
    S.focus = ok;
    if (S.selected && !G.acceptedChain(S.selected, accept)) S.selected = null;
    if (S.ego && !G.acceptedChain(S.ego, accept)) S.ego = null;
  }

  // ============================================================================ render
  let layoutCache = new Map();
  function render(opts) {
    opts = opts || {};
    const t0 = now(), G = S.G;
    el.empty.hidden = !!G;
    document.body.classList.toggle('has-graph', !!G);
    if (!G) { clear(el.nodes); clear(el.edges); S.drawn = null; S.els = null; updateCrumbs(); updateStatus(); return; }
    const active = document.activeElement, focused = active && active.closest && active.closest('#nodes [data-node-id]');
    const focusId = focused ? focused.getAttribute('data-node-id') : null;
    ensureFocusValid();
    const accept = nodeAccept(), acceptEdge = edgeAccept();
    const vis = S.ego ? G.ego(S.ego, { acceptNode: accept, acceptEdge, cap: 250 }) : G.visibleUnder(S.focus, S.expanded, accept);
    const shown = vis.length > S.limit ? vis.slice(0, S.limit) : vis;
    const roll = G.rollup(vis, { acceptNode: accept, acceptEdge, focus: S.ego ? null : S.focus });
    const drawnSet = new Set(shown), boundary = new Set();
    for (const b of roll.boundary) {
      if (boundary.size >= BOUNDARY_CAP) break;
      if (!drawnSet.has(b)) { boundary.add(b); drawnSet.add(b); }
    }
    let edges = roll.edges.filter(e => drawnSet.has(e.from) && drawnSet.has(e.to)), hiddenEdges = 0;
    if (edges.length > EDGE_CAP) {
      edges.sort((a, b) => (b.proposal ? 1e9 : b.w) - (a.proposal ? 1e9 : a.w));
      hiddenEdges = edges.length - EDGE_CAP; edges = edges.slice(0, EDGE_CAP);
    }
    const boxes = shown.map(id => nodeBox(id, false));
    boundary.forEach(id => boxes.push(nodeBox(id, true)));
    const byId = new Map(boxes.map(b => [b.id, b]));
    const L = computeLayout(boxes, edges);
    const ctx = { boxes, byId, edges, L, map: roll.map, drawnSet, boundary };
    S.els = draw(ctx);
    S.drawn = { ids: drawnSet, boundary, boxes, byId, edges, pos: L.pos, bounds: L.bounds, map: roll.map, total: vis.length, shown: shown.length, hiddenEdges };
    S.renders++;
    updateCrumbs(); updateStatus(); updateImpact(); restyle();
    if (opts.fit) fitView();
    if (focusId && S.els.nodes.has(focusId)) S.els.nodes.get(focusId).focus({ preventScroll: true });
    S.timing.render = now() - t0;
    document.documentElement.setAttribute('data-renders', String(S.renders));
  }
  function computeLayout(boxes, edges) {
    const key = S.layout + '\u0002' + boxes.map(b => b.id + ':' + b.w).join('\u0001') + '\u0002' + edges.map(e => e.from + '>' + e.to).join('\u0001');
    let L = layoutCache.get(key);
    if (L) return L;
    const le = edges.map(e => ({ from: e.from, to: e.to, weight: e.w }));
    L = S.layout === 'force' ? AA.layout.force(boxes, le, { seed: 7 }) : AA.layout.layered(boxes, le, {});
    if (layoutCache.size > 40) layoutCache = new Map();
    layoutCache.set(key, L);
    return L;
  }
  function childWord(kind) {
    const f = family(kind);
    if (f === 'file' || f === 'module') return 'symbol';
    if (f === 'container') return kind === 'external' || kind === 'std' ? 'package' : 'item';
    return 'member';
  }
  function caption(n, boundary) {
    const G = S.G, kids = G.kids(n.id).length, parts = [];
    if (n._ghost === 'add' || n._ghost === 'target') parts.push('proposed ' + n.kind);
    else if (n._ghost === 'missing') parts.push('missing ' + n.kind);
    else if (n._ghost === 'implied') parts.push('new ' + n.kind);
    else if (n.kind === 'file' && n.language) parts.push(n.language);
    else if (n.kind === 'module' && n.ecosystem) parts.push(n.ecosystem + ' package');
    else parts.push(n.kind);
    if (kids) parts.push(plural(kids, childWord(n.kind)));
    if (boundary) parts.unshift('outside');
    else {
      const p = G.parent(n.id);
      if (p != null && p !== S.focus && !kids) { const pn = G.get(p); if (pn && !pn.synthetic) parts.push('in ' + pn.name); }
    }
    return parts.join(' \u00b7 ');
  }
  function nodeBox(id, boundary) {
    const G = S.G, n = G.get(id), fam = family(n.kind);
    const name = String(n.name == null || n.name === '' ? id : n.name);
    const cap = caption(n, boundary), container = G.isContainer(id);
    const extra = container ? 12 : 0, pl = padLeft(fam);
    const inner = Math.max(textWidth(name, NAME_FONT), textWidth(cap, CAP_FONT));
    const w = clamp(Math.ceil(inner) + pl + PAD_R + extra, MIN_W, MAX_W);
    const room = w - pl - PAD_R - extra;
    return { id, w, h: NODE_H, fam, pl, label: ellipsize(name, NAME_FONT, room), caption: ellipsize(cap, CAP_FONT, room), container, boundary };
  }

  function draw(ctx) {
    const G = S.G, nodeEls = new Map(), edgeEls = new Map();
    clear(el.nodes); clear(el.edges);
    const fragN = document.createDocumentFragment(), fragE = document.createDocumentFragment();
    const pos = ctx.L.pos;
    const order = ctx.boxes.slice().sort((a, b) => { const pa = pos.get(a.id), pb = pos.get(b.id); return (pa.y - pb.y) || (pa.x - pb.x); });
    const marks = activeMarks(), inner = innerChanges(ctx, marks);
    order.forEach(b => { const g = nodeEl(b, pos.get(b.id), G.get(b.id), marks && marks.get(b.id), inner.get(b.id)); nodeEls.set(b.id, g); fragN.appendChild(g); });
    const pairs = new Set(ctx.edges.map(e => e.from + '\u0001' + e.to));
    const labels = ctx.edges.length <= LABEL_EDGE_LIMIT;
    ctx.edges.forEach(e => {
      const g = edgeEl(e, ctx, pairs.has(e.to + '\u0001' + e.from), labels);
      edgeEls.set(e.key, g); fragE.appendChild(g);
    });
    el.nodes.appendChild(fragN); el.edges.appendChild(fragE);
    return { nodes: nodeEls, edges: edgeEls };
  }
  function innerChanges(ctx, marks) {
    const out = new Map();
    if (!marks) return out;
    marks.forEach((mk, id) => {
      if (ctx.drawnSet.has(id)) return;
      const r = ctx.map(id);
      if (r == null || !ctx.drawnSet.has(r)) return;
      const o = out.get(r) || { count: 0, op: 'target' };
      o.count++;
      if ((OP_RANK[mk.op] || 0) > (OP_RANK[o.op] || 0)) o.op = mk.op;
      out.set(r, o);
    });
    return out;
  }
  function rr(x, y, w, hh, r) {
    r = Math.min(r, hh / 2, w / 2);
    return `M${r1(x + r)} ${r1(y)}H${r1(x + w - r)}A${r1(r)} ${r1(r)} 0 0 1 ${r1(x + w)} ${r1(y + r)}V${r1(y + hh - r)}A${r1(r)} ${r1(r)} 0 0 1 ${r1(x + w - r)} ${r1(y + hh)}H${r1(x + r)}A${r1(r)} ${r1(r)} 0 0 1 ${r1(x)} ${r1(y + hh - r)}V${r1(y + r)}A${r1(r)} ${r1(r)} 0 0 1 ${r1(x + r)} ${r1(y)}Z`;
  }
  /** The shape of a node family, centred on 0,0. */
  function shape(fam, w, hh, g) {
    const x0 = -w / 2, y0 = -hh / 2, x1 = w / 2, y1 = hh / 2;
    let d;
    if (fam === 'container') {
      s('path', { class: 'tab', d: `M${r1(x0 + 3)} ${r1(y0 + 2)}v-4.5q0-2 2-2h15q1.4 0 2.1 1.2l2.4 5.3z` }, g);
      d = rr(x0, y0, w, hh, 4);
    } else if (fam === 'file') d = `M${r1(x0)} ${r1(y0)}H${r1(x1 - 9)}L${r1(x1)} ${r1(y0 + 9)}V${r1(y1)}H${r1(x0)}Z`;
    else if (fam === 'iface' || fam === 'type') d = `M${r1(x0 + 9)} ${r1(y0)}H${r1(x1 - 9)}L${r1(x1)} 0L${r1(x1 - 9)} ${r1(y1)}H${r1(x0 + 9)}L${r1(x0)} 0Z`;
    else if (fam === 'func') d = rr(x0, y0, w, hh, hh / 2);
    else if (fam === 'class') d = rr(x0, y0, w, hh, 5);
    else if (fam === 'field' || fam === 'var' || fam === 'module') d = rr(x0, y0, w, hh, 2);
    else d = rr(x0, y0, w, hh, 6);
    s('path', { class: 'shape', d }, g);
    if (fam === 'file') s('path', { class: 'fold', d: `M${r1(x1 - 9)} ${r1(y0)}V${r1(y0 + 9)}H${r1(x1)}` }, g);
    if (fam === 'module') s('path', { class: 'band', d: `M${r1(x0)} ${r1(y0 + 5)}H${r1(x1)}` }, g);
    if (fam === 'class') s('path', { class: 'band', d: `M${r1(x0 + 1)} ${r1(y1 - 3)}H${r1(x1 - 1)}` }, g);
  }
  function tooltip(n, mk) {
    const lines = [n.id];
    if (n.signature) lines.push(n.signature);
    if (n.path && n.line) lines.push(n.path + ':' + n.line + (n.endLine && n.endLine !== n.line ? '\u2013' + n.endLine : ''));
    if (n.purl) lines.push(n.purl);
    if (mk) lines.push('proposal: ' + mk.ops.map((o, i) => o + ' #' + mk.seqs[i]).join(', '));
    return lines.join('\n');
  }
  function ariaLabel(b, n, mk) {
    let t = `${n.kind} ${n.name}`;
    if (b.boundary) t += ', outside this view';
    if (n._ghost === 'add') t += ', proposed';
    if (mk && mk.op !== 'add' && mk.op !== 'target') t += ', proposal: ' + mk.op;
    if (b.container) t += `, ${plural(S.G.kids(n.id).length, childWord(n.kind))}; Enter opens it`;
    return t;
  }
  function nodeEl(b, p, n, mk, inner) {
    const cls = ['node', 'f-' + b.fam];
    if (b.container) cls.push('container');
    if (b.boundary) cls.push('boundary');
    if (n._ghost) cls.push('ghost', 'ghost-' + n._ghost);
    if (mk) cls.push('op-' + mk.op);
    const g = s('g', { class: cls.join(' '), transform: `translate(${r1(p.x)},${r1(p.y)})`, 'data-node-id': b.id, tabindex: '0', role: 'button', 'aria-label': ariaLabel(b, n, mk) });
    s('title', null, g).textContent = tooltip(n, mk);
    s('path', { class: 'halo', d: rr(-b.w / 2 - 4, -b.h / 2 - 4, b.w + 8, b.h + 8, b.fam === 'func' ? b.h / 2 + 4 : 8) }, g);
    shape(b.fam, b.w, b.h, g);
    const x0 = -b.w / 2 + b.pl;
    s('text', { class: 'name', x: r1(x0), y: -2 }, g).textContent = b.label;
    s('text', { class: 'cap', x: r1(x0), y: 12.5 }, g).textContent = b.caption;
    if (mk && mk.op === 'remove') s('line', { class: 'strike', x1: r1(x0 - 3), x2: r1(Math.min(b.w / 2 - 6, x0 + textWidth(b.label, NAME_FONT) + 3)), y1: -6, y2: -6 }, g);
    if (b.container) s('path', { class: 'chev', d: `M${r1(b.w / 2 - 14)} -4.5l4.5 4.5-4.5 4.5` }, g);
    if (inner) {
      const bg = s('g', { class: 'badge op-' + inner.op, transform: `translate(${r1(b.w / 2 - 3)},${r1(-b.h / 2 + 2)})` }, g);
      s('title', null, bg).textContent = plural(inner.count, 'proposed change') + ' inside';
      s('circle', { r: 8.5 }, bg);
      s('text', { 'text-anchor': 'middle', y: 3.6 }, bg).textContent = inner.count > 99 ? '99+' : String(inner.count);
    }
    return g;
  }
  function dominant(counts, orderFn) {
    let best = null, bv = -1;
    for (const k in counts) {
      const v = counts[k];
      if (v > bv || (v === bv && orderFn && orderFn(k) < orderFn(best))) { best = k; bv = v; }
    }
    return best;
  }
  const propKind = p => (p === 'remove' ? 'remove' : p === 'move' ? 'move' : 'add');
  const edgeWidth = e => Math.min(4.5, 1.25 + Math.log2(e.n) * 0.55) + (e.proposal ? 0.4 : 0);
  function edgeTooltip(e) {
    const G = S.G, a = G.get(e.from), b = G.get(e.to);
    const list = o => Object.keys(o).map(k => `${k} ${o[k]}`).join(', ');
    return `${a.name} \u2192 ${b.name}\n${plural(e.n, 'edge')}: ${list(e.rel)}\nconfidence: ${list(e.conf)}` + (e.w > e.n ? `\n${e.w} references` : '') + (e.proposal ? `\nproposal: ${e.proposal}` : '');
  }
  function edgeEl(e, ctx, bidir, labels) {
    const a = ctx.L.pos.get(e.from), b = ctx.L.pos.get(e.to), ba = ctx.byId.get(e.from), bb = ctx.byId.get(e.to);
    const rel = dominant(e.rel, relOrder), conf = dominant(e.conf, confOrder);
    const geo = edgeGeometry(a, ba, b, bb, bidir);
    const cls = ['edge', 'rel-' + relClass(rel), e.proposal ? 'prop prop-' + propKind(e.proposal) : 'conf-' + confStyle(conf)];
    const g = s('g', { class: cls.join(' '), 'data-edge': e.key, 'data-from': e.from, 'data-to': e.to });
    s('title', null, g).textContent = edgeTooltip(e);
    s('path', { class: 'hit', d: geo.d }, g);
    s('path', { class: 'line', d: geo.d, 'stroke-width': edgeWidth(e).toFixed(2), 'marker-end': `url(#ah-${e.proposal ? 'p-' + propKind(e.proposal) : relClass(rel)})` }, g);
    if (labels && e.n > 1) s('text', { class: 'elabel', x: r1(geo.mx), y: r1(geo.my + 3.5), 'text-anchor': 'middle' }, g).textContent = String(e.n);
    return g;
  }
  function edgeGeometry(a, ba, b, bb, bidir) {
    const off = bidir ? 5 : 0;
    if (S.layout === 'layered') {
      const gap = (ba.h + bb.h) / 2 + 2;
      if (b.y - a.y > gap) {
        const x1 = a.x + off, y1 = a.y + ba.h / 2, x2 = b.x + off, y2 = b.y - bb.h / 2 - 1, dy = Math.max(24, (y2 - y1) / 2);
        return cubic(x1, y1, x1, y1 + dy, x2, y2 - dy, x2, y2);
      }
      if (a.y - b.y > gap) {
        const x1 = a.x - off, y1 = a.y - ba.h / 2, x2 = b.x - off, y2 = b.y + bb.h / 2 + 1, dy = Math.max(24, (y1 - y2) / 2);
        return cubic(x1, y1, x1, y1 - dy, x2, y2 + dy, x2, y2);
      }
    }
    return arc(a, ba, b, bb, bidir ? 18 : 12);
  }
  function cubic(x1, y1, c1x, c1y, c2x, c2y, x2, y2) {
    return { d: `M${r1(x1)} ${r1(y1)}C${r1(c1x)} ${r1(c1y)} ${r1(c2x)} ${r1(c2y)} ${r1(x2)} ${r1(y2)}`, mx: (x1 + 3 * c1x + 3 * c2x + x2) / 8, my: (y1 + 3 * c1y + 3 * c2y + y2) / 8 };
  }
  function clipRect(c, box, tx, ty, pad) {
    const dx = tx - c.x, dy = ty - c.y, hw = box.w / 2 + (pad || 0), hh = box.h / 2 + (pad || 0);
    if (!dx && !dy) return { x: c.x, y: c.y };
    const t = Math.min(dx ? hw / Math.abs(dx) : Infinity, dy ? hh / Math.abs(dy) : Infinity);
    return { x: c.x + dx * t, y: c.y + dy * t };
  }
  function arc(a, ba, b, bb, bend) {
    const dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy) || 1, nx = -dy / len, ny = dx / len;
    const mx = (a.x + b.x) / 2 + nx * bend, my = (a.y + b.y) / 2 + ny * bend;
    const p1 = clipRect(a, ba, mx, my), p2 = clipRect(b, bb, mx, my, 1.5);
    const cx = 2 * mx - (p1.x + p2.x) / 2, cy = 2 * my - (p1.y + p2.y) / 2;
    return { d: `M${r1(p1.x)} ${r1(p1.y)}Q${r1(cx)} ${r1(cy)} ${r1(p2.x)} ${r1(p2.y)}`, mx, my };
  }

  /** Classes that change without a new layout: selection, neighbours, impact heat, current change. */
  function restyle() {
    const D = S.drawn, E = S.els;
    el.impact.setAttribute('aria-pressed', S.impactOn ? 'true' : 'false');
    el.impact.disabled = !S.G;
    if (!D || !E) return;
    let sel = null;
    if (S.selected) { const r = D.ids.has(S.selected) ? S.selected : D.map(S.selected); if (r != null && D.ids.has(r)) sel = r; }
    const neigh = new Set();
    if (sel) D.edges.forEach(e => { if (e.from === sel) neigh.add(e.to); else if (e.to === sel) neigh.add(e.from); });
    let heat = null;
    if (S.impact) {
      heat = new Map();
      S.impact.dist.forEach((d, id) => {
        const r = D.ids.has(id) ? id : D.map(id);
        if (r == null || !D.ids.has(r)) return;
        const p = heat.get(r);
        if (p === undefined || d < p) heat.set(r, d);
      });
    }
    const cur = currentChangeIds();
    E.nodes.forEach((g, id) => {
      const c = g.classList;
      c.toggle('selected', id === sel);
      c.toggle('neighbor', !!sel && !heat && neigh.has(id));
      c.toggle('dim', heat ? !heat.has(id) : (!!sel && id !== sel && !neigh.has(id)));
      const hd = heat && heat.has(id) ? Math.min(4, heat.get(id)) : -1;
      for (let i = 0; i <= 4; i++) c.toggle('heat-' + i, hd === i);
      c.toggle('current', cur.has(id));
      if (id === sel) g.setAttribute('aria-current', 'true'); else g.removeAttribute('aria-current');
    });
    E.edges.forEach((g, key) => {
      const f = g.getAttribute('data-from'), t = g.getAttribute('data-to');
      const touch = !!sel && (f === sel || t === sel);
      g.classList.toggle('hl', touch);
      g.classList.toggle('selected', key === S.selectedEdge);
      g.classList.toggle('dim', heat ? !(heat.has(f) && heat.has(t)) : (!!sel && !touch));
    });
    $('#legend').classList.toggle('show-heat', !!S.impact);
  }
  function currentChangeIds() {
    const out = new Set(), e = activeEntry(), D = S.drawn;
    if (!e || !D || !S.G) return out;
    const c = e.P.changes[S.current];
    if (!c) return out;
    (c.edge ? [c.edge.from, c.edge.to] : [c.node, c.to]).forEach(id => {
      if (!id || !S.G.has(id)) return;
      const r = D.ids.has(id) ? id : D.map(id);
      if (r != null && D.ids.has(r)) out.add(r);
    });
    return out;
  }
  function updateImpact() {
    const G = S.G;
    if (S.impactOn && G && S.selected && G.has(S.selected)) {
      if (!S.impact || S.impact.id !== S.selected) S.impact = { id: S.selected, dist: G.impact(S.selected) };
    } else S.impact = null;
  }
  function toggleImpact(force) {
    if (!S.G) return;
    S.impactOn = force != null ? !!force : !S.impactOn;
    updateImpact(); restyle(); renderDetails();
    if (S.impactOn && !S.selected) toast('Select a node to see what depends on it');
  }

  // ============================================================================ pan and zoom
  function applyView() {
    el.viewport.setAttribute('transform', `translate(${r1(S.view.x)},${r1(S.view.y)}) scale(${S.view.k.toFixed(4)})`);
  }
  function canvasSize() { const r = el.canvas.getBoundingClientRect(); return { w: r.width || 800, h: r.height || 600 }; }
  let hintTimer = 0;
  function zoomAt(f, cx, cy) {
    const k = clamp(S.view.k * f, 0.04, 4), q = k / S.view.k;
    S.view.x = cx - (cx - S.view.x) * q; S.view.y = cy - (cy - S.view.y) * q; S.view.k = k;
    applyView();
    el.zoomHint.textContent = Math.round(k * 100) + '%';
    el.zoomHint.classList.add('on');
    clearTimeout(hintTimer); hintTimer = setTimeout(() => el.zoomHint.classList.remove('on'), 700);
  }
  function zoomBy(f) { const c = canvasSize(); zoomAt(f, c.w / 2, c.h / 2); }
  function fitView() {
    const D = S.drawn;
    if (!D) return;
    const b = D.bounds, c = canvasSize(), pad = 36;
    const bw = Math.max(1, b.maxX - b.minX), bh = Math.max(1, b.maxY - b.minY);
    const k = clamp(Math.min((c.w - pad * 2) / bw, (c.h - pad * 2) / bh), 0.04, 1.35);
    S.view = { k, x: c.w / 2 - k * (b.minX + b.maxX) / 2, y: c.h / 2 - k * (b.minY + b.maxY) / 2 };
    applyView();
  }
  function centerOn(id, minK) {
    const D = S.drawn;
    if (!D || !D.pos.has(id)) return;
    const p = D.pos.get(id), c = canvasSize(), k = Math.max(S.view.k, minK || 0);
    const sx = S.view.x + p.x * S.view.k, sy = S.view.y + p.y * S.view.k;
    if (k === S.view.k && sx > 80 && sx < c.w - 80 && sy > 50 && sy < c.h - 50) return;
    S.view = { k, x: c.w / 2 - k * p.x, y: c.h / 2 - k * p.y };
    applyView();
  }
  let suppressClick = false;
  function setupPanZoom() {
    const svg = el.canvas, pointers = new Map();
    let pan = null, pinch = null;
    svg.addEventListener('wheel', ev => {
      if (!S.drawn) return;
      ev.preventDefault();
      const r = svg.getBoundingClientRect(), unit = ev.deltaMode === 1 ? 16 : ev.deltaMode === 2 ? 400 : 1;
      zoomAt(Math.exp(-ev.deltaY * unit * (ev.ctrlKey ? 0.01 : 0.0018)), ev.clientX - r.left, ev.clientY - r.top);
    }, { passive: false });
    svg.addEventListener('pointerdown', ev => {
      if (ev.pointerType === 'mouse' && ev.button !== 0) return;
      pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
      if (pointers.size === 1) { pan = { x: ev.clientX, y: ev.clientY, vx: S.view.x, vy: S.view.y, moved: false, id: ev.pointerId }; pinch = null; }
      else if (pointers.size === 2) {
        const [p, q] = Array.from(pointers.values());
        pinch = { d: Math.hypot(p.x - q.x, p.y - q.y) || 1, k: S.view.k }; pan = null;
      }
    });
    svg.addEventListener('pointermove', ev => {
      if (!pointers.has(ev.pointerId)) return;
      pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
      if (pinch && pointers.size === 2) {
        const [p, q] = Array.from(pointers.values()), r = svg.getBoundingClientRect();
        const d = Math.hypot(p.x - q.x, p.y - q.y) || 1, target = pinch.k * d / pinch.d;
        zoomAt(target / S.view.k, (p.x + q.x) / 2 - r.left, (p.y + q.y) / 2 - r.top);
        suppressClick = true;
        return;
      }
      if (!pan) return;
      const dx = ev.clientX - pan.x, dy = ev.clientY - pan.y;
      if (!pan.moved && Math.hypot(dx, dy) > 4) { pan.moved = true; try { svg.setPointerCapture(ev.pointerId); } catch (err) { /* ignore */ } svg.classList.add('panning'); }
      if (pan.moved) { S.view.x = pan.vx + dx; S.view.y = pan.vy + dy; applyView(); }
    });
    const end = ev => {
      if (!pointers.has(ev.pointerId)) return;
      pointers.delete(ev.pointerId);
      if (pan && pan.moved) { suppressClick = true; setTimeout(() => { suppressClick = false; }, 0); }
      if (pointers.size < 2) pinch = null;
      if (!pointers.size) { pan = null; svg.classList.remove('panning'); setTimeout(() => { suppressClick = false; }, 0); }
    };
    svg.addEventListener('pointerup', end);
    svg.addEventListener('pointercancel', end);
  }

  // ============================================================================ navigation
  function focusNodeSoon(id) {
    setTimeout(() => {
      const g = id && S.els && S.els.nodes.get(id);
      if (g) g.focus({ preventScroll: true });
      else el.canvas.focus({ preventScroll: true });
    }, 0);
  }
  function firstNodeId() {
    const g = el.nodes.querySelector('[data-node-id]');
    return g ? g.getAttribute('data-node-id') : null;
  }
  function drill(id, keyboard) {
    const G = S.G;
    if (!G || !G.has(id)) return;
    if (!G.isContainer(id)) { select(id, { tab: true }); return; }
    S.ego = null; S.focus = id; S.expanded.clear(); S.limit = PAGE; S.selected = null; S.selectedEdge = null;
    render({ fit: true }); renderDetails();
    if (keyboard) focusNodeSoon(firstNodeId());
  }
  /** Breadcrumb / up: show `id` and select the branch the view came from. */
  function drillTo(id) {
    const G = S.G, old = S.focus;
    S.ego = null; S.focus = id; S.expanded.clear(); S.limit = PAGE; S.selectedEdge = null;
    render({ fit: true });
    const chain = G.ancestors(old), i = chain.indexOf(id);
    if (i >= 0 && i + 1 < chain.length) { select(chain[i + 1]); return chain[i + 1]; }
    S.selected = null; restyle(); renderDetails();
    return null;
  }
  function up() {
    const G = S.G;
    if (!G) return;
    if (S.ego) { const id = S.ego; S.ego = null; render({ fit: true }); select(id, { center: true }); return; }
    const p = G.parent(S.focus);
    if (p == null) return;
    const came = drillTo(p);
    focusNodeSoon(came);
  }
  function toggleExpand(id) {
    const G = S.G;
    if (!G || !G.has(id)) return;
    if (!G.isContainer(id)) {
      const p = G.parent(id);
      if (p != null && S.expanded.has(p)) { S.expanded.delete(p); render({ fit: true }); select(p); }
      return;
    }
    if (S.ego || (S.drawn && S.drawn.boundary.has(id))) { reveal(id); return; }
    if (S.expanded.has(id)) S.expanded.delete(id); else S.expanded.add(id);
    render({ fit: true });
  }
  function neighbourhood(id) {
    id = id || S.selected;
    if (!S.G || !id || !S.G.has(id)) { toast('Select a node first'); return; }
    S.ego = id; S.limit = PAGE;
    render({ fit: true });
    select(id);
  }
  /** Make `id` visible (its parent becomes the focus unless it is drawn already) and select it. */
  function reveal(id, opts) {
    opts = opts || {};
    const G = S.G;
    if (!G || !G.has(id)) {
      const e = activeEntry();
      if (S.base && e && e.ov && !S.overlayOn && e.ov.nodes.some(n => n.id === id)) {
        S.overlayOn = true; applyOverlay(); renderProposals();
        return reveal(id, opts);
      }
      toast(`${id} is not in the graph`, 'warn');
      return false;
    }
    let accept = nodeAccept();
    if (accept && !G.acceptedChain(id, accept)) {
      S.filters = freshFilters(); buildFilters(); accept = null;
      toast(`Filters were reset to show ${G.get(id).name}`);
    }
    const D = S.drawn, drawn = D && D.ids.has(id) && !D.boundary.has(id);
    if (!drawn) {
      S.ego = null;
      const p = G.parent(id);
      S.focus = p == null ? id : p;
      S.expanded.clear();
      const i = G.visibleUnder(S.focus, S.expanded, accept).indexOf(id);
      S.limit = i >= PAGE ? Math.ceil((i + 1) / PAGE) * PAGE : PAGE;
      render({ fit: true });
    }
    select(id, { center: true, tab: opts.tab, minK: 0.7 });
    if (opts.focusNode) focusNodeSoon(id);
    return true;
  }
  function select(id, opts) {
    opts = opts || {};
    S.selected = id || null; S.selectedEdge = null;
    updateImpact(); restyle(); renderDetails();
    if (opts.tab) showTab('details');
    if (opts.center && id) centerOn(id, opts.minK);
  }

  function updateCrumbs() {
    const ol = clear(el.crumbs), chips = clear(el.chips), G = S.G;
    if (!G) return;
    const chain = G.ancestors(S.focus);
    chain.forEach((id, i) => {
      const n = G.get(id), last = i === chain.length - 1 && !S.ego;
      const label = n.name || id;
      ol.appendChild(h('li', null, last
        ? h('span', { class: 'crumb current', 'aria-current': 'location' }, label)
        : h('button', { type: 'button', class: 'crumb', onclick: () => drillTo(id), title: id }, label)));
    });
    if (S.ego && G.has(S.ego)) {
      ol.appendChild(h('li', null, h('span', { class: 'crumb current ego', 'aria-current': 'location' }, 'Neighbourhood of ' + G.get(S.ego).name,
        h('button', { type: 'button', class: 'chip-x', 'aria-label': 'Close the neighbourhood view', title: 'Close (Esc)', onclick: () => up() }, icon('close')))));
    }
    S.expanded.forEach(id => {
      if (!G.has(id)) return;
      const name = G.get(id).name;
      chips.appendChild(h('span', { class: 'chip' }, h('span', { class: 'chip-label' }, 'expanded: ' + name),
        h('button', { type: 'button', class: 'chip-x', 'aria-label': 'Collapse ' + name, title: 'Collapse', onclick: () => { S.expanded.delete(id); render({ fit: true }); } }, icon('close'))));
    });
  }
  function updateStatus() {
    const G = S.base, D = S.drawn;
    if (!G) {
      el.statusLeft.textContent = 'No graph loaded'; el.statusCap.textContent = ''; el.statusRight.textContent = '';
      el.showMore.hidden = true; el.showAll.hidden = true;
      return;
    }
    const m = G.meta || {};
    el.statusLeft.textContent = `${graphName()} \u00b7 ${plural(S.nodeCount, 'node')} \u00b7 ${plural(G.edges.length, 'edge')}` + (m.rev ? ` \u00b7 ${m.rev}${m.dirty ? '+' : ''}` : '');
    if (D) {
      const more = D.total - D.shown;
      let t = more > 0 ? `Showing ${D.shown} of ${D.total}` : plural(D.total, 'node') + ' here';
      if (D.boundary.size) t += ` + ${D.boundary.size} outside`;
      if (D.hiddenEdges) t += ` \u00b7 ${D.hiddenEdges} lightest edges hidden`;
      el.statusCap.textContent = t;
      el.showMore.hidden = more <= 0; el.showAll.hidden = more <= PAGE;
      if (more > 0) el.showMore.textContent = `Show ${Math.min(PAGE, more)} more`;
    }
    const tm = S.timing, parts = [];
    if (tm.graphTotal != null) parts.push('loaded in ' + fmtMs(tm.graphTotal));
    if (tm.render != null) parts.push('drawn in ' + fmtMs(tm.render));
    el.statusRight.textContent = parts.join(' \u00b7 ');
  }

  // ============================================================================ search
  let hits = [], hitActive = -1, searchTimer = 0;
  function runSearch() {
    const q = el.search.value, G = S.G;
    if (!G || !q.trim()) { closeResults(); return; }
    hits = G.search(q, 30);
    hitActive = hits.length ? 0 : -1;
    renderHits();
  }
  function shortWhere(id) {
    const G = S.G, n = G.get(id);
    if (!n) return id;
    if (n.purl) return n.purl;
    const i = id.indexOf('::');
    if (i >= 0) return id.slice(0, i);
    const p = G.parent(id);
    return p && p !== G.rootId ? p : '';
  }
  function renderHits() {
    const ul = clear(el.results), G = S.G;
    if (!hits.length) ul.appendChild(h('li', { class: 'no-hit', role: 'option', 'aria-disabled': 'true', 'aria-selected': 'false' }, 'No matches'));
    hits.forEach((hit, i) => {
      const n = G.get(hit.id);
      const li = h('li', { id: 'hit-' + i, role: 'option', class: 'hit' + (i === hitActive ? ' active' : ''), 'aria-selected': i === hitActive ? 'true' : 'false', dataset: { nodeId: hit.id } },
        h('span', { class: 'kdot f-' + family(n.kind), 'aria-hidden': 'true' }),
        h('span', { class: 'hit-name' }, n.name), h('span', { class: 'hit-kind' }, n.kind), h('span', { class: 'hit-id' }, shortWhere(hit.id)));
      li.addEventListener('mousedown', ev => { ev.preventDefault(); chooseHit(i); });
      ul.appendChild(li);
    });
    ul.hidden = false;
    el.search.setAttribute('aria-expanded', 'true');
    if (hitActive >= 0) el.search.setAttribute('aria-activedescendant', 'hit-' + hitActive); else el.search.removeAttribute('aria-activedescendant');
  }
  function moveHit(d) {
    if (!hits.length) return;
    hitActive = (hitActive + d + hits.length) % hits.length;
    Array.from(el.results.children).forEach((li, i) => { li.classList.toggle('active', i === hitActive); li.setAttribute('aria-selected', i === hitActive ? 'true' : 'false'); });
    el.search.setAttribute('aria-activedescendant', 'hit-' + hitActive);
    const li = el.results.children[hitActive];
    if (li && li.scrollIntoView) li.scrollIntoView({ block: 'nearest' });
  }
  function chooseHit(i) {
    const hit = hits[i];
    if (!hit) return;
    closeResults();
    reveal(hit.id, { tab: true, focusNode: true });
  }
  function closeResults() {
    el.results.hidden = true;
    el.search.setAttribute('aria-expanded', 'false');
    el.search.removeAttribute('aria-activedescendant');
  }
  function setupSearch() {
    el.search.addEventListener('input', () => { clearTimeout(searchTimer); searchTimer = setTimeout(runSearch, 50); });
    el.search.addEventListener('keydown', ev => {
      if (ev.key === 'ArrowDown') { ev.preventDefault(); if (el.results.hidden) runSearch(); else moveHit(1); }
      else if (ev.key === 'ArrowUp') { ev.preventDefault(); moveHit(-1); }
      else if (ev.key === 'Enter') { ev.preventDefault(); clearTimeout(searchTimer); if (el.results.hidden || !hits.length) runSearch(); if (hits.length) chooseHit(Math.max(0, hitActive)); }
      else if (ev.key === 'Escape') { ev.preventDefault(); if (!el.results.hidden) closeResults(); else { el.search.value = ''; el.search.blur(); } }
    });
    el.search.addEventListener('blur', () => setTimeout(closeResults, 120));
    el.search.addEventListener('focus', () => { if (el.search.value.trim()) runSearch(); });
  }

  // ============================================================================ details panel
  function section(title, ...kids) { return h('section', { class: 'd-sec' }, h('h3', null, title), kids); }
  function nodeLink(id, extraClass) {
    const G = S.G, n = G && G.get(id);
    if (!n) return h('code', { class: 'missing-id', title: 'not in the graph' }, id);
    return h('button', { type: 'button', class: 'node-link' + (extraClass ? ' ' + extraClass : ''), title: id, dataset: { nodeId: id }, onclick: () => reveal(id, { tab: true }) },
      h('span', { class: 'kdot f-' + family(n.kind), 'aria-hidden': 'true' }), h('span', { class: 'nl-name' }, n.name), h('span', { class: 'nl-where' }, shortWhere(id)));
  }
  function copyButton(text) {
    return h('button', { type: 'button', class: 'icon-btn tiny', title: 'Copy the id', 'aria-label': 'Copy the id',
      onclick: () => { if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).then(() => toast('Copied ' + text), () => toast('Could not copy', 'warn')); else toast('Copying needs a secure context', 'warn'); } }, icon('copy'));
  }
  function actionButton(label, ico, fn, title, pressed) {
    return h('button', { type: 'button', class: 'btn small', title: title || label, 'aria-pressed': pressed == null ? null : (pressed ? 'true' : 'false'), onclick: fn }, icon(ico), label);
  }
  function bars(counts, order, swatch) {
    const keys = Object.keys(counts).sort(order || ((a, b) => counts[b] - counts[a]));
    const max = Math.max(1, ...keys.map(k => counts[k]));
    const tb = h('table', { class: 'bars' });
    keys.forEach(k => tb.appendChild(h('tr', null, h('th', { scope: 'row' }, swatch ? swatch(k) : null, k), h('td', { class: 'num' }, counts[k]),
      h('td', { class: 'bar-cell' }, h('span', { class: 'bar-fill', style: `width:${Math.max(2, Math.round(100 * counts[k] / max))}%` })))));
    return tb;
  }
  function renderDetails() {
    const box = clear(el.details), G = S.G;
    if (!G) { box.appendChild(h('div', { class: 'placeholder' }, h('p', null, 'Load a graph to see details here.'))); return; }
    if (S.selectedEdge && S.drawn) {
      const e = S.drawn.edges.find(x => x.key === S.selectedEdge);
      if (e) { edgeDetails(box, e); return; }
    }
    if (!S.selected || !G.has(S.selected)) { overview(box); return; }
    nodeDetails(box, S.selected);
  }
  function overview(box) {
    const G = S.base, m = G.meta || {}, c = m.counts || {}, st = G.stats;
    box.appendChild(h('div', { class: 'd-head' }, h('span', { class: 'kind-badge f-container' }, 'graph'), h('h2', { class: 'd-title' }, graphName())));
    const dl = h('dl', { class: 'facts' });
    const fact = (k, v) => { if (v == null || v === '') return; dl.appendChild(h('dt', null, k)); dl.appendChild(h('dd', null, v)); };
    fact('Format', G.format || 'unknown');
    fact('Root', m.root);
    if (m.rev) fact('Revision', m.rev + (m.branch ? ' on ' + m.branch : '') + (m.dirty ? ' (uncommitted changes)' : ''));
    fact('Generated', m.generatedAt);
    fact('Generator', [m.generator, m.engine].filter(Boolean).join(' \u00b7 '));
    fact('Nodes', String(S.nodeCount));
    fact('Edges', String(G.edges.length));
    if (c.refs) fact('References resolved', `${c.refs - (c.unresolvedRefs || 0)} of ${c.refs} (${Math.round(100 * (c.refs - (c.unresolvedRefs || 0)) / c.refs)}%)`);
    if (S.source) fact('File', S.source);
    box.appendChild(dl);
    box.appendChild(h('p', { class: 'hint' }, 'Select a node for its details. Double-click a box (or press Enter) to open it; Shift-click expands it in place.'));
    box.appendChild(section('Kinds', bars(st.kinds, null, k => h('span', { class: 'kdot f-' + family(k), 'aria-hidden': 'true' }))));
    if (Object.keys(st.relations).length) box.appendChild(section('Relations', bars(st.relations, null, r => lineSwatch('rel-' + relClass(r)))));
    if (Object.keys(st.confidences).length) box.appendChild(section('Confidence', bars(st.confidences, (a, b) => confOrder(a) - confOrder(b), x => lineSwatch('rel-other conf-' + confStyle(x)))));
    if (Object.keys(st.languages).length) box.appendChild(section('Languages', bars(st.languages)));
  }
  function connections(id) {
    const G = S.G, out = new Map(), inc = new Map();
    const container = G.isContainer(id), inside = container ? new Set(G.descendants(id)) : null;
    const ids = inside ? Array.from(inside) : [id];
    const put = (m, k, v) => { const a = m.get(k); if (a) a.push(v); else m.set(k, [v]); };
    ids.forEach(x => {
      G.outEdges(x).forEach(i => { const e = G.edges[i]; if (!inside || !inside.has(e.to)) put(out, e.relation || 'related', e); });
      G.inEdges(x).forEach(i => { const e = G.edges[i]; if (!inside || !inside.has(e.from)) put(inc, e.relation || 'related', e); });
    });
    return { out, inc, container };
  }
  function edgeGroups(groups, dir, selfId) {
    const wrap = h('div', { class: 'edge-groups' });
    Array.from(groups.keys()).sort((a, b) => relOrder(a) - relOrder(b) || U.cmpStr(a, b)).forEach(r => {
      const list = groups.get(r);
      const det = h('details', { class: 'edge-group', open: true }, h('summary', null, lineSwatch('rel-' + relClass(r)), h('span', { class: 'eg-rel' }, r), h('span', { class: 'count' }, list.length)));
      const ul = h('ul', { class: 'edge-items' });
      list.slice(0, 100).forEach(e => ul.appendChild(edgeItem(e, dir, selfId)));
      if (list.length > 100) ul.appendChild(h('li', { class: 'muted small' }, `\u2026 and ${list.length - 100} more`));
      det.appendChild(ul);
      wrap.appendChild(det);
    });
    return wrap;
  }
  function edgeItem(e, dir, selfId) {
    const G = S.G, other = dir === 'out' ? e.to : e.from, innerId = dir === 'out' ? e.from : e.to;
    const meta = h('span', { class: 'edge-meta' });
    if (e._proposal) meta.appendChild(h('span', { class: 'tag ' + (e._proposal === 'remove' ? 'rem' : e._proposal === 'move' ? 'mov' : 'add') }, e._proposal === 'remove' ? 'removed' : e._proposal === 'move' ? 'moved' : 'proposed'));
    else meta.appendChild(h('span', { class: 'tag conf conf-' + confStyle(e.confidence), title: 'confidence of the resolution' }, e.confidence || 'unknown'));
    if (e.count > 1) meta.appendChild(h('span', { class: 'muted' }, '\u00d7' + e.count));
    if (e.line) meta.appendChild(h('span', { class: 'muted' }, 'line ' + e.line));
    if (innerId !== selfId && G.has(innerId)) meta.appendChild(h('button', { type: 'button', class: 'link-btn small', title: innerId, onclick: () => reveal(innerId, { tab: true }) }, (dir === 'out' ? 'from ' : 'to ') + G.get(innerId).name));
    const li = h('li', { class: 'edge-item' }, nodeLink(other), meta);
    if (e.members && e.members.length) li.appendChild(h('div', { class: 'members muted small' }, 'uses ' + e.members.join(', ')));
    return li;
  }
  function nodeDetails(box, id) {
    const G = S.G, n = G.get(id), fam = family(n.kind), marks = activeMarks(), mk = marks && marks.get(id);
    box.appendChild(h('div', { class: 'd-head' }, h('span', { class: 'kind-badge f-' + fam }, n.kind), h('h2', { class: 'd-title' }, n.name)));
    box.appendChild(h('div', { class: 'd-id' }, h('code', null, id), copyButton(id)));
    if (n._ghost === 'missing') box.appendChild(h('p', { class: 'banner rem' }, 'Not in the graph: the proposal refers to it but the code graph has no such node.'));
    else if (n._ghost) box.appendChild(h('p', { class: 'banner add' }, 'Proposed in ' + activeEntry().P.id + ': not in the code yet.'));
    const dl = h('dl', { class: 'facts' });
    const fact = (k, v) => { if (v == null || v === '') return; dl.appendChild(h('dt', null, k)); dl.appendChild(h('dd', null, v)); };
    if (n.path) fact('Location', h('code', null, n.path + (n.line ? ':' + n.line + (n.endLine && n.endLine !== n.line ? '\u2013' + n.endLine : '') : '')));
    fact('Language', n.language);
    if (n.lines) fact('Lines', String(n.lines)); else if (n.loc) fact('Lines of code', String(n.loc));
    const flags = [];
    if (n.exported != null) flags.push(h('span', { class: 'flag ' + (n.exported ? 'on' : 'off') }, n.exported ? 'exported' : 'not exported'));
    if (n.doc != null) flags.push(h('span', { class: 'flag ' + (n.doc ? 'on' : 'off') }, n.doc ? 'documented' : 'no doc comment'));
    if (n.test || isTest(n)) flags.push(h('span', { class: 'flag on' }, 'test code'));
    if (n.implicit) flags.push(h('span', { class: 'flag' }, 'implicit'));
    if (n.overloads) flags.push(h('span', { class: 'flag' }, plural(n.overloads, 'overload')));
    if (flags.length) fact('Flags', h('span', { class: 'flags' }, flags));
    if (n.packageName) fact('Package', n.packageName + (n.ecosystem ? ' (' + n.ecosystem + ')' : ''));
    else if (n.ecosystem) fact('Ecosystem', n.ecosystem);
    if (n.purl) fact('Package URL', h('code', null, n.purl));
    if (n.manifest) fact('Manifest', h('code', null, n.manifest));
    box.appendChild(dl);
    if (n.signature) box.appendChild(section('Signature', h('pre', { class: 'code sig' }, n.signature)));
    if (n.doc && typeof n.doc === 'object' && n.doc.summary) box.appendChild(section('Documentation', md(n.doc.summary)));
    if (mk) {
      const e = activeEntry(), ul = h('ul', { class: 'plain' });
      mk.seqs.forEach((seq, i) => ul.appendChild(h('li', null, h('button', { type: 'button', class: 'link-btn', onclick: () => goToSeq(seq) }, opBadge(mk.ops[i] === 'target' ? 'move' : mk.ops[i]), ` change #${seq}` + (mk.ops[i] === 'target' ? ' (new place)' : '')))));
      box.appendChild(section('In proposal ' + e.P.id, ul));
    }
    const acts = h('div', { class: 'actions' });
    const isBoundary = S.drawn && S.drawn.boundary.has(id);
    if (G.isContainer(id)) {
      acts.appendChild(actionButton('Open', 'open', () => drill(id), 'Show what it contains (Enter, double-click)'));
      if (!isBoundary && !S.ego && S.drawn && S.drawn.ids.has(id)) acts.appendChild(actionButton('Expand here', 'expand', () => toggleExpand(id), 'Expand in place (Shift+Enter, shift-click)'));
    }
    if (!S.drawn || !S.drawn.ids.has(id) || isBoundary) acts.appendChild(actionButton('Show in place', 'target', () => reveal(id), 'Open its parent and select it'));
    acts.appendChild(actionButton('Impact', 'target', () => toggleImpact(), 'What depends on it, by distance (I)', S.impactOn));
    acts.appendChild(actionButton('Neighbourhood', 'share', () => neighbourhood(id), 'Everything connected to it (N)'));
    box.appendChild(acts);
    if (S.impact && S.impact.id === id) box.appendChild(impactSection());
    const kids = G.kids(id);
    if (kids.length) {
      const byKind = {};
      kids.forEach(k => { const kk = G.get(k).kind; byKind[kk] = (byKind[kk] || 0) + 1; });
      box.appendChild(section('Contains', h('p', null, Object.keys(byKind).sort((a, b) => U.kindRank(a) - U.kindRank(b)).map(k => plural(byKind[k], k)).join(', ') + ` (${G.size.get(id) - 1} below in all)`)));
    }
    const con = connections(id);
    const nOut = Array.from(con.out.values()).reduce((a, l) => a + l.length, 0), nIn = Array.from(con.inc.values()).reduce((a, l) => a + l.length, 0);
    const scope = con.container ? ' (from everything inside it)' : '';
    box.appendChild(section(`Outgoing \u00b7 ${nOut}`, nOut ? edgeGroups(con.out, 'out', id) : h('p', { class: 'muted small' }, 'No outgoing edges' + scope + '.'), con.container && nOut ? h('p', { class: 'muted small' }, 'Edges from everything inside it to the rest of the graph.') : null));
    box.appendChild(section(`Incoming \u00b7 ${nIn}`, nIn ? edgeGroups(con.inc, 'in', id) : h('p', { class: 'muted small' }, 'No incoming edges' + scope + '.')));
  }
  function impactSection() {
    const G = S.G, dist = S.impact.dist, byD = {}, list = [];
    let start = 0;
    dist.forEach((d, x) => { if (d === 0) { start++; return; } byD['distance ' + d] = (byD['distance ' + d] || 0) + 1; list.push([x, d]); });
    list.sort((a, b) => a[1] - b[1] || U.cmpStr(G.get(a[0]).name, G.get(b[0]).name));
    const sec = section('Impact', h('p', null, list.length ? `${plural(list.length, 'node')} depend on it, directly or through others (${IMPACT_LABEL}).` : 'Nothing in the graph depends on it.'));
    if (list.length) {
      sec.appendChild(bars(byD, (a, b) => parseInt(a.slice(9), 10) - parseInt(b.slice(9), 10), k => h('span', { class: 'heat-dot heat-' + Math.min(4, parseInt(k.slice(9), 10)), 'aria-hidden': 'true' })));
      const ul = h('ul', { class: 'impact-list' });
      list.slice(0, 60).forEach(([x, d]) => ul.appendChild(h('li', null, h('span', { class: 'heat-dot heat-' + Math.min(4, d), title: 'distance ' + d }), nodeLink(x))));
      if (list.length > 60) ul.appendChild(h('li', { class: 'muted small' }, `\u2026 and ${list.length - 60} more`));
      sec.appendChild(ul);
    }
    if (start > 1) sec.appendChild(h('p', { class: 'muted small' }, `Counted from the node and the ${start - 1} nodes inside it.`));
    return sec;
  }
  const IMPACT_LABEL = U.IMPACT_RELATIONS.join(', ');
  function edgeDetails(box, e) {
    const G = S.G, a = G.get(e.from), b = G.get(e.to);
    box.appendChild(h('div', { class: 'd-head' }, h('span', { class: 'kind-badge f-other' }, e.proposal ? 'proposed' : 'connection'), h('h2', { class: 'd-title' }, `${a.name} \u2192 ${b.name}`)));
    box.appendChild(h('div', { class: 'd-ends' }, nodeLink(e.from), h('span', { class: 'arrow', 'aria-hidden': 'true' }, '\u2192'), nodeLink(e.to)));
    const dl = h('dl', { class: 'facts' });
    dl.appendChild(h('dt', null, 'Edges')); dl.appendChild(h('dd', null, String(e.n) + (e.w > e.n ? ` (${e.w} references)` : '')));
    dl.appendChild(h('dt', null, 'Relations')); dl.appendChild(h('dd', null, Object.keys(e.rel).map(k => `${k} ${e.rel[k]}`).join(', ')));
    dl.appendChild(h('dt', null, 'Confidence')); dl.appendChild(h('dd', null, Object.keys(e.conf).map(k => `${k} ${e.conf[k]}`).join(', ')));
    box.appendChild(dl);
    if (e.n > 1 || e.from !== (G.edges[e.items[0]] || {}).from || e.to !== (G.edges[e.items[0]] || {}).to) box.appendChild(h('p', { class: 'hint' }, 'Edges between nodes inside these boxes, rolled up to what is drawn.'));
    const ul = h('ul', { class: 'edge-items' });
    e.items.forEach(i => {
      const x = G.edges[i];
      ul.appendChild(h('li', { class: 'edge-item' }, h('span', { class: 'pair' }, nodeLink(x.from), h('span', { class: 'arrow', 'aria-hidden': 'true' }, '\u2192'), nodeLink(x.to)),
        h('span', { class: 'edge-meta' }, h('span', { class: 'tag' }, x.relation), x._proposal ? h('span', { class: 'tag ' + (x._proposal === 'remove' ? 'rem' : 'add') }, x._proposal === 'remove' ? 'removed' : 'proposed') : h('span', { class: 'tag conf conf-' + confStyle(x.confidence) }, x.confidence || 'unknown'), x.line ? h('span', { class: 'muted' }, 'line ' + x.line) : null)));
    });
    if (e.n > e.items.length) ul.appendChild(h('li', { class: 'muted small' }, `\u2026 and ${e.n - e.items.length} more`));
    box.appendChild(section('Edges', ul));
  }

  // ============================================================================ proposals panel
  function statusBadge(st) { return h('span', { class: 'status s-' + String(st).replace(/[^a-z]/gi, '') }, st); }
  function opBadge(op) { return h('span', { class: 'op op-' + String(op).replace(/[^a-z_]/gi, '') }, OP_LABEL[op] || op); }
  function short(id) {
    if (!id) return '';
    const i = id.indexOf('::');
    if (i >= 0) return id.slice(i + 2);
    return U.baseName(id) || id;
  }
  function decisionIcon(d) {
    if (!d || !d.decision) return h('span', { class: 'dicon none', title: 'not reviewed' }, h('span', { class: 'sr-only' }, 'not reviewed'));
    const map = { accept: ['check', 'accepted'], reject: ['x', 'rejected'], comment: ['comment', 'commented'] }, m = map[d.decision];
    return h('span', { class: 'dicon d-' + d.decision, title: m[1] + (d.comment ? ': ' + d.comment : '') }, icon(m[0]), h('span', { class: 'sr-only' }, m[1]));
  }
  function progressBar(p) {
    const pct = x => p.total ? (100 * x / p.total).toFixed(1) + '%' : '0%';
    return h('span', { class: 'pbar', role: 'img', 'aria-label': `${p.accept} accepted, ${p.reject} rejected, ${p.total - p.done} open` },
      h('span', { class: 'pbar-acc', style: 'width:' + pct(p.accept) }), h('span', { class: 'pbar-rej', style: 'width:' + pct(p.reject) }));
  }
  function chips(list, cls) { return h('span', { class: 'chips-inline' }, list.map(x => h('span', { class: 'idchip' + (cls ? ' ' + cls : '') }, x))); }
  function changeTarget(c) {
    if (c.edge) return `${short(c.edge.from)} \u2192 ${short(c.edge.to)}`;
    return short(c.node) + (c.to ? ' \u2192 ' + short(c.to) : c.toParent ? ' \u2192 ' + short(c.toParent) : '');
  }
  function renderProposals() {
    const list = clear(el.plist), doc = el.pdoc, keep = $('#panel-proposals').scrollTop;
    clear(doc);
    $('#proposal-count').textContent = S.proposals.length ? String(S.proposals.length) : '';
    if (!S.proposals.length) {
      list.appendChild(h('div', { class: 'placeholder' }, h('p', null, 'No proposal loaded.'),
        h('p', { class: 'muted small' }, 'Open a proposal (docs/proposals/*.json) with the graph to see its changes on the graph, read its design and review it.')));
      updateChangeTab();
      return;
    }
    const ul = h('ul', { class: 'plist' });
    S.proposals.forEach((e, i) => {
      const p = AA.proposal.progress(e.P, e.review), on = i === S.active;
      ul.appendChild(h('li', null, h('button', { type: 'button', class: 'pcard' + (on ? ' active' : ''), 'aria-pressed': on ? 'true' : 'false', onclick: () => activate(i), title: e.name || e.P.id },
        h('span', { class: 'pcard-top' }, h('span', { class: 'pid' }, e.P.id), statusBadge(e.P.status), e.P.legacy ? h('span', { class: 'tag legacy' }, 'codeatlas') : null, !e.saved ? h('span', { class: 'unsaved', title: 'review not saved' }, '\u25cf') : null),
        h('span', { class: 'ptitle' }, e.P.title),
        h('span', { class: 'pprog' }, progressBar(p), h('span', { class: 'pprog-text' }, `${p.done}/${p.total} decided`)))));
    });
    list.appendChild(ul);
    const e = activeEntry();
    if (e) proposalDoc(doc, e);
    updateChangeTab();
    $('#panel-proposals').scrollTop = keep;
  }
  function proposalDoc(doc, e) {
    const P = e.P, ov = e.ov, prog = AA.proposal.progress(P, e.review);
    doc.appendChild(h('div', { class: 'pd-head' }, h('h2', null, P.title),
      h('p', { class: 'pd-meta' }, h('span', { class: 'pid' }, P.id), statusBadge(P.status), P.author ? h('span', null, 'by ' + P.author) : null, P.created ? h('span', null, P.created) : null,
        P.base.rev ? h('span', { title: 'base revision' }, 'base ' + P.base.rev + (P.base.branch ? ' (' + P.base.branch + ')' : '')) : null)));
    // review bar
    const saveFolder = S.folder ? h('button', { type: 'button', class: 'btn small', id: 'save-review-folder', onclick: saveReviewToFolder, title: 'Write docs/proposals/' + reviewFileName(e) + ' (asks for write permission)' }, icon('folder'), 'Save to folder') : null;
    doc.appendChild(h('div', { class: 'review-bar' },
      h('div', { class: 'rb-prog' }, progressBar(prog), h('span', { class: 'rb-text', id: 'review-progress' }, `${prog.done} of ${prog.total} decided`, h('span', { class: 'muted' }, ` \u00b7 ${prog.accept} accepted \u00b7 ${prog.reject} rejected` + (prog.comment ? ` \u00b7 ${prog.comment} commented` : '')))),
      h('div', { class: 'rb-actions' },
        h('button', { type: 'button', class: 'btn small primary', id: 'save-review', onclick: saveReview, title: 'Download ' + reviewFileName(e) }, icon('download'), 'Save review'), saveFolder)));
    const ovBox = h('input', { type: 'checkbox', id: 'overlay-on' });
    ovBox.checked = S.overlayOn;
    ovBox.disabled = !S.base;
    ovBox.addEventListener('change', () => { S.overlayOn = ovBox.checked; applyOverlay(); render({ fit: true }); renderProposals(); renderChange(); renderDetails(); });
    doc.appendChild(h('label', { class: 'check overlay-toggle', for: 'overlay-on' }, ovBox, h('span', { class: 'check-label' }, 'Show the changes on the graph')));
    if (P.legacy) doc.appendChild(h('p', { class: 'banner warn' }, icon('alert'), h('span', null, h('strong', null, 'CodeAtlas proposal (codeatlas.proposal/v1).'), ' Its changes embed code; it is shown as written. Convert it with propose-import.sh for an LLD.')));
    if (!S.base) doc.appendChild(h('p', { class: 'banner info' }, 'Load the graph to place the changes and check their references.'));
    else if (P.base.rev && S.base.meta && S.base.meta.rev && String(S.base.meta.rev).indexOf(P.base.rev) !== 0 && P.base.rev.indexOf(String(S.base.meta.rev)) !== 0 && P.base.rev !== 'HEAD')
      doc.appendChild(h('p', { class: 'banner info' }, `Written against ${P.base.rev}; the graph is of ${S.base.meta.rev}.`));
    const warns = (ov ? ov.warnings.map(w => ({ seq: w.seq, msg: w.msg })) : []).concat(P.warnings.map(m => ({ seq: null, msg: m })));
    if (warns.length) {
      const ul = h('ul', { class: 'warn-list' });
      warns.forEach(w => ul.appendChild(h('li', null, w.seq ? h('button', { type: 'button', class: 'link-btn', onclick: () => goToSeq(w.seq) }, '#' + w.seq) : null, ' ', w.msg)));
      doc.appendChild(h('details', { class: 'warnings', open: warns.length <= 5 }, h('summary', null, icon('alert'), ' ', plural(warns.length, 'warning')), ul));
    }
    // intent
    const I = P.intent, intent = h('section', { class: 'pd-sec' }, h('h3', null, 'Intent'));
    if (I.summary) intent.appendChild(md(I.summary, 'lead'));
    if (I.why) intent.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Why'), md(I.why)));
    if (I.approach) intent.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Approach'), md(I.approach)));
    if (I.requirements.length) intent.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Requirements'), chips(I.requirements, 'req')));
    if (I.use_cases.length) intent.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Use cases'), chips(I.use_cases, 'uc')));
    if (I.non_goals.length) intent.appendChild(h('div', { class: 'kv' }, h('h4', null, P.legacy ? 'Out of scope' : 'Non-goals'), h('ul', null, I.non_goals.map(x => inline(h('li'), x)))));
    doc.appendChild(intent);
    // plan
    const PL = P.plan, plan = h('section', { class: 'pd-sec' }, h('h3', null, 'Plan'));
    if (PL.steps.length) {
      const ol = h('ol', { class: 'steps' });
      PL.steps.forEach(st => ol.appendChild(h('li', null, h('div', { class: 'step-head' }, h('span', { class: 'idchip' }, st.id), h('strong', null, st.title)),
        st.detail ? md(st.detail, 'small') : null,
        st.seqs && st.seqs.length ? h('div', { class: 'step-changes' }, st.seqs.map(q => h('button', { type: 'button', class: 'seqchip', onclick: () => goToSeq(q), title: 'Go to change #' + q }, '#' + q))) : null)));
      plan.appendChild(h('h4', null, 'Steps')); plan.appendChild(ol);
    }
    if (PL.risks.length) {
      plan.appendChild(h('h4', null, 'Risks'));
      plan.appendChild(h('ul', { class: 'risks' }, PL.risks.map(r => h('li', null, inline(h('span', { class: 'risk' }), r.risk), r.mitigation ? h('span', { class: 'mitigation' }, h('span', { class: 'sr-only' }, 'Mitigation: '), inline(h('span'), r.mitigation)) : null))));
    }
    if (PL.tests.length) {
      plan.appendChild(h('h4', null, 'Tests'));
      plan.appendChild(h('ul', { class: 'tests' }, PL.tests.map(t => h('li', { class: 'test' },
        h('div', { class: 'test-head' }, h('span', { class: 'idchip' }, t.id), t.level ? h('span', { class: 'tag' }, t.level) : null, t.verifies.length ? h('span', { class: 'verifies' }, 'verifies ', chips(t.verifies, 'req')) : null),
        t.given || t.when || t.then ? h('dl', { class: 'gwt' }, t.given ? [h('dt', null, 'Given'), h('dd', null, t.given)] : null, t.when ? [h('dt', null, 'When'), h('dd', null, t.when)] : null, t.then ? [h('dt', null, 'Then'), h('dd', null, t.then)] : null) : null,
        t.text ? md(t.text, 'small') : null))));
    }
    if (PL.rollout) plan.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Rollout'), md(PL.rollout)));
    if (PL.open_questions.length) plan.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Open questions'), h('ul', null, PL.open_questions.map(x => inline(h('li'), x)))));
    if (PL.alternatives.length) plan.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Alternatives'), h('ul', null, PL.alternatives.map(x => inline(h('li'), x)))));
    doc.appendChild(plan);
    // changes
    const changes = h('section', { class: 'pd-sec' }, h('h3', null, `Changes \u00b7 ${P.changes.length}`));
    const ol = h('ol', { class: 'clist', id: 'change-list' });
    P.changes.forEach((c, i) => {
      const d = e.review.decisions.get(c.seq), on = i === S.current;
      ol.appendChild(h('li', null, h('button', { type: 'button', class: 'citem' + (on ? ' active' : ''), 'aria-current': on ? 'true' : null, dataset: { seq: String(c.seq) }, onclick: () => goToChange(i, { reveal: true, tab: true }) },
        h('span', { class: 'cseq' }, '#' + c.seq), opBadge(c.op), h('span', { class: 'ctarget', title: c.edge ? c.edge.from + ' \u2192 ' + c.edge.to : c.node }, changeTarget(c)), decisionIcon(d))));
    });
    changes.appendChild(ol);
    doc.appendChild(changes);
  }
  function updateChangeTab() {
    const tab = $('#tab-change'), e = activeEntry();
    tab.disabled = !e;
    $('#change-count').textContent = e && e.P.changes.length ? `${Math.min(S.current + 1, e.P.changes.length)}/${e.P.changes.length}` : '';
    if (!e && tab.getAttribute('aria-selected') === 'true') showTab('details');
  }
  function activate(i) {
    if (i === S.active) { goToChange(S.current, { reveal: true, tab: true }); return; }
    S.active = i; S.current = 0;
    applyOverlay(); render({ fit: true }); renderProposals();
    goToChange(0, { reveal: true, tab: true });
  }

  // ============================================================================ change panel (LLD + review)
  function changeTitle(c) {
    if (c.edge) return `${c.edge.relation} edge`;
    const n = c.node && S.G && S.G.get(c.node);
    return (c.kind || (n && n.kind) || 'node') + ' ' + short(c.node);
  }
  function renderChange() {
    const box = clear(el.change), e = activeEntry();
    updateChangeTab();
    if (!e) { box.appendChild(h('div', { class: 'placeholder' }, h('p', null, 'No proposal is active.'))); return; }
    const P = e.P, c = P.changes[S.current];
    if (!c) { box.appendChild(h('div', { class: 'placeholder' }, h('p', null, 'This proposal has no changes.'))); return; }
    const n = P.changes.length, d = e.review.decisions.get(c.seq) || { decision: '', comment: '' };
    const prog = AA.proposal.progress(P, e.review);
    box.appendChild(h('div', { class: 'c-nav' },
      h('button', { type: 'button', class: 'icon-btn', id: 'prev-change', title: 'Previous change (K or \u2190)', 'aria-label': 'Previous change', disabled: S.current === 0, onclick: () => step(-1) }, icon('prev')),
      h('span', { class: 'c-pos' }, `Change ${S.current + 1} of ${n}`),
      h('button', { type: 'button', class: 'icon-btn', id: 'next-change', title: 'Next change (J or \u2192)', 'aria-label': 'Next change', disabled: S.current >= n - 1, onclick: () => step(1) }, icon('next')),
      h('span', { class: 'c-prog', id: 'change-progress', title: `${prog.done} of ${prog.total} decided` }, progressBar(prog), `${prog.done}/${prog.total}`)));
    box.appendChild(h('div', { class: 'c-head' }, h('span', { class: 'cseq' }, '#' + c.seq), opBadge(c.op), h('h2', { class: 'c-title' }, changeTitle(c))));
    // where
    const where = h('div', { class: 'c-where' });
    if (c.edge) where.appendChild(h('div', { class: 'd-ends' }, nodeLink(c.edge.from), h('span', { class: 'arrow' }, c.edge.relation + ' \u2192'), nodeLink(c.edge.to)));
    else if (c.node) {
      where.appendChild(h('div', { class: 'c-node' }, nodeLink(c.node), copyButton(c.node)));
      if (c.to || c.toParent) where.appendChild(h('div', { class: 'c-node' }, h('span', { class: 'muted' }, c.op === 'rename' ? 'renamed to ' : 'moved to '), nodeLink(c.to || c.toParent)));
    }
    const stp = c.step && P.plan.steps.find(x => x.id === c.step);
    if (c.step) where.appendChild(h('p', { class: 'c-step muted small' }, 'Step ', h('span', { class: 'idchip' }, c.step), stp ? ' ' + stp.title : ''));
    box.appendChild(where);
    if (c.rationale) box.appendChild(h('div', { class: 'c-rationale' }, md(c.rationale)));
    box.appendChild(decisionBox(e, c, d));
    const ws = e.ov ? e.ov.warnings.filter(w => w.seq === c.seq) : [];
    if (ws.length) box.appendChild(h('ul', { class: 'warn-list c-warn' }, ws.map(w => h('li', null, icon('alert'), ' ', w.msg))));
    if (c.lld) box.appendChild(lldSection(e, c));
    else if (!c.code && (c.op === 'add' || c.op === 'modify')) box.appendChild(h('p', { class: 'muted small' }, 'No LLD for this change.'));
    if (c.patch) {
      const dl = h('dl', { class: 'facts' });
      Object.keys(c.patch).forEach(k => { dl.appendChild(h('dt', null, k)); dl.appendChild(h('dd', null, h('code', null, typeof c.patch[k] === 'string' ? c.patch[k] : JSON.stringify(c.patch[k])))); });
      box.appendChild(section('Patch', dl));
    }
    if (c.code) box.appendChild(legacyCode(c.code));
  }
  function decisionBox(e, c, d) {
    const wrap = h('section', { class: 'decision', 'aria-label': 'Review of this change' });
    const btn = (kind, label, key, ico) => h('button', { type: 'button', class: 'btn dec dec-' + kind, id: 'dec-' + kind, 'aria-pressed': d.decision === kind ? 'true' : 'false', title: `${label} (${key})`, onclick: () => decide(kind) }, icon(ico), h('span', null, label), h('kbd', null, key));
    const row = h('div', { class: 'dec-row' }, btn('accept', 'Accept', 'A', 'check'), btn('reject', 'Reject', 'X', 'x'));
    if (d.decision) row.appendChild(h('button', { type: 'button', class: 'link-btn small', onclick: () => decide('') }, 'clear'));
    wrap.appendChild(row);
    const ta = h('textarea', { id: 'comment', rows: '2', placeholder: 'Comment (C) \u2014 Ctrl+Enter or Esc to finish', 'aria-label': 'Comment on change #' + c.seq });
    ta.value = d.comment || '';
    ta.addEventListener('input', () => setComment(c.seq, ta.value));
    ta.addEventListener('keydown', ev => {
      if (ev.key === 'Escape' || (ev.key === 'Enter' && (ev.ctrlKey || ev.metaKey))) { ev.preventDefault(); ev.stopPropagation(); ta.blur(); el.change.focus({ preventScroll: true }); }
    });
    wrap.appendChild(ta);
    return wrap;
  }
  function lldSection(e, c) {
    const L = c.lld, ov = e.ov, sec = h('section', { class: 'lld' }, h('h3', null, 'Low-level design'));
    if (L.signature) sec.appendChild(h('pre', { class: 'code sig' }, L.signature));
    const contract = (title, list, cls) => h('div', { class: 'contract ' + cls }, h('h4', null, title), list.length ? h('ul', null, list.map(x => inline(h('li'), x))) : h('p', { class: 'muted small' }, '\u2014'));
    if (L.requires.length || L.ensures.length || L.raises.length)
      sec.appendChild(h('div', { class: 'contracts' }, contract('Requires', L.requires, 'pre'), contract('Ensures', L.ensures, 'post'), contract('Raises', L.raises, 'err')));
    if (L.pdl.length) {
      const res = (ov && ov.parsed.get(c.seq)) || AA.pdl.parse(L.pdl);
      const seg = (view, label) => h('button', { type: 'button', class: 'seg', 'aria-pressed': S.pdlView === view ? 'true' : 'false', onclick: () => { S.pdlView = view; renderChange(); } }, label);
      sec.appendChild(h('div', { class: 'pdl-bar' }, h('h4', null, 'Logic (PDL)'), h('div', { class: 'segs', role: 'group', 'aria-label': 'Show the logic as' }, seg('diagram', 'Diagram'), seg('text', 'Text'))));
      if (S.pdlView === 'text') {
        const pre = h('pre', { class: 'code pdl-text', 'aria-label': 'PDL' });
        AA.pdl.toText(L.pdl).split('\n').forEach((line, i) => pre.appendChild(h('span', { class: 'pl' }, h('span', { class: 'ln', 'aria-hidden': 'true' }, String(i + 1)), line + '\n')));
        sec.appendChild(pre);
      } else {
        sec.appendChild(AA.pdl.render(res.tree, {
          resolve: t => (ov ? ov.resolve(t) : { status: 'unresolved' }),
          onNavigate: id => reveal(id, { tab: false }),
          label: (id, t) => (t.indexOf('::') >= 0 ? t.slice(t.indexOf('::') + 2) : t)
        }));
      }
      const refs = ov && ov.refs.get(c.seq);
      if (refs && refs.length) {
        const ul = h('ul', { class: 'refs' });
        refs.forEach(r => {
          let state;
          if (r.status === 'ok') state = h('span', { class: 'tag ' + (r.existing ? '' : 'add') }, r.existing ? 'existing edge' : (c.op === 'add' || c.op === 'modify') ? 'proposed edge' : 'resolved');
          else if (r.status === 'ambiguous') state = h('span', { class: 'tag warn', title: r.candidates.join('\n') }, `ambiguous (${r.candidates.length})`);
          else state = h('span', { class: 'tag rem' }, 'not found');
          ul.appendChild(h('li', null, h('span', { class: 'ref-kw' }, r.kind === 'new' ? 'NEW' : 'CALL'), r.status === 'ok' ? nodeLink(r.id) : h('code', null, r.target), state, h('span', { class: 'muted small' }, 'line ' + r.line)));
        });
        sec.appendChild(h('details', { class: 'refs-box', open: refs.some(r => r.status !== 'ok') }, h('summary', null, `References \u00b7 ${refs.length}`), ul));
      }
    }
    if (L.notes) sec.appendChild(h('div', { class: 'kv' }, h('h4', null, 'Notes'), md(L.notes)));
    return sec;
  }
  function legacyCode(code) {
    const sec = h('section', { class: 'legacy' }, h('p', { class: 'banner warn', role: 'note' }, icon('alert'), h('span', null, h('strong', null, 'legacy format: embedded code'), ' \u2014 shown as written. An AAstack proposal describes the design instead (signature, contracts, PDL).')));
    if (code.language) sec.appendChild(h('p', { class: 'muted small' }, 'Language: ' + code.language));
    if (code.diff) {
      const pre = h('pre', { class: 'code diff' });
      String(code.diff).split('\n').forEach(l => pre.appendChild(h('span', { class: l[0] === '+' ? 'd-add' : l[0] === '-' ? 'd-del' : l.slice(0, 2) === '@@' ? 'd-hunk' : null }, l + '\n')));
      sec.appendChild(pre);
    }
    if (code.before) { sec.appendChild(h('h4', null, 'Before')); sec.appendChild(h('pre', { class: 'code' }, String(code.before))); }
    if (code.after) { sec.appendChild(h('h4', null, code.before || code.diff ? 'After' : 'Code')); sec.appendChild(h('pre', { class: 'code' }, String(code.after))); }
    return sec;
  }

  function goToChange(i, opts) {
    opts = opts || {};
    const e = activeEntry();
    if (!e) return;
    const n = e.P.changes.length;
    S.current = n ? clamp(i, 0, n - 1) : 0;
    renderChange();
    if (opts.tab) showTab('change');
    const c = e.P.changes[S.current];
    if (c && opts.reveal) revealChange(c); else restyle();
    markCurrent();
  }
  function markCurrent() {
    const list = $('#change-list');
    if (!list) return;
    Array.from(list.querySelectorAll('.citem')).forEach((b, i) => {
      b.classList.toggle('active', i === S.current);
      if (i === S.current) { b.setAttribute('aria-current', 'true'); if (b.scrollIntoView) b.scrollIntoView({ block: 'nearest' }); } else b.removeAttribute('aria-current');
    });
  }
  function revealChange(c) {
    const id = c.edge ? c.edge.from : c.node;
    if (S.G && id && S.G.has(id)) reveal(id, { tab: false });
    else restyle();
  }
  function step(d) {
    const e = activeEntry();
    if (!e || !e.P.changes.length) return;
    const i = clamp(S.current + d, 0, e.P.changes.length - 1);
    if (i !== S.current) goToChange(i, { reveal: true, tab: true });
  }
  function goToSeq(seq) {
    const e = activeEntry();
    if (!e) return;
    const i = e.P.changes.findIndex(c => c.seq === seq);
    if (i >= 0) goToChange(i, { reveal: true, tab: true });
  }
  function decide(kind) {
    const e = activeEntry();
    if (!e) return;
    const c = e.P.changes[S.current];
    if (!c) return;
    const d = e.review.decisions.get(c.seq) || { decision: '', comment: '' };
    d.decision = kind || (d.comment && d.comment.trim() ? 'comment' : '');
    e.review.decisions.set(c.seq, d);
    e.saved = false;
    renderProposals();
    if ((kind === 'accept' || kind === 'reject') && S.current < e.P.changes.length - 1) goToChange(S.current + 1, { reveal: true, tab: true });
    else { renderChange(); restyle(); }
    const p = AA.proposal.progress(e.P, e.review);
    toast(`${kind === 'accept' ? 'Accepted' : kind === 'reject' ? 'Rejected' : 'Cleared'} #${c.seq} \u00b7 ${p.done} of ${p.total} decided`);
  }
  function setComment(seq, text) {
    const e = activeEntry();
    if (!e) return;
    const d = e.review.decisions.get(seq) || { decision: '', comment: '' };
    d.comment = text;
    if (!d.decision || d.decision === 'comment') d.decision = text.trim() ? 'comment' : '';
    e.review.decisions.set(seq, d);
    e.saved = false;
    // refresh the decision icon and progress without rebuilding the panel being typed in
    const item = document.querySelector(`#change-list .citem[data-seq="${seq}"]`);
    if (item) { const old = item.querySelector('.dicon'); if (old) old.replaceWith(decisionIcon(d)); }
  }
  function focusComment() {
    const e = activeEntry();
    if (!e) return;
    showTab('change');
    const ta = $('#comment');
    if (ta) { ta.focus(); ta.scrollIntoView({ block: 'nearest' }); }
  }
  const reviewFileName = e => String(e.P.id).replace(/[^A-Za-z0-9._-]+/g, '-') + '.review.json';
  const reviewText = e => JSON.stringify(AA.proposal.reviewJson(e.P, e.review), null, 2) + '\n';
  function download(name, text) {
    const url = URL.createObjectURL(new Blob([text], { type: 'application/json' }));
    const a = h('a', { href: url, download: name, hidden: true });
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 5000);
  }
  function saveReview() {
    const e = activeEntry();
    if (!e) return;
    download(reviewFileName(e), reviewText(e));
    e.saved = true; renderProposals();
    toast('Review downloaded as ' + reviewFileName(e) + ' \u2014 put it in docs/proposals/');
  }
  async function saveReviewToFolder() {
    const e = activeEntry(), dir = S.folder;
    if (!e || !dir) return;
    try {
      let perm = dir.queryPermission ? await dir.queryPermission({ mode: 'readwrite' }) : 'prompt';
      if (perm !== 'granted' && dir.requestPermission) perm = await dir.requestPermission({ mode: 'readwrite' });
      if (perm !== 'granted') { toast('Write permission was not given; nothing was saved', 'warn'); return; }
      const docs = await dir.getDirectoryHandle('docs', { create: true });
      const props = await docs.getDirectoryHandle('proposals', { create: true });
      const fh = await props.getFileHandle(reviewFileName(e), { create: true });
      const w = await fh.createWritable();
      await w.write(reviewText(e)); await w.close();
      e.saved = true; renderProposals();
      toast('Saved docs/proposals/' + reviewFileName(e));
    } catch (err) { toast('Could not save the review: ' + err.message, 'error'); }
  }

  // ============================================================================ tabs, panels, legend, keys
  function setupTabs(group) {
    const tabs = group.map(id => $('#' + id));
    tabs.forEach((t, i) => {
      t.addEventListener('click', () => selectTab(tabs, t));
      t.addEventListener('keydown', ev => {
        if (ev.key !== 'ArrowRight' && ev.key !== 'ArrowLeft') return;
        ev.preventDefault(); ev.stopPropagation();
        let j = i;
        do { j = (j + (ev.key === 'ArrowRight' ? 1 : -1) + tabs.length) % tabs.length; } while (tabs[j].disabled && j !== i);
        selectTab(tabs, tabs[j]); tabs[j].focus();
      });
    });
  }
  function selectTab(tabs, tab) {
    if (tab.disabled) return;
    tabs.forEach(t => {
      const on = t === tab;
      t.setAttribute('aria-selected', on ? 'true' : 'false');
      t.tabIndex = on ? 0 : -1;
      $('#' + t.getAttribute('aria-controls')).hidden = !on;
    });
  }
  function showTab(name) {
    if (name === 'details') selectTab([$('#tab-details'), $('#tab-change')], $('#tab-details'));
    else if (name === 'change' && !$('#tab-change').disabled) selectTab([$('#tab-details'), $('#tab-change')], $('#tab-change'));
    const panel = $('#inspector');
    if (document.body.classList.contains('no-right') && window.innerWidth >= 900) return;
    if (panel && window.innerWidth < 900 && (name === 'change' || name === 'details') && document.body.classList.contains('narrow-open-right')) return;
  }
  function setupPanels() {
    const toggle = (btn, cls) => {
      btn.addEventListener('click', () => {
        const hidden = document.body.classList.toggle(cls);
        btn.setAttribute('aria-expanded', hidden ? 'false' : 'true');
        if (window.innerWidth < 900) {   // narrow screens: panels are overlays, one at a time
          const other = cls === 'no-left' ? 'no-right' : 'no-left';
          if (!hidden) { document.body.classList.add(other); $(other === 'no-left' ? '#toggle-left' : '#toggle-right').setAttribute('aria-expanded', 'false'); }
        }
        setTimeout(() => { if (S.drawn) fitView(); }, 260);
      });
    };
    toggle($('#toggle-left'), 'no-left');
    toggle($('#toggle-right'), 'no-right');
    if (window.innerWidth < 900) {
      document.body.classList.add('no-left', 'no-right');
      $('#toggle-left').setAttribute('aria-expanded', 'false'); $('#toggle-right').setAttribute('aria-expanded', 'false');
    }
  }
  function lineSwatch(cls) {
    const svg = s('svg', { class: 'swatch ' + cls, viewBox: '0 0 28 10', width: 28, height: 10, 'aria-hidden': 'true' });
    s('path', { class: 'line', d: 'M1 5H27' }, svg);
    return svg;
  }
  function buildDefs() {
    const d = clear(el.defs);
    const list = RELATIONS.concat(['other']).map(r => ({ id: 'ah-' + r, cls: 'rel-' + r, hollow: r === 'extends' || r === 'implements', open: r === 'imports' || r === 'depends_on' }))
      .concat([{ id: 'ah-p-add', cls: 'p-add' }, { id: 'ah-p-remove', cls: 'p-remove' }, { id: 'ah-p-move', cls: 'p-move', open: true }]);
    list.forEach(k => {
      const m = s('marker', { id: k.id, viewBox: '0 0 10 10', refX: k.open ? 8.5 : 9.2, refY: 5, markerWidth: 9, markerHeight: 9, markerUnits: 'userSpaceOnUse', orient: 'auto' }, d);
      if (k.open) s('path', { class: 'ah open ' + k.cls, d: 'M1.5 1.5 8.5 5 1.5 8.5' }, m);
      else s('path', { class: 'ah ' + (k.hollow ? 'hollow ' : '') + k.cls, d: k.hollow ? 'M1 1 9.2 5 1 9z' : 'M0 0 10 5 0 10z' }, m);
    });
  }
  function buildLegend() {
    const body = clear($('#legend-body'));
    const nodes = h('div', { class: 'lg-col' }, h('h4', null, 'Nodes'));
    ['container', 'file', 'module', 'class', 'iface', 'type', 'func', 'field', 'var'].forEach(f => {
      const svg = s('svg', { class: 'lg-shape', viewBox: '-22 -10 44 20', width: 44, height: 20, 'aria-hidden': 'true' });
      const g = s('g', { class: 'node f-' + f }, svg);
      shape(f, 40, 16, g);
      nodes.appendChild(h('div', { class: 'lg-row' }, svg, h('span', null, FAMILY_LABEL[f])));
    });
    const edges = h('div', { class: 'lg-col' }, h('h4', null, 'Edges'));
    RELATIONS.forEach(r => edges.appendChild(h('div', { class: 'lg-row' }, lineSwatch('rel-' + r), h('span', null, r))));
    edges.appendChild(h('h4', null, 'Confidence'));
    [['solid', 'local, import, resolved, manifest, external'], ['dashed', 'scoped, unique'], ['dotted', 'ambiguous']].forEach(([st, label]) =>
      edges.appendChild(h('div', { class: 'lg-row' }, lineSwatch('rel-other conf-' + st), h('span', null, label))));
    const prop = h('div', { class: 'lg-col' }, h('h4', null, 'Proposal'));
    const mini = (cls, label) => {
      const svg = s('svg', { class: 'lg-shape', viewBox: '-22 -10 44 20', width: 44, height: 20, 'aria-hidden': 'true' });
      const g = s('g', { class: 'node f-func ' + cls }, svg);
      shape('func', 40, 16, g);
      if (cls.indexOf('op-remove') >= 0) s('line', { class: 'strike', x1: -12, x2: 12, y1: 0, y2: 0 }, g);
      prop.appendChild(h('div', { class: 'lg-row' }, svg, h('span', null, label)));
    };
    mini('ghost ghost-add op-add', 'added (ghost)');
    mini('op-modify', 'modified');
    mini('op-remove', 'removed');
    mini('op-move', 'moved / renamed');
    prop.appendChild(h('div', { class: 'lg-row' }, lineSwatch('prop prop-add'), h('span', null, 'proposed edge')));
    prop.appendChild(h('div', { class: 'lg-row' }, lineSwatch('prop prop-remove'), h('span', null, 'removed edge')));
    prop.appendChild(h('div', { class: 'lg-row' }, lineSwatch('prop prop-move'), h('span', null, 'move: old \u2192 new')));
    const heat = h('div', { class: 'lg-col lg-heat' }, h('h4', null, 'Impact distance'),
      h('div', { class: 'lg-row' }, [0, 1, 2, 3, 4].map(i => h('span', { class: 'heat-dot heat-' + i, title: i === 0 ? 'the node' : i === 4 ? '4 or more' : 'distance ' + i })), h('span', null, '0 \u2026 4+')));
    body.appendChild(nodes); body.appendChild(edges); body.appendChild(h('div', { class: 'lg-col' }, prop, heat));
  }
  function isTyping(t) { return !!t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)); }
  function setupKeys() {
    document.addEventListener('keydown', ev => {
      if (ev.defaultPrevented) return;
      const t = ev.target;
      if ((ev.ctrlKey || ev.metaKey) && (ev.key === 'k' || ev.key === 'K')) { ev.preventDefault(); if (!el.search.disabled) { el.search.focus(); el.search.select(); } return; }
      if (ev.ctrlKey || ev.metaKey || ev.altKey || isTyping(t)) return;
      if ($('#help').open) return;
      const review = !!activeEntry();
      switch (ev.key) {
        case '/': if (!el.search.disabled) { ev.preventDefault(); el.search.focus(); el.search.select(); } break;
        case '?': ev.preventDefault(); openHelp(); break;
        case 'f': case 'F': fitView(); break;
        case '+': case '=': zoomBy(1.25); break;
        case '-': case '_': zoomBy(0.8); break;
        case 'Backspace': case 'u': case 'U': if (t && t.tagName === 'BUTTON' && ev.key !== 'Backspace' && false) break; ev.preventDefault(); up(); break;
        case 'i': case 'I': toggleImpact(); break;
        case 'n': case 'N': neighbourhood(); break;
        case 'l': case 'L': el.layout.value = S.layout === 'layered' ? 'force' : 'layered'; setLayout(el.layout.value); break;
        case 'Escape':
          if (S.impactOn) toggleImpact(false);
          else if (S.ego) up();
          else if (S.selected || S.selectedEdge) { S.selected = null; S.selectedEdge = null; restyle(); renderDetails(); }
          break;
        case 'ArrowRight': case 'j': case 'J': if (review && !(t && t.getAttribute && t.getAttribute('role') === 'tab')) { ev.preventDefault(); step(1); } break;
        case 'ArrowLeft': case 'k': case 'K': if (review && !(t && t.getAttribute && t.getAttribute('role') === 'tab')) { ev.preventDefault(); step(-1); } break;
        case 'a': case 'A': if (review) { ev.preventDefault(); decide('accept'); } break;
        case 'x': case 'X': if (review) { ev.preventDefault(); decide('reject'); } break;
        case 'c': case 'C': if (review) { ev.preventDefault(); focusComment(); } break;
        default: break;
      }
    });
  }
  function openHelp() {
    const d = $('#help');
    if (d.showModal) { if (!d.open) d.showModal(); } else d.setAttribute('open', '');
  }
  function setLayout(v) {
    S.layout = v === 'force' ? 'force' : 'layered';
    render({ fit: true });
  }
  function setupCanvas() {
    const nodeOf = t => (t && t.closest ? t.closest('#nodes [data-node-id]') : null);
    el.nodes.addEventListener('click', ev => {
      if (suppressClick) return;
      const g = nodeOf(ev.target);
      if (!g) return;
      const id = g.getAttribute('data-node-id');
      if (ev.shiftKey) { ev.preventDefault(); toggleExpand(id); return; }
      select(id, { tab: true });
    });
    el.nodes.addEventListener('dblclick', ev => {
      const g = nodeOf(ev.target);
      if (!g) return;
      const id = g.getAttribute('data-node-id');
      if (S.G.isContainer(id)) drill(id); else if (S.drawn.boundary.has(id)) reveal(id);
    });
    el.nodes.addEventListener('keydown', ev => {
      const g = nodeOf(ev.target);
      if (!g) return;
      const id = g.getAttribute('data-node-id');
      if (ev.key === 'Enter') {
        ev.preventDefault(); ev.stopPropagation();
        if (ev.shiftKey) toggleExpand(id);
        else if (S.G.isContainer(id)) drill(id, true);
        else if (S.drawn.boundary.has(id)) reveal(id, { tab: true, focusNode: true });
        else select(id, { tab: true });
      } else if (ev.key === ' ') { ev.preventDefault(); select(id, { tab: true }); }
    });
    el.edges.addEventListener('click', ev => {
      if (suppressClick) return;
      const g = ev.target.closest ? ev.target.closest('[data-edge]') : null;
      if (!g) return;
      S.selectedEdge = g.getAttribute('data-edge'); S.selected = null;
      updateImpact(); restyle(); renderDetails(); showTab('details');
    });
    $('#canvas-bg').addEventListener('click', () => {
      if (suppressClick || (!S.selected && !S.selectedEdge)) return;
      S.selected = null; S.selectedEdge = null; updateImpact(); restyle(); renderDetails();
    });
  }
  function setupLoading() {
    const pick = () => el.fileInput.click();
    $('#open-files').addEventListener('click', pick);
    $('#empty-open-files').addEventListener('click', pick);
    el.fileInput.addEventListener('change', () => { const files = el.fileInput.files; loadFiles(files).then(() => { el.fileInput.value = ''; }); });
    if (typeof window.showDirectoryPicker === 'function') {
      $('#open-folder').hidden = false; $('#empty-open-folder').hidden = false;
      $('#open-folder').addEventListener('click', openFolder);
      $('#empty-open-folder').addEventListener('click', openFolder);
    }
    const overlay = $('#drop-overlay');
    let depth = 0;
    const hasFiles = ev => !!ev.dataTransfer && Array.from(ev.dataTransfer.types || []).indexOf('Files') >= 0;
    window.addEventListener('dragenter', ev => { if (!hasFiles(ev)) return; ev.preventDefault(); depth++; overlay.hidden = false; });
    window.addEventListener('dragover', ev => { if (!hasFiles(ev)) return; ev.preventDefault(); ev.dataTransfer.dropEffect = 'copy'; });
    window.addEventListener('dragleave', ev => { if (!hasFiles(ev)) return; depth = Math.max(0, depth - 1); if (!depth) overlay.hidden = true; });
    window.addEventListener('drop', ev => { if (!hasFiles(ev)) return; ev.preventDefault(); depth = 0; overlay.hidden = true; loadFiles(ev.dataTransfer.files); });
  }
  function setupToolbar() {
    $('#zoom-in').addEventListener('click', () => zoomBy(1.25));
    $('#zoom-out').addEventListener('click', () => zoomBy(0.8));
    $('#fit').addEventListener('click', fitView);
    el.impact.addEventListener('click', () => toggleImpact());
    el.layout.addEventListener('change', () => setLayout(el.layout.value));
    $('#help-btn').addEventListener('click', openHelp);
    el.showMore.addEventListener('click', () => { S.limit += PAGE; render({ fit: true }); });
    el.showAll.addEventListener('click', () => { S.limit = Infinity; render({ fit: true }); });
    let resizeTimer = 0;
    window.addEventListener('resize', () => { clearTimeout(resizeTimer); resizeTimer = setTimeout(() => { if (S.drawn) fitView(); }, 150); });
    window.addEventListener('beforeunload', ev => { if (S.proposals.some(e => !e.saved)) { ev.preventDefault(); ev.returnValue = ''; } });
  }

  // ============================================================================ start
  function init() {
    buildDefs(); buildLegend();
    setupPanels(); setupTabs(['tab-proposals', 'tab-filters']); setupTabs(['tab-details', 'tab-change']);
    setupLoading(); setupToolbar(); setupSearch(); setupPanZoom(); setupCanvas(); setupKeys();
    render(); renderDetails(); renderProposals(); renderChange(); updateStatus();
    loadFromUrl().then(() => {}, err => toast(String(err && err.message || err), 'error')).then(() => {
      S.ready = true;
      document.documentElement.setAttribute('data-ready', '1');
    });
  }

  // For tests and for the console: a read-only view of the state, and a loader.
  window.AAViewer = {
    state() {
      const e = activeEntry(), D = S.drawn;
      return {
        ready: S.ready, graph: S.base ? graphName() : null, nodes: S.nodeCount, focus: S.focus, selected: S.selected, ego: S.ego, layout: S.layout,
        drawn: D ? D.ids.size : 0, shown: D ? D.shown : 0, total: D ? D.total : 0, boundary: D ? D.boundary.size : 0, edges: D ? D.edges.length : 0,
        impact: S.impact ? S.impact.dist.size : 0, proposals: S.proposals.map(x => x.P.id), active: e ? e.P.id : null,
        current: e && e.P.changes[S.current] ? e.P.changes[S.current].seq : null, progress: e ? AA.proposal.progress(e.P, e.review) : null,
        warnings: e && e.ov ? e.ov.warnings.map(w => w.msg) : [], overlay: S.overlayOn, timing: Object.assign({}, S.timing), renders: S.renders
      };
    },
    load(items) { ingest(items.map(x => (typeof x === 'string' ? { name: 'inline.json', text: x } : x))); },
    reveal(id) { return reveal(id, { tab: true }); }
  };
  init();
})();
