#!/usr/bin/env node
// smoke.js — drive the static viewer in headless Chromium (Playwright) and check what it shows.
// Usage: node smoke.js --ts-graph FILE --repo-graph FILE --shots DIR
// Screenshots (deviceScaleFactor 1) go to --shots. Exits 1 on any failure or console error.
'use strict';
const fs = require('fs'), path = require('path'), os = require('os');
const { chromium } = require('playwright');
const { synth } = require('./synth.js');

const arg = k => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : null; };
const HERE = __dirname, VIEWER = path.resolve(HERE, '../../viewer/index.html');
const TS = arg('--ts-graph'), REPO = arg('--repo-graph'), SHOTS = arg('--shots') || fs.mkdtempSync(path.join(os.tmpdir(), 'aa-viewer-'));
const PROPOSAL = path.join(HERE, 'sample-proposal.json'), CODEATLAS = path.join(HERE, 'sample-codeatlas.json');
if (!TS) { console.error('usage: smoke.js --ts-graph FILE [--repo-graph FILE] [--shots DIR]'); process.exit(2); }
fs.mkdirSync(SHOTS, { recursive: true });
const URL = 'file://' + VIEWER;

let pass = 0, fail = 0;
const ok = (c, m) => { if (c) { pass++; console.log('  ok - ' + m); } else { fail++; console.log('  not ok - ' + m); } };
const errors = [];
const state = page => page.evaluate(() => window.AAViewer.state());
const shot = async (page, name) => { const f = path.join(SHOTS, name + '.png'); await page.screenshot({ path: f }); return f; };
const nodeSel = id => `#nodes [data-node-id="${id.replace(/"/g, '\\"')}"]`;
async function open(browser, opts) {
  const ctx = await browser.newContext(Object.assign({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1, acceptDownloads: true }, opts || {}));
  const page = await ctx.newPage();
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', e => errors.push(String(e)));
  await page.goto(URL);
  await page.waitForFunction(() => document.documentElement.getAttribute('data-ready') === '1');
  return page;
}
async function load(page, files) {
  const before = (await state(page)).renders;
  await page.setInputFiles('#file-input', files);
  await page.waitForFunction(n => window.AAViewer.state().renders > n, before);
}

