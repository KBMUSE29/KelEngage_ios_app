'use strict';
// Finding your way on the canvas: features (borders, focus, moving), Tidy Up, search, dragging flow lines, and the
// pictures that stand in for phone screens while they're small or moving. app.js calls these; `s.group` is a screen's feature.

// ---------- Features ----------
const focused = { iphone: null, watch: null, faces: null };   // the features shown alone on each tab, or null for all
const inTab = (t = T) => D.screens.filter(s => s.tab === t);
const featuresOf = (t = T) => [...new Set(inTab(t).map(s => s.group))];
const HUES = ['#4c9aff', '#ff9f43', '#4ecb7d', '#c77dff', '#ff6b8b', '#2ec4b6', '#e6c229', '#9aa7ff', '#ff7a5c', '#7fb800', '#5bc0eb'];
const hueOf = g => HUES[Math.max(0, featuresOf().indexOf(g)) % HUES.length];
const boundsOf = list => { const x = Math.min(...list.map(s => s.x)), y = Math.min(...list.map(s => s.y)); return { x, y, w: Math.max(...list.map(s => s.x + s.w)) - x, h: Math.max(...list.map(s => s.y + heightOf(s))) - y }; };
const roomAround = () => T === 'iphone' ? [60, 120] : [22, 46];   // beside and below, above
function areaOf(g) { const list = shown().filter(s => s.group === g); if (!list.length) return null; const b = boundsOf(list), [side, top] = roomAround(); return { x: b.x - side, y: b.y - top, w: b.w + side * 2, h: b.h + top + side }; }
function drawAreas() {
  $('#areas').innerHTML = [...new Set(shown().map(s => s.group))].map(g => { const a = areaOf(g); return `<div class="area" data-area="${esc(g)}" style="left:${a.x}px;top:${a.y}px;width:${a.w}px;height:${a.h}px;--c:${hueOf(g)}"></div>`; }).join('');
}
/** Shows only these features, or everything with null. */
function focusOn(names, fit = true) {
  const all = featuresOf(); names = names && names.filter(n => all.includes(n));
  focused[T] = names?.length && names.length < all.length ? names : null;
  for (const id of [...sel]) { const s = byId.get(id) || at.get(id)?.screen; if (s && !shown().includes(s)) sel.delete(id); }
  render(); if (fit) fitTo(shown().map(screenRect));
}
function focusBar() {
  const f = focused[T], n = $('#focus'); n.hidden = !f; if (!f) { n.innerHTML = ''; return; }
  n.innerHTML = `<span class="dim">Showing</span>${f.map(g => `<button data-unfocus="${esc(g)}" title="Hide ${esc(g)}"><i class="dot" style="background:${hueOf(g)}"></i>${esc(g)} ${ic('xmark')}</button>`).join('')}<button data-more title="Show another feature too">${ic('plus')}</button><button class="main" data-all>Show All</button>`;
}
function pickFeature(title, done, more = [], x, y) { chooser(title, [...more, ...featuresOf().map(g => [g, `${inTab().filter(s => s.group === g).length} screens`, () => done(g)])], x, y); }
function moveToFeature(ids, x, y) {
  const go = g => { edit(() => ids.forEach(id => { byId.get(id).group = g; })); toast(`Now in ${g}.`, 'Tidy Up', () => command('tidy')); };
  chooser('Which feature? Type a new name to make one', [['New feature…', '', name => name.trim() ? go(name.trim()) : promptBox('Name the feature', '', go)], ...featuresOf().map(g => [g, '', () => go(g)])], x, y);
}
function featureMenu(g, x, y) {
  const f = focused[T], alone = f?.length === 1 && f[0] === g;
  menuPop([[alone ? 'Show All Features' : 'Show Only This Feature', '', () => focusOn(alone ? null : [g])], ...(f ? [] : [['Zoom to It', '', () => fitTo(shown().filter(s => s.group === g).map(screenRect))]]), ['Select Its Screens', '', () => select(shown().filter(s => s.group === g).map(s => s.id))],
    ['Rename…', '', () => promptBox('Name the feature', g, v => { edit(() => inTab().forEach(s => { if (s.group === g) s.group = v; })); if (f) focusOn(f.map(q => q === g ? v : q), false); })]], x, y);
}

