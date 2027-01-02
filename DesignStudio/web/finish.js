'use strict';
// Finished work: Claude builds Kel's changes in the apps, then lists what was done in finished.json (see ../markup.js).
// The canvas takes that in here: finished screens become the app as built, and their comments and drawings are cleared.
// Anything Kel changed after Claude read the design is left alone.

/** Where a comment's words stand, to tell whether Kel has added to it since. */
const wordsOf = k => JSON.stringify([k.text, k.replies || []]);
/** The last word is Claude's, and Kel hasn't answered. */
const asked = k => !k.done && k.replies?.at(-1)?.by === 'Claude';

/** Gives the parts of `to` the ids of the same parts in `from`, so comments, links and the list of changes still know them. */
function carryIds(from, to) {
  const a = flat(from.els).map(x => x.e), b = flat(to.els).map(x => x.e), key = e => e.t + '|' + label(e), n = a.length, m = b.length;
  const len = Array.from({ length: n + 1 }, () => new Uint16Array(m + 1)), got = new Map();
  for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) len[i][j] = key(a[i]) === key(b[j]) ? len[i + 1][j + 1] + 1 : Math.max(len[i + 1][j], len[i][j + 1]);
  // Between two parts that match, ones of the same type pair up in order: the same part with new words.
  const between = (i0, i1, j0, j1) => { let i = i0; for (let j = j0; j < j1; j++) { let k = i; while (k < i1 && a[k].t !== b[j].t) k++; if (k < i1) { got.set(b[j], a[k].id); i = k + 1; } } };
  let i = 0, j = 0, i0 = 0, j0 = 0;
  while (i < n && j < m) {
    if (key(a[i]) === key(b[j])) { between(i0, i, j0, j); got.set(b[j], a[i].id); i0 = ++i; j0 = ++j; }
    else if (len[i + 1][j] >= len[i][j + 1]) i++; else j++;
  }
  between(i0, n, j0, m);
  for (const e of b) e.id = got.get(e) || uid();
  return to;
}

/** Takes a screen off the canvas. Its comments, drawings and links go to screen `to`, or its comments stay where they were. */
function retire(s, to) {
  D.screens = D.screens.filter(x => x !== s);
  for (const k of [...D.comments, ...D.ink]) if (k.screen === s.id) {
    delete k.el;
    if (to) k.screen = to;
    else { delete k.screen; if (k.pts) k.pts = k.pts.map(([x, y]) => [x + s.x, y + s.y]); else { k.x += s.x; k.y += s.y; } }
  }
  if (to) { D.screens.forEach(q => linksOf(q).forEach(e => { if (e.link === s.id) e.link = to; })); D.flows.forEach(f => f.steps.forEach(st => { if (st.s === s.id) st.s = to; })); }
}

/** A screen new to the app goes after the last of its group, or below everything. */
function placeNew(s) {
  const near = D.screens.filter(o => o !== s && o.tab === s.tab && o.group === s.group).at(-1), all = D.screens.filter(o => o !== s && o.tab === s.tab);
  if (near) { s.x = near.x + near.w + 90; s.y = near.y; makeRoom(s, near); }
  else { s.x = 0; s.y = Math.max(0, ...all.map(o => o.y + heightOf(o))) + 250; }
}

