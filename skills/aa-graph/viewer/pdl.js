/* AAstack viewer — pdl.js
 *
 * PDL (Program Design Language, Caine & Gordon 1975): the structured pseudocode in a proposal's
 * `lld.pdl`. One statement per line, nesting by indentation, a line ending in ':' opens a block.
 *   blocks:     IF c:  ELSE IF c:  ELSE:  FOR EACH x IN e:  WHILE c:  TRY:  CATCH Err:  FINALLY:
 *               (any other line ending in ':' is a labelled block)
 *   statements: SET n = e   CALL target(args)   NEW target(args)   RETURN [e]   RAISE Err [detail]
 *               EMIT Event [payload]   # note   — anything else is a plain-language step
 * CALL / NEW may also appear inside other statements and conditions; each one is a reference to a
 * graph node (a proposed `calls` / `instantiates` edge).
 *
 * parse(lines) -> { tree, refs, warnings }      (no DOM; also runs under Node)
 * render(tree, opts) -> HTMLElement            Nassi–Shneiderman diagram (browser only)
 */
(function (global) {
  'use strict';
  var AA = global.AA = global.AA || {};

  var REF_RE = /\b(CALL|NEW)\s+([^\s(),;]+)/g;
  var OPEN = [
    { re: /^ELSE\s+IF\s+(.+?)\s*:$/i, type: 'elseif' },
    { re: /^(?:ELSIF|ELIF)\s+(.+?)\s*:$/i, type: 'elseif' },
    { re: /^ELSE\s*:$/i, type: 'else' },
    { re: /^IF\s+(.+?)\s*:$/i, type: 'if' },
    { re: /^(FOR\s+EACH\s+.+?|FOREACH\s+.+?|FOR\s+.+?)\s*:$/i, type: 'for' },
    { re: /^(WHILE\s+.+?|REPEAT(?:\s+.+?)?|LOOP(?:\s+.+?)?)\s*:$/i, type: 'while' },
    { re: /^TRY\s*:$/i, type: 'try' },
    { re: /^(?:CATCH|EXCEPT|RESCUE|ON\s+ERROR)\s*(.*?)\s*:$/i, type: 'catch' },
    { re: /^(?:FINALLY|ENSURE)\s*:$/i, type: 'finally' }
  ];
  var STMT = [
    { re: /^SET\b/, kind: 'set' }, { re: /^CALL\b/, kind: 'call' }, { re: /^NEW\b/, kind: 'new' },
    { re: /^RETURN\b/, kind: 'return' }, { re: /^(?:RAISE|THROW)\b/, kind: 'raise' }, { re: /^EMIT\b/, kind: 'emit' },
    { re: /^(?:#|\/\/|NOTE\b)/, kind: 'note' }
  ];

  function normalize(input) {
    var arr = Array.isArray(input) ? input : (typeof input === 'string' ? [input] : []);
    var out = [];
    arr.forEach(function (item, i) {
      String(item == null ? '' : item).split(/\r?\n/).forEach(function (raw) {
        var line = raw.replace(/\t/g, '  ').replace(/\s+$/, '');
        var text = line.replace(/^\s+/, '');
        if (!text) return;
        out.push({ text: text, indent: line.length - text.length, line: i + 1 });
      });
    });
    return out;
  }

  /** CALL / NEW references in a piece of text: [{kind: 'call'|'new', target}]. */
  function refsIn(text) {
    var out = [], m;
    REF_RE.lastIndex = 0;
    while ((m = REF_RE.exec(text))) {
      var target = m[2].replace(/[.:;,]+$/, '');
      if (target) out.push({ kind: m[1] === 'NEW' ? 'new' : 'call', target: target });
    }
    return out;
  }

  function parse(input) {
    var lines = normalize(input), warnings = [], refs = [];
    var root = { type: 'seq', items: [] };
    var stack = [{ indent: -1, items: root.items, childIndent: null, opener: null }];
    function warn(line, msg) { warnings.push({ line: line, msg: msg }); }
    function closeCtx(ctx) {
      if (ctx.opener && !ctx.items.length) warn(ctx.opener.line, 'empty block "' + ctx.opener.text + '"');
    }
    function addRefs(node, text, line) {
      refsIn(text).forEach(function (r) { r.line = line; node.refs.push(r); refs.push(r); });
    }

    for (var i = 0; i < lines.length; i++) {
      var L = lines[i];
      while (stack.length > 1 && L.indent <= stack[stack.length - 1].indent) closeCtx(stack.pop());
      var ctx = stack[stack.length - 1];
      if (ctx.childIndent == null) ctx.childIndent = L.indent;
      else if (L.indent > ctx.childIndent) warn(L.line, 'unexpected indentation');
      else if (L.indent < ctx.childIndent) warn(L.line, 'inconsistent indentation');

      var text = L.text, open = null, m = null;
      if (/:$/.test(text)) {
        for (var k = 0; k < OPEN.length; k++) { m = OPEN[k].re.exec(text); if (m) { open = OPEN[k].type; break; } }
        if (!open) open = 'block';
      }
      var last = ctx.items[ctx.items.length - 1], body = null, node;

      if (open === 'elseif' || open === 'else') {
        if (last && last.type === 'if' && !last.elseItems) {
          if (open === 'elseif') {
            var br = { cond: m[1], line: L.line, items: [], refs: [] };
            addRefs(br, m[1], L.line); last.branches.push(br); body = br.items;
          } else { last.elseItems = []; body = last.elseItems; }
          stack.push({ indent: L.indent, items: body, childIndent: null, opener: L });
          continue;
        }
        warn(L.line, (open === 'else' ? 'ELSE' : 'ELSE IF') + ' without a matching IF');
        open = 'block';
      }
      if (open === 'catch' || open === 'finally') {
        if (last && last.type === 'try' && !last.finallyItems) {
          if (open === 'catch') { var cb = { err: m[1] || '', line: L.line, items: [] }; last.catches.push(cb); body = cb.items; }
          else { last.finallyItems = []; body = last.finallyItems; }
          stack.push({ indent: L.indent, items: body, childIndent: null, opener: L });
          continue;
        }
        warn(L.line, (open === 'catch' ? 'CATCH' : 'FINALLY') + ' without a matching TRY');
        open = 'block';
      }

      if (open === 'if') {
        node = { type: 'if', line: L.line, branches: [{ cond: m[1], line: L.line, items: [], refs: [] }], elseItems: null, refs: [] };
        addRefs(node.branches[0], m[1], L.line);
        body = node.branches[0].items;
      } else if (open === 'for' || open === 'while') {
        node = { type: 'loop', kind: open, header: m[1], line: L.line, items: [], refs: [] };
        addRefs(node, m[1], L.line); body = node.items;
      } else if (open === 'try') {
        node = { type: 'try', line: L.line, items: [], catches: [], finallyItems: null, refs: [] };
        body = node.items;
      } else if (open === 'block') {
        node = { type: 'block', header: text.replace(/\s*:$/, ''), line: L.line, items: [], refs: [] };
        addRefs(node, node.header, L.line); body = node.items;
      } else {
        var kind = 'step';
        for (k = 0; k < STMT.length; k++) if (STMT[k].re.test(text)) { kind = STMT[k].kind; break; }
        node = { type: 'stmt', kind: kind, text: text, line: L.line, refs: [] };
        if (kind !== 'note') addRefs(node, text, L.line);
      }
      ctx.items.push(node);
      if (body) stack.push({ indent: L.indent, items: body, childIndent: null, opener: L });
    }
    while (stack.length > 1) closeCtx(stack.pop());
    return { tree: root, refs: refs, warnings: warnings, lines: lines.length };
  }

  /** The PDL as text again (normalised indentation), for the "text" view. */
  function toText(input) {
    return normalize(input).map(function (l) { return new Array(l.indent + 1).join(' ') + l.text; }).join('\n');
  }

  // ------------------------------------------------------------------------------------ render
  /**
   * opts.resolve(target) -> {status: 'ok'|'ambiguous'|'unresolved', id?, candidates?}
   * opts.onNavigate(id)  called when a resolved target is clicked
   * opts.label(id, t)    link text for a resolved target t
   */
  function render(tree, opts) {
    opts = opts || {};
    var doc = opts.document || global.document, SVGNS = 'http://www.w3.org/2000/svg';
    function el(tag, cls, text) {
      var e = doc.createElement(tag);
      if (cls) e.className = cls;
      if (text != null) e.textContent = text;
      return e;
    }
    function target(t) {
      var r = opts.resolve ? opts.resolve(t) : null;
      if (r && r.status === 'ok' && r.id) {
        var b = el('button', 'ns-target', opts.label ? opts.label(r.id, t) : t);
        b.type = 'button';
        b.title = r.id;
        b.setAttribute('data-node-id', r.id);
        b.addEventListener('click', function (ev) { ev.stopPropagation(); if (opts.onNavigate) opts.onNavigate(r.id); });
        return b;
      }
      var s = el('span', 'ns-target ' + (r && r.status === 'ambiguous' ? 'ambiguous' : 'unresolved'), t);
      s.title = r && r.status === 'ambiguous' ? 'ambiguous: ' + (r.candidates || []).join(', ') : 'not found in the graph';
      return s;
    }
    /** Text with keywords highlighted and CALL/NEW targets as links. */
    function rich(text, into) {
      var re = /\b(CALL|NEW)\s+([^\s(),;]+)/g, last = 0, m;
      var lead = /^(SET|CALL|NEW|RETURN|RAISE|THROW|EMIT|IF|WHILE|FOR EACH|FOR|TRY|CATCH|FINALLY)\b/.exec(text);
      if (lead && lead[1] !== 'CALL' && lead[1] !== 'NEW') { into.appendChild(el('b', 'ns-kw', lead[1])); last = lead[1].length; }
      while ((m = re.exec(text))) {
        if (m.index < last) continue;
        if (m.index > last) into.appendChild(doc.createTextNode(text.slice(last, m.index)));
        into.appendChild(el('b', 'ns-kw', m[1]));
        into.appendChild(doc.createTextNode(' '));
        var raw = m[2], clean = raw.replace(/[.:;,]+$/, '');
        into.appendChild(target(clean));
        if (clean.length < raw.length) into.appendChild(doc.createTextNode(raw.slice(clean.length)));
        last = m.index + m[0].length;
      }
      if (last < text.length) into.appendChild(doc.createTextNode(text.slice(last)));
      return into;
    }
    function seq(items) {
      var d = el('div', 'ns-seq');
      if (!items || !items.length) { d.appendChild(el('div', 'ns-empty', '\u2205')); return d; }
      items.forEach(function (it) { d.appendChild(node(it)); });
      return d;
    }
    function svgLines(points) {
      var s = doc.createElementNS(SVGNS, 'svg');
      s.setAttribute('viewBox', '0 0 100 100'); s.setAttribute('preserveAspectRatio', 'none');
      s.setAttribute('aria-hidden', 'true'); s.setAttribute('class', 'ns-lines');
      var pl = doc.createElementNS(SVGNS, 'polyline');
      pl.setAttribute('points', points); pl.setAttribute('vector-effect', 'non-scaling-stroke');
      s.appendChild(pl);
      return s;
    }
    function node(it) {
      var d;
      if (it.type === 'stmt') {
        var calls = it.refs && it.refs.length;
        var cls = 'ns-stmt ns-' + it.kind + (calls && it.kind !== 'return' && it.kind !== 'raise' && it.kind !== 'emit' ? ' ns-call' : '');
        if (it.kind === 'return' || it.kind === 'raise' || it.kind === 'emit') cls += ' ns-term';
        d = rich(it.text, el('div', cls));
        d.setAttribute('data-line', it.line);
        return d;
      }
      if (it.type === 'if') {
        // One column per branch plus the else column (empty when there is no ELSE).
        var branches = it.branches, cols = branches.length + 1;
        d = el('div', 'ns-if');
        var head = el('div', 'ns-if-head' + (cols > 2 ? ' ns-case' : ''));
        if (cols === 2) {
          head.appendChild(svgLines('0,0 50,100 100,0'));
          var cond = rich(branches[0].cond, el('div', 'ns-cond'));
          head.appendChild(cond);
          head.appendChild(el('span', 'ns-yes', 'yes'));
          head.appendChild(el('span', 'ns-no', 'no'));
        } else {
          var x = Math.round((cols - 1) / cols * 100);
          head.appendChild(svgLines('0,0 ' + x + ',100 100,0'));
          var labels = el('div', 'ns-case-labels');
          labels.style.gridTemplateColumns = 'repeat(' + cols + ', minmax(0, 1fr))';
          branches.forEach(function (b, i) { labels.appendChild(rich((i ? 'else if ' : 'if ') + b.cond, el('div', 'ns-case-label'))); });
          labels.appendChild(el('div', 'ns-case-label', 'else'));
          head.appendChild(labels);
        }
        d.appendChild(head);
        var grid = el('div', 'ns-cols');
        grid.style.gridTemplateColumns = 'repeat(' + cols + ', minmax(0, 1fr))';
        branches.forEach(function (b) { var c = el('div', 'ns-col'); c.appendChild(seq(b.items)); grid.appendChild(c); });
        var e = el('div', 'ns-col ns-else'); e.appendChild(seq(it.elseItems || [])); grid.appendChild(e);
        d.appendChild(grid);
        return d;
      }
      if (it.type === 'loop') {
        d = el('div', 'ns-loop ns-' + it.kind);
        d.appendChild(rich(it.header, el('div', 'ns-loop-head')));
        var lb = el('div', 'ns-loop-body'); lb.appendChild(seq(it.items)); d.appendChild(lb);
        return d;
      }
      if (it.type === 'try') {
        d = el('div', 'ns-try');
        d.appendChild(el('div', 'ns-sec-label', 'TRY'));
        var tb = el('div', 'ns-sec-body'); tb.appendChild(seq(it.items)); d.appendChild(tb);
        it.catches.forEach(function (c) {
          d.appendChild(el('div', 'ns-sec-label ns-catch', 'CATCH' + (c.err ? ' ' + c.err : '')));
          var cbd = el('div', 'ns-sec-body'); cbd.appendChild(seq(c.items)); d.appendChild(cbd);
        });
        if (it.finallyItems) {
          d.appendChild(el('div', 'ns-sec-label', 'FINALLY'));
          var fb = el('div', 'ns-sec-body'); fb.appendChild(seq(it.finallyItems)); d.appendChild(fb);
        }
        return d;
      }
      d = el('div', 'ns-block');
      d.appendChild(rich(it.header || '', el('div', 'ns-block-head')));
      var bb = el('div', 'ns-block-body'); bb.appendChild(seq(it.items)); d.appendChild(bb);
      return d;
    }
    var wrap = el('div', 'ns');
    wrap.setAttribute('role', 'group');
    wrap.setAttribute('aria-label', 'Nassi–Shneiderman diagram of the PDL');
    wrap.appendChild(seq(tree.items));
    return wrap;
  }

  AA.pdl = { parse: parse, render: render, refsIn: refsIn, toText: toText, normalize: normalize };
})(typeof window !== 'undefined' ? window : globalThis);
