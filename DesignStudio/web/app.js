'use strict';
// Kel Engage Studio: the canvas. The design (D) is plain JSON; every change goes through edit(), which gives undo and saving.

// ---------- Small helpers ----------
const $ = q => document.querySelector(q), clone = o => structuredClone(o), uid = () => 'n' + Math.random().toString(36).slice(2, 9) + Date.now().toString(36).slice(-3);
const bridge = window.webkit?.messageHandlers?.studio;
/** Asks the Mac app to do something. Opened in a plain browser there's no Mac app: saving falls back to the browser. */
async function mac(what, more = {}) {
  if (bridge) return bridge.postMessage({ do: what, ...more });
  if (what === 'load') return localStorage.getItem('design');
  if (what === 'save') return localStorage.setItem('design', more.text);
  if (what === 'symbols') return [];
  if (what === 'copy') return navigator.clipboard.writeText(more.text);
  throw new Error('That works in the Mac app only.');
}
let toastTimer;
function toast(text, action, run) {
  const t = $('#toast');
  t.innerHTML = `<span>${esc(text)}</span>${action ? `<button>${esc(action)}</button>` : ''}`;
  if (action) t.querySelector('button').onclick = () => { t.classList.remove('on'); run(); };
  t.classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('on'), action ? 7000 : 3200);
}
const attempt = f => async (...a) => { try { return await f(...a); } catch (e) { toast(e?.message || String(e)); } };

// ---------- State ----------
const TABS = [['iphone', 'iPhone'], ['watch', 'Watch'], ['faces', 'Complications']];
let D = null, T = 'iphone', tool = 'select', sel = new Set(), undoStack = [], redoStack = [], clip = null;
let leftTab = 'screens', sideTab = 'edit', flowMode = 'selected', shownFlow = null, showOriginal = false, inkColor = '#ff3b30', picking = null, space = false;
let pointer = { x: 0, y: 0, on: false }, find = '', editingText = false;
const cams = { iphone: null, watch: null, faces: null };
const cam = () => cams[T] ||= { x: 40, y: 80, z: .4 };
let at = new Map();        // component id -> { el, screen, list, parent }
let byId = new Map();      // screen id -> screen
let drawn = new Map();     // screen id -> what was last drawn, so only changed screens redraw
let base = new Map();      // the original screens

const fresh = () => ({ v: 1, seed: SEED_VERSION, screens: clone(SEED), base: clone(SEED), comments: [], ink: [], flows: [], images: {}, dark: true, big: false });
const shown = () => { const f = focused[T]; return D.screens.filter(s => s.tab === T && (!f || f.includes(s.group))); };
const content = s => JSON.stringify([s.name, s.kind, s.w, s.h, s.els, s.cls, s.bg]);

function index() {
  at = new Map(); byId = new Map();
  for (const screen of D.screens) {
    byId.set(screen.id, screen);
    const walk = (list, parent) => list.forEach(el => { at.set(el.id, { el, screen, list, parent }); if (el.kids) walk(el.kids, el); });
    walk(screen.els, null);
  }
  base = new Map(D.base.map(s => [s.id, s]));
}

/** A newer app brings newer screens: ones Kel hasn't changed update, his changes stay. */
function bringUpToDate() {
  if (D.seed === SEED_VERSION) return;
  if ((D.seed || 1) < 2) D.dark = true;   // version 2 matched the screens to the app on Kel's phone, which is in dark mode
  const old = new Map(D.base.map(s => [s.id, s])), next = SEED.map(s => old.has(s.id) ? carryIds(old.get(s.id), clone(s)) : clone(s)), added = new Set();
  let kept = 0;
  for (const s of next) {
    const mine = D.screens.find(x => x.id === s.id);
    if (!mine) { if (!old.has(s.id)) { D.screens.push(clone(s)); added.add(s.id); } continue; }
    if (old.has(s.id) && content(mine) === content(old.get(s.id))) Object.assign(mine, clone(s), { x: mine.x, y: mine.y, group: mine.group !== old.get(s.id).group ? mine.group : s.group }); else kept++;
  }
  // Screens the app no longer has go too, unless Kel changed them.
  for (const s of [...D.screens]) if (old.has(s.id) && !next.some(q => q.id === s.id) && content(s) === content(old.get(s.id))) retire(s);
  D.base = clone(next); D.seed = SEED_VERSION;
  toast(`Screens updated to match the app.${kept ? ` ${kept} you changed were left alone.` : ''}`);
  return added;
}

// ---------- Changes, undo, saving ----------
const pack = () => { const { images, ...rest } = D; return JSON.stringify(rest); };
let lastKey = '', lastAt = 0, saveTimer, unsaved = false;
/** Makes one change. Changes with the same `key` close together (typing, arrow keys) undo as one. */
function edit(change, key = '') {
  if (showOriginal) { toast('This is the original. Turn off Show Original to make changes.'); render(); return; }
  const now = Date.now();
  if (!key || key !== lastKey || now - lastAt > 1200) { undoStack.push(pack()); if (undoStack.length > 150) undoStack.shift(); }
  lastKey = key; lastAt = now; redoStack = [];
  const out = change();
  changed();
  return out;
}
function changed() { index(); for (const id of sel) if (!thing(id)) sel.delete(id); render(); saveSoon(); }
function saveSoon() { unsaved = true; clearTimeout(saveTimer); saveTimer = setTimeout(flush, 500); }
async function flush() {
  clearTimeout(saveTimer);
  if (!unsaved || !D) return;
  unsaved = false;
  try { await mac('save', { text: JSON.stringify(D) }); } catch (e) { unsaved = true; toast('Not saved: ' + (e?.message || e), 'Try Again', flush); }
}
window.studioFlush = flush;
function travel(from, to) {
  if (!from.length) return toast(from === undoStack ? 'Nothing to undo.' : 'Nothing to redo.');
  to.push(pack());
  D = { ...JSON.parse(from.pop()), images: D.images };
  lastKey = '';
  changed();
}
const thing = id => at.get(id)?.el || byId.get(id) || D.ink.find(i => i.id === id) || D.comments.find(c => c.id === id);
const pickEls = () => [...sel].filter(id => at.has(id)), pickScreens = () => [...sel].filter(id => byId.has(id)), pickInk = () => D.ink.filter(i => sel.has(i.id));
function select(ids, add = false) { if (!add) sel = new Set(); for (const id of [ids].flat()) add && sel.has(id) ? sel.delete(id) : sel.add(id); if (sel.size) sideTab = 'edit'; overlay(); panels(); flowLines(); }

// ---------- Drawing the canvas ----------
function screenNode(s, live) {
  const n = document.createElement('div');
  n.className = `scr k-${s.kind} ${s.cls || ''} ${D.dark && !['watch', 'face', 'comp'].includes(s.kind) ? 'dk' : ''} ${D.big ? 'big' : ''} ${s.shot ? 'shot' : ''}`;
  n.dataset.s = s.id;
  n.style.width = s.w + 'px';
  if (live) n.style.height = s.h + 'px'; else n.style.minHeight = s.h + 'px';
  n.innerHTML = drawScreen(s) + (live || ['widget', 'comp', 'face', 'dialog'].includes(s.kind) ? '' : `<div class="fold" style="top:${s.h}px"></div>`);
  return n;
}
function render() {
  if (!D) return;
  const box = $('#screens'), want = new Set();
  document.body.className = `t-${tool}${document.body.classList.contains('nopanels') ? ' nopanels' : ''}${picking ? ' picking' : ''}`;
  for (const s0 of shown()) {
    const s = showOriginal && base.has(s0.id) ? { ...base.get(s0.id), x: s0.x, y: s0.y } : s0;
    want.add(s.id);
    const key = `${D.dark}${D.big}${showOriginal}` + content(s);
    let n = drawn.get(s.id);
    if (!n || n.key !== key) {
      const node = screenNode(s);
      if (n) n.node.replaceWith(node); else box.append(node);
      n = { key, node, pic: canPicture(s) && nameFor(key + (s.shot || '')) }; drawn.set(s.id, n);
      n.height = node.offsetHeight; heights.set(s.id, n.height); wearPicture(n); picturesSoon();
      const fold = node.querySelector(':scope > .fold');
      if (fold) fold.hidden = n.height <= s.h + 4;
    }
    n.node.style.left = s.x + 'px'; n.node.style.top = s.y + 'px';
  }
  for (const [id, n] of drawn) if (!want.has(id)) { n.node.remove(); drawn.delete(id); }
  drawAreas(); level(); drawInk(); flowLines(); overlay(); panels(); toolbar(); focusBar();
}
const heights = new Map();   // a screen's real height, kept while its feature is hidden
const heightOf = s => drawn.get(s.id)?.height || Math.max(heights.get(s.id) || 0, s.h);
function moveCam() { const c = cam(); $('#world').style.transform = `translate(${c.x}px,${c.y}px) scale(${c.z})`; $('#areas').style.setProperty('--iz', 1 / c.z); level(); overlay(); const z = $('#zoom'); if (z) z.textContent = Math.round(c.z * 100) + '%'; }
const toWorld = (x, y) => { const r = $('#stage').getBoundingClientRect(), c = cam(); return { x: (x - r.left - c.x) / c.z, y: (y - r.top - c.y) / c.z }; };
const nodeOf = id => document.querySelector(`#screens [data-id="${CSS.escape(id)}"]`);
/** A component's place in stage pixels. */
function rectOf(id) {
  const r0 = $('#stage').getBoundingClientRect(), s = byId.get(id), n = s ? drawn.get(id)?.node : nodeOf(id);
  if (!n) return null;
  const r = n.getBoundingClientRect();
  return { x: r.left - r0.left, y: r.top - r0.top, w: r.width, h: r.height };
}
function worldRect(id) { const r = rectOf(id), c = cam(); return r && { x: (r.x - c.x) / c.z, y: (r.y - c.y) / c.z, w: r.w / c.z, h: r.h / c.z }; }

let hover = null;
/** Names, selection, handles and comment pins: drawn at a steady size whatever the zoom. */
function overlay() {
  const o = $('#over'), c = cam(), html = [], px = (x, y) => [c.x + x * c.z, c.y + y * c.z], groups = new Map();
  const view = $('#stage').getBoundingClientRect();
  const changedIds = new Set(diffs().map(d => d.id));
  for (const s of shown()) {
    const [x, y] = px(s.x, s.y), w = s.w * c.z;
    const g = groups.get(s.group); if (!g || y < g.y || (y === g.y && x < g.x)) groups.set(s.group, { x: Math.min(x, g?.x ?? x), y: Math.min(y, g?.y ?? y) });
    if (x > view.width || y > view.height + 40 || x + w < 0 || y < -30 && y + heightOf(s) * c.z < 0 || w < 34) continue;
    html.push(`<div class="slabel ${sel.has(s.id) ? 'sel' : ''}" data-l="${esc(s.id)}" style="left:${x}px;top:${y - 3}px;max-width:${Math.max(w, 60)}px;${w < 100 ? 'font-size:10px;padding:1px 2px' : ''}">${changedIds.has(s.id) ? '<span class="dot" title="Changed"></span>' : ''}<span>${esc(s.name)}</span>${s.status ? `<span class="st ${esc(s.status)}">${esc(s.status)}</span>` : ''}${w > 200 ? `<span class="k">${KINDS[s.kind] || ''}</span>` : ''}</div>`);
  }
  for (const name of groups.keys()) { const a = areaOf(name), [x, y] = px(a.x, a.y); if (x < view.width && x + a.w * c.z > 0 && y < view.height + 30 && y + a.h * c.z > 0) html.push(`<button class="glabel" data-g="${esc(name)}" title="Click to show only this feature. Drag to move it. Right-click for more." style="left:${Math.max(4, x)}px;top:${Math.max(27, y - 2)}px;--c:${hueOf(name)};max-width:${Math.max(70, a.w * c.z)}px">${esc(name)}</button>`); }
  if (hover && !sel.has(hover)) { const r = rectOf(hover); if (r) html.push(`<div class="hbox" style="left:${r.x}px;top:${r.y}px;width:${r.w}px;height:${r.h}px"></div>`); }
  const ids = [...sel];
  for (const id of ids) {
    const r = inkRect(id) || (thing(id) && !D.comments.some(k => k.id === id) && rectOf(id));
    if (!r) continue;
    html.push(`<div class="sbox ${byId.has(id) ? 's' : ''} ${ids.length > 1 ? 'multi' : ''}" style="left:${r.x - 2}px;top:${r.y - 2}px;width:${r.w + 4}px;height:${r.h + 4}px"></div>`);
    if (ids.length === 1 && at.has(id) && !showOriginal) {
      const { el } = at.get(id);
      html.push(`<button class="hdl" data-h="link" title="Drag to the screen this opens" style="left:${r.x + r.w + 6}px;top:${r.y + r.h / 2 - 11}px">${ic('arrow.right')}</button>`);
      html.push(`<button class="hdl" data-h="add" title="Add below" style="left:${r.x + r.w / 2 - 11}px;top:${r.y + r.h + 6}px">${ic('plus')}</button>`);
      if (el.free || el.h) html.push(`<button class="hdl sz" data-h="size" title="Drag to resize" style="left:${r.x + r.w - 6}px;top:${r.y + r.h - 6}px"></button>`);
    }
  }
  if (!D.hideNotes) visibleComments().forEach(k => { const p = commentPlace(k); if (p) html.push(`<button class="pin ${k.done ? 'done' : asked(k) ? 'ask' : ''}" data-c="${k.id}" style="left:${c.x + p.x * c.z}px;top:${c.y + p.y * c.z}px" title="${esc(asked(k) ? k.replies.at(-1).text : k.text)}">${asked(k) ? '?' : k.n}</button>`); });
  o.innerHTML = html.join('');
}