// ---------- Tidy Up ----------
/** Notes and comments left loose on the canvas join the nearest screen, so they move with it. */
function adoptLoose(tab) {
  const near = (x, y) => { let best = null, d = 500; for (const s of inTab(tab)) { const q = Math.hypot(Math.max(s.x - x, 0, x - s.x - s.w), Math.max(s.y - y, 0, y - s.y - heightOf(s))); if (q < d) { d = q; best = s; } } return best; };
  for (const i of D.ink) if (i.tab === tab && !i.screen) { const s = near(...i.pts[0]); if (s) { i.screen = s.id; i.pts = i.pts.map(([x, y]) => [x - s.x, y - s.y]); } }
  for (const k of D.comments) if (k.tab === tab && !k.screen) { const s = near(k.x, k.y); if (s) { k.screen = s.id; k.x -= s.x; k.y -= s.y; } }
}
/** Every pair of screens a button joins, once for each button. What nearly every screen opens (tabs, the + button) says nothing about where a screen belongs. */
function joins(tab) {
  const list = inTab(tab), out = [], from = new Map();
  for (const s of list) for (const e of linksOf(s)) if (at.get(e.id)?.parent?.t !== 'tabbar' && e.link !== s.id && byId.get(e.link)?.tab === tab) { out.push([s.id, e.link]); if (!from.has(e.link)) from.set(e.link, new Set()); from.get(e.link).add(s.id); }
  const common = new Set([...from].filter(([, f]) => f.size > Math.max(6, list.length * .25)).map(([id]) => id));
  return out.filter(([, b]) => !common.has(b));
}
const flowLength = tab => { let n = 0; for (const [a, b] of joins(tab)) { const s = byId.get(a), t = byId.get(b); n += Math.hypot(s.x + s.w / 2 - t.x - t.w / 2, s.y + heightOf(s) / 2 - t.y - heightOf(t) / 2); } return n; };
/** Swaps pairs for as long as that shortens the flow. */
function improve(order, cost, fixed = 0) {
  let best = cost(order);
  for (let pass = 0, more = true; more && pass < 8; pass++) {
    more = false;
    for (let i = fixed; i < order.length; i++) for (let j = i + 1; j < order.length; j++) {
      [order[i], order[j]] = [order[j], order[i]];
      const c = cost(order); if (c < best - .5) { best = c; more = true; } else [order[i], order[j]] = [order[j], order[i]];
    }
  }
  return order;
}
/** Screens in rows inside their feature, features on shelves shaped like a wide monitor, both ordered so linked screens sit close together. */
function tidy(tab) {
  const phone = tab === 'iphone', gapX = phone ? 90 : 50, gapY = phone ? 150 : 60, side = phone ? 60 : 22, top = phone ? 120 : 46, apart = phone ? 170 : 60, links = joins(tab), boxes = new Map(), inside = new Map();
  adoptLoose(tab);
  for (const g of featuresOf(tab)) {
    const list = inTab(tab).filter(s => s.group === g), mine = new Set(list.map(s => s.id)), near = links.filter(([a, b]) => mine.has(a) && mine.has(b));
    const w = list.reduce((n, s) => n + s.w + gapX, 0) / list.length, h = list.reduce((n, s) => n + heightOf(s) + gapY, 0) / list.length, cols = Math.max(1, Math.ceil(Math.sqrt(list.length * h / w * 1.5)));
    const place = order => { const p = new Map(); let x = 0, y = 0, tall = 0, wide = 0; order.forEach((s, i) => { if (i && i % cols === 0) { x = 0; y += tall + gapY; tall = 0; } p.set(s.id, { x, y, cx: x + s.w / 2, cy: y + heightOf(s) / 2 }); x += s.w + gapX; wide = Math.max(wide, x - gapX); tall = Math.max(tall, heightOf(s)); }); return { p, w: wide, h: y + tall }; };
    // The feature's first screen stays first. After it, each screen follows the one that opens it.
    const order = [], add = s => { if (order.includes(s)) return; order.push(s); near.filter(([a]) => a === s.id).forEach(([, b]) => add(byId.get(b))); }; list.forEach(add);
    const best = place(improve(order, o => { const { p, h: tall } = place(o); return near.reduce((n, [a, b]) => { const A = p.get(a), B = p.get(b); return n + Math.hypot(A.cx - B.cx, A.cy - B.cy) * (B.cx < A.cx || B.cy < A.cy ? 1.15 : 1); }, tall * .5); }, 1));
    boxes.set(g, best); for (const [id, q] of best.p) inside.set(id, { g, ...q });
  }
  const names = [...boxes.keys()], area = names.reduce((n, g) => n + (boxes.get(g).w + side * 2 + apart) * (boxes.get(g).h + top + side + apart), 0), most = Math.max(Math.sqrt(area * 1.9), ...names.map(g => boxes.get(g).w + side * 2));
  const shelve = order => { const p = new Map(); let x = 0, y = 0, tall = 0, wide = 0; for (const g of order) { const b = boxes.get(g), w = b.w + side * 2; if (x && x + w > most) { x = 0; y += tall + apart; tall = 0; } p.set(g, { x: x + side, y: y + top }); x += w + apart; wide = Math.max(wide, x - apart); tall = Math.max(tall, b.h + top + side); } return { p, w: wide, h: y + tall }; };
  const across = links.filter(([a, b]) => inside.get(a).g !== inside.get(b).g);
  const { p } = shelve(improve(names, o => { const { p, w, h } = shelve(o); return across.reduce((n, [a, b]) => { const A = inside.get(a), B = inside.get(b), P = p.get(A.g), Q = p.get(B.g); return n + Math.hypot(P.x + A.cx - Q.x - B.cx, P.y + A.cy - Q.y - B.cy); }, Math.max(w, h * 1.9) * 4); }, 1));
  for (const [id, q] of inside) { const s = byId.get(id), o = p.get(q.g); s.x = Math.round(o.x + q.x); s.y = Math.round(o.y + q.y); }
}
function tidyUp() {
  const f = focused[T]; if (f) { focused[T] = null; render(); }   // Real heights are known only for screens that are drawn.
  const was = flowLength(T); edit(() => tidy(T)); const now = flowLength(T), less = was ? Math.round((1 - now / was) * 100) : 0;
  focused[T] = f; if (f) render();
  fitTo(shown().map(screenRect));
  toast(less > 1 ? `Tidied. Flow lines are ${less}% shorter.` : 'Tidied by feature.', 'Undo', () => travel(undoStack, redoStack));
}
/** Where every screen on every tab is now becomes the layout that Default Layout goes back to. */
function saveLayout() { D.layout = Object.fromEntries(D.screens.map(s => [s.id, [s.x, s.y]])); }
/** Puts the screens back where the default layout has them; a screen made since stays, moved only if something covers it. */
function useLayout() {
  if (!D.layout) return toast('No default layout is saved yet.');
  const f = focused[T]; if (f) { focused[T] = null; render(); }
  edit(() => { for (const s of inTab()) if (D.layout[s.id]) [s.x, s.y] = D.layout[s.id]; unstack(); });
  focused[T] = f; if (f) render();
  fitTo(shown().map(screenRect)); toast('Back to the default layout.', 'Undo', () => travel(undoStack, redoStack));
}
const covers = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + heightOf(b) && b.y < a.y + heightOf(a);
/** Moves screens that cover each other apart, and nothing else more than it must. Says how many there were. */
function unstack() {
  adoptLoose(T); const seen = new Set();
  for (let n = 0; n < 300; n++) {
    const all = shown(); let hit = null;
    for (let i = 0; i < all.length && !hit; i++) for (let j = i + 1; j < all.length; j++) if (covers(all[i], all[j])) { hit = [all[i], all[j]]; break; }
    if (!hit) break;
    const [a, b] = hit[0].y <= hit[1].y ? hit : [hit[1], hit[0]]; seen.add(b.id);
    if (b.y - a.y < 200) clearSpot(b); else { const by = a.y + heightOf(a) + 90 - b.y, line = b.y; for (const o of all) if (o.y >= line) o.y += by; }
  }
  return seen.size;
}

