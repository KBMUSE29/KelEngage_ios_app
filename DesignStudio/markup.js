#!/usr/bin/env node
// How Claude picks up Kel's markup from Kel Engage Studio, and clears what has been built.
//
//   node DesignStudio/markup.js read
//       Prints the changes, comments and drawings, and makes a picture of every marked-up screen.
//       It also notes how things stood, so nothing Kel changes after this is cleared.
//   node DesignStudio/markup.js done today 3 ink:n1ab ask:5="Which list?" ask:mind="Keep the ring?"
//       After the app and web/screens.js (with a higher SEED_VERSION) are changed and installed: lists what's finished.
//       today            a screen, now drawn in web/screens.js as built (or taken out of it, if it's gone from the app)
//       n1ab=today       Kel's own new screen or variation, built as the screen `today`
//       3, 3="Text"      a comment, by its number, with an answer if there's something to say
//       ink:n1ab         a drawing or a note on the canvas
//       ask:5="Text"     a question: on a comment, which stays open, or on a screen
//       layout           tidies the canvas and keeps that as its default layout
//   --home <folder>      another design, for tests
const fs = require('fs'), os = require('os'), path = require('path'), vm = require('vm'), { execFileSync } = require('child_process');
const args = process.argv.slice(2), h = args.indexOf('--home'), home = h < 0 ? path.join(os.homedir(), 'Library/Application Support/Kel Engage Studio') : args.splice(h, 2)[1];
const [what, ...items] = args, file = n => path.join(home, n), json = f => JSON.parse(fs.readFileSync(f, 'utf8'));
const fail = text => { console.error(text); process.exit(1); };
const content = s => JSON.stringify([s.name, s.kind, s.w, s.h, s.els, s.cls, s.bg]);
const put = (f, text) => { fs.writeFileSync(f + '.new', text); fs.renameSync(f + '.new', f); };