// ---------- Drawing and comments on top ----------
/** Marks and comments made on a screen are kept relative to it, so they move with it. */
const origin = id => { const s = byId.get(id); return s ? { x: s.x, y: s.y } : { x: 0, y: 0 }; };
const inkHere = () => D.hideNotes ? [] : D.ink.filter(i => i.tab === T && (!i.screen || byId.has(i.screen)));
function inkShape(i) {
  const p = i.pts, col = i.color, w = i.w || 5;
  if (i.kind === 'pen' || i.kind === 'mark') return `<polyline points="${p.map(q => q.join()).join(' ')}" fill="none" stroke="${col}" stroke-width="${i.kind === 'mark' ? 26 : w}" stroke-opacity="${i.kind === 'mark' ? .35 : 1}" stroke-linecap="round" stroke-linejoin="round"/>`;
  const [a, b = a] = p;
  if (i.kind === 'box') return `<rect x="${Math.min(a[0], b[0])}" y="${Math.min(a[1], b[1])}" width="${Math.abs(a[0] - b[0])}" height="${Math.abs(a[1] - b[1])}" rx="8" fill="none" stroke="${col}" stroke-width="${w}"/>`;
  if (i.kind === 'arrow') { const g = Math.atan2(b[1] - a[1], b[0] - a[0]), h = 26, q = t => `${b[0] - h * Math.cos(g + t)},${b[1] - h * Math.sin(g + t)}`; return `<path d="M${a.join()} L${b.join()} M${q(.5)} L${b.join()} L${q(-.5)}" fill="none" stroke="${col}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round"/>`; }
  if (i.kind === 'words') return `<foreignObject x="${a[0]}" y="${a[1]}" width="280" height="${Math.max(80, 30 + 28 * Math.ceil((i.text || '').length / 22 + (i.text || '').split('\n').length - 1))}"><div xmlns="http://www.w3.org/1999/xhtml" style="background:#ffe98a;color:#222;border-left:6px solid ${col};border-radius:8px;padding:10px 12px;font:600 20px/1.35 -apple-system;white-space:pre-wrap;word-break:break-word">${esc(i.text || '…')}</div></foreignObject>`;
  return '';
}
function drawInk(extra) { $('#ink').innerHTML = [...inkHere(), ...(extra ? [extra] : [])].map(i => { const o = origin(i.screen); return `<g data-ink="${i.id}" transform="translate(${o.x},${o.y})" style="pointer-events:${tool === 'select' ? 'visiblePainted' : 'none'}">${inkShape(i)}</g>`; }).join(''); }
function inkRect(id) { const n = $('#ink').querySelector(`[data-ink="${CSS.escape(id)}"]`); if (!n) return null; const r = n.getBoundingClientRect(), r0 = $('#stage').getBoundingClientRect(); return { x: r.left - r0.left, y: r.top - r0.top, w: r.width, h: r.height }; }
const visibleComments = () => D.comments.filter(k => k.tab === T && (!k.done || D.showDone));
function commentPlace(k) {
  if (k.el && at.has(k.el)) { const r = worldRect(k.el); if (r) return { x: r.x + r.w * (k.fx ?? .9), y: r.y + r.h * (k.fy ?? .2) }; }
  if (k.screen) { const s = byId.get(k.screen); return s && { x: s.x + k.x, y: s.y + k.y }; }
  return { x: k.x, y: k.y };
}
const thread = k => (k.text ? `<p class="said">${esc(k.text)}</p>` : '') + (k.replies || []).map(r => `<p class="said ${r.by === 'Claude' ? 'claude' : ''}"><b>${esc(r.by)}</b> ${esc(r.text)}</p>`).join('');
function commentPop(k, x, y) {
  const answering = asked(k);   // Claude asked something: the words here are Kel's answer
  const p = popup(`<div style="width:290px">${answering ? thread(k) : ''}<textarea rows="4" placeholder="${answering ? 'Your answer' : 'What should change here?'}">${answering ? '' : esc(k.text)}</textarea>${answering ? '' : thread({ ...k, text: '' })}<div class="row" style="margin-top:7px;justify-content:space-between"><span class="row"><button data-a="done">${k.done ? 'Reopen' : 'Resolve'}</button><button data-a="del">Delete</button></span><button class="main" data-a="ok">Save</button></div></div>`, x, y, () => save());
  const t = p.querySelector('textarea'), isNew = !D.comments.includes(k); let over = false;
  const save = () => { if (over) return; over = true; const text = t.value.trim(); if (answering) return text ? edit(() => { k.replies.push({ by: 'Kel', text, at: new Date().toISOString() }); }) : render(); if (isNew ? text : text !== k.text) edit(() => { k.text = text; if (isNew) D.comments.push(k); }); else render(); };
  t.focus();
  t.onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); closePop(); } e.stopPropagation(); if (e.key === 'Escape') closePop(); };
  p.onclick = e => {
    const a = e.target.closest('[data-a]')?.dataset.a;
    if (a === 'ok') closePop();
    if (a === 'done' && !isNew) { over = true; closePop(); edit(() => { const text = t.value.trim(); if (!answering) k.text = text; else if (text) k.replies.push({ by: 'Kel', text, at: new Date().toISOString() }); k.done = !k.done; }); }
    if (a === 'del') { over = true; closePop(); if (!isNew) edit(() => { D.comments = D.comments.filter(c => c !== k); }); }
  };
}

// ---------- Flow lines ----------
function linksOf(s) { const out = []; const walk = l => l.forEach(e => { if (e.link && e.link !== 'back') out.push(e); if (e.kids) walk(e.kids); }); walk(s.els); return out; }
function flowLines(extra) {
  const lines = [], reach = [], k = Math.max(1, .45 / cam().z);   // Arrowheads stay big enough to grab when zoomed out.
  const curve = (a, s, col, wide, n, id) => {
    const right = s.x + s.w / 2 > a.x + a.w / 2, x1 = right ? a.x + a.w : a.x, y1 = a.y + a.h / 2, x2 = right ? s.x : s.x + s.w, y2 = s.y + Math.min(90, heightOf(s) / 2), bend = Math.max(60, Math.abs(x2 - x1) * .4) * (right ? 1 : -1);
    const m = [(x1 + x2) / 2, (y1 + y2) / 2], d = `M${x1},${y1} C${x1 + bend},${y1} ${x2 - bend},${y2} ${x2},${y2}`;
    if (id) reach.push(`<g data-from="${esc(id)}"><path d="${d}"/><circle cx="${x2}" cy="${y2}" r="${24 * k}"/><title>Drag to another screen to change what this opens. Click to choose from a list.</title></g>`);
    return `<g ${id ? `data-line="${esc(id)}"` : ''}><path d="${d}" fill="none" stroke="${col}" stroke-width="${wide / 2}" vector-effect="non-scaling-stroke" opacity=".75"/><path d="M${x2},${y2} l${(right ? -22 : 22) * k},${-11 * k} v${22 * k} z" fill="${col}"/><circle cx="${x1}" cy="${y1}" r="${wide * 1.7 * Math.min(k, 3)}" fill="${col}"/>${n ? `<circle cx="${m[0]}" cy="${m[1]}" r="25" fill="${col}"/><text x="${m[0]}" y="${m[1]}">${n}</text>` : ''}</g>`;
  };
  if (shownFlow) {
    const f = D.flows.find(x => x.id === shownFlow);
    if (f) f.steps.forEach((st, i) => { const next = byId.get(f.steps[i + 1]?.s), a = st.press && worldRect(st.press); if (a && drawn.has(next?.id)) lines.push(curve(a, next, '#ff7a00', 8, i + 1)); });
  } else if (flowMode !== 'off') {
    const mine = new Set([...pickScreens(), ...pickEls().map(id => at.get(id).screen.id)]), one = new Set(pickEls());
    for (const s of shown()) for (const e of linksOf(s)) {
      const to = byId.get(e.link);
      if (!to || !drawn.has(to.id) || e.id === extra?.id || (at.get(e.id).parent?.t === 'tabbar' && !one.has(e.id))) continue;
      const lit = one.size ? one.has(e.id) || [...one].some(id => at.get(id).el.kids?.includes(e)) : mine.has(s.id) || mine.has(to.id);
      if (flowMode === 'all' || lit) { const a = worldRect(e.id); if (a) lines.push(curve(a, to, lit ? (mine.has(s.id) ? '#0a6cff' : '#8a5cf6') : '#7d8696', lit ? 6 : 3, 0, !showOriginal && e.id)); }
    }
  }
  if (extra?.a) lines.push(`<path d="M${extra.a.x + (extra.x > extra.a.x + extra.a.w / 2 ? extra.a.w : 0)},${extra.a.y + extra.a.h / 2} L${extra.x},${extra.y}" stroke="#0a6cff" stroke-width="3" vector-effect="non-scaling-stroke" stroke-dasharray="9 6" fill="none"/><circle cx="${extra.x}" cy="${extra.y}" r="${8 * k}" fill="#0a6cff"/>`);
  $('#flow').innerHTML = lines.join('');
  $('#reach').innerHTML = reach.join('');   // What takes hold of a line lies under the screens, so a line never covers a button.
}

// ---------- Camera ----------
function zoomAt(z, x, y) { const c = cam(), r = $('#stage').getBoundingClientRect(), px = (x ?? r.left + r.width / 2) - r.left, py = (y ?? r.top + r.height / 2) - r.top, n = Math.max(.04, Math.min(6, z)); c.x = px - (px - c.x) * n / c.z; c.y = py - (py - c.y) * n / c.z; c.z = n; moveCam(); }
function fitTo(rects, most = 1.4) {
  if (!rects.length) return;
  const r = $('#stage').getBoundingClientRect(), x = Math.min(...rects.map(q => q.x)), y = Math.min(...rects.map(q => q.y)) - 40, X = Math.max(...rects.map(q => q.x + q.w)), Y = Math.max(...rects.map(q => q.y + q.h)), c = cam();
  c.z = Math.max(.04, Math.min(most, (r.width - 80) / (X - x), (r.height - 100) / (Y - y)));
  c.x = (r.width - (X - x) * c.z) / 2 - x * c.z; c.y = (r.height - (Y - y) * c.z) / 2 - y * c.z + 14;
  moveCam();
}
const screenRect = s => ({ x: s.x, y: s.y, w: s.w, h: heightOf(s) });
function goTo(id) { const s = byId.get(id) || at.get(id)?.screen; if (!s) return; if (s.tab !== T) setTab(s.tab); if (!shown().includes(s)) focusOn(null, false); select(id); fitTo([screenRect(s)], T === 'iphone' ? 1 : 2.2); }
function setTab(t) { T = t; sel.clear(); hover = null; shownFlow = null; drawn.forEach(n => n.node.remove()); drawn.clear(); const isNew = !cams[t]; render(); if (isNew) fitTo(shown().map(screenRect)); else moveCam(); }

// ---------- Putting components in ----------
function make(t, more = {}) { const give = e => { const { kids, ...rest } = e, out = { ...clone(TYPES[e.t].make && !e.set ? TYPES[e.t].make : {}), ...clone(rest) }; delete out.set; const k = kids || out.kids; if (k) out.kids = k.map(give); out.id = uid(); return out; }; return give({ t, ...more }); }
function renew(e) { const map = new Map(), walk = x => { const id = uid(); map.set(x.id, id); x.id = id; x.kids?.forEach(walk); }; walk(e); return e; }
/** Puts `e` in a list, changed to suit where it lands. Rows dropped straight on a phone screen get a section of their own. */
function put(e, screen, parent, i, free) {
  if (free || ['face', 'comp'].includes(screen.kind)) {
    const T1 = TYPES[e.t], r = free || { x: 10, y: 10 }, size = screen.kind === 'face' && e.t !== 'slot' && sizeOf(e);
    // Dropped on an empty slot of its size: it takes the slot's place.
    const hole = size && screen.els.find(x => x.t === 'slot' && sizeOf(x) === size && x.free && Math.abs(r.x + (e.free?.w || T1.w) / 2 - x.free.x - x.free.w / 2) < x.free.w / 2 && Math.abs(r.y + (e.free?.h || T1.h) / 2 - x.free.y - x.free.h / 2) < x.free.h / 2);
    if (hole) { e.free = { ...hole.free }; if (hole.corner) e.corner = hole.corner; screen.els.splice(screen.els.indexOf(hole), 1, e); return e; }
    e.free = { x: Math.round(r.x), y: Math.round(r.y), ...(e.free?.w || T1.w || !['button', 'barbtn', 'symbol', 'label', 'chip'].includes(e.t) ? { w: e.free?.w || T1.w || Math.min(screen.w - 40, 320) } : {}), ...(e.free?.h || T1.h ? { h: e.free?.h || T1.h } : {}) };
    screen.els.push(e);
    return e;
  }
  delete e.free;
  if (parent) { const out = fit(e, parent.t); parent.kids ||= []; parent.kids.splice(i ?? parent.kids.length, 0, out); return out; }
  let out = fit(e, 'root');
  if (TYPES[out.t].row && ['phone', 'sheet', 'cover'].includes(screen.kind)) out = { id: uid(), t: 'section', kids: [out] };
  if (i == null) { i = screen.els.findIndex(x => TYPES[x.t]?.pin); if (i < 0) i = screen.els.length; }
  screen.els.splice(i, 0, out);
  return out.t === 'section' && out.kids[0]?.id === e.id ? out.kids[0] : out;
}
/** Where something would land under the pointer: inside which component, and between which two. */
function landing(e, cx, cy, skip = new Set()) {
  const under = document.elementsFromPoint(cx, cy), sn = under.map(n => n.closest('#screens .scr')).find(Boolean);
  if (!sn) return null;
  const screen = byId.get(sn.dataset.s);
  if (['face', 'comp'].includes(screen.kind)) return { screen, free: true };
  let hit = under.find(n => sn.contains(n) && n.closest('[data-id]') && !skip.has(n.closest('[data-id]').dataset.id))?.closest('[data-id]'), parent = null;
  while (hit) {
    const it = at.get(hit.dataset.id)?.el, r = hit.getBoundingClientRect();
    if (it && !skip.has(it.id) && it.kids && accepts(it.t, e)) {
      // A row or button near the edge of a strip of tiles goes above or below the strip, not into it.
      const strip = TYPES[it.t].axis === 'x' && !['navbar', 'tabbar'].includes(it.t) && !SMALL.filter(x => x !== 'button').includes(e.t), edge = r.height * .28;
      if (!strip || (cy > r.top + edge && cy < r.bottom - edge)) { parent = it; break; }
    }
    hit = hit.parentElement?.closest('[data-id]');
  }
  const list = (parent ? parent.kids : screen.els).filter(x => !x.free), axis = parent ? TYPES[parent.t].axis : 'y';
  const boxes = list.map(x => ({ x, r: nodeOf(x.id)?.getBoundingClientRect() })).filter(b => b.r && !skip.has(b.x.id));
  const grid = parent && ['grid', 'chips'].includes(parent.t);
  let before = boxes.find(({ r }) => grid ? cy < r.bottom && cx < r.left + r.width / 2 : axis === 'x' ? cx < r.left + r.width / 2 : cy < r.top + r.height / 2);
  if (!parent && !before) before = boxes.find(b => TYPES[b.x.t].pin);
  if (!parent && before?.x.t === 'navbar' && !TYPES[e.t].pin && e.t !== 'navbar') before = boxes[boxes.indexOf(before) + 1];
  const full = parent ? parent.kids : screen.els, index = before ? full.indexOf(before.x) : full.length, near = before || boxes.at(-1);
  return { screen, parent, index, line: near && { r: near.r, axis, after: !before }, box: (parent ? nodeOf(parent.id) : sn).getBoundingClientRect() };
}
function showLanding(l) {
  document.querySelectorAll('.drop,.into').forEach(n => n.remove());
  if (!l || l.free) return;
  const r0 = $('#stage').getBoundingClientRect(), add = (cls, x, y, w, h) => { const n = document.createElement('div'); n.className = cls; n.style.cssText = `left:${x - r0.left}px;top:${y - r0.top}px;width:${w}px;height:${h}px`; $('#over').append(n); };
  if (l.parent) add('into', l.box.left - 3, l.box.top - 3, l.box.width + 6, l.box.height + 6);
  if (l.line) { const { r, axis, after } = l.line; axis === 'x' ? add('drop', (after ? r.right + 1 : r.left - 4), r.top, 4, r.height) : add('drop', r.left, (after ? r.bottom + 1 : r.top - 4), r.width, 4); }
}
function take(id) { const i = at.get(id); i.list.splice(i.list.indexOf(i.el), 1); return i.el; }
/** Of the chosen components, the ones not already inside another chosen one, in reading order. */
function tops(ids = pickEls()) { const set = new Set(ids), order = [...at.keys()]; return ids.filter(id => { let p = at.get(id).parent; while (p) { if (set.has(p.id)) return false; p = at.get(p.id)?.parent; } return true; }).sort((a, b) => order.indexOf(a) - order.indexOf(b)); }
function addPart(t, where) {
  const e = make(t), l = where || (() => {
    const id = pickEls().at(-1);
    if (id) { const { el, screen, parent, list } = at.get(id); if (el.kids && accepts(el.t, e)) return { screen, parent: el }; if (!parent || accepts(parent.t, e)) return { screen, parent, index: list.indexOf(el) + 1 }; let p = parent; while (p && at.get(p.id).parent) p = at.get(p.id).parent; return { screen, index: screen.els.indexOf(p) + 1 }; }
    const s = byId.get(pickScreens()[0]); return s && { screen: s };
  })();
  if (!l) return toast('Click a screen first, or drag the component onto one.');
  const made = edit(() => put(e, l.screen, l.parent, l.index, l.at));
  select(made.id);
}

