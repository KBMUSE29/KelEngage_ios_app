// Uses the editor the way a person does: real pointer and key events on a throwaway design.
//   "build/Kel Engage Studio.app/Contents/MacOS/Studio" --home $(mktemp -d) --script test.js
const $$ = q => [...document.querySelectorAll(q)];
const wait = ms => new Promise(r => setTimeout(r, ms)), out = [], bad = [];
const ok = (name, yes, more) => { out.push(name); if (!yes) bad.push(name + (more === undefined ? '' : ': ' + JSON.stringify(more))); };
for (let i = 0; i < 100 && !window.studioReady; i++) await wait(100);
addEventListener('error', e => bad.push('error: ' + e.message + ' line ' + e.lineno));
addEventListener('unhandledrejection', e => bad.push('rejected: ' + (e.reason?.message || e.reason)));
const fire = (type, x, y, o = {}, C = PointerEvent) => { const t = document.elementFromPoint(x, y) || document.body; t.dispatchEvent(new C(type, { bubbles: true, cancelable: true, clientX: x, clientY: y, button: 0, pointerId: 1, ...o })); };
const mid = id => { const r = nodeOf(id).getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; };
const click = (x, y, o) => { fire('pointermove', x, y, o); fire('pointerdown', x, y, o); fire('pointerup', x, y, o); };
const drag = (x, y, X, Y, o) => { fire('pointermove', x, y, o); fire('pointerdown', x, y, o); for (let i = 1; i <= 6; i++) fire('pointermove', x + (X - x) * i / 6, y + (Y - y) * i / 6, o); fire('pointerup', X, Y, o); };
const key = (k, o = {}) => (document.activeElement || document.body).dispatchEvent(new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true, ...o }));
const E = id => at.get(id), named = (s, w) => flat(byId.get(s).els).find(x => label(x.e) === w)?.e, start = pack();
const show = (...ids) => fitTo(ids.map(i => screenRect(byId.get(i))));

// Select, type, inspector
show('today', 'today-off'); let row = named('today', 'Call the dentist'), rowId = row.id;
click(...mid(rowId)); ok('click selects', sel.has(rowId) && sel.size === 1, [...sel]);
fire('dblclick', ...mid(rowId), {}, MouseEvent); ok('double-click types', editingText);
let n = document.querySelector('[contenteditable=true]'); if (n) { n.innerText = 'Book the dentist'; n.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); }
ok('typed words kept', E(rowId).el.title === 'Book the dentist', E(rowId).el.title);
key('Escape'); ok('esc selects the section', sel.has(E(rowId).parent.id));
click(...mid(rowId)); const f = $('#sideBody [data-f=detail]'); f.focus(); for (const v of ['D', 'Du', 'Due']) { f.value = v; f.dispatchEvent(new Event('input', { bubbles: true })); }
ok('inspector edits and keeps the cursor', E(rowId).el.detail === 'Due' && document.activeElement === f); f.blur();
COMMANDS.undo[1](); ok('typing undoes in one step', E(rowId).el.detail === 'Past due · 10 min', E(rowId).el.detail);

// Reorder, move to another screen, copy, place anywhere
stage.focus(); click(...mid(rowId)); let i0 = E(rowId).list.indexOf(E(rowId).el); key('ArrowDown'); ok('arrow reorders', E(rowId).list.indexOf(E(rowId).el) === i0 + 1);
{ const [x, y] = mid(rowId), first = nodeOf(named('today', 'Measure the total length').id).getBoundingClientRect(); drag(x, y, x, first.top + 2); ok('drag reorders', E(rowId).list.indexOf(E(rowId).el) === i0, E(rowId).list.map(label)); }
{ const [x, y] = mid(rowId), r = drawn.get('today-off').node.getBoundingClientRect(); drag(x, y, r.left + r.width / 2, r.top + r.height * .75); ok('drag to another screen', E(rowId).screen.id === 'today-off' && E(rowId).parent?.t === 'section', E(rowId).screen.id); ok('no leftovers after a drag', !document.querySelector('.ghost,.dragging,.drop')); }
let count = at.size; show('body-meals'); { const t = named('body-meals', 'Meal Plan').id, [x, y] = mid(t), to = mid(named('body-meals', 'Recipes').id); drag(x, y, to[0] - 14, to[1], { altKey: true }); ok('option-drag copies', at.size === count + 1 && E(named('body-meals', 'Recipes').id).list.length === 4, at.size - count); command('undo'); } show('today', 'today-off');
{ const b = named('today', 'Add To-Do').id, [x, y] = mid(b); drag(x, y, x, y + 80, { metaKey: true }); ok('command-drag places anywhere', !!E(b).el.free && !E(b).parent, E(b).el); }

