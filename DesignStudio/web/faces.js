'use strict';
// The watch face designer, on the Complications tab: face layouts with slots, animated backgrounds, and what each complication shows
// (its function). Apple lets nobody install a watch face, so a face here is a preview. The functions are what gets built for the Watch app.

const SIZES = { circ: ['cCirc', 'Circular'], corner: ['cCorner', 'Corner'], rect: ['cRect', 'Rectangular'], inline: ['cInline', 'Inline'] };
const sizeOf = e => e.t === 'slot' ? e.takes || 'circ' : Object.keys(SIZES).find(k => SIZES[k][0] === e.t);

// ---------- Functions ----------
// state: built = in the Watch app today; ready = the Watch already has the data (Shared/Models.swift); needs = new data first.
// When one of Kel's own functions is built, add it here with its id and state 'built': this copy then replaces the design's.
const STATES = { built: 'In the app today', ready: 'The Watch already has the data', needs: 'Needs new data on the Watch' };
const SHORT = { built: 'Built', ready: 'Data ready', needs: 'New data' };
const FUNCS = [
  { id: 'cal-left', name: 'Calories left', what: 'Calories left today, with a ring for what was eaten.', state: 'built', opens: 'watch-now', look: { text: '760', title: 'cal', pct: 62 }, only: ['circ', 'corner'] },
  { id: 'next-action', name: 'Next action', what: 'The next action, its project, and calories left.', state: 'built', opens: 'watch-now', look: { caption: 'Edging', main: 'Measure the total length', detail: '760 cal left' } },
  { id: 'summary', name: 'To-dos and calories', what: 'How many to-dos are left, and calories left.', state: 'built', opens: 'watch-now', look: { line: '3 to-dos · 760 cal left' } },
  { id: 'clock', name: 'Dwarven clock', what: 'Crossed swords over a gear. One press opens the dwarven clock.', state: 'built', opens: 'watch-clock', look: { icon: 'gearshape.fill', caption: 'Engage', main: 'Dwarven Clock', line: 'Dwarven Clock', tint: 'orange' } },
  { id: 'todos-left', name: 'To-dos left', what: 'How many to-dos are left today.', state: 'ready', opens: 'watch-now', look: { icon: 'checklist', text: '3', title: 'to-do', line: '3 to-dos left', tint: 'green' } },
  { id: 'focus', name: 'Week focus', what: 'This week’s focus, always in sight.', state: 'ready', opens: 'watch-now', look: { icon: 'scope', caption: 'This week', main: 'Finish the garden edging', line: 'Finish the garden edging', tint: 'orange' } },
  { id: 'training', name: 'Today’s training', what: 'Today’s next activity, with a ring for how much is done.', state: 'ready', opens: 'watch-health', look: { text: '1/2', title: 'done', pct: 50, caption: 'Today', main: 'Easy run', detail: '3 miles · then stretching', line: 'Easy run, 3 miles', tint: 'green' } },
  { id: 'waiting', name: 'Waiting on', what: 'How many things you’re waiting on, and the one that’s overdue.', state: 'ready', opens: 'watch-now', look: { icon: 'hourglass', text: '2', title: 'waiting', caption: 'Waiting · 1 overdue', main: 'Quote for the fence', detail: 'Follow up today', line: '2 waiting · 1 overdue', tint: 'yellow' } },
  { id: 'due-soon', name: 'Due soon', what: 'The next task with a due date, and how long is left.', state: 'ready', opens: 'watch-now', look: { icon: 'calendar.badge.clock', text: '2d', title: 'due', caption: 'Due Wednesday', main: 'Renew the car tags', detail: '2 days left', line: 'Car tags due Wednesday', tint: 'red' } },
  { id: 'weight', name: 'Weight', what: 'The last weigh-in and when it was.', state: 'ready', opens: 'watch-weight', look: { icon: 'scalemass', text: '182', title: 'lb', caption: 'Weight', main: '182.4 lb', detail: 'This morning', line: '182.4 lb this morning', tint: 'teal' } },
  { id: 'add-todo', name: 'Add a to-do', what: 'One press opens the to-do box, ready to speak.', state: 'ready', opens: 'watch-todo', look: { icon: 'plus' } },
  { id: 'log-meal', name: 'Log a meal', what: 'One press opens the meal note.', state: 'ready', opens: 'watch-meal', look: { icon: 'fork.knife', tint: 'orange' } },
  { id: 'intervals', name: 'Interval timer', what: 'One press opens the interval timer.', state: 'ready', opens: 'watch-intervals', look: { icon: 'timer', caption: 'Intervals', main: '8 rounds', detail: '0:30 on, 0:15 off', tint: 'green' } },
  { id: 'miles', name: 'Miles this week', what: 'Miles run this week against your usual week.', state: 'needs', opens: 'watch-health', look: { text: '9.4', title: 'mi', pct: 63, caption: 'This week', main: '9.4 of 15 miles', detail: 'Next: easy 3 miles', line: '9.4 of 15 miles', tint: 'green' } },
  { id: 'protein', name: 'Protein left', what: 'Protein left to eat today.', state: 'needs', opens: 'watch-health', look: { text: '48', title: 'g', pct: 66, line: '48 g protein left', tint: 'pink' } },
  { id: 'next-event', name: 'Next event', what: 'The next thing on your calendar, and when.', state: 'needs', opens: 'watch-now', look: { icon: 'calendar', text: '3:30', caption: '3:30 PM', main: 'Dentist', detail: 'in 45 minutes', line: '3:30 Dentist', tint: 'red' } },
  { id: 'countdown', name: 'Countdown', what: 'Days until a date you pick, such as a race or a trip.', state: 'needs', opens: '', look: { icon: 'flag.checkered', text: '24', title: 'days', caption: 'Countdown', main: '24 days', detail: 'Half marathon', line: '24 days to the half marathon', tint: 'purple' } },
];
const funcs = () => [...FUNCS, ...(D.funcs || []).filter(f => !FUNCS.some(b => b.id === f.id))];
const funcOf = id => funcs().find(f => f.id === id);
const stateOf = f => STATES[f.state] || 'Your idea';