// ---------- Cut, copy, paste, delete ----------
function copy() {
  const ids = tops(), scr = pickScreens();
  if (ids.length) { clip = { kind: 'els', from: at.get(ids[0]).screen.id, items: ids.map(id => clone(at.get(id).el)) }; onClipboard(clip.items); return ids.length; }
  if (scr.length) { clip = { kind: 'screens', items: scr.map(id => clone(byId.get(id))) }; onClipboard(clip.items); return scr.length; }
  toast('Click something first.'); return 0;
}
function cut() { const n = copy(); if (!n) return; clip.cut = true; remove(true); toast(`Cut ${n === 1 ? '1 item' : n + ' items'}. Point where it goes and press ⌘V.`); }
function remove(quiet) {
  if (!sel.size) return;
  const ids = tops(), scr = new Set(pickScreens()), ink = new Set(pickInk().map(i => i.id)), n = ids.length + scr.size + ink.size;
  edit(() => { ids.forEach(take); D.screens = D.screens.filter(s => !scr.has(s.id)); D.ink = D.ink.filter(i => !ink.has(i.id) && !scr.has(i.screen)); });
  if (!quiet) toast(`Deleted ${n === 1 ? '1 item' : n + ' items'}.`, 'Undo', () => travel(undoStack, redoStack));
}
function paste() {
  if (!clip) return toast('Nothing to paste yet.');
  if (clip.kind === 'screens') {
    const w = toWorld(pointer.x, pointer.y);
    const made = edit(() => clip.items.map((s, i) => { const n = clone(s); if (!clip.cut || byId.has(s.id)) { n.id = uid(); n.els.forEach(renew); } n.name = byId.has(s.id) ? s.name + ' copy' : s.name; n.tab = T; n.x = Math.round(w.x + i * (s.w + 90)); n.y = Math.round(w.y); D.screens.push(n); return n.id; }));
    clip.cut = false; return select(made);
  }
  // Where the pointer is wins; from the menu, after what's selected.
  let l = pointer.on ? landing(clip.items[0], pointer.x, pointer.y) : null;
  if (l?.free) { const s = l.screen, w = toWorld(pointer.x, pointer.y); l.at = { x: w.x - s.x - 20, y: w.y - s.y - 20 }; }
  if (!l) { const id = pickEls().at(-1), s = byId.get(pickScreens()[0]); l = id ? { screen: at.get(id).screen, parent: at.get(id).parent, index: at.get(id).list.indexOf(at.get(id).el) + 1 } : s && { screen: s }; }
  if (!l) return toast('Point at a screen, then paste.');
  const made = edit(() => clip.items.map((e, i) => { const n = clone(e); if (!clip.cut || at.has(e.id)) renew(n); const p = l.parent && accepts(l.parent.t, n) ? l.parent : null; return put(n, l.screen, p, p === (l.parent || null) && l.index != null ? l.index + i : undefined, l.at && { x: l.at.x, y: l.at.y + i * 30 }).id; }));
  clip.cut = false;
  select(made);
}
/** Moves what's to the right along, a whole shelf at a time, so `n` covers nothing. */
function makeRoom(n, after) {
  const right = D.screens.filter(o => o.tab === n.tab && o !== after && o.x > after.x), band = new Set();
  let top = n.y, end = n.y + Math.max(n.h, heightOf(after)), more = true;
  while (more) { more = false; for (const o of right) if (!band.has(o) && o.y < end && o.y + heightOf(o) > top) { band.add(o); top = Math.min(top, o.y); end = Math.max(end, o.y + heightOf(o)); more = true; } }
  const by = n.x + n.w + 90 - Math.min(...[...band].map(o => o.x));
  if (by > 0 && band.size) for (const o of band) o.x += by;
}
/** Copying here also goes on the Mac's clipboard, so a picture there is always the newer thing to paste. */
async function pasteAny() { const spot = { ...pointer }, pic = bridge && await mac('clipboardPicture'); if (pic) await addPicture(pic, 'Pasted picture', spot.on ? spot.x : null, spot.y); else paste(); }
const onClipboard = items => { if (bridge) mac('copy', { text: items.map(i => i.name || describe(i)).join('\n') }).catch(() => {}); };
function duplicate() {
  const ids = tops(), scr = pickScreens();
  if (scr.length && !ids.length) {
    const made = edit(() => scr.map(id => { const s = byId.get(id), n = clone(s); n.id = uid(); n.els.forEach(renew); n.name = s.name + ' B'; n.status = 'Idea'; n.x = s.x + s.w + 90; makeRoom(n, s); D.screens.splice(D.screens.indexOf(s) + 1, 0, n); return n.id; }));
    return select(made);
  }
  if (ids.length) select(edit(() => ids.map(id => { const { el, list } = at.get(id), n = renew(clone(el)); if (n.free) { n.free.x += 14; n.free.y += 14; } list.splice(list.indexOf(el) + 1, 0, n); return n.id; })));
}
function nudge(dx, dy, big) {
  const k = big ? 10 : 1, ids = pickEls(), scr = pickScreens(), ink = pickInk();
  if (scr.length || ink.length || ids.some(id => at.get(id).el.free)) return edit(() => { scr.forEach(id => { const s = byId.get(id); s.x += dx * k * 10; s.y += dy * k * 10; }); ink.forEach(i => i.pts = i.pts.map(p => [p[0] + dx * k, p[1] + dy * k])); ids.forEach(id => { const f = at.get(id).el.free; if (f) { f.x += dx * k; f.y += dy * k; } }); }, 'nudge');
  if (ids.length !== 1) return;
  const { el, list } = at.get(ids[0]), i = list.indexOf(el), j = i + (dx + dy > 0 ? 1 : -1);
  if (j >= 0 && j < list.length) edit(() => { list.splice(i, 1); list.splice(j, 0, el); }, 'order');
}
/** Slides a panel right until it covers nothing. */
function clearSpot(s) { for (let i = 0; i < 400; i++) { const o = D.screens.find(q => q !== s && q.tab === s.tab && q.x < s.x + s.w + 30 && q.x + q.w + 30 > s.x && q.y < s.y + heightOf(s) + 60 && q.y + heightOf(q) + 60 > s.y); if (!o) return; s.x = o.x + o.w + (T === 'iphone' ? 90 : 50); } }
function newScreen(kind, els, more = {}, place = null) {
  const size = { phone: [440, 956], sheet: [440, 956], cover: [440, 956], dialog: [440, 420], widget: [364, 170], watch: [184, 224], face: [184, 224], comp: [100, 100] }[kind];
  const r = $('#stage').getBoundingClientRect(), near = byId.get(pickScreens()[0]) || at.get(pickEls()[0])?.screen, w = toWorld(r.left + r.width / 2, r.top + 100);
  const s = { id: uid(), tab: T, group: near?.group || focused[T]?.[0] || 'New', name: 'New screen', kind, src: '', w: size[0], h: size[1], status: 'Idea', els: els || [], x: Math.round(w.x - size[0] / 2), y: Math.round(w.y), ...more };
  if (place) { s.group = focused[T]?.[0] || 'Pictures'; s.x = Math.round(place.x - s.w / 2); s.y = Math.round(place.y - 40); clearSpot(s); edit(() => D.screens.push(s)); select(s.id); return s; }
  let last = null;
  if (near) { const row = shown().filter(o => o.group === near.group); s.y = near.y; s.x = Math.max(...row.filter(o => o.y === near.y).map(o => o.x + o.w)) + (T === 'iphone' ? 90 : 50); last = row.filter(o => o.y === near.y).sort((a, b) => a.x - b.x).at(-1); } else clearSpot(s);
  edit(() => { if (last) makeRoom(s, last); D.screens.push(s); });
  goTo(s.id);
  return s;
}
function blank(kind) {
  if (kind === 'phone') return [make('navbar', { title: 'New screen' }), make('section'), clone(byId.get('today')?.els.find(e => e.t === 'tabbar') || make('tabbar'))].map(renew);
  if (kind === 'sheet') return [make('navbar', { title: 'New sheet', large: false, kids: [{ t: 'barbtn', text: 'Cancel', side: 'left', link: 'back', set: 1 }, { t: 'barbtn', text: 'Save', side: 'right', strong: true, link: 'back', set: 1 }] }), make('section')];
  if (kind === 'watch') return [make('navbar', { title: 'New' }), make('section')];
  if (kind === 'dialog') return [make('actions')];
  return kind === 'widget' ? [make('text', { style: 'headline', text: 'New widget' })] : [];
}

// ---------- Pointer ----------
const stage = $('#stage');
let drag = null;
stage.addEventListener('pointermove', e => { pointer = { x: e.clientX, y: e.clientY, on: true }; if (!drag && !editingText && (tool === 'select' || tool === 'comment')) { const id = e.target.closest?.('#screens [data-id]')?.dataset.id || null; if (id !== hover) { hover = id; overlay(); } } });
stage.addEventListener('pointerleave', () => { pointer.on = false; if (hover) { hover = null; overlay(); } });
stage.addEventListener('wheel', e => { e.preventDefault(); if (editingText) endText(); stirred(); const c = cam(); if (e.ctrlKey || e.metaKey) zoomAt(c.z * Math.exp(-e.deltaY * (e.ctrlKey ? .01 : .003)), e.clientX, e.clientY); else { c.x -= e.shiftKey && !e.deltaX ? e.deltaY : e.deltaX; c.y -= e.shiftKey && !e.deltaX ? 0 : e.deltaY; moveCam(); } }, { passive: false });
let pinch = 1;
stage.addEventListener('gesturestart', e => { e.preventDefault(); pinch = cam().z; });
stage.addEventListener('gesturechange', e => { e.preventDefault(); stirred(); zoomAt(pinch * e.scale, e.clientX, e.clientY); });

stage.addEventListener('pointerdown', e => {
  if (editingText) { if (e.target.isContentEditable) return; endText(); }
  stage.focus({ preventScroll: true });
  if (e.button === 2) return;
  const w = toWorld(e.clientX, e.clientY), start = { cx: e.clientX, cy: e.clientY, w };
  const sn = e.target.closest('.scr'), over = e.target.closest('[data-l]')?.dataset.l, sid = sn?.dataset.s || over, eid = e.target.closest('#screens [data-id]')?.dataset.id;
  try { stage.setPointerCapture(e.pointerId); } catch {}
  if (picking) { const done = picking; picking = null; $('#hint').textContent = ''; if (sid) done(sid); else render(); return; }
  if (tool === 'hand' || space || e.button === 1) { const c = cam(); drag = { ...start, kind: 'pan', x: c.x, y: c.y }; document.body.classList.add('panning'); return; }
  const h = e.target.closest('[data-h]')?.dataset.h;
  if (h) { const id = pickEls()[0]; e.preventDefault(); if (h === 'size') nodeOf(id)?.closest('.scr').classList.remove('pic'); drag = { ...start, kind: h, id, f: clone(at.get(id).el.free || {}), h: at.get(id).el.h }; return; }
  const feature = e.target.closest('[data-g]')?.dataset.g;
  if (feature != null) { drag = { ...start, kind: 'feature', g: feature, all: shown().filter(s => s.group === feature).map(s => ({ s, x: s.x, y: s.y })) }; return; }
  const line = tool === 'select' && e.target.closest('[data-from]')?.dataset.from;
  if (line) { drag = { ...start, kind: 'line', id: line }; return; }
  const pin = e.target.closest('[data-c]')?.dataset.c;
  if (pin) { drag = { ...start, kind: 'pin', id: pin }; return; }
  if (tool === 'comment') { drag = { ...start, kind: 'comment', sid, eid, target: e.target }; return; }
  if (['pen', 'mark', 'arrow', 'box', 'words'].includes(tool)) {
    const o = origin(sid), p = [Math.round(w.x - o.x), Math.round(w.y - o.y)];
    drag = { ...start, kind: 'ink', o, i: { id: uid(), tab: T, screen: sid || null, kind: tool, color: inkColor, pts: [p] } };
    return;
  }
  const ink = e.target.closest('[data-ink]')?.dataset.ink, id = ink || eid || sid;
  if (!id) { drag = { ...start, kind: 'band', add: e.shiftKey, had: new Set(sel) }; if (!e.shiftKey) select([]); return; }
  if (e.shiftKey) { select(id, true); return; }
  const had = sel.has(id);
  if (!had) select(id);
  drag = { ...start, kind: 'maybe', id, had, target: e.target };
});