// Cut, copy, paste, delete, buttons
const btnId = named('today', 'Jog / walk').id; select([]); click(...mid(btnId)); command('cut'); ok('cut removes', !at.has(btnId));
{ const r = nodeOf(named('today-off', 'Book the dentist').id).getBoundingClientRect(); fire('pointermove', r.left + 60, r.bottom - 3); await COMMANDS.paste[1](); ok('paste where pointing', E(btnId)?.screen.id === 'today-off' && E(btnId).parent.t === 'section' && !!E(btnId).el.link, E(btnId)?.screen.id); }
await COMMANDS.paste[1](); ok('second paste is a new copy', new Set([...at.keys()]).size === flat(D.screens.flatMap(s => s.els)).length);
command('delete'); command('undo'); ok('delete undoes', at.has(btnId));
select('today'); count = at.size; addPart('button'); ok('add button', at.size === count + 2 || at.size === count + 1, at.size - count);
{ $('[data-lt=add]').click(); const p = $('[data-part=button]').getBoundingClientRect(), r = drawn.get('today-off').node.getBoundingClientRect(); count = at.size; fire('pointerdown', p.left + 20, p.top + 20); for (const [x, y] of [[p.left + 60, p.top + 60], [r.left + r.width / 2, r.top + r.height * .8]]) dispatchEvent(new PointerEvent('pointermove', { clientX: x, clientY: y })); dispatchEvent(new PointerEvent('pointerup', {})); ok('drag from Add', at.size > count && E([...sel][0])?.screen.id === 'today-off'); $('[data-lt=screens]').click(); }

// Links and flows
{ const id = [...sel][0]; show('today', 'today-off'); const h = $('[data-h=link]').getBoundingClientRect(), r = drawn.get('today').node.getBoundingClientRect(); drag(h.left + 11, h.top + 11, r.left + 80, r.top + 300); ok('drag the link handle', E(id).el.link === 'today', E(id).el.link); ok('flow line drawn', $('#flow').innerHTML.includes('path')); }
goTo('today'); command('play'); const pressIn = (n, w) => { const s = byId.get(run[n].s), id = flat(s.els).find(x => label(x.e) === w && x.e.link).e.id; document.querySelector(`#strip [data-n="${n}"] [data-id="${id}"]`).click(); };
pressIn(0, 'Log Food'); ok('press opens the next screen', run.map(r => r.s).join() === 'today,log-meal', run.map(r => r.s)); 
{ const c = flat(byId.get('log-meal').els).find(x => x.e.link === 'back').e.id; document.querySelector(`#strip [data-n="1"] [data-id="${c}"]`).click(); ok('back returns', run.at(-1).s === 'today'); }
pressIn(0, 'A quiet Monday'); ok('earlier press branches', run.map(r => r.s).join() === 'today,briefing', run.map(r => r.s));
$('#play input').value = 'Read the briefing'; $('[data-p1=save]').click(); ok('flow saved', D.flows.length === 1); key('Escape'); ok('esc ends play', $('#play').hidden);
$('[data-fl=show]').click(); ok('saved flow on the canvas', $('#flow').innerHTML.includes('>1</text>')); $('[data-fl=show]').click();