/** What a function looks like in one size, or null if it doesn't suit that size. */
function lookAs(f, size) {
  const { icon, text, title, pct: fill, tint: color, caption, main, detail, line } = f.look, keep = o => Object.fromEntries(Object.entries(o).filter(([, v]) => v != null && v !== ''));
  if (f.only && !f.only.includes(size)) return null;
  if (size === 'rect') return main ? keep({ caption: caption || f.name, title: main, detail, tint: color }) : null;
  if (size === 'inline') return line ? keep({ text: line, icon }) : null;
  if (!text && !icon) return null;
  return fill != null && fill !== '' ? keep({ text, title, pct: fill, tint: color }) : text && icon ? keep({ icon, text, tint: color }) : keep({ icon, text, title, tint: color });
}
function wear(e, f) {
  const size = sizeOf(e), look = lookAs(f, size); if (!look) return false;
  for (const k of ['text', 'title', 'icon', 'pct', 'tint', 'caption', 'detail', 'takes', 'link']) delete e[k];
  Object.assign(e, { t: SIZES[size][0] }, look, { fn: f.id });
  if (size === 'corner') e.corner ||= 'tl';
  if (f.opens && byId.has(f.opens)) e.link = f.opens;
  return true;
}
function toSlot(e) { const takes = sizeOf(e); for (const k of Object.keys(e)) if (!['id', 'free', 'corner'].includes(k)) delete e[k]; Object.assign(e, { t: 'slot', takes }); }
/** Functions that fit, the ones this face doesn't show yet first, then the easiest to build. */
function suggest(e, screen) {
  const size = sizeOf(e), used = new Set(flat(screen.els).filter(x => x.e !== e).map(x => x.e.fn)), rank = f => (used.has(f.id) ? 10 : 0) + (['ready', undefined, 'built', 'needs'].indexOf(f.state));
  return funcs().filter(f => f.id !== e.fn && lookAs(f, size)).sort((a, b) => rank(a) - rank(b));
}
function pickFunc(id, x, y) {
  const { el, screen } = at.get(id);
  chooser('What should it show?', [...suggest(el, screen).map(f => [f.name, stateOf(f), () => setFunc(id, f.id)]), ['Create a function…', '', () => funcForm(null, id)]], x, y);
}
function setFunc(id, fn) { const f = funcOf(fn), it = at.get(id); if (!it || !lookAs(f, sizeOf(it.el))) return toast(`${f.name} doesn’t come in that size.`); edit(() => wear(at.get(id).el, f)); }