stage.addEventListener('pointermove', e => {
  if (!drag) return;
  const w = toWorld(e.clientX, e.clientY), dx = w.x - drag.w.x, dy = w.y - drag.w.y, far = Math.hypot(e.clientX - drag.cx, e.clientY - drag.cy) > 4;
  if (drag.kind === 'pan') { stirred(); const c = cam(); c.x = drag.x + e.clientX - drag.cx; c.y = drag.y + e.clientY - drag.cy; return moveCam(); }
  if (drag.kind === 'ink') {
    const p = [Math.round(w.x - drag.o.x), Math.round(w.y - drag.o.y)], i = drag.i;
    if (i.kind === 'pen' || i.kind === 'mark') i.pts.push(p); else if (i.kind !== 'words') i.pts[1] = p;
    return drawInk(i);
  }
  if (drag.kind === 'band') { const r0 = stage.getBoundingClientRect(), b = drag.b = { x: Math.min(e.clientX, drag.cx) - r0.left, y: Math.min(e.clientY, drag.cy) - r0.top, w: Math.abs(e.clientX - drag.cx), h: Math.abs(e.clientY - drag.cy) }; const hit = shown().filter(s => { const r = rectOf(s.id); return r && r.x < b.x + b.w && r.x + r.w > b.x && r.y < b.y + b.h && r.y + r.h > b.y; }).map(s => s.id); sel = new Set([...(drag.add ? drag.had : []), ...hit]); overlay(); $('#over').insertAdjacentHTML('beforeend', `<div class="band" style="left:${b.x}px;top:${b.y}px;width:${b.w}px;height:${b.h}px"></div>`); return; }
  if (drag.kind === 'maybe' && far) startMove(e);
  if (['link', 'line'].includes(drag.kind) && (far || drag.live)) { drag.live = true; return aimLine(drag, e.clientX, e.clientY); }
  if (drag.kind === 'size') { const n = nodeOf(drag.id), el = at.get(drag.id).el; drag.next = el.free ? { w: Math.max(10, Math.round((drag.f.w || n.offsetWidth) + dx)), h: Math.max(6, Math.round((drag.f.h || n.offsetHeight) + dy)) } : { h: Math.max(4, Math.round((drag.h || n.offsetHeight) + dy)) }; n.style.height = drag.next.h + 'px'; if (drag.next.w) n.style.width = drag.next.w + 'px'; return overlay(); }
  if (drag.kind === 'screens' || drag.kind === 'feature' && (far || drag.d)) { for (const { s, x, y } of drag.all) { const n = drawn.get(s.id).node; n.style.left = x + dx + 'px'; n.style.top = y + dy + 'px'; } drag.d = [dx, dy]; if (drag.kind === 'feature') { const n = [...$('#areas').children].find(q => q.dataset.area === drag.g); if (n) n.style.transform = `translate(${dx}px,${dy}px)`; } return overlay(); }
  if (drag.kind === 'inkmove') { drag.d = [dx, dy]; for (const i of pickInk()) { const o = origin(i.screen); $('#ink').querySelector(`[data-ink="${i.id}"]`)?.setAttribute('transform', `translate(${o.x + dx},${o.y + dy})`); } return overlay(); }
  if (drag.kind === 'els' || drag.kind === 'part') {
    drag.ghost.style.left = e.clientX - drag.gx + 'px'; drag.ghost.style.top = e.clientY - drag.gy + 'px';
    drag.free = e.metaKey || drag.wasFree; drag.copy = e.altKey;
    drag.l = landing(drag.e, e.clientX, e.clientY, drag.copy ? new Set() : drag.skip);
    showLanding(drag.free ? null : drag.l);
  }
});
function startMove(e) {
  const ids = [...sel];
  if (showOriginal) { drag = null; return; }
  if (pickScreens().length) { drag.kind = 'screens'; drag.all = pickScreens().map(id => { const s = byId.get(id); return { s, x: s.x, y: s.y }; }); return; }
  if (pickInk().length) { drag.kind = 'inkmove'; return; }
  const list = tops(), skip = new Set(); const walk = x => { skip.add(x.id); x.kids?.forEach(walk); }; list.forEach(id => walk(at.get(id).el));
  if (!list.length || !ids.length) return;
  const first = nodeOf(drag.at || list[0]), r = first.getBoundingClientRect(), s = at.get(list[0]).screen;
  Object.assign(drag, { kind: 'els', ids: list, e: at.get(list[0]).el, skip, wasFree: list.every(id => at.get(id).el.free), gx: drag.cx - r.left, gy: drag.cy - r.top, ghost: ghostOf(list.map(nodeOf), s, r) });
  list.forEach(id => nodeOf(id).classList.add('dragging'));
}
function ghostOf(nodes, s, r) {
  const g = document.createElement('div');
  g.className = `ghost scr k-${s?.kind || 'phone'} ${D.dark ? 'dk' : ''}`; g.style.transform = `scale(${cam().z})`; g.style.width = (r ? r.width / cam().z : 300) + 'px'; g.style.position = 'fixed'; g.style.zIndex = 60;
  for (const n of nodes) { const c = n.cloneNode(true); c.style.position = 'relative'; c.style.left = c.style.top = '0'; g.append(c); }
  document.body.append(g);
  return g;
}
stage.addEventListener('pointerup', e => {
  const d = drag; drag = null;
  document.body.classList.remove('panning');
  if (!d) return;
  const moved = Math.hypot(e.clientX - d.cx, e.clientY - d.cy) > 4, w = toWorld(e.clientX, e.clientY);
  if (d.kind === 'maybe') { if (d.had && sel.size > 1) select(d.id); return; }
  if (d.kind === 'band') { overlay(); panels(); flowLines(); return; }
  if (d.kind === 'add') return addMenu(e.clientX, e.clientY);
  if (d.kind === 'link' || d.kind === 'line') { if (d.live) return dropLine(d, e.clientX, e.clientY); if (d.kind === 'line') select(d.id); return linkMenu(d.id, e.clientX, e.clientY); }
  if (d.kind === 'feature' && !d.d) { const f = focused[T]; return focusOn(f?.length === 1 && f[0] === d.g ? null : [d.g]); }
  if (d.kind === 'size') { if (d.next) edit(() => { const el = at.get(d.id).el; if (el.free) Object.assign(el.free, d.next); else el.h = d.next.h; }); return; }
  if (d.kind === 'screens' || d.kind === 'feature') { if (d.d) edit(() => d.all.forEach(({ s, x, y }) => { s.x = Math.round((x + d.d[0]) / 10) * 10; s.y = Math.round((y + d.d[1]) / 10) * 10; })); return; }
  if (d.kind === 'inkmove') { if (d.d) edit(() => pickInk().forEach(i => { i.pts = i.pts.map(p => [Math.round(p[0] + d.d[0]), Math.round(p[1] + d.d[1])]); })); return; }
  if (d.kind === 'pin') { const k = D.comments.find(c => c.id === d.id); if (moved) edit(() => placeComment(k, e)); else commentPop(k, e.clientX, e.clientY); return; }
  if (d.kind === 'comment') { const k = { id: uid(), n: Math.max(0, ...D.comments.map(c => c.n)) + 1, tab: T, text: '', made: new Date().toISOString() }; placeComment(k, e); setTool('select'); return commentPop(k, e.clientX, e.clientY); }
  if (d.kind === 'ink') {
    if (d.i.kind === 'words') { setTool('select'); const p = popup('<div style="width:270px"><textarea rows="3" placeholder="Your note"></textarea><p class="dim" style="margin:5px 2px 0">Return to place it</p></div>', e.clientX, e.clientY, () => { const text = t.value.trim(); if (text) edit(() => D.ink.push({ ...d.i, text })); }), t = p.querySelector('textarea'); t.focus(); t.onkeydown = ev => { ev.stopPropagation(); if ((ev.key === 'Enter' && !ev.shiftKey) || ev.key === 'Escape') { ev.preventDefault(); closePop(); } }; return; }
    if (moved) edit(() => D.ink.push(d.i)); else drawInk();
    return;
  }
  if (d.kind === 'els') {
    d.ghost.remove(); showLanding(null); d.ids.forEach(id => nodeOf(id)?.classList.remove('dragging'));
    if (!d.l) return overlay();
    const s = d.l.screen, freely = d.free || d.l.free;
    const made = edit(() => {
      const els = d.ids.map(id => d.copy ? renew(clone(at.get(id).el)) : at.get(id).el), rects = d.ids.map(worldRect), anchor = d.l.parent ? d.l.parent.kids : s.els;
      let i = d.l.index; const next = anchor[i];
      if (!d.copy) { d.ids.forEach(take); if (!freely) i = next && anchor.includes(next) ? anchor.indexOf(next) : next ? Math.min(i, anchor.length) : anchor.length; }
      return els.map((x, n) => { const p = d.l.parent && accepts(d.l.parent.t, x) ? d.l.parent : null, f = freely && { x: rects[n].x + w.x - d.w.x - s.x, y: rects[n].y + w.y - d.w.y - s.y }; if (f && !x.free) x.free = { w: Math.round(rects[n].w) }; return put(x, s, freely ? null : p, freely ? undefined : i + n, f).id; });
    });
    select(made);
  }
});
stage.addEventListener('pointercancel', () => { clearInterval(drag?.timer); $('#aim')?.remove(); drag?.ghost?.remove(); drag = null; document.body.classList.remove('panning'); render(); });
function placeComment(k, e) {
  const w = toWorld(e.clientX, e.clientY), under = document.elementsFromPoint(e.clientX, e.clientY), el = under.map(n => n.closest('#screens [data-id]')).find(Boolean)?.dataset.id, s = under.map(n => n.closest('#screens .scr')).find(Boolean)?.dataset.s;
  delete k.el; delete k.screen; k.x = Math.round(w.x); k.y = Math.round(w.y);
  if (s) { const o = byId.get(s); k.screen = s; k.x = Math.round(w.x - o.x); k.y = Math.round(w.y - o.y); }
  if (el) { const r = worldRect(el); k.el = el; k.fx = (w.x - r.x) / r.w; k.fy = (w.y - r.y) / r.h; }
}
stage.addEventListener('dblclick', e => {
  if (tool !== 'select' || showOriginal) return;
  const lab = e.target.closest('[data-l]')?.dataset.l;
  if (lab) { select(lab); setTimeout(() => $('#sideBody [data-f=name]')?.select(), 0); return; }
  const ink = e.target.closest('[data-ink]')?.dataset.ink;
  if (ink) { const i = thing(ink); if (i.kind === 'words') { const t = promptBox('Note', i.text, v => edit(() => { i.text = v; })); } return; }
  const id = e.target.closest('#screens [data-id]')?.dataset.id;
  if (id && at.get(id)?.el.t === 'slot') return pickFunc(id, e.clientX, e.clientY);
  if (id) startText(id, e.target.closest('[data-p]'));
});
stage.addEventListener('contextmenu', e => {
  e.preventDefault();
  const g = e.target.closest('[data-g]')?.dataset.g; if (g != null) return featureMenu(g, e.clientX, e.clientY);
  const id = e.target.closest('#screens [data-id]')?.dataset.id || e.target.closest('.scr')?.dataset.s || e.target.closest('[data-l]')?.dataset.l || e.target.closest('[data-ink]')?.dataset.ink;
  if (id && !sel.has(id)) select(id);
  const x = e.clientX, y = e.clientY, el = at.get(id), has = !!id;
  menuPop([['Cut', '⌘X', cut, has], ['Copy', '⌘C', copy, has], ['Paste Here', '⌘V', () => command('paste')], ['Duplicate', '⌘D', duplicate, has], ['Delete', '⌫', remove, has], null,
    ...(el ? [['Add Below…', '+', () => addMenu(x, y)], ['Opens…', 'L', () => linkMenu(id, x, y)], ['Select What It’s In', 'esc', () => select(el.parent?.id || el.screen.id)], [el.el.hidden ? 'Unfade' : 'Fade Out', '', () => edit(() => { pickEls().forEach(i => { const q = at.get(i).el; q.hidden ? delete q.hidden : q.hidden = true; }); })], null] : []),
    ['Comment Here', '', () => { const k = { id: uid(), n: Math.max(0, ...D.comments.map(c => c.n)) + 1, tab: T, text: '' }; placeComment(k, { clientX: x, clientY: y }); commentPop(k, x, y); }], ['Play From Here', '⌘↩', () => command('play'), has]], x, y);
});
// Dragging from the Add panel, and pictures from the Finder.
$('#leftBody').addEventListener('pointerdown', e => {
  const t = e.target.closest('[data-part]')?.dataset.part;
  if (!t || e.button) return;
  const sx = e.clientX, sy = e.clientY; let d = null; e.preventDefault();
  const move = m => {
    if (!d && Math.hypot(m.clientX - sx, m.clientY - sy) > 5) { const el = make(t), tmp = document.createElement('div'); tmp.innerHTML = drawEl(el); d = { e: el, ghost: ghostOf([...tmp.children], { kind: T === 'iphone' ? 'phone' : T === 'watch' ? 'watch' : 'face' }) }; const T1 = TYPES[t]; d.ghost.style.width = (T1.w || (T === 'iphone' ? 380 : 170)) + 'px'; if (T1.h) d.ghost.style.height = T1.h + 'px'; }
    if (d) { d.ghost.style.left = m.clientX - 20 + 'px'; d.ghost.style.top = m.clientY - 10 + 'px'; const r = stage.getBoundingClientRect(); d.l = m.clientX > r.left && m.clientX < r.right ? landing(d.e, m.clientX, m.clientY) : null; if (d.l && (m.metaKey || d.l.free)) { const w = toWorld(m.clientX, m.clientY); d.l.at = { x: w.x - d.l.screen.x - 20, y: w.y - d.l.screen.y - 10 }; } showLanding(d.l?.at ? null : d.l); }
  };
  const up = () => { removeEventListener('pointermove', move); removeEventListener('pointerup', up); if (!d) return addPart(t); d.ghost.remove(); showLanding(null); if (d.l) select(edit(() => put(d.e, d.l.screen, d.l.parent, d.l.index, d.l.at)).id); };
  addEventListener('pointermove', move); addEventListener('pointerup', up);
});
addEventListener('dragover', e => { e.preventDefault(); if (e.dataTransfer) e.dataTransfer.dropEffect = 'copy'; if ($('#play').hidden) showLanding(landing({ t: 'image' }, e.clientX, e.clientY)); });
addEventListener('dragleave', e => { if (!e.relatedTarget) showLanding(null); });
addEventListener('drop', attempt(async e => { e.preventDefault(); showLanding(null); if (!$('#play').hidden) return; const x = e.clientX, y = e.clientY, all = [...e.dataTransfer.files], pics = all.filter(f => f.type.startsWith('image/')); if (!pics.length) return toast('Only picture files can be dropped here.'); const onScreen = !!landing({ t: 'image' }, x, y); for (const f of pics) await addPicture(await readFile(f), f.name.replace(/\.\w+$/, ''), x, y, onScreen); }));
const readFile = f => new Promise((ok, no) => { const r = new FileReader(); r.onload = () => ok(r.result); r.onerror = () => no(new Error("That picture couldn't be read.")); r.readAsDataURL(f); });
/** A picture onto a screen becomes a component; onto the empty canvas, a screen of its own. */
async function addPicture(src, name, x, y, onScreen = true) {
  const r = stage.getBoundingClientRect();
  if (x < r.left || x > r.right || y < r.top) x = null;
  const img = new Image(); img.src = src;
  try { await img.decode(); } catch { throw new Error("That picture couldn't be opened."); }
  // Every save holds every picture, so a camera photo is kept at a size that still looks sharp here.
  const big = Math.max(img.width, img.height) / 2900;
  if (big > 1) { const c = document.createElement('canvas'); c.width = img.width / big; c.height = img.height / big; c.getContext('2d').drawImage(img, 0, 0, c.width, c.height); src = c.toDataURL(src.startsWith('data:image/png') ? 'image/png' : 'image/jpeg', .88); }
  const id = uid(); D.images[id] = IMAGES[id] = src;
  const e = { id: uid(), t: 'image', img: id }, l = x != null && onScreen ? landing(e, x, y) : null;
  if (l && !l.free) { const w = l.screen.w - 40; e.h = Math.round(w * img.height / img.width); return select(edit(() => put(e, l.screen, l.parent, l.index)).id); }
  if (l) { const at1 = toWorld(x, y), w = Math.min(100, l.screen.w * .6), h = w * img.height / img.width; e.free = { w: Math.round(w), h: Math.round(h) }; return select(edit(() => put(e, l.screen, null, undefined, { x: at1.x - l.screen.x - w / 2, y: at1.y - l.screen.y - h / 2 })).id); }
  const kind = T === 'watch' ? 'watch' : T === 'faces' ? 'face' : 'phone', w = kind === 'phone' ? 440 : 184, h = Math.round(w * img.height / img.width);
  newScreen(kind, [{ ...e, h, free: { x: 0, y: 0, w, h } }], { name: name || 'Screenshot', w, h, shot: true }, x != null ? toWorld(x, y) : null);
}

// ---------- Typing on the canvas ----------
let ending = null;
function startText(id, node) {
  const { el } = at.get(id), n = node && nodeOf(id)?.contains(node) ? node : nodeOf(id)?.querySelector('[data-p]');
  if (!n || n.closest('[data-id]').dataset.id !== id) return;
  const p = n.dataset.p; select(id); editingText = true; n.closest('.scr').classList.remove('pic');
  n.innerText = el[p] ?? ''; n.contentEditable = 'true'; n.focus(); getSelection().selectAllChildren(n);
  ending = keep => { ending = null; editingText = false; n.contentEditable = 'false'; const v = n.innerText.replace(/\n$/, ''); drawn.get(at.get(id)?.screen.id) && (drawn.get(at.get(id).screen.id).key = ''); if (keep && v !== String(el[p] ?? '')) edit(() => { el[p] = v; }); else render(); };
  n.onkeydown = e => { e.stopPropagation(); if (e.key === 'Escape') endText(false); if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); endText(); stage.focus(); } if (e.key === 'Tab') { e.preventDefault(); endText(); step(e.shiftKey ? -1 : 1); const q = pickEls()[0]; if (q) startText(q); } };
  n.onblur = () => endText();
}
function endText(keep = true) { ending?.(keep); }
function step(d) { const id = pickEls()[0]; if (!id) return; const { list, el } = at.get(id), n = list[(list.indexOf(el) + d + list.length) % list.length]; if (n) select(n.id); }