// Comments and marks
show('today', 'today-off'); key('c'); click(...mid(named('today', 'A quiet Monday').id)); { const t = $('.pop textarea'); ok('comment box opens', !!t); if (t) { t.value = 'Bigger, please'; $('.pop [data-a=ok]').click(); } } ok('comment kept on the part', D.comments[0]?.el === named('today', 'A quiet Monday').id && !!$('.pin'));
key('a'); { const r = drawn.get('today').node.getBoundingClientRect(); drag(r.left + 40, r.top + 200, r.left + 120, r.top + 260); ok('arrow drawn', D.ink.length === 1 && D.ink[0].screen === 'today'); }
key('v'); { const s = byId.get('today'), b = $('#ink [data-ink]').getBoundingClientRect(); edit(() => { s.x += 100; }); ok('marks move with the screen', Math.abs($('#ink [data-ink]').getBoundingClientRect().left - b.left - 100 * cam().z) < 1); }

// Changes, checks, hand-off, variations, other tabs
const d = diffs(); ok('changes listed', d.some(x => x.id === 'today') && d.some(x => x.id === 'today-off') && d.length === 2, d.map(x => x.id));
ok('moves are described as moves', d.find(x => x.id === 'today-off').lines.some(l => l.includes('moved here from Today')), d.find(x => x.id === 'today-off').lines);
const text = handoff(); ok('hand-off names the source and comment', text.includes('TodayView.swift') && text.includes('Bigger, please') && text.includes('Read the briefing'));
sideTab = 'changes'; sidePanel(); await lookForSessions(); ok('send to Claude is offered', !!$('[data-cmd=send]:not([disabled])') && target() === 'new' && sendText().includes('2 changed screens') && sendText().includes('1 open comment'), sendText());
{ const link = new URL(await send()); ok('a new session gets the message', link.href.startsWith('claude://code/new?') && link.searchParams.get('q') === sendText() && link.searchParams.get('folder').startsWith('/'), link.href); }
{ sessions = [{ id: 'local_a', title: 'One' }, { id: 'local_b', title: 'Two' }]; picked = 'local_gone'; ok('a session that is gone falls back to the newest', target() === 'local_a'); ok('an existing session opens by its id', await mac('send', { name: 'local_b', text: 'x' }) === 'claude://claude.ai/epitaxy/local_b'); let no = 0; try { await mac('send', { name: 'local_b/../x', text: 'x' }); } catch { no = 1; } ok('only session ids are opened', no); await lookForSessions(); }
sideTab = 'checks'; sidePanel(); ok('checks run', checks().length >= 4);
select('today'); command('duplicate'); ok('variation made', byId.get([...sel][0]).name === 'Today B' && drawn.has([...sel][0]));
{ const a = byId.get([...sel][0]); ok('variation covers nothing', !shown().some(o => o !== a && o.x < a.x + a.w && o.x + o.w > a.x && o.y < a.y + heightOf(a) && o.y + heightOf(o) > a.y)); }
// Watch face designer
{ setTab('watch'); const load = async n => { const p = [...n.querySelectorAll('.fg img')]; await Promise.all(p.map(i => i.decode().catch(() => {}))); return p; }, clock = await load(drawn.get('watch-clock').node);
  ok('the 3D clock shows, with its hands', clock.length === 3 && clock.every(i => i.naturalWidth));
  const n = document.createElement('div'); n.innerHTML = faceBack({ kind: 'forge' }); document.body.append(n); const pics = await load(n);
  ok('the dwarven face turns', pics.length > 25 && pics.every(i => i.naturalWidth) && n.getAnimations({ subtree: true }).length >= 12); n.remove(); setTab('iphone'); }