/** Make or change one of Kel's own functions. Every place that shows it changes too. */
function funcForm(old, fill) {
  const l = old?.look || {}, screens = D.screens.filter(s => s.tab === 'watch'), icons = ['star', 'bolt.fill', 'drop.fill', 'flame.fill', 'moon.fill', 'heart.fill', 'book', 'leaf', 'cart', 'bell', 'figure.run', 'music.note'];
  const row = (k, name, v, ph = '') => `<div class="fr"><label for="q-${k}">${name}</label><input id="q-${k}" value="${esc(v ?? '')}" placeholder="${esc(ph)}" spellcheck="false"></div>`;
  const p = popup(`<div><h2>${old ? 'Change Function' : 'New Complication Function'}</h2>${row('name', 'Name', old?.name, 'Water today')}
    <div class="fr top"><label for="q-what">What it does</label><textarea id="q-what" rows="2" placeholder="Glasses of water today. Fills up as I log them.">${esc(old?.what || '')}</textarea></div>
    <div class="gh">Example to draw it with</div>${row('text', 'Number', l.text, '5')}${row('title', 'Small label', l.title, 'cups')}${row('pct', 'Ring filled %', l.pct, 'empty for no ring')}${row('main', 'Main text', l.main, '5 of 8 cups')}${row('detail', 'Bottom line', l.detail, 'Last at 1:10 PM')}
    ${row('icon', 'Icon', l.icon, 'an SF Symbol, such as drop.fill')}<div class="row" style="margin:0 0 8px">${icons.map(i => `<button data-qi="${i}" title="${i}" aria-label="${i}">${ic(i)}</button>`).join('')}</div>
    <div class="fr"><label for="q-tint">Color</label><select id="q-tint">${TINTS.map(t => `<option ${t === (l.tint || 'accent') ? 'selected' : ''}>${t}</option>`).join('')}</select></div>
    <div class="fr"><label for="q-opens">Pressing opens</label><select id="q-opens"><option value="">Kel Engage</option>${screens.map(s => `<option value="${esc(s.id)}" ${s.id === old?.opens ? 'selected' : ''}>${esc(s.name)}</option>`).join('')}</select></div>
    <div class="row" style="justify-content:flex-end;margin-top:10px">${old ? '<button data-a="del">Delete</button>' : ''}<button data-a="no">Cancel</button><button class="main" data-a="ok">${old ? 'Save' : 'Create'}</button></div></div>`);
  const q = k => p.querySelector('#q-' + k), val = k => q(k).value.trim();
  q('name').focus();
  p.addEventListener('keydown', e => e.stopPropagation());
  p.onclick = e => {
    const d = e.target.closest('button')?.dataset; if (!d) return;
    if (d.qi) q('icon').value = d.qi;
    if (d.a === 'no') closePop();
    if (d.a === 'del') { closePop(); edit(() => { D.funcs = D.funcs.filter(f => f.id !== old.id); D.screens.forEach(s => flat(s.els).forEach(({ e: x }) => { if (x.fn === old.id) delete x.fn; })); }); toast('Deleted. Complications that showed it keep their look.'); }
    if (d.a === 'ok') {
      if (!val('name')) return q('name').focus();
      const fillTo = val('pct') === '' ? '' : pct(val('pct')), look = { text: val('text'), title: val('title'), pct: fillTo, main: val('main') || [val('text'), val('title')].filter(Boolean).join(' ') || val('name'), detail: val('detail'), icon: val('icon'), tint: val('tint') };
      look.line = val('main') || [val('text'), val('title')].filter(Boolean).join(' ') || val('name');
      if (!look.text && !look.icon) look.icon = 'star';
      const f = { id: old?.id || uid(), name: val('name'), what: val('what'), opens: val('opens'), look };
      closePop();
      edit(() => { D.funcs = old ? D.funcs.map(x => x.id === f.id ? f : x) : [...(D.funcs || []), f]; D.screens.forEach(s => flat(s.els).forEach(({ e: x }) => { if (x.fn === f.id) wear(x, f); })); if (fill && at.get(fill)) wear(at.get(fill).el, f); });
      toast(old ? 'Saved everywhere it’s shown.' : fill ? 'Created and placed.' : 'Created. Select a slot, then click it to place it.');
    }
  };
}