if (what === 'read') {
  if (!fs.existsSync(file('design.json'))) fail('No design has been saved yet.');
  const text = fs.readFileSync(file('design.json'), 'utf8'), out = fs.mkdtempSync(path.join(os.tmpdir(), 'studio-markup-')), copy = path.join(out, 'design');
  const app = [process.env.STUDIO_OUT || path.join(__dirname, 'build'), path.join(os.homedir(), 'Applications')].map(d => path.join(d, 'Kel Engage Studio.app/Contents/MacOS/Studio')).find(f => fs.existsSync(f)) || fail('Build Studio first: DesignStudio/build.sh');
  fs.mkdirSync(copy); fs.writeFileSync(path.join(copy, 'design.json'), text);
  // Runs in a hidden window on a copy, so Kel's design and open window aren't touched.
  fs.writeFileSync(path.join(out, 'read.js'), `const wait = ms => new Promise(r => setTimeout(r, ms)); for (let i = 0; i < 100 && !window.studioReady; i++) await wait(100);
    document.body.classList.add('nopanels'); flowMode = 'off'; const made = [];
    const shot = async name => { render(); await wait(500); const path = ${JSON.stringify(out + '/')} + name.replace(/[^\\w-]+/g, '-') + '.png', r = $('#stage').getBoundingClientRect(); await mac('picture', { path, rect: [r.left, r.top, r.width, r.height], width: 1500 }); made.push(path); };
    const ids = new Set([...diffs().map(d => d.id), ...D.ink.map(i => i.screen), ...D.comments.filter(c => !c.done).map(c => c.screen)]);
    for (const id of ids) if (byId.has(id)) { goTo(id); sel.clear(); await shot(id); }
    for (const [t] of TABS) { const loose = D.ink.filter(i => i.tab === t && !byId.has(i.screen)); if (!loose.length) continue; setTab(t); const p = loose.flatMap(i => i.pts), x = Math.min(...p.map(q => q[0])) - 300, y = Math.min(...p.map(q => q[1])) - 300; fitTo([{ x, y, w: Math.max(...p.map(q => q[0])) + 300 - x, h: Math.max(...p.map(q => q[1])) + 300 - y }]); await shot('canvas-' + t); }
    return handoff() + '\\n## Pictures\\n\\n' + (made.join('\\n') || 'None');`);
  const said = execFileSync(app, ['--home', copy, '--script', path.join(out, 'read.js')], { encoding: 'utf8', timeout: 100000 });
  if (said.startsWith('FAILED')) fail(said);
  put(file('read.json'), text);
  console.log(said);
} else if (what === 'done' && items.length) {
  if (!fs.existsSync(file('read.json'))) fail('Run `markup.js read` first: it notes how the design stood.');
  const was = json(file('read.json')), read = f => fs.readFileSync(path.join(__dirname, 'web', f), 'utf8');
  const { SEED, seed } = vm.runInNewContext(`${read('library.js')}\n${read('screens.js')}\n({ SEED, seed: SEED_VERSION })`, { structuredClone });
  const batch = { seed, screens: [], comments: [], ink: [], asks: [] }, bare = l => JSON.stringify(l, (k, v) => k === 'id' ? undefined : v), looks = s => bare([s.name, s.kind, s.w, s.h, s.els, s.cls]);
  const comment = n => (was.comments || []).find(c => c.n === +n) || fail(`There's no comment ${n}.`), scr = id => was.screens.find(s => s.id === id);
  for (const item of items) {
    if (item === 'layout') { batch.layout = true; continue; }
    const [, ask, name, text] = item.match(/^(ask:)?([^=]+)(?:=([\s\S]*))?$/) || fail(`Can't read “${item}”.`);
    if (ask) { if (!text) fail(`${item}: the question is missing.`); batch.asks.push(/^\d+$/.test(name) ? { comment: comment(name).id, text } : scr(name) ? { screen: name, text } : fail(`There's no screen ${name}.`)); }
    else if (/^\d+$/.test(name)) { const c = comment(name); batch.comments.push({ id: c.id, was: JSON.stringify([c.text, c.replies || []]), reply: text }); }
    else if (name.startsWith('ink:')) { const i = (was.ink || []).find(k => k.id === name.slice(4)) || fail(`There's no drawing ${name}.`); batch.ink.push({ id: i.id, was: JSON.stringify(i) }); }
    else {
      const s = scr(name), old = was.base.find(b => b.id === name), to = text || name, now = SEED.find(q => q.id === to);
      if (!s) { if (old && !now) continue; fail(`There's no screen ${name}.`); }
      if (text && !now) fail(`web/screens.js has no screen ${to}.`);
      if (!old && !text) fail(`${name} (${s.name}) is Kel's own: say which screen it was built as, like ${name}=today.`);
      // Clearing a change that isn't in screens.js would lose it.
      if (now && old && content(s) !== content(old) && looks(now) === looks(old)) fail(`${to} in web/screens.js is still as it was, so Kel's changes to it would be lost. Draw it as built first.`);
      batch.screens.push({ id: name, now: text, was: content(s), notes: s.notes, status: s.status });
    }
  }
  if (batch.screens.length && seed <= (was.seed || 1)) fail(`Raise SEED_VERSION in web/screens.js (it's ${seed}, and the design has ${was.seed || 1}).`);
  const waiting = fs.existsSync(file('finished.json')) ? json(file('finished.json')) : [];
  put(file('finished.json'), JSON.stringify([...waiting, batch], null, 1));
  console.log(`Listed: ${batch.screens.length} screens, ${batch.comments.length} comments, ${batch.ink.length} drawings, ${batch.asks.length} questions${batch.layout ? ', and the layout' : ''}. Studio takes them in when it opens, or within seconds if it's open and idle.`);
} else console.log(fs.readFileSync(__filename, 'utf8').split('\n').slice(1, 16).map(l => l.replace(/^\/\/ ?/, '')).join('\n'));