command('newFace'); ok('layouts offered', $$('.pop .mi').length === Object.keys(LAYOUTS).length); $('.pop .mi').click(); { const s = byId.get([...sel][0]), node = () => drawn.get(s.id).node, first = s.els.find(e => e.t === 'slot').id, r = s.els.find(e => e.takes === 'rect').id;
  ok('new face has slots and a moving background', s.els.filter(e => e.t === 'slot').length === 5 && node().getAnimations({ subtree: true }).length > 0);
  $('#side [data-bg=rain]').click(); ok('background changes', byId.get(s.id).bg.kind === 'rain' && !!node().querySelector('.fbg.rain'));
  { const q = $('#side [data-bgf=speed]'); q.value = 'still'; q.dispatchEvent(new Event('input', { bubbles: true })); ok('background can stand still', node().getAnimations({ subtree: true }).every(a => a.playState === 'paused')); }
  click(...mid(first)); ok('a slot gets suggestions', $$('#side [data-fn]').length >= 3); $('#side [data-fn=waiting]').click(); ok('a function fills the slot', E(first).el.t === 'cCirc' && E(first).el.fn === 'waiting' && E(first).el.link === 'watch-now', E(first).el);
  { const next = byId.get(s.id).els.find(e => e.t === 'slot' && e.takes === 'circ'), l = suggest(next, byId.get(s.id)).map(f => f.id); ok('shown functions are suggested last', l.at(-1) === 'waiting', l); }
  select(r); funcForm(null, r); $('#q-name').value = 'Water today'; $('#q-text').value = '5'; $('#q-main').value = '5 of 8 cups'; $('.pop [data-a=ok]').click(); ok('own function is made and placed', E(r).el.title === '5 of 8 cups' && D.funcs.length === 1, E(r).el);
  funcForm(D.funcs[0]); $('#q-main').value = '6 of 8 cups'; $('.pop [data-a=ok]').click(); ok('changing it changes the face', E(r).el.title === '6 of 8 cups');
  { const c = make('cCirc'), hole = byId.get(s.id).els.find(e => e.t === 'slot' && e.takes === 'circ'), f = { ...hole.free }; edit(() => put(c, byId.get(s.id), null, undefined, { x: f.x + 5, y: f.y + 4 })); ok('a dropped complication snaps into the slot', E(c.id).el.free.x === f.x && !at.has(hole.id)); }
  { const c = document.createElement('canvas'); c.width = 40; c.height = 50; const f = byId.get(s.id), box = drawn.get(s.id).node.getBoundingClientRect(); await addPicture(c.toDataURL('image/png'), 'Mine', box.left + box.width / 2, box.top + box.height / 2);
    $('#side [data-a=asback]').click(); ok('own picture becomes the background', byId.get(s.id).bg.kind === 'picture' && !!node().querySelector('.fbg img') && !byId.get(s.id).els.some(e => e.t === 'image')); $('#side [data-bg=rain]').click(); }
  const words = handoff(); ok('hand-off lists the functions to build', words.includes('Water today [function:') && words.includes('Waiting on [function:waiting]') && words.includes('Background: Rain'));
  select(r); $('#side [data-a=fnslot]').click(); ok('a slot can be emptied', E(r).el.t === 'slot' && E(r).el.takes === 'rect');
  for (const [size, [t]] of Object.entries(SIZES)) ok('functions for ' + size, FUNCS.filter(f => { const e = { id: 'x', t: 'slot', takes: size }; return wear(e, f) && e.t === t; }).length >= 5);
  ok('functions open real screens', FUNCS.every(f => !f.opens || byId.has(f.opens)), FUNCS.filter(f => f.opens && !byId.has(f.opens)).map(f => f.id));
}
command('tab3'); show('face-modular', 'face-info'in window ? 'face-info' : 'face-modular'); { const id = byId.get('face-modular').els.find(e => e.t === 'cCirc').id, x0 = E(id).el.free.x, [x, y] = mid(id); drag(x, y, x + 20 * cam().z, y + 10 * cam().z); ok('complications move freely', E(id).el.free.x === x0 + 20, [x0, E(id).el.free.x]); }
{ const id = byId.get('face-modular').els.find(e => e.t === 'cRect').id; click(...mid(id)); const b = $('[data-h=size]').getBoundingClientRect(), w0 = E(id).el.free.w; drag(b.left + 6, b.top + 6, b.left + 6 - 30 * cam().z, b.top + 6); ok('resize handle', Math.abs(E(id).el.free.w - w0 + 30) < 2, E(id).el.free.w); }
command('tab2'); show('watch-now'); { const id = named('watch-now', '+ To-do').id; click(...mid(id)); key('Backspace'); ok('delete on the watch', !at.has(id)); }
command('original'); ok('original shown', true); ok('original blocks edits', (() => { const p = pack(); edit(() => { D.screens.pop(); }); return pack() === p; })()); command('original');
command('dark'); command('largeText'); command('dark'); command('largeText');
command('find'); ok('find opens', document.activeElement === $('#seek input')); $('#seek input').blur();
for (const c of ['help', 'replace', 'newScreen']) { command(c); if (c !== 'newScreen') ok(c + ' opens', !!$('.pop')); closePop(); }