// ---------- Faces ----------
const P = (e, x, y, w, h) => ({ ...e, free: { x, y, w, h } }), slot = (takes, x, y, w, h, corner) => P({ t: 'slot', takes, ...(corner ? { corner } : {}) }, x, y, w, h);
const DATE = { t: 'text', text: 'MON 28', style: 'callout', tint: 'orange' };
const LAYOUTS = {
  Modular: ['Digital time, one large and four small', () => [P(DATE, 100, 12, 76), P({ t: 'faceTime', text: '10:09', size: 40 }, 58, 30, 114, 46), slot('circ', 8, 22, 48, 48), slot('rect', 10, 84, 164, 66), ...[8, 68, 128].map(x => slot('circ', x, 166, 48, 48))]],
  'Modular Duo': ['Digital time and two large', () => [P({ t: 'faceTime', text: '10:09', size: 40 }, 58, 22, 114, 46), slot('circ', 8, 16, 48, 48), slot('rect', 10, 78, 164, 62), slot('rect', 10, 150, 164, 62)]],
  Infograph: ['Clock hands, four corners and three inside', () => [P({ t: 'dial' }, 12, 32, 160, 160), slot('corner', 2, 2, 58, 58, 'tl'), slot('corner', 124, 2, 58, 58, 'tr'), slot('corner', 2, 164, 58, 58, 'bl'), slot('corner', 124, 164, 58, 58, 'br'), slot('circ', 34, 94, 36, 36), slot('circ', 114, 94, 36, 36), slot('circ', 74, 136, 36, 36)]],
  Photos: ['Time over a picture, one line', () => [P(DATE, 98, 12, 76), P({ t: 'faceTime', text: '10:09', size: 52 }, 24, 28, 150, 56), slot('inline', 10, 194, 164, 20)]],
  'Big Time': ['Time in the middle, two small and one line', () => [slot('inline', 12, 18, 160, 20), P({ t: 'faceTime', text: '10:09', size: 64 }, 6, 68, 170, 70), slot('circ', 28, 160, 50, 50), slot('circ', 106, 160, 50, 50)]],
  Dwarven: ['The 3D clock in Engage: heart container, sword hands, four corners', () => [P({ t: 'text', text: 'MON 28', style: 'forge', align: 'center' }, 64, 4, 56), ...[[31, 31], [153, 31], [31, 193], [153, 193]].map(([x, y]) => slot('circ', x - 20, y - 20, 40, 40)), P({ t: 'text', text: '♥︎ 72', style: 'forge', align: 'center' }, 64, 202, 56)], { kind: 'forge3d' }],
  Blank: ['Just the time. Place the rest yourself', () => [P({ t: 'faceTime', text: '10:09', size: 46 }, 58, 20, 116, 50)]],
};
function newFace() {
  if (T !== 'faces') setTab('faces');
  chooser('New watch face: which layout?', Object.entries(LAYOUTS).map(([name, [what, els, bg]]) => [name, what, () => { const s = newScreen('face', els().map(({ t, ...e }) => make(t, { ...e, set: true })), { name: `My ${name}`, group: 'My watch faces', bg: bg || { kind: 'aurora', a: 'indigo', b: 'teal' } }); select(s.id); toast('Click a dashed slot to choose what it shows.'); }]));
}