// ---------- Search ----------
let hits = [], hitAt = 0, flashTimer;
function searchAll(text) {
  const words = text.toLowerCase().split(/\s+/).filter(Boolean); if (!words.length) return [];
  const tabName = t => TABS.find(x => x[0] === t)[1], out = [], add = (rank, icon, name, where, run) => { name = String(name || ''); const n = name.toLowerCase(), all = n + ' ' + where.toLowerCase(); if (words.every(w => all.includes(w))) out.push({ score: rank + (n === text.toLowerCase().trim() ? -4 : n.startsWith(words[0]) ? -2 : n.includes(words[0]) ? 0 : 3), icon, name, where, run }); };
  for (const [t] of TABS) for (const g of featuresOf(t)) add(1, 'square.dashed', g, `Feature · ${tabName(t)}`, () => { if (T !== t) setTab(t); focusOn([g]); });
  for (const s of D.screens) {
    add(2, 'rectangle.portrait', s.name, `${tabName(s.tab)} · ${s.group}`, () => goTo(s.id));
    for (const { e } of flat(s.els)) { const words1 = [e.title, e.text, e.header, e.detail, e.caption, e.ph, e.value].filter(v => typeof v === 'string').join(' · ').replace(/\n/g, ' '); if (words1 && !['tab', 'tabbar', 'statusbar'].includes(e.t)) add(4, TYPES[e.t].icon || 'textformat', words1.slice(0, 80), `${TYPES[e.t].name} on ${s.name}`, () => showPart(e.id)); }
  }
  for (const [k, [name, run]] of Object.entries(COMMANDS)) if (!['find', 'tab1', 'tab2', 'tab3'].includes(k)) add(3, 'command', name, 'Command', () => run());
  return out.sort((a, b) => a.score - b.score).slice(0, 40);
}
function showPart(id) { goTo(id); const r = worldRect(id); if (!r) return; select(id); flash(id); }
/** A ring that closes in on what was found. */
function flash(id) { clearTimeout(flashTimer); $('#ring')?.remove(); const r = rectOf(id); if (!r) return; $('#stage').insertAdjacentHTML('beforeend', `<div id="ring" style="left:${r.x - 6}px;top:${r.y - 6}px;width:${r.w + 12}px;height:${r.h + 12}px"></div>`); flashTimer = setTimeout(() => $('#ring')?.remove(), 1400); }
function showHits() {
  const box = $('#seek input'), list = $('#hits'), on = document.activeElement === box && box.value.trim(); hits = on ? searchAll(box.value) : []; hitAt = Math.max(0, Math.min(hitAt, hits.length - 1)); list.hidden = !on;
  list.innerHTML = hits.map((h, i) => `<button class="mi ${i === hitAt ? 'hi' : ''}" data-hit="${i}">${ic(h.icon)}<span class="nm">${esc(h.name)}</span><span class="k">${esc(h.where)}</span></button>`).join('') || '<p class="empt">Nothing has those words.</p>';
  list.querySelector('.hi')?.scrollIntoView({ block: 'nearest' });
}
function takeHit(i) { const h = hits[i]; if (!h) return; $('#seek input').blur(); $('#hits').hidden = true; stage.focus({ preventScroll: true }); h.run(); }
function openSearch() { closePop(); const b = $('#seek input'); b.focus(); b.select(); hitAt = 0; showHits(); }