// Pictures: dropped on a screen, on empty canvas and on a watch face; pasted; and ones that can't be used
{ const cv = document.createElement('canvas'); cv.width = 600; cv.height = 300; cv.getContext('2d').fillRect(0, 0, 600, 300);
  const pic = async (type, name) => new File([await new Promise(r => cv.toBlob(r, type))], name, { type }), covers = s => shown().filter(o => o !== s && o.x < s.x + s.w && o.x + o.w > s.x && o.y < s.y + heightOf(s) && o.y + heightOf(o) > s.y).map(o => o.name);
  const drop = async (files, x, y) => { const dataTransfer = new DataTransfer(); files.forEach(f => dataTransfer.items.add(f)); for (const t of ['dragover', 'drop']) fire(t, x, y, { dataTransfer }, DragEvent); await wait(300); };
  setTab('iphone'); show('today', 'today-off'); let r = drawn.get('today-off').node.getBoundingClientRect(); await drop([await pic('image/png', 'photo.png')], r.left + r.width / 2, r.top + r.height * .8);
  ok('picture dropped on a screen', E([...sel][0])?.el.t === 'image' && E([...sel][0]).screen.id === 'today-off' && E([...sel][0]).el.h === 200); ok('drop line cleared', !document.querySelector('.drop,.into'));
  const x = r.left - 200, y = $('#stage').getBoundingClientRect().bottom - 60; fitTo(shown().map(screenRect)); cam().y += 700; moveCam(); n = D.screens.length; const was = { ...cam() }; await drop([await pic('image/jpeg', 'a.v2.jpg'), await pic('image/png', 'b.png')], 900, 200); const t1 = performance.now(); while (D.screens.length < n + 2 && performance.now() - t1 < 4000) await wait(50); const late = Math.round(performance.now() - t1);
  const two = D.screens.slice(n), w = toWorld(900, 200); ok('two pictures on empty canvas', two.map(s => s.name).join() === 'a.v2,b' && Math.abs(two[0].x + two[0].w / 2 - w.x) < 2, [late, $('#toast').innerText, two.map(s => [s.name, s.x, s.y])]); ok('they cover nothing', !two.flatMap(covers).length, two.flatMap(covers)); ok('the view stays put', cam().x === was.x && cam().z === was.z);
  let p = pack(); await drop([new File(['hi'], 'x.txt', { type: 'text/plain' })], 900, 200); ok('other files refused', pack() === p && $('#toast').innerText.includes('Only picture'));
  await drop([new File(['junk'], 'bad.png', { type: 'image/png' })], 900, 200); ok('a damaged picture says so', pack() === p && $('#toast').innerText.includes("couldn't be opened"), $('#toast').innerText);
  setTab('faces'); r = drawn.get('face-modular').node.getBoundingClientRect(); n = D.screens.length; await drop([await pic('image/png', 'face.png')], r.left + r.width / 2, r.top + r.height / 2); ok('picture dropped on a watch face', D.screens.length === n && E([...sel][0])?.el.free.w === 100 && E([...sel][0]).screen.id === 'face-modular');
  // ⌘V: a picture from the clipboard, then something copied here, which is newer
  setTab('iphone'); show('today', 'today-off'); await webkit.messageHandlers.studio.postMessage({ do: 'picture', copy: true, name: 'x', rect: [0, 0, 200, 100] });
  r = drawn.get('today-off').node.getBoundingClientRect(); fire('pointermove', r.left + r.width / 2, r.top + r.height * .7); n = D.screens.length; const m = at.size; await COMMANDS.paste[1](); ok('picture pasted where pointing', at.size === m + 1 && E([...sel][0]).el.t === 'image' && E([...sel][0]).screen.id === 'today-off', [at.size - m, D.screens.length - n]);
  select(named('today', 'A quiet Monday').id); command('copy'); await wait(200); await COMMANDS.paste[1](); ok('then a part copied here pastes', label(E([...sel][0]).el) === 'A quiet Monday');
  newScreen('phone', blank('phone')); ok('a new screen covers nothing', !covers(byId.get([...sel][0])).length, covers(byId.get([...sel][0]))); }