// ---------- Backgrounds ----------
const BACKS = { aurora: 'Aurora', drift: 'Drift', waves: 'Waves', stars: 'Stars', rain: 'Rain', snow: 'Snow', pulse: 'Pulse', bubbles: 'Bubbles', forge: 'Dwarven', forge3d: 'Dwarven 3D' };
const SPEEDS = { slow: ['Slow', 2], usual: ['Usual', 1], fast: ['Fast', .45], still: ['Still', 1] };
const spread = (n, f) => Array.from({ length: n }, (_, i) => f(i, (i * 61 + 17) % 100, (i * 37 + 11) % 100)).join('');
/** The dwarven clock's movement: the app's own parts (pictures from ClockParts.swift, see README), turning at its speeds from
    ClockParts.swift `Movement`, so the teeth meet. Each: picture, x, y, size, turn at the start (radians), seconds per turn (minus = left). */
const FORGE = (() => {
  const mid = [92, 112], tau = 2 * Math.PI, cog = (x, y, r, n, a, s) => ({ x, y, r, n, a, s });
  const drive = (d, c) => { const to = Math.atan2(c.y - d.y, c.x - d.x); return { ...c, a: to + Math.PI + ((to - d.a) * d.n - Math.PI) / c.n, s: -d.s * c.n / d.n }; };
  const mesh = (d, n, deg) => { const r = d.r * n / d.n, a = deg * Math.PI / 180; return drive(d, cog(d.x + (d.r + r) * Math.cos(a), d.y + (d.r + r) * Math.sin(a), r, n)); };
  const ring = cog(...mid, 74.2, 60, -Math.PI / 2, 60), great = cog(73, 95, 25, 40, 0, 40), first = mesh(great, 16, 112), third = mesh(great, 24, -17), fourth = mesh(third, 28, 63), escape = mesh(fourth, 12, 107);
  const at = (name, c, size) => [name, c.x, c.y, size, c.a, c.s], still = (name, size, a = 0) => [name, ...mid, size, a, 0];
  return [still('light', 116), still('heart', 200), ['deep', ...mid, 104, 0, -90], at('first', first, 26), at('great', great, 58), at('fourth', fourth, 42), at('third', third, 36), at('escape', escape, 20), ['balance', 89, 142, 42, 0, 0],
    ...[[31, 31], [153, 31], [31, 193], [153, 193]].map(([x, y]) => at('corner', drive(ring, cog(x, y, 27.2, 22)), 62)), at('ring', ring, 156), still('chapter', 138),
    ...Array.from({ length: 12 }, (_, i) => { const a = (i + 1) / 12 * tau; return ['rune' + (i + 1), 92 + 58.8 * Math.sin(a), 112 - 58.8 * Math.cos(a), 26, 0, 0]; }),
    ['seconds', ...mid, 20, 0, 60], still('hour', 100, (10 + 9 / 60) / 12 * tau), still('minute', 140, 9 / 60 * tau), still('pin', 14)];
})();
const forge = () => `<div class="fg"><img src="forge/back.png" style="left:0;top:0;width:184px;height:224px" alt="">${FORGE.map(([n, x, y, d, a, s], i) => `<img class="${s || ['balance', 'light', 'heart'].includes(n) || n.startsWith('rune') ? 'm ' : ''}${s ? 'tn' : n.startsWith('rune') ? 'em' : { balance: 'bal', light: 'lit', heart: 'hrt' }[n] || ''}" src="forge/${n}.png" alt="" style="left:${(x - d / 2).toFixed(2)}px;top:${(y - d / 2).toFixed(2)}px;width:${d}px;height:${d}px;--r:${a.toFixed(4)}rad;${s ? `--d:${s < 0 ? -1 : 1}turn;--n:${Math.abs(s).toFixed(3)};` : ''}${n === 'seconds' ? 'transform-origin:10px 81px;margin-top:-71px;' : ''}animation-delay:${n.startsWith('rune') ? (-i * .7).toFixed(1) : 0}s">`).join('')}</div>`;
/** The 3D clock inside Engage: a picture of it (GearClock.swift draws the real one), with the same hands. */
const forge3d = () => `<div class="fg"><img src="forge/clock3d.png" style="left:0;top:0;width:184px;height:224px" alt="">${FORGE.filter(([n]) => ['hour', 'minute'].includes(n)).map(([n, x, y, d, a]) => `<img src="forge/${n}.png" alt="" style="left:${x - d / 2}px;top:${y - d / 2}px;width:${d}px;height:${d}px;--r:${a.toFixed(4)}rad">`).join('')}</div>`;
/** The moving picture behind a face. Only transforms and opacity move, so many faces can play at once. */
function faceBack(bg, tiny = '') {
  const wave = (y, c, n) => `<svg class="m wv" viewBox="0 0 400 100" preserveAspectRatio="none" style="top:${y}%;--n:${n}"><path fill="${c}" d="M0 30C33 0 67 0 100 30S167 60 200 30 267 0 300 30 367 60 400 30V100H0Z"/></svg>`;
  const fall = (cls, n) => [1, 2].map(k => `<div class="m ${cls} l${k}">${[0, 1].map(() => `<div>${spread(n, (i, x, y) => `<i style="left:${(x + k * 23) % 100}%;top:${(y + k * 13) % 100}%"></i>`)}</div>`).join('')}</div>`).join('');
  const inside = {
    aurora: () => '<b class="m a1"></b><b class="m a2"></b><b class="m a3"></b>', drift: () => '<b class="m dr"></b>',
    waves: () => wave(38, 'color-mix(in srgb,var(--b) 45%,#000)', 1.7) + wave(54, 'color-mix(in srgb,var(--a) 60%,#000)', 1.25) + wave(70, 'var(--a)', 1),
    stars: () => spread(46, (i, x, y) => `<i class="m tw" style="left:${x}%;top:${(i * i * 13 + i * 29) % 97}%;--n:${1 + i % 5 * .35};--s:${1 + i % 3}px;animation-delay:${-i * .43}s;background:${i % 4 ? '#fff' : 'var(--b)'}"></i>`),
    rain: () => fall('rn', 20), snow: () => fall('sn', 18),
    pulse: () => [0, 1, 2, 3].map(i => `<b class="m pu" style="animation-delay:calc(var(--sp)*${-i * 1.5}s)"></b>`).join(''),
    bubbles: () => spread(9, (i, x, y) => `<b class="m bu" style="left:${x - 10}%;--d:${22 + i * 53 % 48}px;--n:${1 + i % 4 * .3};animation-delay:calc(var(--sp)*${-i * 1.7}s);background:var(--${i % 2 ? 'a' : 'b'})"></b>`),
    forge, forge3d,
    picture: () => IMAGES[bg.img] ? `<img class="m ph" src="${esc(IMAGES[bg.img])}" alt="">` : '',
  }[bg.kind];
  return inside ? `<div class="fbg ${bg.kind} ${bg.speed === 'still' ? 'still' : ''} ${tiny}" style="--a:${tint(bg.a || 'indigo')};--b:${tint(bg.b || 'teal')};--sp:${(SPEEDS[bg.speed] || SPEEDS.usual)[1]}">${inside()}<u style="opacity:${pct(bg.dim ?? 0) / 100}"></u></div>` : '';
}
const backName = bg => bg ? `${bg.kind === 'picture' ? 'Your picture' : BACKS[bg.kind] || bg.kind}${bg.speed && bg.speed !== 'usual' ? `, ${SPEEDS[bg.speed][0].toLowerCase()}` : ''}${bg.dim ? `, ${bg.dim}% darker` : ''}` : 'None';
function setBack(s, change) { edit(() => { const o = byId.get(s.id); if (change === null) delete o.bg; else o.bg = { ...o.bg, ...change }; }, 'bg' + Object.keys(change || {}).join() + s.id); }