// ---------- Flow lines by hand ----------
const screenUnder = (x, y) => document.elementsFromPoint(x, y).map(n => n.closest('#screens .scr')?.dataset.s || n.closest('[data-l]')?.dataset.l).find(Boolean);
/** While a line's end is dragged: the line, the screen it would open, and the canvas moving along at its edges. */
function aimLine(d, x, y) {
  const w = toWorld(x, y), to = screenUnder(x, y), own = at.get(d.id)?.screen.id; d.to = to && to !== own ? to : null; d.px = x; d.py = y;
  flowLines({ a: worldRect(d.id), x: w.x, y: w.y, id: d.id });
  $('#aim')?.remove(); const r = d.to && rectOf(d.to);
  if (r) $('#over').insertAdjacentHTML('beforeend', `<div id="aim" style="left:${r.x - 5}px;top:${r.y - 5}px;width:${r.w + 10}px;height:${r.h + 10}px"><b>Opens ${esc(byId.get(d.to).name)}</b></div>`);
  d.timer ||= setInterval(() => {
    if (drag !== d) return clearInterval(d.timer);
    const b = stage.getBoundingClientRect(), edge = 44, push = (v, lo, hi) => v < lo + edge ? (lo + edge - v) / 3 : v > hi - edge ? (hi - edge - v) / 3 : 0, dx = push(d.px, b.left, b.right), dy = push(d.py, b.top, b.bottom);
    if (dx || dy) { const c = cam(); c.x += dx; c.y += dy; moveCam(); aimLine(d, d.px, d.py); }
  }, 16);
}
function dropLine(d, x, y) {
  clearInterval(d.timer); $('#aim')?.remove();
  if (d.to) { const name = byId.get(d.to).name; setLink([d.id], d.to); toast(`Opens ${name}.`, 'Undo', () => travel(undoStack, redoStack)); }
  else { flowLines(); if (!screenUnder(x, y)) linkMenu(d.id, x, y); }   // On empty canvas: choose from the list, make a screen, or remove the link.
}