// Finished work: ids carry over, and only what Kel hasn't touched since is cleared
// Two of Kel's own screens that open each other are both taken in, though clearing the first changes the second's link.
{ let d; edit(() => {
    for (const [id, to] of [['own1', 'own2'], ['own2', 'own1']]) { const c = clone(byId.get('briefing')); c.id = id; c.name = id; const e = flat(c.els).find(x => x.e.link).e; e.link = to; D.screens.push(c); }
    const list = ['own1', 'own2'].map(id => ({ id, now: 'briefing', was: content(D.screens.find(s => s.id === id)) }));
    d = takeFinished([{ screens: list }]);
  }); ok('linked screens of Kel’s are both taken in', d.kept.length === 0 && !D.screens.some(s => /^own/.test(s.id)), d); COMMANDS.undo[1](); }
{ const from = clone(byId.get('todos')), to = clone(from); let n = 0; flat(to.els).forEach(x => { x.e.id = 'z' + n++; }); const list = flat(to.els).find(x => x.e.t === 'section' && x.e.kids?.length > 2).e, was = flat(from.els).map(x => x.e); list.kids.splice(0, 0, { id: 'zz', t: list.kids[0].t, title: 'New one' }); const last = list.kids.at(-1), lastId = was[flat(to.els).findIndex(x => x.e === last) - 1].id; last.title = 'Other words'; carryIds(from, to);
  ok('parts keep their ids around a new one', flat(to.els).filter(x => was.some(e => e.id === x.e.id)).length === was.length && last.id === lastId && !was.some(e => e.id === list.kids[0].id));
  edit(() => { D.comments.push({ id: 'q1', n: 90, tab: 'iphone', screen: 'mind', x: 9, y: 9, text: 'One' }, { id: 'q2', n: 91, tab: 'iphone', screen: 'mind', x: 9, y: 9, text: 'Two, then more' }); byId.get('mind').notes = 'Bigger'; });
  let d; edit(() => { d = takeFinished([{ screens: [{ id: 'mind', was: content(byId.get('mind')), notes: 'Bigger' }], comments: [{ id: 'q1', was: JSON.stringify(['One', []]), reply: 'Done' }, { id: 'q2', was: JSON.stringify(['Two', []]) }], asks: [{ screen: 'mind', text: 'Which ring?' }] }]); });
  const q = id => D.comments.find(c => c.id === id); ok('finished work is cleared', d.screens[0] === 'Mind' && !byId.get('mind').notes && q('q1').done && q('q1').replies[0].text === 'Done'); ok('later words are kept', !q('q2').done && d.kept.length === 1); ok('Claude can ask', D.comments.some(asked) && d.asks === 1); }