// ---------- In the panels ----------
function facePanel(s) {
  const bg = s.bg, mine = [...new Set([bg?.kind === 'picture' ? bg.img : '', ...D.screens.flatMap(q => q.tab === 'faces' ? [q.bg?.img, ...flat(q.els).map(x => x.e.t === 'image' && x.e.img)] : [])])].filter(i => i && IMAGES[i]);
  const color = k => `<div class="fr"><label>Color ${k === 'a' ? 1 : 2}</label><select data-bgf="${k}">${TINTS.filter(t => !['primary', 'secondary'].includes(t)).map(t => `<option ${t === (bg[k] || (k === 'a' ? 'indigo' : 'teal')) ? 'selected' : ''}>${t}</option>`).join('')}</select></div>`;
  return `<div class="gh">Background</div><div class="backs"><button data-bg="" class="${bg ? '' : 'on'}"><span class="bsw"></span>None</button>${Object.entries(BACKS).map(([k, n]) => `<button data-bg="${k}" class="${bg?.kind === k ? 'on' : ''}"><span class="bsw scrc">${faceBack({ kind: k, a: bg?.a, b: bg?.b }, 'tiny')}</span>${n}</button>`).join('')}${mine.map(i => `<button data-bgimg="${esc(i)}" class="${bg?.img === i && bg.kind === 'picture' ? 'on' : ''}"><span class="bsw"><img src="${esc(IMAGES[i])}" alt=""></span>Picture</button>`).join('')}</div>`
    + (bg ? `${['picture', 'forge', 'forge3d'].includes(bg.kind) ? '' : color('a') + color('b')}<div class="fr"><label>Speed</label><select data-bgf="speed">${Object.entries(SPEEDS).map(([k, [n]]) => `<option value="${k}" ${k === (bg.speed || 'usual') ? 'selected' : ''}>${n}</option>`).join('')}</select></div><div class="fr"><label>Darken</label><input type="range" min="0" max="80" data-bgf="dim" value="${esc(bg.dim || 0)}"></div>` : '')
    + `<p class="dim">Drop a picture or animated GIF on the face to use your own. Apple doesn’t allow custom watch faces, so Claude builds a design as a clock page inside Engage, as with Dwarven. The complications can go on Apple’s faces.</p>`;
}
function compPanel(i) {
  const e = i.el, size = sizeOf(e);
  if (e.t === 'image' && i.screen.kind === 'face') return '<div class="row" style="margin:0 0 10px"><button class="main" data-a="asback">Use as Background</button></div>';
  if (!size) return '';
  const f = funcOf(e.fn), ideas = suggest(e, i.screen).slice(0, 5);
  return `<div class="gh">What it shows</div>${f ? `<div class="card"><b>${esc(f.name)}</b><p>${esc(f.what)}</p><p class="dim">${stateOf(f)}</p></div>` : ''}<div class="row"><button class="${f ? '' : 'main'}" data-a="fn">${f ? 'Change…' : 'Choose…'}</button><button data-a="fnnew">Create a Function…</button>${e.t === 'slot' ? '' : '<button data-a="fnslot">Empty the Slot</button>'}</div>`
    + (ideas.length ? `<div class="gh">Suggested for this slot</div>${ideas.map(x => `<button class="li" data-fn="${esc(x.id)}" title="${esc(x.what)}"><span>${esc(x.name)} <span class="dim">${x.state ? SHORT[x.state] : 'Your idea'}</span></span></button>`).join('')}` : '');
}
/** The Functions list in the Add panel. */
function funcList() {
  return `<div class="gh">Watch faces</div><div class="row"><button class="main" data-cmd="newFace">New Watch Face…</button></div><div class="gh">Functions</div><p class="dim" style="margin:0 4px 6px">Select a slot, then click what it should show.</p>${funcs().map(f => `<div class="fnr"><button class="li" data-place="${esc(f.id)}" title="${esc(f.what)}"><span>${f.look.icon ? ic(f.look.icon) + ' ' : ''}${esc(f.name)}</span></button>${f.state ? `<span class="dim">${SHORT[f.state]}</span>` : `<button data-fnedit="${esc(f.id)}">Edit</button>`}</div>`).join('')}<div class="row" style="margin:8px 0 14px"><button data-cmd="newFunc">New Function…</button><button data-cmd="ideas">Ask Claude for Ideas</button></div>`;
}
/** Called once by app.js, which has the panels. */
function faceEvents() {
  $('#left').addEventListener('click', e => {
    const d = e.target.closest('button')?.dataset; if (!d) return;
    if (d.fnedit) funcForm(funcOf(d.fnedit));
    if (d.place) { const ids = pickEls().filter(id => sizeOf(at.get(id).el)); if (!ids.length) toast('Select a slot or complication first.'); else ids.forEach(id => setFunc(id, d.place)); }
  });
  $('#side').addEventListener('click', e => {
    const b = e.target.closest('button'), d = b?.dataset; if (!d) return;
    const id = [...sel][0], i = at.get(id), s = byId.get(id), r = b.getBoundingClientRect();
    if (s && 'bg' in d) setBack(s, d.bg ? { kind: d.bg } : null);
    if (s && d.bgimg) setBack(s, { kind: 'picture', img: d.bgimg });
    if (!i) return;
    if (d.fn) setFunc(id, d.fn);
    if (d.a === 'fn') pickFunc(id, r.left - 40, r.bottom + 4);
    if (d.a === 'fnnew') funcForm(null, id);
    if (d.a === 'fnslot') edit(() => toSlot(at.get(id).el));
    if (d.a === 'asback') { const { img } = i.el, sid = i.screen.id; edit(() => { take(id); byId.get(sid).bg = { kind: 'picture', img }; }); select(sid); }
  });
  $('#side').addEventListener('input', e => { const k = e.target.dataset.bgf, s = byId.get([...sel][0]); if (k && s) setBack(s, { [k]: k === 'dim' ? Number(e.target.value) : e.target.value }); });
}

