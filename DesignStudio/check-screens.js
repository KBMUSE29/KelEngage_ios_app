// node DesignStudio/check-screens.js — every screen draws, ids are unique and every link opens a screen that exists.
const fs = require('fs'), vm = require('vm'), path = require('path');
const read = f => fs.readFileSync(path.join(__dirname, 'web', f), 'utf8');
const out = vm.runInNewContext(`${read('library.js')}\n${read('faces.js')}\n${read('screens.js')}
const ids = new Set(SEED.map(s => s.id)), problems = [], linked = new Set(); let count = 0;
if (ids.size !== SEED.length) problems.push('duplicate screen ids');
for (const s of SEED) {
  const walk = (list, parent) => list.forEach(e => {
    count++;
    if (!TYPES[e.t]) return problems.push(s.id + ': unknown type ' + e.t);
    if (parent !== 'root' && !accepts(parent, e)) problems.push(s.id + ': ' + e.t + ' inside ' + parent);
    if (e.link && e.link !== 'back') { linked.add(e.link); if (!ids.has(e.link)) problems.push(s.id + ' links to ' + e.link); }
    if (e.kids) walk(e.kids, e.t);
  });
  walk(s.els, 'root');
  if (!drawScreen(s)) problems.push(s.id + ' draws nothing');
}
({ screens: SEED.length, count, problems, unlinked: [...ids].filter(i => !linked.has(i)) })`, { structuredClone });
console.log(`${out.screens} screens, ${out.count} components`);
console.log('Nothing opens these:', out.unlinked.join(', '));
if (out.problems.length) { console.error(out.problems.join('\n')); process.exit(1); }