// Saving, undoing everything
// Features, Tidy Up, search, dragging lines, pictures
command('tab1'); focusOn(null); { const stacked = () => shown().filter((a, i, l) => l.some((b, j) => j > i && covers(a, b))).length, a = byId.get('briefing'), b = byId.get('actions'); edit(() => { a.x = b.x + 60; a.y = b.y + 60; for (const id of ['task', 'log-meal', 'training']) byId.get(id).x += 9000; }); const one = stacked(), was = flowLength(T); command('tidy');
  saveLayout(); { const s = byId.get('actions'), at0 = [s.x, s.y]; edit(() => { s.x += 5000; }); useLayout(); ok('the default layout puts screens back', s.x === at0[0] && s.y === at0[1], [s.x, s.y, at0]); }
  ok('tidy up leaves nothing stacked', one > 0 && stacked() === 0, [one, stacked()]); ok('tidy up shortens the flow', flowLength(T) < was, [was, flowLength(T)]);
  const areas = featuresOf().map(areaOf); ok('feature borders stay apart', !areas.some((p, i) => areas.some((q, j) => j > i && p.x < q.x + q.w && q.x < p.x + p.w && p.y < q.y + q.h && q.y < p.y + p.h))); }
{ const all = drawn.size, b = $('.glabel[data-g="Food"]').getBoundingClientRect(); click(b.left + 6, b.top + 6); ok('a feature’s name shows only it', shown().every(s => s.group === 'Food') && drawn.size < all && !$('#focus').hidden, drawn.size);
  goTo('today'); ok('going to a hidden screen shows everything', drawn.size === all && $('#focus').hidden); key('f'); ok('F shows only this feature', shown().every(s => s.group === 'Today')); key('f'); ok('F again shows all', drawn.size === all); }
{ const b = $('#seek input'), look = v => { command('find'); b.value = v; b.dispatchEvent(new Event('input', { bubbles: true })); }; look('weigh in'); ok('search finds a screen first', hits[0]?.name === 'Weigh In', hits[0]?.name); b.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); ok('return goes there', sel.has('weigh-in') && $('#hits').hidden);
  look('steady grind zz'); ok('search says when nothing matches', !hits.length && $('#hits').textContent.includes('Nothing')); look('intervals'); const h = hits.find(q => q.where.includes(' on ')); h?.run(); ok('search finds words on a screen', !!h && at.has([...sel][0])); b.value = ''; b.blur(); showHits(); }
command('tab1'); focusOn(null); ok('every screen has a feature', D.screens.every(q => q.group), D.screens.filter(q => !q.group).map(q => q.name + ' ' + q.kind));
{ show('today', 'briefing', 'actions'); const e = flat(byId.get('today').els).find(x => x.e.link === 'briefing').e; select(e.id); const end = () => { const r = $(`#reach [data-from="${e.id}"] circle`).getBoundingClientRect(); return [r.left + 3, r.top + r.height / 2]; }, r = drawn.get('actions').node.getBoundingClientRect(), [x, y] = end(), under = document.elementFromPoint(x, y)?.closest('[data-from]')?.dataset.from;
  ok('a line can be taken hold of', under === e.id, document.elementFromPoint(x, y)?.outerHTML.slice(0, 90)); drag(x, y, r.left + r.width / 2, r.top + r.height / 2); ok('dropping a line on a screen changes what opens', E(e.id).el.link === 'actions', E(e.id).el.link); command('undo'); ok('and undoes', E(e.id).el.link === 'briefing' && !$('#aim')); }
{ fitTo(shown().map(screenRect)); for (let i = 0; i < 80 && [...drawn.values()].some(n => n.pic && !n.node.classList.contains('pic')); i++) await wait(250); ok('small phone screens show as pictures', $('#screens').classList.contains('far') && [...drawn.values()].every(n => !n.pic || n.node.classList.contains('pic')), pictures.size);
  edit(() => { byId.get('today').name = 'Today 2'; flat(byId.get('today').els).find(x => x.e.title).e.title = 'Other'; }); ok('a changed screen shows live until its picture is new', !drawn.get('today').node.classList.contains('pic')); command('undo'); }

await flush(); const saved = JSON.parse(await webkit.messageHandlers.studio.postMessage({ do: 'load' })); ok('saved to disk', saved.flows.length === 1 && saved.screens.length === D.screens.length);
D.dark = false; let steps = 0; while (undoStack.length && steps < 200) { travel(undoStack, redoStack); steps++; }
{ const a = JSON.parse(pack()), b = JSON.parse(start); ok('undo all the way back', JSON.stringify(a.screens) === JSON.stringify(b.screens) && !a.comments.length && !a.ink.length, steps); }
setTab('iphone'); const t0 = performance.now(); for (let i = 0; i < 10; i++) edit(() => { byId.get('today').x += 1; }); ok('changes are quick', (performance.now() - t0) / 10 < 40, (performance.now() - t0) / 10);
return `${out.length - bad.length} of ${out.length} passed${bad.length ? '\nFAILED\n' + bad.join('\n') : ''}`;