/** For the hand-off: the functions Kel's faces use that aren't built, and the ones he made up. */
function funcNotes() {
  const used = new Map(); D.screens.forEach(s => flat(s.els).forEach(({ e }) => { if (e.fn) used.set(e.fn, [...(used.get(e.fn) || []), `${s.name} (${SIZES[sizeOf(e)]?.[1].toLowerCase()})`]); }));
  const list = funcs().filter(f => f.state !== 'built' && (!f.state || used.has(f.id)));
  return list.length ? ['## Complication functions to build', '', 'Apple allows no custom watch faces. A face Kel asks for is built as a page of the Watch app, like `ClockView.swift`. These functions are, in `KelEngageComplications` (watchOS 10).', '',
    ...list.map(f => { const { look: l } = f; return `- ${f.name} [function:${f.id}]: ${(f.what || 'no description').replace(/\n/g, ' / ')} ${stateOf(f)}. Pressing opens ${f.opens ? screenName(f.opens) : 'Kel Engage'}. On: ${used.get(f.id)?.join(', ') || 'no face yet'}. Example: ${[l.text, l.title, l.pct !== '' && l.pct != null ? `ring ${l.pct}%` : '', l.main, l.detail, l.icon ? `icon ${l.icon}` : ''].filter(Boolean).join('; ')}.`; }), ''] : [];
}
async function askIdeas() {
  const s = byId.get([...sel][0]) || at.get([...sel][0])?.screen;
  await send(`Please suggest five new complication functions for Kel Engage on my Apple Watch${s?.kind === 'face' ? `, to go on my “${s.name}” face in Kel Engage Studio` : ''}. Look at what the Watch app and Companion already know, and at FUNCS in DesignStudio/web/faces.js so you don’t repeat one. For each, say what it shows, which sizes suit it and what data it needs. Then add the ones I pick to FUNCS, so I can place them in Studio.`);
}