// ---------- Pictures of screens ----------
// Painting 118 live phone screens takes about half a second; their pictures take a few milliseconds. So phone screens show their picture
// while they're small, and at middle sizes while the canvas moves. A changed screen is shown live until its new picture is ready.
const pictures = new Set(); let pictureTimer, taking = false, moving = false, moveTimer;
/** A short name for what a screen looks like. */
function nameFor(text) { let a = 0xdeadbeef, b = 0x41c6ce57; for (let i = 0; i < text.length; i++) { const c = text.charCodeAt(i); a = Math.imul(a ^ c, 2654435761); b = Math.imul(b ^ c, 1597334677); } return (a >>> 0).toString(36) + (b >>> 0).toString(36); }
const canPicture = s => bridge && s.w >= 400;
function wearPicture(n) { if (!n.pic || !pictures.has(n.pic)) return; n.node.style.setProperty('--pic', `url("picture/${n.pic}.png")`); n.node.classList.add('pic'); }
function picturesSoon() { clearTimeout(pictureTimer); if (bridge) pictureTimer = setTimeout(takePictures, 700); }
async function takePictures() {
  if (taking) return; taking = true;
  try {
    for (const [, n] of drawn) {
      if (!n.pic || n.node.classList.contains('pic') || !n.node.isConnected) continue;
      if (moving || drag || editingText) { picturesSoon(); return; }
      if (!pictures.has(n.pic)) { const copy = n.node.cloneNode(true); copy.classList.remove('pic'); await mac('takePicture', { name: n.pic, text: copy.outerHTML, w: n.node.offsetWidth, h: n.height }); pictures.add(n.pic); }
      wearPicture(n);
    }
  } catch { /* The live screens stay, only slower. */ } finally { taking = false; }
}
/** Which screens show as pictures now. */
function level() { const z = cam().z; $('#screens').classList.toggle('far', T === 'iphone' && z < (moving ? .62 : .3)); }
/** Called for every step of zooming or moving; things that can wait do. */
function stirred() {
  if (!moving) { moving = true; document.body.classList.add('moving'); }
  level(); clearTimeout(moveTimer);
  moveTimer = setTimeout(() => { moving = false; document.body.classList.remove('moving'); level(); overlay(); flowLines(); picturesSoon(); }, 160);
}

/** Called once by app.js. */
function organizeEvents() {
  const box = $('#seek input');
  box.addEventListener('input', () => { hitAt = 0; showHits(); }); box.addEventListener('focus', showHits); box.addEventListener('blur', () => { $('#hits').hidden = true; });
  box.addEventListener('keydown', e => {
    e.stopPropagation();
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); hitAt += e.key === 'ArrowDown' ? 1 : -1; showHits(); }
    if (e.key === 'Enter') { e.preventDefault(); takeHit(hitAt); }
    if (e.key === 'Escape') { box.value = ''; box.blur(); stage.focus({ preventScroll: true }); }
  });
  $('#hits').addEventListener('pointerdown', e => { e.preventDefault(); const i = e.target.closest('[data-hit]')?.dataset.hit; if (i != null) takeHit(+i); });
  $('#reach').addEventListener('pointerover', e => { const id = e.target.closest('[data-from]')?.dataset.from; [...$('#flow').children].forEach(n => n.classList.toggle('hot', !!id && n.dataset.line === id)); });
  $('#reach').addEventListener('pointerleave', () => $('#flow .hot')?.classList.remove('hot'));
  $('#focus').addEventListener('pointerdown', e => e.stopPropagation());
  $('#focus').addEventListener('click', e => {
    const b = e.target.closest('button'); if (!b) return; const f = focused[T] || [];
    if ('all' in b.dataset) focusOn(null);
    if (b.dataset.unfocus != null) focusOn(f.filter(g => g !== b.dataset.unfocus));
    if ('more' in b.dataset) { const r = b.getBoundingClientRect(); pickFeature('Show which feature too?', g => focusOn([...f, g]), [], r.left, r.bottom + 6); }
  });
}