// ---------- Pop-ups ----------
let onClose = null;
function closePop() { const f = onClose; onClose = null; $('#pops').innerHTML = ''; f?.(); }
function popup(html, x, y, closed) {
  closePop();
  $('#pops').innerHTML = `<div class="shade${x == null ? ' dim' : ''}"></div><div class="pop${x == null ? ' mid' : ''}">${html}</div>`;
  const p = $('#pops .pop'); onClose = closed || null;
  $('#pops .shade').onpointerdown = e => { e.preventDefault(); closePop(); };
  if (x != null) { p.style.left = Math.min(x, innerWidth - p.offsetWidth - 8) + 'px'; p.style.top = Math.max(8, Math.min(y, innerHeight - p.offsetHeight - 8)) + 'px'; }
  p.addEventListener('keydown', e => { if (e.key === 'Escape') { e.stopPropagation(); closePop(); } });
  return p;
}
function menuPop(items, x, y) {
  const p = popup(items.map((i, n) => i ? `<button class="mi" data-n="${n}" ${i[3] === false ? 'disabled' : ''}><span>${esc(i[0])}</span><span class="k">${esc(i[1] || '')}</span></button>` : '<hr class="m">').join(''), x, y);
  p.onclick = e => { const n = e.target.closest('[data-n]')?.dataset.n; if (n != null) { closePop(); items[n][2](); } };
}
/** Type to narrow, arrows and Return to choose. items: [label, detail, run] */
function chooser(title, items, x, y, most = 60) {
  const p = popup(`<div style="${x == null ? '' : 'width:300px'}"><input placeholder="${esc(title)}" spellcheck="false"><div class="list" style="margin-top:7px;max-height:420px;overflow:auto"></div></div>`, x, y), box = p.querySelector('input'), out = p.querySelector('.list');
  let hits = [], n = 0;
  const show = () => { const q = box.value.toLowerCase().split(/\s+/).filter(Boolean); hits = items.filter(i => q.every(w => (i[0] + ' ' + (i[1] || '')).toLowerCase().includes(w))).slice(0, most); n = Math.max(0, Math.min(n, hits.length - 1)); out.innerHTML = hits.map((h, i) => `<button class="mi ${i === n ? 'hi' : ''}" data-i="${i}"><span>${esc(h[0])}</span><span class="k">${esc(h[1] || '')}</span></button>`).join('') || '<p class="empt">No matches.</p>'; out.querySelector('.hi')?.scrollIntoView({ block: 'nearest' }); };
  box.oninput = () => { n = 0; show(); };
  box.onkeydown = e => { e.stopPropagation(); if (e.key === 'ArrowDown') { n++; e.preventDefault(); show(); } if (e.key === 'ArrowUp') { n--; e.preventDefault(); show(); } if (e.key === 'Enter' && hits[n]) { const h = hits[n]; closePop(); h[2](box.value); } if (e.key === 'Escape') closePop(); };
  out.onclick = e => { const i = e.target.closest('[data-i]')?.dataset.i; if (i != null) { const h = hits[i]; closePop(); h[2](box.value); } };
  show(); box.focus();
  if (x != null) p.style.top = Math.max(8, Math.min(y, innerHeight - p.offsetHeight - 8)) + 'px';
}
function promptBox(title, value, ok) { const p = popup(`<h2>${esc(title)}</h2><textarea rows="2">${esc(value || '')}</textarea><div class="row" style="justify-content:flex-end;margin-top:9px"><button data-a="no">Cancel</button><button class="main" data-a="ok">OK</button></div>`), t = p.querySelector('textarea'), go = () => { const v = t.value.trim(); closePop(); if (v) ok(v); }; t.select(); t.onkeydown = e => { e.stopPropagation(); if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); go(); } if (e.key === 'Escape') closePop(); }; p.onclick = e => { const a = e.target.dataset.a; if (a === 'ok') go(); if (a === 'no') closePop(); }; }
const partsHere = () => Object.entries(TYPES).filter(([, t]) => t.cat && (T === 'faces' || !t.face)).sort((a, b) => T === 'faces' ? !!b[1].face - !!a[1].face : 0);
function addMenu(x, y) { chooser('Add…', partsHere().map(([t, d]) => [d.name, d.cat, () => addPart(t)]), x, y); }
function setLink(ids, to) { edit(() => ids.forEach(id => { const e = at.get(id)?.el; if (!e) return; if (to) e.link = to; else delete e.link; })); }
function linkChoices(done) {
  const all = [...D.screens].sort((a, b) => (b.tab === T) - (a.tab === T));
  return [['Go back or close', '', () => done('back')], ['New screen', 'Makes one and links it', () => done(newLinked('phone'))], ['New sheet', 'Makes one and links it', () => done(newLinked('sheet'))], ...all.map(s => [s.name, `${TABS.find(t => t[0] === s.tab)[1]} · ${s.group}`, () => done(s.id)]), ['Nothing', 'Removes the link', () => done(null)]];
}
function newLinked(kind) { const k = T === 'iphone' ? kind : 'watch', keep = [...sel], c = { ...cam() }, id = newScreen(k, blank(k)).id; cams[T] = c; sel = new Set(keep); moveCam(); return id; }
function linkMenu(id, x, y) { const ids = sel.has(id) ? pickEls() : [id]; chooser('Opens which screen?', linkChoices(to => { setLink(ids, to); toast(to === 'back' ? 'Goes back.' : to ? `Opens ${byId.get(to).name}.` : 'Link removed.'); }), x, y, 200); }
let symbols = null;
async function iconPicker(now, done, x, y) {
  symbols ||= await mac('symbols').catch(() => []);
  const used = [...new Set([...JSON.stringify(D.screens).matchAll(/"icon":"([^"]+)"/g)].map(m => m[1]))], p = popup(`<div style="width:400px"><input placeholder="Search ${symbols.length.toLocaleString()} icons: cart, bell, figure.run" spellcheck="false"><div class="icg"></div></div>`, x, y), box = p.querySelector('input'), g = p.querySelector('.icg');
  const show = () => { const q = box.value.trim().toLowerCase(), hits = (q ? symbols.filter(s => q.split(/\s+/).every(w => s.includes(w))).sort((a, b) => a.length - b.length) : used).slice(0, 240); g.innerHTML = `<button data-i="" title="No icon">–</button>` + hits.map(s => `<button data-i="${esc(s)}" title="${esc(s)}" class="${s === now ? 'on' : ''}">${ic(s)}</button>`).join(''); };
  box.oninput = show; box.onkeydown = e => { e.stopPropagation(); if (e.key === 'Escape') closePop(); if (e.key === 'Enter') g.querySelectorAll('button')[1]?.click(); };
  g.onclick = e => { const b = e.target.closest('[data-i]'); if (b) { closePop(); done(b.dataset.i); } };
  show(); box.focus();
}

// ---------- Side panels ----------
function panels() { if (!D) return; leftPanel(); sidePanel(); }
function leftPanel() {
  const holds = document.activeElement?.closest('#leftBody') && document.activeElement.matches('input');
  $('#leftTabs').innerHTML = [['screens', 'Screens'], ['add', 'Add'], ['flows', 'Flows']].map(([k, n]) => `<button data-lt="${k}" class="${leftTab === k ? 'on' : ''}">${n}</button>`).join('');
  const b = $('#leftBody');
  if (b.dataset.for !== leftTab) { b.dataset.for = leftTab; b.innerHTML = leftTab === 'screens' ? '<input id="find" placeholder="Filter this list" spellcheck="false"><div class="out" style="margin-top:8px"></div>' : '<div class="out"></div>'; if (leftTab === 'screens') { $('#find').value = find; $('#find').oninput = e => { find = e.target.value; leftPanel(); }; } }
  const out = b.querySelector('.out'); let html = '';
  if (leftTab === 'screens') {
    const q = find.toLowerCase(), list = inTab().filter(s => !q || (s.name + s.group).toLowerCase().includes(q) || (q.length > 2 && JSON.stringify(s.els).toLowerCase().includes(q))), mod = new Set(diffs().map(d => d.id));
    for (const g of [...new Set(list.map(s => s.group))]) html += `<div class="gh ghf"><i class="dot" style="background:${hueOf(g)}"></i><span>${esc(g)}</span><button data-only="${esc(g)}" class="${focused[T]?.includes(g) ? 'on' : ''}" title="Show only this feature. ⇧-click to add it to what’s shown.">${focused[T]?.includes(g) ? 'Shown' : 'Show Only'}</button></div>` + list.filter(s => s.group === g).map(s => `<button class="li ${sel.has(s.id) ? 'on' : ''}" data-go="${esc(s.id)}"><span>${esc(s.name)}</span>${mod.has(s.id) ? '<i class="dot"></i>' : ''}${s.status ? `<i class="st ${esc(s.status)}" style="font-style:normal">${esc(s.status)}</i>` : ''}</button>`).join('');
    html += `<div class="row" style="margin-top:12px"><button data-cmd="newScreen">New Screen</button>${bridge ? '<button data-cmd="simulator">From Simulator</button>' : ''}</div>`;
  } else if (leftTab === 'add') {
    const all = partsHere(); html = '<p class="dim" style="margin:0 4px 8px">Click to add below what’s selected, or drag onto a screen.</p>'; if (T === 'faces') html = funcList() + html;
    for (const c of [...new Set(all.map(([, t]) => t.cat))]) html += `<div class="gh">${c}</div><div class="pal">${all.filter(([, t]) => t.cat === c).map(([k, t]) => `<button data-part="${k}">${ic(t.icon)}<span>${esc(t.name)}</span></button>`).join('')}</div>`;
  } else html = (D.flows.length ? '' : '<p class="empt">Play from a screen (⌘↩), press through the app, then save the flow. It’s kept here to replay or show on the canvas.</p>') + D.flows.map(f => `<div class="card ${shownFlow === f.id ? 'sel' : ''}"><b>${esc(f.name)}</b><p class="dim">${f.steps.map(s => esc(byId.get(s.s)?.name || 'Deleted screen')).join(' → ')}</p><div class="row"><button data-fl="play" data-id="${f.id}">Play</button><button data-fl="show" data-id="${f.id}">${shownFlow === f.id ? 'Hide' : 'Show'}</button><button data-fl="del" data-id="${f.id}">Delete</button></div></div>`).join('') + '<button class="main" data-cmd="play">Play a New Flow</button>';
  if (out._h !== html) { out.innerHTML = html; out._h = html; if (!holds && leftTab === 'screens') out.querySelector('.li.on')?.scrollIntoView({ block: 'nearest' }); }
}
$('#left').addEventListener('click', e => {
  const t = e.target.closest('button'); if (!t) return;
  if (t.dataset.lt) { leftTab = t.dataset.lt; leftPanel(); }
  if (t.dataset.go) goTo(t.dataset.go);
  if (t.dataset.only != null) { const g = t.dataset.only, f = focused[T] || []; focusOn(f.includes(g) ? f.filter(q => q !== g) : e.shiftKey ? [...f, g] : [g]); }
  if (t.dataset.cmd) command(t.dataset.cmd);
  const f = D.flows.find(x => x.id === t.dataset.id);
  if (t.dataset.fl === 'play') startPlay(f.steps);
  if (t.dataset.fl === 'del') edit(() => { D.flows = D.flows.filter(x => x !== f); if (shownFlow === f.id) shownFlow = null; });
  if (t.dataset.fl === 'show') { const id = shownFlow === f.id ? null : f.id, s = byId.get(f.steps[0].s); if (id && s && s.tab !== T) setTab(s.tab); shownFlow = id; sel.clear(); render(); if (id) fitTo(f.steps.map(x => byId.get(x.s)).filter(x => x?.tab === T).map(screenRect)); }
});

const OPTIONS = { circ: 'Circular', corner: 'Corner', rect: 'Rectangular', inline: 'Inline', tl: 'Top left', tr: 'Top right', bl: 'Bottom left', br: 'Bottom right' };
function fieldRow(key, name, kind, value) {
  const id = 'f-' + key, v = value ?? '';
  let c;
  if (Array.isArray(kind)) c = `<select id="${id}" data-f="${key}">${(kind.includes(v) ? kind : ['', ...kind]).map(k => `<option ${k === v ? 'selected' : ''} value="${esc(k)}">${esc(OPTIONS[k] || k || 'usual')}</option>`).join('')}</select>`;
  else if (kind === 'area') c = `<textarea id="${id}" data-f="${key}" rows="2">${esc(v)}</textarea>`;
  else if (kind === 'bool') c = `<input id="${id}" type="checkbox" data-f="${key}" ${v ? 'checked' : ''}>`;
  else if (kind === 'num') c = `<input id="${id}" type="number" data-f="${key}" value="${esc(v)}">`;
  else if (kind === 'icon') c = `<div class="row"><button data-icon="${key}" id="${id}">${v ? ic(v) + `<span>${esc(v)}</span>` : 'Choose…'}</button></div>`;
  else if (kind === 'tint') c = `<div class="row scrc">${['', ...TINTS].map(t => `<button class="tn ${t ? '' : 'none'} ${t === v ? 'on' : ''}" data-tint="${key}" data-v="${t}" title="${t || 'usual color'}" style="--c:${t ? { accent: '#0088ff', green: '#34c759', orange: '#ff9500', red: '#ff3b30', indigo: '#6155f5', teal: '#30b0c7', yellow: '#ffcc00', purple: '#cb30e0', pink: '#ff2d55', gray: '#8e8e93', primary: 'var(--ink)', secondary: 'var(--dim)' }[t] : 'transparent'}"></button>`).join('')}</div>`;
  else c = `<input id="${id}" data-f="${key}" value="${esc(v)}" spellcheck="false">`;
  return `<div class="fr ${kind === 'area' || kind === 'tint' ? 'top' : ''}"><label for="${id}">${esc(name)}</label>${c}</div>`;
}
function sidePanel() {
  const open = D.comments.filter(c => !c.done).length, ds = diffs(), n = ds.length;
  $('#sideTabs').innerHTML = [['edit', 'Edit', ''], ['comments', 'Comments', open], ['changes', 'Changes', n], ['checks', 'Checks', '']].map(([k, t, c]) => `<button data-st="${k}" class="${sideTab === k ? 'on' : ''}">${t}${c ? ` <span class="cnt">${c}</span>` : ''}</button>`).join('');
  const b = $('#sideBody'), a = document.activeElement;
  let html = '';
  if (sideTab === 'edit') {
    const ids = [...sel], id = ids[0], i = at.get(id), s = byId.get(id);
    if (!ids.length) html = `<p class="empt">Click anything on a screen to change it. Double-click words to type over them.</p><p class="empt"><b>Drag</b> to move, on any screen<br><b>⌥ drag</b> to copy<br><b>⌘ drag</b> to place it anywhere<br><b>⌘C, point, ⌘V</b> to paste where you point<br><b>⌘K</b> to jump to any screen</p><div class="row"><button data-cmd="help">All Shortcuts</button></div>`;
    else if (ids.length > 1) html = `<h3>${ids.length} selected</h3><div class="row"><button data-cmd="cut">Cut</button><button data-cmd="copy">Copy</button><button data-cmd="duplicate">Duplicate</button><button data-cmd="delete">Delete</button></div>${pickEls().length === ids.length ? `<div style="margin-top:12px">${fieldRow('tint', 'Color', 'tint', '')}</div>` : pickScreens().length === ids.length ? '<div class="row" style="margin-top:8px"><button data-a="line">Line Up in a Row</button><button data-cmd="feature">Make a Feature…</button></div>' : ''}`;
    else if (i) {
      const T1 = TYPES[i.el.t], to = i.el.link;
      html = `<h3>${esc(T1.name)}</h3><p class="dim" style="margin:-6px 0 10px">In ${esc(i.screen.name)}${i.parent ? ' › ' + esc(describe(i.parent)) : ''}</p>` + compPanel(i) + T1.fields.map(([k, nm, kd]) => fieldRow(k, nm, kd || 'text', i.el[k])).join('')
        + `<div class="gh">When it’s pressed</div><div class="row"><button data-a="link">${to === 'back' ? 'Goes back' : to ? 'Opens ' + esc(byId.get(to)?.name || 'a deleted screen') : 'Nothing yet. Choose…'}</button>${to && to !== 'back' && byId.has(to) ? '<button data-a="follow">Go There</button>' : ''}<button data-a="pick">Pick on Canvas</button></div>`
        + `<div class="gh">Note for Claude</div><textarea data-f="note" rows="2" placeholder="What it should do, if that isn’t clear">${esc(i.el.note || '')}</textarea>`
        + `<div class="gh">Place</div><div class="row"><button data-a="up" title="↑">Up</button><button data-a="down" title="↓">Down</button><button data-a="free" class="${i.el.free ? 'on' : ''}">Place Anywhere</button></div>${i.el.free ? `<div class="row" style="margin-top:7px;flex-wrap:nowrap">${['x', 'y', 'w', 'h'].map(k => `<label class="row" style="flex:1;flex-wrap:nowrap">${k.toUpperCase()}<input type="number" data-free="${k}" value="${i.el.free[k] ?? ''}"></label>`).join('')}</div>` : ''}`
        + `<div class="gh">Actions</div><div class="row"><button data-cmd="cut">Cut</button><button data-cmd="copy">Copy</button><button data-cmd="duplicate">Duplicate</button><button data-cmd="delete">Delete</button></div>`;
    } else if (s) {
      const sizes = { iphone: [['iPhone 16 Pro Max', 440, 956], ['iPhone 17', 402, 874], ['iPhone SE', 375, 667]], watch: [['Watch 44 mm (Series 5)', 184, 224], ['Watch 40 mm', 162, 197], ['Watch 46 mm', 208, 248], ['Ultra 49 mm', 205, 251]] }, list = ['widget', 'dialog', 'comp'].includes(s.kind) ? [] : sizes[s.tab === 'iphone' ? 'iphone' : 'watch'];
      const into = D.screens.flatMap(o => linksOf(o).filter(e => e.link === s.id && at.get(e.id).parent?.t !== 'tabbar').map(e => [o, e]));
      html = fieldRow('name', 'Name', 'text', s.name) + fieldRow('group', 'Group', 'text', s.group) + `<div class="fr"><label>Kind</label><select data-f="kind">${Object.entries(KINDS).map(([k, v]) => `<option value="${k}" ${k === s.kind ? 'selected' : ''}>${v}</option>`).join('')}</select></div>` + (list.length ? `<div class="fr"><label>Size</label><select data-size>${list.map(([nm, w, h]) => `<option value="${w}x${h}" ${w === s.w ? 'selected' : ''}>${nm}</option>`).join('')}${list.some(l => l[1] === s.w) ? '' : '<option selected>Its own size</option>'}</select></div>` : '')
        + `<div class="fr"><label>Status</label><div class="row">${['Idea', 'Approved', 'Cut'].map(k => `<button data-status="${k}" class="${s.status === k ? 'on' : ''}">${k}</button>`).join('')}</div></div><div class="fr top"><label>Notes</label><textarea data-f="notes" rows="3">${esc(s.notes || '')}</textarea></div>${s.src ? `<p class="dim">Built in ${esc(s.src)}</p>` : ''}`
        + (s.kind === 'face' ? facePanel(s) : '')
        + `<div class="gh">Opened by</div>${into.map(([o, e]) => `<button class="li" data-go="${esc(e.id)}"><span>${esc(label(e) || TYPES[e.t].name)} <span class="dim">on ${esc(o.name)}</span></span></button>`).join('') || '<p class="dim" style="margin:0 4px">Nothing yet.</p>'}`
        + `<div class="gh">Actions</div><div class="row"><button class="main" data-cmd="play">Play From Here</button><button data-cmd="focusHere">${focused[T] ? 'Show All Features' : 'Show Only This Feature'}</button><button data-cmd="feature">Move to a Feature…</button><button data-cmd="duplicate">Try a Variation</button><button data-cmd="copyPicture">Copy Picture</button>${base.has(s.id) && content(s) !== content(base.get(s.id)) ? '<button data-a="reset">Back to Original</button>' : ''}<button data-cmd="delete">Delete</button></div>`;
    } else { const k = thing(id); html = `<h3>Drawing</h3>${k?.kind === 'words' ? `<textarea data-f="text" rows="4">${esc(k.text)}</textarea>` : ''}<div class="row" style="margin-top:8px"><button data-cmd="delete">Delete</button></div>`; }
  } else if (sideTab === 'comments') {
    const list = [...D.comments].filter(c => !c.done || D.showDone);
    html = `<div class="row" style="margin-bottom:10px"><button class="main" data-a="newc">Add a Comment</button><button data-a="showdone" class="${D.showDone ? 'on' : ''}">Show Resolved</button></div>` + (list.map(c => { const s = byId.get(c.screen), e = at.get(c.el)?.el; return `<div class="card"><b>${c.n}</b> <span class="dim">${esc(s?.name || 'Canvas')}${e ? ' › ' + esc(describe(e)) : ''}</span>${thread(c)}<div class="row"><button data-cg="${c.id}">Show</button><button data-cd="${c.id}">${c.done ? 'Reopen' : 'Resolve'}</button></div></div>`; }).join('') || '<p class="empt">No comments. Press C, then click where the comment goes.</p>');
  } else if (sideTab === 'changes') {
    html = `<div class="row" style="margin-bottom:10px"><button class="main" data-cmd="send" ${n || open || D.ink.length || D.funcs?.length ? '' : 'disabled'}>Send to Claude</button><button data-cmd="original" class="${showOriginal ? 'on' : ''}">Show Original</button></div>${sendTo()}` + (D.news ? `<div class="card"><b>Claude finished, ${new Date(D.news.at).toLocaleDateString('en-US', { month: 'long', day: 'numeric' })}</b><ul>${D.news.lines.map(l => `<li>${esc(l)}</li>`).join('')}</ul><p class="dim">Your design from before is in File › Versions.</p><div class="row"><button data-a="hidenews">Hide</button></div></div>` : '') + (ds.map(d => `<div class="card"><b>${esc(d.name)}</b><ul>${d.lines.slice(0, 14).map(l => `<li>${esc(l)}</li>`).join('')}${d.lines.length > 14 ? `<li>and ${d.lines.length - 14} more</li>` : ''}</ul><div class="row">${byId.has(d.id) ? `<button data-go="${esc(d.id)}">Show</button>` : ''}${base.has(d.id) ? `<button data-reset="${esc(d.id)}">${byId.has(d.id) ? 'Back to Original' : 'Bring Back'}</button>` : ''}</div></div>`).join('') || '<p class="empt">Nothing changed from the app as it is today. Your changes are listed here as you make them.</p>');
  } else {
    const list = checks();
    html = `<p class="dim" style="margin:0 2px 10px">On the ${TABS.find(t => t[0] === T)[1]} tab. These are things to look at, not all are mistakes.</p>` + list.map(([title, items]) => `<div class="gh">${esc(title)} (${items.length})</div>${items.slice(0, 40).map(([id, text]) => `<button class="li" data-go="${esc(id)}"><span title="${esc(text)}">${esc(text)}</span></button>`).join('') || '<p class="dim" style="margin:0 8px">None.</p>'}`).join('');
  }
  const key = sideTab + [...sel].join() ;
  // While Kel is typing in a field, the panel isn't rebuilt under the cursor.
  if (a?.closest('#sideBody') && a.matches('input:not([type=checkbox]),textarea') && b._k === key) return;
  if (b._h !== html || b._k !== key) { const top = b._k === key ? b.scrollTop : 0; b.innerHTML = html; b._h = html; b._k = key; b.scrollTop = top; }
}
const sideBody = $('#sideBody');
function setField(k, v) {
  const ids = [...sel];
  edit(() => { for (const id of ids) { const o = thing(id); if (!o) continue; if (v === '' || v === false || v == null) { if (byId.has(id) && ['name', 'group', 'kind'].includes(k)) { if (k === 'name') o.name = ''; } else delete o[k]; } else o[k] = v;
    // One selected segment or tab at a time.
    if (k === 'on' && v && ['seg', 'tab'].includes(o.t)) at.get(id).list.forEach(x => { if (x !== o) delete x.on; }); } }, 'f' + k + ids.join());
}
sideBody.addEventListener('input', e => {
  const t = e.target;
  if (t.dataset.f) setField(t.dataset.f, t.type === 'checkbox' ? t.checked : t.type === 'number' ? (t.value === '' ? '' : Number(t.value)) : t.value);
  if (t.dataset.free) edit(() => { const f = at.get([...sel][0]).el.free; if (t.value === '') delete f[t.dataset.free]; else f[t.dataset.free] = Number(t.value); }, 'free');
  if ('size' in t.dataset) { const [w, h] = t.value.split('x').map(Number); if (h) edit(() => { const s = byId.get([...sel][0]); s.w = w; s.h = h; }); }
});
sideBody.addEventListener('focusout', () => setTimeout(() => { if (!document.activeElement?.closest('#sideBody')) sidePanel(); }, 0));
$('#side').addEventListener('click', e => {
  const t = e.target.closest('button'); if (!t) return;
  const d = t.dataset, id = [...sel][0], i = at.get(id), r = t.getBoundingClientRect();
  if (d.st) { sideTab = d.st; sidePanel(); }
  if (d.cmd) command(d.cmd);
  if (d.go) goTo(d.go);
  if ('tint' in d) setField(d.tint, d.v);
  if (d.icon) iconPicker(thing(id)[d.icon], v => setField(d.icon, v), r.left - 150, r.bottom + 4);
  if (d.status) edit(() => { const s = byId.get(id); s.status === d.status ? delete s.status : s.status = d.status; });
  if (d.reset) resetScreen(d.reset);
  if (d.cg) { const c = D.comments.find(x => x.id === d.cg); goTo(c.screen); const p = commentPlace(c); if (!c.screen && c.tab !== T) setTab(c.tab); if (!c.screen && p) fitTo([{ x: p.x - 300, y: p.y - 300, w: 600, h: 600 }]); sideTab = 'comments'; sidePanel(); }
  if (d.cd) edit(() => { const c = D.comments.find(x => x.id === d.cd); c.done = !c.done; });
  if (d.a === 'newc') setTool('comment');
  if (d.a === 'hidenews') edit(() => { delete D.news; });
  if (d.a === 'showdone') edit(() => { D.showDone = !D.showDone; });
  if (d.a === 'link') linkMenu(id, r.left - 40, r.bottom + 4);
  if (d.a === 'follow') goTo(i.el.link);
  if (d.a === 'pick') { const ids = pickEls(); picking = to => { sel = new Set(ids); setLink(ids, to); toast(`Opens ${byId.get(to).name}.`); }; $('#hint').textContent = 'Click the screen this opens. Esc to stop.'; render(); }
  if (d.a === 'up') nudge(0, -1); if (d.a === 'down') nudge(0, 1);
  if (d.a === 'free') { const w = worldRect(id), s = i.screen; edit(() => { const e1 = take(id); if (e1.free) { delete e1.free; sel = new Set([put(e1, s, null).id]); } else { e1.free = { w: Math.round(w.w) }; put(e1, s, null, undefined, { x: w.x - s.x, y: w.y - s.y }); } }); }
  if (d.a === 'line') edit(() => { let x = null, y; for (const s of pickScreens().map(k => byId.get(k)).sort((a, b) => a.x - b.x)) { if (x == null) { x = s.x; y = s.y; } s.x = x; s.y = y; x += s.w + 90; } });
  if (d.a === 'reset') resetScreen(id);
});
function resetScreen(id) { edit(() => { const o = clone(base.get(id)), s = byId.get(id); if (s) { Object.assign(o, { x: s.x, y: s.y }); D.screens[D.screens.indexOf(s)] = o; /* parts that moved away come home */ const ids = new Set(); const walk = l => l.forEach(e => { ids.add(e.id); if (e.kids) walk(e.kids); }); walk(o.els); const sweep = l => l.filter(e => { if (ids.has(e.id)) return false; if (e.kids) e.kids = sweep(e.kids); return true; }); D.screens.forEach(q => { if (q !== o) q.els = sweep(q.els); }); } else { const near = D.screens.filter(q => q.group === o.group && q.tab === o.tab); o.x = near.length ? Math.max(...near.map(q => q.x + q.w)) + 90 : 0; o.y = near[0]?.y || 0; D.screens.push(o); } }); }

// ---------- What changed from the app today ----------
let diffCache = { of: null, out: [] };
const flat = els => { const out = []; const walk = (l, p) => l.forEach(e => { out.push({ e, p }); if (e.kids) walk(e.kids, e); }); walk(els, null); return out; };
const NAMES = { fn: 'function', free: 'position', t: 'kind', text: 'words', link: 'what it opens', on: 'selected or on', pct: 'amount filled', look: 'look', detail: 'second line', kids: '' };
const screenName = id => id === 'back' ? 'back' : id ? byId.get(id)?.name || base.get(id)?.name || 'a deleted screen' : 'nothing';
function diffs() {
  const mark = undoStack.length + ':' + redoStack.length + ':' + lastAt;
  if (diffCache.of === D && diffCache.mark === mark) return diffCache.out;
  const out = [], baseAt = new Map();
  for (const s of D.base) flat(s.els).forEach(({ e, p }) => baseAt.set(e.id, { e, p, s }));
  const why = e => e.note ? ` (${e.note})` : '';
  for (const s of D.screens) {
    const b = base.get(s.id), lines = [], now = flat(s.els), ids = new Set(now.map(x => x.e.id));
    if (!b) { out.push({ id: s.id, name: s.name, isNew: true, src: '', lines: [`New ${(KINDS[s.kind] || 'screen').toLowerCase()} with ${now.length} parts`] }); continue; }
    if (content(s) === content(b) && !s.notes && !s.status) continue;
    if (s.status) lines.push(s.status === 'Cut' ? 'Marked Cut: take this screen out' : `Marked ${s.status}`);
    if (s.notes) lines.push(`Note: ${s.notes}`);
    if (s.name !== b.name) lines.push(`Renamed from “${b.name}” to “${s.name}”`);
    if (s.kind !== b.kind) lines.push(`Now a ${(KINDS[s.kind] || s.kind).toLowerCase()}, was a ${(KINDS[b.kind] || b.kind).toLowerCase()}`);
    if (JSON.stringify(s.bg) !== JSON.stringify(b.bg)) lines.push(`Background: ${backName(s.bg)} (preview only)`);
    if (s.w !== b.w || s.h !== b.h) lines.push(`Size ${b.w}×${b.h} to ${s.w}×${s.h}`);
    const gone = flat(b.els).filter(x => !ids.has(x.e.id));
    for (const { e, p } of gone) { if (p && gone.some(g => g.e === p)) continue; const to = at.get(e.id); lines.push(to ? `${describe(e)} moved to ${to.screen.name}` : `Removed ${describe(e)}`); }
    for (const { e, p } of now) {
      const o = baseAt.get(e.id), place = () => { const l = p ? p.kids : s.els, i = l.indexOf(e), before = l[i - 1]; return `${p && label(p) ? ` in “${label(p)}”` : p ? ` in the ${TYPES[p.t].name.toLowerCase()}` : ''}${before ? `, after ${describe(before)}` : ', first'}`; };
      if (!o) { if (!p || baseAt.has(p.id)) lines.push(`Added ${describe(e)}${place()}${e.link ? `, opens ${screenName(e.link)}` : ''}${why(e)}`); continue; }
      if (o.s.id !== s.id) { lines.push(`${describe(e)} moved here from ${o.s.name}${place()}`); }
      else if ((o.p?.id || '') !== (p?.id || '')) lines.push(`${describe(e)} moved${place()}`);
      for (const k of new Set([...Object.keys(o.e), ...Object.keys(e)])) {
        if (k === 'id' || k === 'kids' || k === 'note' || JSON.stringify(o.e[k]) === JSON.stringify(e[k])) continue;
        const v = x => k === 'link' ? screenName(x) : k === 'fn' ? funcOf(x)?.name || 'none' : x == null ? 'none' : typeof x === 'object' ? Object.entries(x).map(([a, c]) => `${a} ${c}`).join(' ') : `“${x}”`;
        lines.push(`${describe(o.e)}: ${NAMES[k] || (TYPES[e.t].fields.find(f => f[0] === k)?.[1] || k).toLowerCase()} from ${v(o.e[k])} to ${v(e[k])}`);
      }
      if (e.note && e.note !== o.e.note) lines.push(`${describe(e)}, note: ${e.note}`);
    }
    // New order among parts that were already together.
    for (const [l1, l2, nm] of [[b.els, s.els, 'the screen'], ...now.filter(x => x.e.kids && baseAt.get(x.e.id)?.e.kids).map(x => [baseAt.get(x.e.id).e.kids, x.e.kids, describe(x.e)])]) {
      const a = l1.map(e => e.id).filter(id => l2.some(e => e.id === id)), c = l2.map(e => e.id).filter(id => a.includes(id));
      if (a.join() !== c.join()) lines.push(`New order in ${nm}: ${l2.map(e => label(e) || (e.kids ? e.kids.map(label).filter(Boolean).join(', ') : '') || TYPES[e.t].name).join(' · ')}`);
    }
    if (lines.length) out.push({ id: s.id, name: s.name, src: b.src, lines });
  }
  for (const b of D.base) if (!byId.has(b.id)) out.push({ id: b.id, name: b.name, src: b.src, lines: ['Screen deleted'] });
  diffCache = { of: D, mark, out };
  return out;
}
function outline(s) { const lines = []; const walk = (l, n) => l.forEach(e => { const bits = [e.detail, e.value].filter(x => x && x !== label(e)).map(x => String(x).replace(/\n/g, ' / ')); lines.push(`${'  '.repeat(n)}- ${describe(e)}${bits.length ? ` (${bits.join('; ')})` : ''}${e.icon ? ` [${e.icon}]` : ''}${e.fn && funcOf(e.fn) ? ` {shows ${funcOf(e.fn).name}}` : ''}${e.link ? ` → ${screenName(e.link)}` : ''}${e.free ? ` at ${e.free.x},${e.free.y}` : ''}`); if (e.kids) walk(e.kids, n + 1); }); walk(s.els, 0); return lines.join('\n'); }
function handoff() {
  const ds = diffs(), open = D.comments.filter(c => !c.done), out = ['# Kel Engage design changes', '', `From Kel Engage Studio, ${new Date().toLocaleDateString('en-US', { dateStyle: 'long' })}. The data shown on the screens is made up; the layout, words and flow are what to build.`, ''];
  for (const [tab, name] of TABS) {
    const here = ds.filter(d => (byId.get(d.id) || base.get(d.id)).tab === tab); if (!here.length) continue;
    out.push(`## ${name}`, '');
    for (const d of here) { const s = byId.get(d.id); out.push(`### ${d.name} [${d.id}]`, '', ...(d.src ? [`Source: \`${d.src}\``, ''] : []), ...d.lines.map(l => `- ${l.replace(/\n/g, ' / ')}`), ''); if (s) out.push('How it should be now:', '', ...(s.bg ? [`Background: ${backName(s.bg)} (preview only)`, ''] : []), outline(s), ''); }
  }
  out.push(...funcNotes());
  if (open.length) out.push('## Comments', '', ...open.map(c => { const e = at.get(c.el)?.el; return `${c.n}. ${byId.get(c.screen)?.name || 'Canvas'}${e ? ` › ${describe(e)}` : ''}: ${[c.text, ...(c.replies || []).map(r => `${r.by}: ${r.text}`)].filter(Boolean).join(' / ').replace(/\n/g, ' / ')} [comment:${c.n}]`; }), '');
  const words = D.ink.filter(i => i.kind === 'words'); if (words.length) out.push('## Notes on the canvas', '', ...words.map(i => `- ${byId.get(i.screen)?.name || 'Canvas'}: ${i.text.replace(/\n/g, ' / ')} [ink:${i.id}]`), '');
  const marks = D.ink.filter(i => i.kind !== 'words'); if (marks.length) out.push('## Drawings', '', 'The pictures from `markup.js read` show them.', '', ...marks.map(i => `- ${{ pen: 'Pen', mark: 'Marker', arrow: 'Arrow', box: 'Box' }[i.kind] || i.kind} on ${byId.get(i.screen)?.name || 'the canvas'} [ink:${i.id}]`), '');
  if (D.flows.length) out.push('## Saved flows', '', ...D.flows.map(f => `- ${f.name}: ${f.steps.map(s => screenName(s.s) + (s.press && at.has(s.press) ? ` (press ${describe(at.get(s.press).el)})` : '')).join(' → ')}`), '');
  return out.join('\n');
}

// ---------- Send to Claude: into a session of the Claude app, which reads the design itself with markup.js ----------
let sessions = [], picked = '';
const target = () => picked === 'new' || !sessions.length ? 'new' : sessions.some(s => s.id === picked) ? picked : sessions[0].id;
async function lookForSessions() {
  if (!bridge) return;
  try { const r = await mac('sessions'); sessions = r.list; picked = r.chosen; if (D && sideTab === 'changes') sidePanel(); } catch { /* New Session still works. */ }
}
function sendTo() {
  const to = target();
  return `<div class="fr"><label for="sendTo">Session</label><select id="sendTo" data-sendto>${[...sessions, { id: 'new', title: 'New Session' }].map(s => `<option value="${esc(s.id)}" ${s.id === to ? 'selected' : ''}>${esc(s.title)}</option>`).join('')}</select></div>`
    + `<p class="dim" style="margin:4px 2px 12px">${to === 'new' ? 'Opens a new session in Claude with your message typed in. Press Return to send it.' : 'Opens this session in Claude with your message copied. Press ⌘V, then Return.'}</p>`;
}
function sendText() {
  const ds = diffs(), notes = D.comments.filter(c => !c.done).length, many = (n, word) => n ? [`${n} ${word}${n > 1 ? 's' : ''}`] : [];
  const what = [...many(ds.length, 'changed screen'), ...many((D.funcs || []).filter(f => !FUNCS.some(b => b.id === f.id)).length, 'new complication function'), ...many(notes, 'open comment'), ...many(D.ink.length, 'note or drawing').map(t => t.replace('note or drawings', 'notes or drawings'))];
  if (!what.length) return '';
  return `Please make my Kel Engage Studio changes (${what.join(', ')}). Read them with \`node DesignStudio/markup.js read\`, and follow “When Kel asks for his Studio changes” in DesignStudio/README.md.`;
}
async function send(text = sendText()) {
  if (!text) return toast('Nothing to send yet. Change a screen, or add a comment or drawing.');
  await flush(); if (unsaved) return;   // Claude reads the saved design.
  await lookForSessions();
  const to = target(), r = await mac('send', { name: to, text });
  toast(to === 'new' ? 'Opened a new Claude session. Press Return there to send.' : `Opened “${sessions.find(s => s.id === to).title}”. Press ⌘V there, then Return.`);
  return r;
}
addEventListener('focus', lookForSessions);
document.addEventListener('change', attempt(async e => { if (!e.target.matches('[data-sendto]')) return; picked = e.target.value; sidePanel(); await mac('chooseSession', { name: picked }); }));

// ---------- Checks ----------
function checks() {
  const dead = [], lost = [], small = [], alone = [], missing = [], c = cam(), least = T === 'iphone' ? 44 : 32, into = new Set(D.screens.flatMap(s => linksOf(s).map(e => e.link)));
  for (const s of shown()) {
    if (!into.has(s.id) && !['widget', 'face', 'comp'].includes(s.kind)) alone.push([s.id, s.name]);
    for (const { e, p } of flat(s.els)) {
      if (e.link && e.link !== 'back' && !byId.has(e.link)) lost.push([e.id, `${label(e) || TYPES[e.t].name}, ${s.name}`]);
      const press = isTap(e) || e.link;
      if (press && !e.link && !e.off && !['seg', 'chip', 'daynav'].includes(e.t) && !(e.t === 'row' && e.lead === 'circle') && !['grid'].includes(p?.t) && !TYPES[e.t].face) dead.push([e.id, `${label(e) || TYPES[e.t].name}, ${s.name}`]);
      if (press && !TYPES[e.t].face && s.kind !== 'widget' && !['hdrbtn', 'seg'].includes(e.t)) { const r = rectOf(e.id); if (r && r.h / c.z < least - .5) small.push([e.id, `${label(e) || TYPES[e.t].name}, ${s.name}: ${Math.round(r.h / c.z)} pt tall`]); }
      if (e.t === 'button' && !e.text && !e.icon) missing.push([e.id, `Button with no words, ${s.name}`]);
    }
  }
  return [['Links to a deleted screen', lost], [`Buttons under ${least} pt tall`, small], ['Buttons that open nothing yet', dead], ['Screens nothing opens', alone], ...(missing.length ? [['Buttons with no words or icon', missing]] : [])];
}

// ---------- Play: every press adds the next screen to the strip ----------
let run = [];
function startPlay(steps) {
  const first = byId.get(pickScreens()[0]) || at.get(pickEls()[0])?.screen || shown().find(s => s.id === { iphone: 'today', watch: 'watch-now', faces: 'face-modular' }[T]) || shown()[0];
  if (!first && !steps) return;
  run = steps ? clone(steps).filter(s => byId.has(s.s)) : [{ s: first.id }];
  if (!run.length) return toast('The screens in this flow are gone.');
  let stack = []; run.forEach(r => { r.stack = stack = [...stack, r.s]; });
  $('#play').hidden = false; drawPlay();
}
function endPlay() { $('#play').hidden = true; stage.focus(); }
function drawPlay(isNew) {
  const p = $('#play');
  p.innerHTML = `<header><b>Play</b><span class="dim">Press buttons to go through the app. Press one on an earlier screen to branch from there.</span><span style="flex:1"></span><button data-p1="back">Step Back <span class="kbd">←</span></button><button data-p1="again">Start Over</button><input placeholder="Name this flow" value=""><button class="main" data-p1="save">Save Flow</button><button data-p1="end">Done <span class="kbd">esc</span></button></header><div id="strip"></div>`;
  const strip = $('#strip'), room = strip.clientHeight - 74, seen = new Map();
  run.forEach((r, n) => {
    const s = byId.get(r.s), k = Math.min(room / s.h, s.tab === 'iphone' ? 1.05 : 2.4), box = document.createElement('div');
    box.className = `stp1 ${isNew && n === run.length - 1 ? 'new' : ''}`; box.dataset.n = n;
    box.innerHTML = `<div class="cap1"><i>${n + 1}</i>${esc(s.name)}</div><div class="hold" style="width:${s.w * k}px;height:${s.h * k}px"></div>${n < run.length - 1 ? '<div class="arw">➜</div>' : ''}`;
    const node = screenNode(s, true); node.style.transform = `scale(${k})`; box.querySelector('.hold').append(node);
    node.querySelectorAll('[data-id]').forEach(q => { const e = at.get(q.dataset.id)?.el; if (e && (e.link || isTap(e))) q.classList.add('can'); if (q.dataset.id === r.press) q.classList.add('hit'); });
    strip.append(box); if (r.press) node.querySelector('.hit')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  });
  strip.scrollLeft = strip.scrollWidth;
}
function press(n, id) {
  const e = at.get(id)?.el, r = run[n]; if (!e) return;
  if (!e.link) { if (isTap(e)) toast(`${label(e) || 'This'} opens nothing yet.`, 'Link It', () => chooser('Opens which screen?', linkChoices(to => { $('#play').hidden = false; setLink([id], to); if (to) press(n, id); else drawPlay(); }), innerWidth / 2 - 150, 120, 200)); return; }
  let to = e.link, stack = r.stack || [r.s];
  if (to === 'back') { if (stack.length < 2) return toast('There’s nothing to go back to: the flow started here.'); stack = stack.slice(0, -1); // A sheet or pop-up closes to what was under it.
    to = stack.at(-1); } else if (!byId.has(to)) return toast('That screen was deleted.'); else { const i = stack.indexOf(to); stack = at.get(id).parent?.t === 'tabbar' ? [to] : i >= 0 ? stack.slice(0, i + 1) : [...stack, to]; }
  run = run.slice(0, n + 1); r.press = id; run.push({ s: to, stack });
  drawPlay(true);
}
$('#play').addEventListener('click', e => {
  const b = e.target.closest('[data-p1]')?.dataset.p1;
  if (b === 'end') return endPlay();
  if (b === 'again') { run = [{ s: run[0].s, stack: [run[0].s] }]; return drawPlay(); }
  if (b === 'back') return playBack();
  if (b === 'save') { const name = $('#play input').value.trim() || `${byId.get(run[0].s).name} to ${byId.get(run.at(-1).s).name}`; edit(() => D.flows.push({ id: uid(), name, steps: run.map(({ s, press: q }) => ({ s, ...(q ? { press: q } : {}) })) })); leftTab = 'flows'; leftPanel(); return toast(`Saved “${name}” under Flows.`); }
  const box = e.target.closest('.stp1'); if (!box) return;
  // The deepest thing with a link wins; else the deepest thing that looks pressable.
  const chain = []; for (let q = e.target.closest('[data-id]'); q; q = q.parentElement?.closest('[data-id]')) chain.push(q.dataset.id);
  const id = chain.find(k => at.get(k)?.el.link) || chain.find(k => at.get(k) && isTap(at.get(k).el)); if (id) press(+box.dataset.n, id);
});
function playBack() { if (run.length > 1) { run.pop(); delete run.at(-1).press; drawPlay(); } }

// ---------- Pictures ----------
/** Shows only what's asked for, takes the picture, then puts the view back. */
async function picture(copyIt, path) {
  const ids = pickScreens().length ? pickScreens() : [...new Set(pickEls().map(id => at.get(id).screen.id))], list = ids.length ? ids.map(id => byId.get(id)) : shown(), name = list.length === 1 ? list[0].name : TABS.find(t => t[0] === T)[1], was = { ...cam() };
  document.body.classList.add('exporting');
  try {
    fitTo(list.map(screenRect), 3);
    await new Promise(r => setTimeout(r, 250));
    const c = cam(), r0 = stage.getBoundingClientRect(), q = list.map(screenRect), x = Math.min(...q.map(r => r.x)), y = Math.min(...q.map(r => r.y)), X = Math.max(...q.map(r => r.x + r.w)), Y = Math.max(...q.map(r => r.y + r.h)), pad = 26, L = Math.max(0, r0.left + c.x + x * c.z - pad), U = Math.max(0, r0.top + c.y + y * c.z - pad);
    const got = await mac('picture', { name, copy: !!copyIt, path, rect: [L, U, Math.min(innerWidth - L, (X - x) * c.z + pad * 2), Math.min(innerHeight - U, (Y - y) * c.z + pad * 2)] });
    if (got) toast(copyIt ? `Copied a picture of ${name}.` : `Saved ${got}.`);
  } finally { document.body.classList.remove('exporting'); cams[T] = was; moveCam(); }
}

// ---------- Commands ----------
function setTool(t) { tool = t; $('#hint').textContent = { comment: 'Click where the comment goes.', words: 'Click where the note goes.', arrow: 'Drag from the start to where it points.', box: 'Drag a box around something.' }[t] || ''; render(); }
const doVersions = attempt(async () => {
  const list = await mac('versions'); if (!list.length) return toast('No versions yet. ⌘S saves one.');
  chooser('Open a version', list.map(f => [f.replace(/^\d+ |\.json$/g, ''), new Date(parseInt(f) * 1000).toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' }), attempt(async () => adopt(await mac('openVersion', { name: f }), 'Version opened. Undo goes back.'))]));
});
function adopt(text, words) { const next = JSON.parse(text); if (!Array.isArray(next.screens) || !Array.isArray(next.base)) throw new Error("That isn't a Kel Engage Studio design."); undoStack.push(pack()); const images = { ...D.images, ...next.images }; D = { comments: [], ink: [], flows: [], ...next, images }; Object.assign(IMAGES, images); redoStack = []; lastAt = Date.now(); drawn.forEach(n => n.node.remove()); drawn.clear(); const added = bringUpToDate(); index(); added?.forEach(id => placeNew(byId.get(id))); changed(); toast(words); }
function replaceText() {
  const p = popup(`<h2>Replace Text</h2><div class="fr"><label>Find</label><input data-r="a"></div><div class="fr"><label>Replace with</label><input data-r="b"></div><p class="dim" data-r="n">On all three tabs. Capital letters matter.</p><div class="row" style="justify-content:flex-end"><button class="main" data-r="go" disabled>Replace All</button></div>`), g = k => p.querySelector(`[data-r=${k}]`), KEYS = ['title', 'text', 'detail', 'value', 'header', 'headerRight', 'footer', 'caption', 'ph', 'badge', 'note'];
  const hits = () => { const a = g('a').value, out = []; if (a) for (const { el } of at.values()) for (const k of KEYS) if (typeof el[k] === 'string' && el[k].includes(a)) out.push([el, k]); return out; };
  g('a').oninput = () => { const n = hits().length; g('n').textContent = `${n} ${n === 1 ? 'place' : 'places'}`; g('go').disabled = !n; };
  g('go').onclick = () => { const h = hits(), a = g('a').value, b = g('b').value; closePop(); edit(() => h.forEach(([el, k]) => { el[k] = el[k].split(a).join(b); })); toast(`Replaced in ${h.length} ${h.length === 1 ? 'place' : 'places'}.`); };
  g('a').focus(); p.addEventListener('keydown', e => { if (e.key !== 'Escape') e.stopPropagation(); if (e.key === 'Enter' && !g('go').disabled) g('go').click(); });
}
const KEYS_HELP = [['Move around', [['Scroll', 'Move the canvas'], ['Pinch, or ⌘ scroll', 'Zoom'], ['Space drag', 'Move the canvas'], ['⌘9 · ⌘8 · ⌘0', 'Show everything · the selection · actual size'], ['⌘1 · ⌘2 · ⌘3', 'iPhone · Watch · Complications'], ['⌘K', 'Find a feature, screen, words or command'], ['F', 'Show only the selected feature, or all again'], ['Drag a feature’s name', 'Move all its screens']]], ['Change', [['Double-click or Return', 'Type over words'], ['Drag · ⌥ drag · ⌘ drag', 'Move · copy · place anywhere'], ['⌘X ⌘C ⌘V', 'Paste goes where you point'], ['↑ ↓', 'Reorder, or nudge (⇧ for more)'], ['Tab', 'Next item'], ['Esc', 'Select what it’s in'], ['+', 'Add below'], ['L', 'Choose what it opens'], ['Drag a flow line', 'Drop it on another screen to change what opens; click it for the list'], ['⌘D', 'Duplicate; on a screen, try a variation']]], ['Mark up', [['V H', 'Select · hand'], ['C', 'Comment'], ['P M A R T', 'Pen · marker · arrow · box · note']]], ['See it work', [['⌘↩', 'Play from here'], ['⌘L', 'Flow lines: selected, all, off'], ['Hold \\', 'See the original'], ['⌘⇧E', 'Copy the changes for Claude']]]];
function help() { popup(`<h2>Shortcuts</h2>${KEYS_HELP.map(([h, l]) => `<div class="gh">${h}</div>${l.map(([k, d]) => `<div class="mi"><span>${esc(d)}</span><span class="k">${esc(k)}</span></div>`).join('')}`).join('')}`); }

const COMMANDS = {
  undo: ['Undo', () => travel(undoStack, redoStack)], redo: ['Redo', () => travel(redoStack, undoStack)], cut: ['Cut', cut], copy: ['Copy', () => { const n = copy(); if (n) toast(`Copied ${n === 1 ? '1 item' : n + ' items'}. Point where it goes and press ⌘V.`); }], paste: ['Paste', attempt(pasteAny)], duplicate: ['Duplicate', duplicate], delete: ['Delete', () => remove()],
  selectAll: ['Select All', () => { const id = pickEls()[0]; select(id ? at.get(id).list.map(e => e.id) : shown().map(s => s.id)); }],
  tab1: ['iPhone', () => setTab('iphone')], tab2: ['Watch', () => setTab('watch')], tab3: ['Complications', () => setTab('faces')],
  zoomIn: ['Zoom In', () => zoomAt(cam().z * 1.25)], zoomOut: ['Zoom Out', () => zoomAt(cam().z / 1.25)], zoom100: ['Actual Size', () => zoomAt(1)], zoomFit: ['Show Everything', () => fitTo(shown().map(screenRect))],
  zoomSel: ['Zoom to Selection', () => { const r = [...sel].map(id => byId.has(id) ? screenRect(byId.get(id)) : at.has(id) && worldRect(id)).filter(Boolean); fitTo(r, 3); }],
  play: ['Play Flow', () => startPlay()], flow: ['Flow Lines', () => { shownFlow = null; flowMode = { selected: 'all', all: 'off', off: 'selected' }[flowMode]; toast({ selected: 'Flow lines: for what’s selected', all: 'Flow lines: all', off: 'Flow lines: off' }[flowMode]); render(); }],
  dark: ['Dark Appearance', () => { D.dark = !D.dark; render(); saveSoon(); }], largeText: ['Large Text', () => { D.big = !D.big; render(); saveSoon(); }], notes: ['Hide or Show Notes and Comments', () => { D.hideNotes = !D.hideNotes; render(); saveSoon(); }],
  original: ['Show Original', () => { showOriginal = !showOriginal; $('#hint').textContent = showOriginal ? 'The app as it is today. Press Original again to go back to your design.' : ''; render(); }], panels: ['Hide or Show Side Panels', () => { document.body.classList.toggle('nopanels'); overlay(); }],
  tidy: ['Tidy Up the Canvas', tidyUp], saveLayout: ['Save This Layout as the Default', () => { saveLayout(); saveSoon(); toast('Saved as the default layout.'); }], useLayout: ['Default Layout', useLayout], focusHere: ['Show Only This Feature', () => { const g = new Set([...sel].map(id => (byId.get(id) || at.get(id)?.screen)?.group).filter(Boolean)); if (focused[T]) focusOn(null); else if (g.size) focusOn([...g]); else pickFeature('Show only which feature?', q => focusOn([q])); }], showAll: ['Show All Features', () => focusOn(null)],
  feature: ['Move to a Feature', () => { const ids = [...new Set([...sel].map(id => (byId.get(id) || at.get(id)?.screen)?.id).filter(Boolean))]; if (ids.length) moveToFeature(ids); else toast('Select one or more screens first.'); }],
  newScreen: ['New Screen', () => { const k = T === 'iphone' ? ['phone', 'sheet', 'cover', 'dialog', 'widget'] : T === 'watch' ? ['watch'] : ['face', 'comp']; if (k.length === 1) newScreen(k[0], blank(k[0])); else chooser('New…', k.map(x => [KINDS[x], '', () => x === 'face' ? newFace() : newScreen(x, blank(x))])); }],
  newFace: ['New Watch Face', () => newFace()], newFunc: ['New Complication Function', () => funcForm()], ideas: ['Ask Claude for Complication Ideas', attempt(() => askIdeas())],
  simulator: ['Add Simulator Screenshot', attempt(async () => { toast('Taking the screenshot…'); await addPicture(await mac('simulator', { family: T === 'iphone' ? 'iOS' : 'watchOS' }), 'Simulator'); toast('Added the simulator’s screen.'); })],
  saveVersion: ['Save Version', () => promptBox('Name this version', new Date().toLocaleDateString('en-US', { month: 'long', day: 'numeric' }), attempt(async name => { await mac('saveVersion', { name, text: JSON.stringify(D) }); toast(`Saved “${name}”. Find it under File › Versions.`); }))], versions: ['Versions', doVersions],
  export: ['Save a Copy', attempt(async () => { const n = await mac('export', { name: 'Kel Engage design', text: JSON.stringify(D) }); if (n) toast(`Saved ${n}.`); })], import: ['Open Design File', attempt(async () => { const t = await mac('import'); if (t) adopt(t, 'Opened. Undo goes back.'); })],
  picture: ['Export Picture', attempt(() => picture(false))], copyPicture: ['Copy Picture', attempt(() => picture(true))],
  send: ['Send to Claude', attempt(send)],
  handoff: ['Copy Changes as Text', attempt(async () => { const text = handoff(); let where = ''; if (bridge) where = await mac('handoff', { text }); await mac('copy', { text: where ? `Please make the design changes in ${where} (DesignStudio/README.md says how to read them, and how to clear them once they're built).\n\n${text}` : text }); toast('Copied. Paste it into Claude Code.'); })],
  find: ['Find', openSearch], replace: ['Replace Text', replaceText], help: ['Shortcuts', help],
};
function command(id) { closePop(); return COMMANDS[id]?.[1](); }
/** From the Mac menus. While a field has the cursor, the text commands belong to the field. */
window.studioCommand = id => {
  const a = document.activeElement, typing = editingText || a?.matches?.('input:not([type=checkbox]),textarea');
  if (typing && ['cut', 'copy', 'paste', 'selectAll', 'undo', 'redo'].includes(id)) return 'native';
  if (!$('#play').hidden && !['find', 'help', 'send', 'handoff', 'saveVersion', 'play'].includes(id)) return 'busy';
  if (id === 'play' && !$('#play').hidden) return endPlay();
  if (editingText) endText();
  // A menu's shortcut fires with the pointer still over the canvas; choosing from the menu itself doesn't.
  command(id); return 'done';
};
addEventListener('keydown', e => {
  if (!$('#play').hidden && !$('#pops').children.length) { if (e.target.matches('input')) { if (e.key === 'Escape') e.target.blur(); return; } if (e.key === 'Escape') endPlay(); if (e.key === 'ArrowLeft') playBack(); return; }
  if ($('#pops').children.length) { if (e.key === 'Escape') closePop(); return; }
  if (e.target.matches('input:not([type=checkbox]),textarea,select') || editingText) { if (e.key === 'Escape') { e.target.blur(); stage.focus(); } return; }
  const m = e.metaKey || e.ctrlKey, k = e.key;
  if (m) { if (bridge) return; const id = { z: e.shiftKey ? 'redo' : 'undo', x: 'cut', c: 'copy', v: 'paste', d: 'duplicate', a: 'selectAll', k: 'find', Enter: 'play', l: 'flow', 1: 'tab1', 2: 'tab2', 3: 'tab3', 0: 'zoom100', 9: 'zoomFit', 8: 'zoomSel', '=': 'zoomIn', '-': 'zoomOut' }[k]; if (id) { e.preventDefault(); command(id); } return; }
  const arrows = { ArrowUp: [0, -1], ArrowDown: [0, 1], ArrowLeft: [-1, 0], ArrowRight: [1, 0] }[k];
  if (arrows) { e.preventDefault(); if (sel.size) nudge(...arrows, e.shiftKey); return; }
  if (k === ' ') { e.preventDefault(); space = true; document.body.classList.add('panning'); return; }
  if (k === 'Backspace' || k === 'Delete') { e.preventDefault(); return remove(); }
  if (k === 'Tab') { e.preventDefault(); return step(e.shiftKey ? -1 : 1); }
  if (k === 'Enter') { e.preventDefault(); const id = pickEls()[0]; if (id) startText(id); return; }
  if (k === 'Escape') { if (picking) { picking = null; $('#hint').textContent = ''; return render(); } if (tool !== 'select') return setTool('select'); const i = at.get([...sel][0]); return select(i ? i.parent?.id || i.screen.id : []); }
  if (k === '\\') { if (!e.repeat && !showOriginal) { showOriginal = 'held'; render(); } return; }
  const r = sel.size === 1 && pickEls()[0] && rectOf(pickEls()[0]), r0 = stage.getBoundingClientRect();
  if (k === '+' || k === '=') { if (r) addMenu(r0.left + r.x + r.w / 2, r0.top + r.y + r.h + 8); return; }
  if (k === 'l') { if (r) linkMenu(pickEls()[0], r0.left + r.x + r.w, r0.top + r.y); return; }
  const t = { v: 'select', h: 'hand', c: 'comment', p: 'pen', m: 'mark', a: 'arrow', r: 'box', t: 'words' }[k.toLowerCase()];
  if (t) setTool(t);
  if (k.toLowerCase() === 'f') command('focusHere');
  if (k === '?') help();
});
addEventListener('keyup', e => { if (e.key === ' ') { space = false; document.body.classList.remove('panning'); } if (e.key === '\\' && showOriginal === 'held') { showOriginal = false; render(); } });
addEventListener('blur', () => { space = false; if (showOriginal === 'held') { showOriginal = false; render(); } });
document.addEventListener('paste', attempt(async e => { if (e.target.closest?.('input,textarea') || editingText) return; const f = [...(e.clipboardData?.files || [])].find(x => x.type.startsWith('image/')); if (f) { e.preventDefault(); await addPicture(await readFile(f), 'Pasted picture', pointer.on ? pointer.x : null, pointer.y); } }));

function toolbar() {
  $('#tabs').innerHTML = TABS.map(([k, n]) => `<button data-tab="${k}" class="${T === k ? 'on' : ''}">${n}</button>`).join('');
  $('#tools').innerHTML = [['select', 'cursorarrow', 'Select (V)'], ['hand', 'hand.raised', 'Move the canvas (H)'], ['comment', 'text.bubble', 'Comment (C)'], ['pen', 'pencil.tip', 'Pen (P)'], ['mark', 'highlighter', 'Marker (M)'], ['arrow', 'arrow.up.right', 'Arrow (A)'], ['box', 'rectangle', 'Box (R)'], ['words', 'note.text', 'Note (T)']].map(([k, i, n]) => `<button data-tool="${k}" title="${n}" aria-label="${n}" class="${tool === k ? 'on' : ''}">${ic(i)}</button>`).join('')
    + `${['pen', 'mark', 'arrow', 'box', 'words'].includes(tool) ? '<span class="sepr"></span>' + ['#ff3b30', '#ff9500', '#34c759', '#0a6cff', '#af52de', '#111'].map(c => `<button class="sw1 ${c === inkColor ? 'on' : ''}" data-ink-c="${c}" aria-label="Color" style="--c:${c}"></button>`).join('') : ''}<span class="sepr"></span><button data-cmd="undo" title="Undo (⌘Z)" aria-label="Undo">${ic('arrow.uturn.backward')}</button><button data-cmd="redo" title="Redo (⇧⌘Z)" aria-label="Redo">${ic('arrow.uturn.forward')}</button>`;
  $('#right').innerHTML = `<button data-cmd="tidy" title="Line screens up by feature, with linked screens close together">${ic('square.grid.3x2')}Tidy Up</button><button data-cmd="flow" class="${flowMode !== 'off' ? 'on' : ''}" title="Flow lines (⌘L)">${ic('point.topleft.down.to.point.bottomright.curvepath')}${{ selected: 'Flow', all: 'All Flows', off: 'Flow' }[flowMode]}</button><button data-cmd="original" class="${showOriginal ? 'on' : ''}" title="See the app as it is today (hold \\)">Original</button><button data-cmd="dark" class="${D.dark ? 'on' : ''}" title="Dark appearance" aria-label="Dark appearance">${ic('moon')}</button><button data-cmd="largeText" class="${D.big ? 'on' : ''}" title="Large text" aria-label="Large text">${ic('textformat.size')}</button><button data-cmd="notes" class="${D.hideNotes ? '' : 'on'}" title="Notes and comments" aria-label="Notes and comments">${ic('eye')}</button><span class="sepr"></span><button data-cmd="zoomOut" aria-label="Zoom out">${ic('minus')}</button><button data-cmd="zoomFit" id="zoom" title="Show everything (⌘9)">${Math.round(cam().z * 100)}%</button><button data-cmd="zoomIn" aria-label="Zoom in">${ic('plus')}</button><button class="main" data-cmd="play" title="Play (⌘↩)">${ic('play.fill')}Play</button>`;
}
$('#top').addEventListener('click', e => { const d = e.target.closest('button')?.dataset; if (!d) return; if (d.tab) setTab(d.tab); if (d.tool) setTool(d.tool); if (d.cmd) command(d.cmd); if (d.inkC) { inkColor = d.inkC; toolbar(); } });
addEventListener('resize', () => { overlay(); if (!$('#play').hidden) drawPlay(); });

// ---------- Start ----------
faceEvents(); organizeEvents();
(async () => {
  let text = null, isNew = false;
  try { text = await mac('load'); } catch (e) { toast('Your saved design couldn’t be read: ' + (e?.message || e)); }
  try { if (text) { const d = JSON.parse(text); if (!Array.isArray(d.screens) || !Array.isArray(d.base)) throw new Error('not a design'); D = { comments: [], ink: [], flows: [], images: {}, ...d }; } } catch { await mac('keepBroken').catch(() => {}); toast('Your saved design was damaged. A copy was kept, and this is a new one.'); }
  const older = D && D.seed !== SEED_VERSION, before = text;
  if (bridge) for (const n of await mac('pictures').catch(() => [])) pictures.add(n);
  let list = null, taken = null;
  try { list = D && await waitingFinished(); if (list && newest(list) > SEED_VERSION) list = null; if (list) await mac('saveVersion', { name: 'Before Claude’s update', text: before }); } catch (e) { list = null; toast('Claude’s finished work couldn’t be taken in: ' + (e?.message || e)); }
  let added = new Set();
  if (!D) { D = fresh(); isNew = true; } else added = bringUpToDate() || added;
  if (list) { taken = takeFinished(list, added); D.news = { at: new Date().toISOString(), lines: finishedLines(taken) }; }
  Object.assign(IMAGES, D.images);
  index();
  if (isNew) for (const [t] of TABS) { T = t; drawn.forEach(n => n.node.remove()); drawn.clear(); for (const s of shown()) { const node = screenNode(s); $('#screens').append(node); drawn.set(s.id, { key: '', node, height: node.offsetHeight }); } tidy(t); }
  T = 'iphone'; drawn.forEach(n => n.node.remove()); drawn.clear();
  if (older || taken) {
    for (const [t] of TABS) { setTab(t); for (const id of added) { const s = byId.get(id); if (s?.tab === t) placeNew(s); } unstack(); render(); if (list?.some(b => b.layout)) { tidy(t); render(); } cams[t] = null; }
    if (list?.some(b => b.layout)) saveLayout();
  }
  setTab('iphone');
  try { const v = JSON.parse(sessionStorage.getItem('view')); sessionStorage.removeItem('view'); if (v) { Object.assign(cams, v.cams); sideTab = v.sideTab; setTab(v.T); } } catch {}
  if (isNew || older || taken) { saveSoon(); await flush(); }
  if (taken && !unsaved) {
    await mac('finishedTaken', { text: JSON.stringify(list, null, 1) }).catch(() => {});
    toast(finishedLines(taken).join('. ') + '.', taken.asks ? 'Show Questions' : 'Show', () => { sideTab = taken.asks ? 'comments' : 'changes'; sidePanel(); });
  }
  window.studioReady = true; lookForSessions();
})();