(async () => {
  const browser = await chromium.launch();
  try {
    // ---------------------------------------------------------------- graph view
    let page = await open(browser);
    ok(await page.isVisible('#empty'), 'empty state before loading');
    await shot(page, '01-empty');
    await load(page, [TS]);
    let st = await state(page);
    const rootKids = st.drawn;
    ok(st.drawn >= 3 && (await page.$$('#nodes [data-node-id]')).length === st.drawn && !!(await page.$(nodeSel('@external'))), `root shows its ${st.drawn} children`);
    await page.dblclick(nodeSel('src'));
    await page.dblclick(nodeSel('src/lib'));
    st = await state(page);
    ok(st.focus === 'src/lib' && st.shown === 3 && st.boundary === 2, `drill-down to src/lib: 3 files + 2 outside (got ${st.shown} + ${st.boundary})`);
    ok((await page.textContent('#crumbs')).replace(/\s+/g, '') === 'typescriptsrclib', 'breadcrumb typescript › src › lib');
    ok((await page.$$('#edges .edge')).length >= 5, 'rolled-up edges drawn');
    const lbl = await page.$eval('#edges [data-from="src/lib/pricing.ts"][data-to="src/lib/cart.ts"] .elabel', e => e.textContent).catch(() => null);
    ok(lbl === '4', `pricing → cart edge counts 4 (got ${lbl})`);
    await shot(page, '02-drilldown');
    // keyboard: Enter opens a file, Backspace goes up
    await page.focus(nodeSel('src/lib/money.ts'));
    await page.keyboard.press('Enter');
    ok((await state(page)).focus === 'src/lib/money.ts', 'Enter opens a file');
    await page.keyboard.press('Backspace');
    ok((await state(page)).focus === 'src/lib', 'Backspace goes up');
    // search
    await page.keyboard.press('/');
    await page.keyboard.type('roundCents');
    await page.waitForSelector('#search-results li.hit');
    ok((await page.textContent('#search-results li.hit')).indexOf('roundCents') >= 0, 'search finds roundCents');
    await page.keyboard.press('Enter');
    st = await state(page);
    ok(st.selected === 'src/lib/money.ts::roundCents' && st.focus === 'src/lib/money.ts', 'Enter reveals roundCents in money.ts');
    const details = await page.textContent('#panel-details');
    ok(/function/.test(details) && /src\/lib\/money\.ts:6/.test(details) && /Incoming · 3/.test(details), 'details: kind, location, 3 incoming');
    ok((await page.$$('#panel-details .edge-item')).length >= 3, 'details lists the edges');
    // impact
    await page.click('#canvas', { position: { x: 5, y: 5 } }).catch(() => {});
    await page.evaluate(() => window.AAViewer.reveal('src/lib/money.ts::roundCents'));
    await page.keyboard.press('i');
    st = await state(page);
    ok(st.impact === 9 && (await page.$$('#nodes .node[class*="heat-"]')).length >= 2, `impact: 9 nodes, heat drawn (got ${st.impact})`);
    await page.click('#crumbs button:has-text("lib")');
    await shot(page, '03-impact');
    await page.keyboard.press('Escape');
    ok((await state(page)).impact === 0, 'Esc clears the impact');
    await page.keyboard.press('Escape');
    // layouts and filters
    await page.selectOption('#layout', 'force');
    ok((await state(page)).layout === 'force' && (await page.$$('#nodes .node')).length === 5, 'force layout renders');
    await shot(page, '04-force');
    await page.selectOption('#layout', 'layered');
    await page.click('#crumbs button:has-text("typescript")');
    await page.click('#tab-filters');
    await page.check('#flt-hideExternal');
    ok(!(await page.$(nodeSel('@external'))) && (await state(page)).drawn === rootKids - 1, 'hide externals');
    await page.uncheck('#flt-hideExternal');
    await page.click('#tab-proposals');

    // ---------------------------------------------------------------- proposal view
    await load(page, [PROPOSAL]);
    st = await state(page);
    ok(st.active === 'P-0001' && st.current === 1 && st.warnings.length === 0, 'proposal P-0001 active on change 1, no warnings');
    ok(!!(await page.$(nodeSel('src/lib/coupons.ts') + '.ghost')), 'ghost file coupons.ts under src/lib');
    const doc = await page.textContent('#proposal-doc');
    ok(/Intent/.test(doc) && /CART-004/.test(doc) && /UC-CART-02/.test(doc) && /Given/.test(doc) && /verifies/.test(doc), 'intent ids and given/when/then tests');
    await page.keyboard.press('j'); await page.keyboard.press('j');
    st = await state(page);
    ok(st.current === 3 && st.focus === 'src/lib/cart.ts::Cart' && !!(await page.$(nodeSel('src/lib/cart.ts::Cart.applyCoupon') + '.ghost.op-add')), 'change 3: ghost method in Cart');
    ok((await page.$$('#edges .edge.prop-add')).length >= 3, 'proposed edges from the PDL');
    ok(!!(await page.$('#panel-change .ns .ns-if')) && !!(await page.$('#panel-change .ns .ns-call')) && !!(await page.$('#panel-change .ns .ns-raise')), 'NS diagram: IF, CALL, RAISE');
    await shot(page, '05-change-ghost');
    await page.focus('#canvas');   // arrow keys on a focused tab switch tabs
    await page.keyboard.press('ArrowRight');
    st = await state(page);
    ok(st.current === 4 && !!(await page.$(nodeSel('src/lib/pricing.ts::quote') + '.op-modify')), 'change 4: quote marked modified');
    ok(!!(await page.$('#panel-change .ns .ns-try')) && (await page.$$('#panel-change .ns button.ns-target[data-node-id]')).length >= 4, 'NS diagram: TRY, linked targets');
    await shot(page, '06-change-modify');
    await page.click('#panel-change .seg:has-text("Text")');
    ok(/TRY:\n\d+\s+IF code is given:/.test(await page.textContent('#panel-change .pdl-text')), 'PDL text view');
    await page.click('#panel-change .seg:has-text("Diagram")');
    // overlay badge on a container
    await page.click('#crumbs button:has-text("src")');
    ok((await page.$$('#nodes .badge')).length >= 1, 'change badges on containers');
    await shot(page, '07-badges');

    // ---------------------------------------------------------------- review
    await page.click('#change-list .citem[data-seq="1"]');
    await page.keyboard.press('a');
    await page.keyboard.press('x');
    await page.keyboard.press('c');
    await page.keyboard.type('needs a test');
    await page.keyboard.press('Escape');
    st = await state(page);
    ok(st.progress.accept === 1 && st.progress.reject === 1 && st.progress.comment === 1 && st.current === 3, 'A, X, C recorded');
    ok(/2 of 5 decided/.test(await page.textContent('#review-progress')), 'progress indicator');
    const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#save-review')]);
    const reviewFile = path.join(SHOTS, dl.suggestedFilename());
    await dl.saveAs(reviewFile);
    const R = JSON.parse(fs.readFileSync(reviewFile, 'utf8'));
    ok(dl.suggestedFilename() === 'P-0001.review.json' && R.format === 'aastack.review/v1' && R.proposal === 'P-0001' && !isNaN(Date.parse(R.reviewed)), 'review file aastack.review/v1');
    ok(JSON.stringify(R.decisions) === JSON.stringify([{ seq: 1, decision: 'accept' }, { seq: 2, decision: 'reject' }, { seq: 3, decision: 'comment', comment: 'needs a test' }]), 'review decisions ' + JSON.stringify(R.decisions));
    await page.context().close();

    // a fresh page restores the review (all three files at once)
    page = await open(browser);
    await load(page, [TS, PROPOSAL, reviewFile]);
    st = await state(page);
    ok(st.progress.accept === 1 && st.progress.reject === 1 && st.progress.comment === 1, 'loading the review restores decisions');
    ok(!!(await page.$('#change-list .citem[data-seq="1"] .dicon.d-accept')), 'restored decision shown in the list');
    // codeatlas proposal
    await load(page, [CODEATLAS]);
    await page.click('.pcard:has-text("free-shipping")');
    st = await state(page);
    ok(st.active === 'free-shipping' && st.progress.accept === 1, 'codeatlas proposal active, its review field read');
    ok(/legacy format: embedded code/.test(await page.textContent('#panel-change')) && /qualifiesForFreeShipping/.test(await page.textContent('#panel-change pre.code')), 'legacy banner and embedded code');
    ok(!!(await page.$(nodeSel('src/lib/pricing.ts::qualifiesForFreeShipping') + '.ghost')), 'codeatlas add shown as ghost');
    await shot(page, '08-codeatlas');
    await page.click('#change-list .citem[data-seq="2"]');
    ok(!!(await page.$('#panel-change pre.diff .d-add')), 'codeatlas diff rendered');
    await page.click('#change-list .citem[data-seq="4"]');
    ok(!!(await page.$(nodeSel('src/lib/pricing.ts::demo') + '.op-remove')), 'codeatlas remove marked');
    await page.context().close();

    // ---------------------------------------------------------------- the AAstack repository graph
    if (REPO) {
      page = await open(browser);
      await load(page, [REPO]);
      st = await state(page);
      ok(st.drawn > 3, `repo graph root (${st.drawn} nodes)`);
      await page.dblclick(nodeSel('skills'));
      st = await state(page);
      ok(st.focus === 'skills' && st.drawn >= 5, `drill into skills (${st.drawn} nodes)`);
      await shot(page, '09-repo-skills');
      await page.emulateMedia({ colorScheme: 'dark' });
      await page.evaluate(() => window.AAViewer.reveal('skills/aa-graph/viewer/graph.js'));
      await shot(page, '10-repo-dark');
      await page.context().close();
    }

    // ---------------------------------------------------------------- 20k nodes / 50k edges
    const bigFile = path.join(SHOTS, 'synthetic-20k.json');
    fs.writeFileSync(bigFile, JSON.stringify(synth({ nodes: 20000, edges: 50000 })));
    page = await open(browser);
    const t0 = Date.now();
    await load(page, [bigFile]);
    const wall = Date.now() - t0;
    st = await state(page);
    ok(st.nodes === 20000 && st.timing.graphTotal < 2000, `20k/50k loaded in ${Math.round(st.timing.graphTotal)} ms in the page (${wall} ms with file transfer)`);
    const t1 = Date.now();
    await page.dblclick(nodeSel('pkg0'));
    st = await state(page);
    ok(st.shown === 400 && st.total === 600 && await page.isVisible('#show-more'), `cap: 400 of 600 drawn (render ${Math.round(st.timing.render)} ms, ${Date.now() - t1} ms)`);
    await page.click('#show-more');
    ok((await state(page)).shown === 600, 'show more draws the rest');
    await shot(page, '11-synthetic-20k');
    await page.context().close();

    // ---------------------------------------------------------------- small screen
    page = await open(browser, { viewport: { width: 390, height: 844 } });
    await load(page, [TS, PROPOSAL]);
    await shot(page, '12-mobile');
    await page.click('#toggle-right');
    ok(await page.isVisible('#inspector'), 'mobile: details panel opens');
    await shot(page, '13-mobile-panel');
    await page.context().close();
  } catch (err) {
    fail++; console.log('  not ok - exception: ' + (err && err.stack || err));
  } finally {
    await browser.close();
  }
  ok(errors.length === 0, 'no console errors' + (errors.length ? ': ' + errors.join(' | ') : ''));
  console.log(`viewer smoke: ${pass} passed, ${fail} failed; screenshots in ${SHOTS}`);
  process.exit(fail ? 1 : 0);
})();