/** Takes in what Claude finished. `added` are screens that just arrived with this version of the app. */
function takeFinished(batches, added = new Set()) {
  const did = { screens: [], comments: 0, marks: 0, asks: 0, kept: [] }, find = id => D.screens.find(s => s.id === id), when = new Date().toISOString();
  for (const b of batches) {
    // As they stood before this list: clearing one screen changes the links to it in the others.
    const stood = new Map(D.screens.map(s => [s.id, content(s)]));
    for (const f of b.screens || []) {
      const s = find(f.id), to = f.now || f.id, i = D.base.findIndex(q => q.id === to), built = D.base[i];
      if (!s) continue;
      const same = built && stood.get(s.id) === content(built);
      if (stood.get(s.id) !== f.was && !same) { did.kept.push(s.name); continue; }
      if (!built || to !== s.id) {
        const target = built && find(to);
        if (built && !target) continue;
        if (target && added.has(to)) { target.x = s.x; target.y = s.y; added.delete(to); }
        retire(s, target && to); did.screens.push(target?.name || s.name); continue;
      }
      const fresh = carryIds(s, clone(built)), own = {};
      D.base[i] = clone(fresh);
      if ((s.notes || '') !== (f.notes || '')) own.notes = s.notes;
      if ((s.status || '') !== (f.status || '')) own.status = s.status;
      for (const k of Object.keys(s)) if (!['x', 'y', 'group'].includes(k)) delete s[k];
      Object.assign(s, fresh, { x: s.x, y: s.y, group: s.group }, own);
      did.screens.push(s.name);
    }
    for (const f of b.comments || []) {
      const k = D.comments.find(c => c.id === f.id);
      if (!k || k.done) continue;
      if (wordsOf(k) !== f.was) { did.kept.push(`comment ${k.n}`); continue; }
      if (f.reply) (k.replies ||= []).push({ by: 'Claude', text: f.reply, at: when });
      k.done = true; did.comments++;
    }
    for (const f of b.ink || []) {
      const i = D.ink.findIndex(k => k.id === f.id);
      if (i < 0) continue;
      const { screen, ...now } = D.ink[i], { screen: _, ...was } = JSON.parse(f.was);
      if (JSON.stringify(now) !== JSON.stringify(was)) { did.kept.push('a drawing'); continue; }
      D.ink.splice(i, 1); did.marks++;
    }
    for (const f of b.asks || []) {
      const said = { by: 'Claude', text: f.text, at: when };
      let k = D.comments.find(c => c.id === f.comment);
      if (k ? k.replies?.some(r => r.text === f.text) : !f.screen || D.comments.some(c => c.screen === f.screen && c.replies?.some(r => r.text === f.text))) continue;
      if (!k) { const s = find(f.screen); if (!s) continue; D.comments.push(k = { id: uid(), n: Math.max(0, ...D.comments.map(c => c.n)) + 1, tab: s.tab, screen: s.id, x: Math.round(s.w * .8), y: 60, text: '', made: when }); }
      (k.replies ||= []).push(said); k.done = false; did.asks++;
    }
  }
  // A comment left open can't point at a part that's gone.
  const parts = new Set(D.screens.flatMap(s => flat(s.els).map(x => x.e.id)));
  for (const k of D.comments) if (k.el && !parts.has(k.el)) delete k.el;
  return did;
}
const count = (n, one, many = one + 's') => `${n} ${n === 1 ? one : many}`;
function finishedLines(d) {
  const lines = [], names = [...new Set(d.screens)];
  if (names.length) lines.push(`Built: ${names.join(', ')}`);
  if (d.comments || d.marks) lines.push([d.comments && `${count(d.comments, 'comment')} resolved`, d.marks && `${count(d.marks, 'drawing')} cleared`].filter(Boolean).join(', '));
  if (d.asks) lines.push(`${count(d.asks, 'question')} for you, under Comments`);
  if (d.kept.length) lines.push(`Left alone, because you changed ${d.kept.length === 1 ? 'it' : 'them'} since: ${[...new Set(d.kept)].join(', ')}`);
  return lines;
}

/** The finished work waiting on disk, once this version of the canvas has the screens it's about. */
async function waitingFinished() {
  const text = bridge && await mac('finished'); if (!text) return null;
  const list = JSON.parse(text);
  return Array.isArray(list) && list.length ? list : null;
}
const newest = list => Math.max(...list.map(b => b.seed || 0));

/** While Studio is open: when Claude has finished something and Kel's hands are off, start again with it, in the same place. */
let lastTouch = 0;
for (const t of ['pointerdown', 'pointermove', 'keydown', 'wheel']) addEventListener(t, () => { lastTouch = Date.now(); }, { capture: true, passive: true });
const isBusy = () => Date.now() - lastTouch < 4000 || editingText || picking || drag || tool !== 'select' || showOriginal || !$('#play').hidden || !!$('.pop') || !!document.activeElement?.matches('input,textarea,select,[contenteditable=true]');
async function lookForFinished() {
  if (!window.studioReady || isBusy()) return false;
  const list = await waitingFinished(); if (!list) return false;
  const text = await (await fetch('screens.js', { cache: 'no-store' })).text(), here = +(text.match(/SEED_VERSION = (\d+)/)?.[1] || 0);
  if (here < newest(list) || isBusy()) return false;
  await flush(); if (unsaved) return false;
  sessionStorage.setItem('view', JSON.stringify({ T, cams, sideTab }));
  location.reload();
  return true;
}
// The Mac side calls this every few seconds while a list is waiting: a covered window's own timers stall.
window.studioLook = () => { lookForFinished().catch(() => {}); };
