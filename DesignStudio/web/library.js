'use strict';
// What can be on a screen: how each component is drawn, what can be changed about it and what it may sit inside.
// Seed ids are "<screen>~<n>", so a component keeps its identity when it moves and changes can be told from the original.

const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const TINTS = ['accent', 'green', 'orange', 'red', 'indigo', 'teal', 'yellow', 'purple', 'pink', 'gray', 'primary', 'secondary'];
const tint = c => TINTS.includes(c) ? `var(--${c})` : 'var(--accent)';
const ic = (name, extra = '') => name ? `<i class="ic" style="--i:url('sym/${encodeURIComponent(name)}.png');${extra}"></i>` : '';
/** Text that can be typed into on the canvas. */
const tx = (e, p, cls = '', tag = 'span') => e[p] ? `<${tag} class="${cls}" data-p="${p}">${esc(e[p]).replace(/\n/g, '<br>')}</${tag}>` : '';
const pct = v => Math.max(0, Math.min(100, Number(v) || 0));

const F = {
  text: ['text', 'Text'], title: ['title', 'Title'], detail: ['detail', 'Second line', 'area'], value: ['value', 'Value'], icon: ['icon', 'Icon', 'icon'],
  tint: ['tint', 'Color', 'tint'], h: ['h', 'Height', 'num'], pct: ['pct', 'Filled %', 'num'], on: ['on', 'On', 'bool'],
};
const TEXT_STYLES = ['largeTitle', 'title', 'title2', 'title3', 'headline', 'body', 'callout', 'subheadline', 'footnote', 'caption', 'caption2', 'digits', 'forge'];

function ring(e, size) {
  const r = 42, c = 2 * Math.PI * r;
  return `<svg class="ring" viewBox="0 0 100 100" style="width:${size}px;height:${size}px"><circle cx="50" cy="50" r="${r}" class="rt" style="--rt:color-mix(in srgb,${tint(e.tint || 'green')} 40%,transparent)"/><circle cx="50" cy="50" r="${r}" style="stroke:${tint(e.tint || 'green')}" stroke-dasharray="${c * pct(e.pct) / 100} ${c}" transform="rotate(-90 50 50)"/></svg>`;
}
const bar = (p, t) => `<div class="pbar"><b style="width:${pct(p)}%;background:${tint(t || 'accent')}"></b></div>`;

/** A made-up series, always the same for the same component. */
function series(e, n) {
  let s = [...(e.title || 'x')].reduce((a, c) => (a * 31 + c.charCodeAt(0)) % 9973, 7);
  return Array.from({ length: n }, (_, i) => { s = (s * 137 + 71) % 9973; return e.kind === 'line' ? 62 - i * (26 / n) + (s % 13) : 30 + s % 62; });
}
function chart(e) {
  const n = e.kind === 'line' ? 24 : 30, v = series(e, n), h = e.h || 160, col = tint(e.tint || 'accent');
  const marks = e.kind === 'line'
    ? `<polyline fill="none" stroke="${col}" stroke-width="2.5" vector-effect="non-scaling-stroke" points="${v.map((y, i) => `${i * 100 / (n - 1)},${100 - y}`).join(' ')}"/>`
    : v.map((y, i) => i % 9 === 4 ? '' : `<rect x="${i * 100 / n + .5}" width="${100 / n - 1}" y="${100 - y}" height="${y}" rx=".7" ry="1" fill="${e.goal && y > 78 ? 'var(--orange)' : col}"/>`).join('');
  const goal = e.goal ? `<line x1="0" x2="100" y1="${e.kind === 'line' ? 78 : 22}" y2="${e.kind === 'line' ? 78 : 22}" stroke="${e.kind === 'line' ? 'var(--green)' : 'var(--accent)'}" stroke-dasharray="4 4" vector-effect="non-scaling-stroke"/>` : '';
  const lines = [0, 50, 100].map(y => `<line x1="0" x2="100" y1="${y}" y2="${y}" class="grid" vector-effect="non-scaling-stroke"/>`).join('') + [0, 1, 2, 3, 4].map(i => `<line x1="${i * 23.3}" x2="${i * 23.3}" y1="0" y2="100" class="grid" stroke-dasharray="2 2" vector-effect="non-scaling-stroke"/>`).join('');
  const hi = e.hi ?? (e.kind === 'line' ? '10' : '3,000'), lo = e.lo ?? '0';
  return `${tx(e, 'title', `f-subheadline${e.kind === 'line' ? ' sec' : ''}`, 'div')}<div class="chart" style="height:${h}px"><svg viewBox="0 0 100 100" preserveAspectRatio="none">${lines}${marks}${goal}</svg>${e.goal ? `<span class="goal f-caption2" style="top:calc((100% - 22px) * ${e.kind === 'line' ? .78 : .22} - 16px)" data-p="goal">${esc(e.goal)}</span>` : ''}<span class="ax" data-p="hi" style="top:-7px">${esc(hi)}</span><span class="ax" data-p="lo" style="bottom:14px">${esc(lo)}</span>${['Nov 29', 'Dec 6', 'Dec 13', 'Dec 20'].map((d, i) => `<span class="dx" style="left:calc((100% - 34px) * ${i * .233} + 4px)">${d}</span>`).join('')}</div>${tx(e, 'note', 'f-caption sec', 'div')}`;
}
function mapArt(e) {
  const route = e.route === false ? '' : `<path d="M90 230C60 180 90 120 150 110S250 60 300 90 380 170 330 220 220 200 190 240 120 280 90 230Z" fill="none" stroke="#fff" stroke-width="9"/><path d="M90 230C60 180 90 120 150 110S250 60 300 90 380 170 330 220 220 200 190 240 120 280 90 230Z" fill="none" stroke="${tint(e.tint || 'accent')}" stroke-width="5" ${e.dotted ? 'stroke-dasharray="2 9" stroke-linecap="round"' : ''}/><circle cx="90" cy="230" r="8" fill="var(--green)" stroke="#fff" stroke-width="3"/>`;
  return `<svg class="mapart" viewBox="0 0 400 300" preserveAspectRatio="xMidYMid slice"><rect width="400" height="300" class="land"/><path class="park" d="M230 0h110l30 90-90 40-60-50zM0 190l70-20 50 60-40 70H0z"/><path class="water" d="M0 40c60 20 90-10 130 20s20 60-30 60S30 90 0 100z"/><g class="roads"><path d="M0 150h400M60 0l30 300M200 0v300M320 0l-20 300M0 260l400-40M0 60l400 30"/></g>${route}</svg>`;
}

/** kids: which children it takes ("small" = anything button-like). axis: how children run. */
const TYPES = {
  // ---- Structure
  navbar: { name: 'Navigation bar', icon: 'menubar.rectangle', cat: 'Structure', kids: 'small', axis: 'x', fields: [F.title, ['large', 'Large title', 'bool']], make: { title: 'Title', large: true, kids: [] },
    html(e, k) {
      const side = s => k.filter(x => (x.el.side || 'right') === s).map(x => x.html).join('');
      return `<div class="bar"><div class="L">${side('left')}</div><div class="M">${side('mid') || (e.large ? '' : tx(e, 'title', 'f-headline'))}</div><div class="R">${side('right')}</div></div>${e.large ? tx(e, 'title', 'f-largeTitle', 'div') : ''}`;
    }, cls: e => e.large ? '' : 'inline' },
  section: { name: 'List section', icon: 'list.bullet.rectangle', cat: 'Structure', kids: 'rows', axis: 'y', fields: [['header', 'Header'], ['headerRight', 'Header, right side'], ['headerNote', 'Small line in the header'], ['headerTint', 'Header color', 'tint'], ['footer', 'Footer', 'area'], ['footerTint', 'Footer color', 'tint']], make: { header: 'Section', kids: [{ t: 'row', title: 'Row' }] },
    html(e, k) {
      const act = k.filter(x => x.el.t === 'hdrbtn').map(x => x.html).join(''), rows = k.filter(x => x.el.t !== 'hdrbtn').map(x => x.html).join('');
      const head = e.header || e.headerRight || act ? `<div class="hd${e.headerNote ? ' two' : ''}"${e.headerTint ? ` style="color:${tint(e.headerTint)}"` : ''}><div>${tx(e, 'header')}${tx(e, 'headerNote', 'note', 'div')}</div><span class="gap"></span>${tx(e, 'headerRight')}${act}</div>` : '';
      return `${head}<div class="group" data-kids>${rows}</div>${e.footer ? `<div class="ft" data-p="footer"${e.footerTint ? ` style="color:${tint(e.footerTint)};font-weight:600;font-size:12px"` : ''}>${esc(e.footer).replace(/\n/g, '<br>')}</div>` : ''}`;
    } },
  tiles: { name: 'Row of tiles', icon: 'circle.grid.2x1', cat: 'Structure', kids: 'small', axis: 'x', fields: [], make: { kids: [{ t: 'tile', text: 'One', icon: 'star' }, { t: 'tile', text: 'Two', icon: 'heart' }] }, html: (e, k) => k.map(x => x.html).join('') },
  hstack: { name: 'Side by side', icon: 'rectangle.split.2x1', cat: 'Structure', kids: 'any', axis: 'x', fields: [], make: { kids: [{ t: 'button', text: 'Cancel', style: 'bordered', full: true }, { t: 'button', text: 'Save', style: 'prominent', full: true }] }, html: (e, k) => k.map(x => x.html).join('') },
  grid: { name: 'Grid', icon: 'square.grid.3x3', cat: 'Structure', kids: 'small', axis: 'x', fields: [['cols', 'Columns', 'num'], ['plan', 'Look like a floor plan', 'bool']], make: { cols: 3, kids: ['1', '2', '3', '4', '5', '6'].map(text => ({ t: 'button', text, style: 'bordered' })) }, html: (e, k) => k.map(x => x.html).join(''), cls: e => e.plan ? 'plan' : '', css: e => `grid-template-columns:repeat(${e.cols || 3},1fr)` },
  chips: { name: 'Chips', icon: 'capsule', cat: 'Structure', kids: 'small', axis: 'x', fields: [], make: { kids: [{ t: 'chip', text: 'Quick', on: true }, { t: 'chip', text: 'Family' }] }, html: (e, k) => k.map(x => x.html).join('') },
  segmented: { name: 'Segmented control', icon: 'rectangle.split.3x1', cat: 'Structure', kids: 'small', axis: 'x', fields: [], make: { kids: [{ t: 'seg', text: 'One', on: true }, { t: 'seg', text: 'Two' }] }, html: (e, k) => k.map(x => x.html).join('') },
  tabbar: { name: 'Tab bar', icon: 'dock.rectangle', cat: 'Structure', kids: 'small', axis: 'x', pin: 'bottom', fields: [], make: { kids: [{ t: 'tab', text: 'Today', icon: 'sun.max', on: true }, { t: 'tab', text: 'Mind', icon: 'brain.head.profile' }] }, html: (e, k) => `<div class="cap" data-kids>${k.map(x => x.html).join('')}</div>` },
  bottombar: { name: 'Bottom panel', icon: 'rectangle.bottomthird.inset.filled', cat: 'Structure', kids: 'any', axis: 'y', pin: 'bottom', fields: [], make: { kids: [{ t: 'button', text: 'Continue', style: 'prominent', full: true }] }, html: (e, k) => k.map(x => x.html).join('') },

  // ---- Buttons
  button: { name: 'Button', icon: 'button.horizontal', cat: 'Buttons', tap: true, fields: [F.text, F.icon, ['style', 'Style', ['prominent', 'bordered', 'plain', 'destructive']], F.tint, ['full', 'Full width', 'bool'], ['off', 'Disabled', 'bool']], make: { text: 'Button', style: 'prominent' }, html: e => ic(e.icon) + tx(e, 'text'), cls: e => `${e.style || 'plain'}${e.full ? ' full' : ''}${e.off ? ' off' : ''}`, css: e => e.tint ? `--t:${tint(e.tint)}` : '' },
  tile: { name: 'Tile', icon: 'circle.circle', cat: 'Buttons', tap: true, only: 'tiles', fields: [F.text, F.icon, F.tint], make: { text: 'Tile', icon: 'star' }, html: e => `<span class="disc" style="--t:${tint(e.tint)}">${ic(e.icon || 'star')}</span>${tx(e, 'text', 'f-caption')}` },
  barbtn: { name: 'Bar button', icon: 'ellipsis.circle', cat: 'Buttons', tap: true, only: 'navbar', fields: [F.text, F.icon, ['side', 'Side', ['left', 'mid', 'right']], ['strong', 'Main action', 'bool'], ['off', 'Disabled', 'bool']], make: { icon: 'plus', side: 'right' }, html: e => e.icon ? ic(e.icon) : tx(e, 'text'), cls: e => `${e.icon ? 'round' : ''}${e.strong ? ' strong' : ''}${e.off ? ' off' : ''}` },
  seg: { name: 'Segment', icon: 'rectangle', tap: true, fields: [F.text, ['on', 'Selected', 'bool']], make: { text: 'Segment' }, html: e => tx(e, 'text'), cls: e => e.on ? 'on' : '' },
  tab: { name: 'Tab', icon: 'dock.rectangle', tap: true, fields: [F.text, F.icon, ['on', 'Selected', 'bool']], make: { text: 'Tab', icon: 'star' }, html: e => ic(e.icon) + tx(e, 'text'), cls: e => e.on ? 'on' : '' },
  chip: { name: 'Chip', icon: 'capsule', tap: true, fields: [F.text, ['on', 'Selected', 'bool']], make: { text: 'Chip' }, html: e => tx(e, 'text'), cls: e => e.on ? 'on' : '' },
  hdrbtn: { name: 'Header button', icon: 'text.badge.plus', cat: 'Buttons', tap: true, only: 'section', fields: [F.text], make: { text: 'All' }, html: e => tx(e, 'text') },

  // ---- Rows
  row: { name: 'Row', icon: 'rectangle.grid.1x2', cat: 'Rows', row: true, fields: [F.title, F.detail, F.value, ['caption', 'Line above'], F.icon, F.tint, ['value2', 'Under the value'], ['ds', 'Second line size', TEXT_STYLES], ['dt', 'Second line color', 'tint'], ['vs', 'Value size', TEXT_STYLES], ['tag', 'Small words beside the title'], ['flag', 'Small line below'], ['flagTint', 'Small line color', 'tint'], ['boxed', 'Icon in a box', 'bool'], ['look', 'Look', ['plain', 'strong', 'button', 'main button', 'destructive', 'secondary', 'done']], ['lead', 'Starts with', ['nothing', 'circle', 'check', 'number', 'dot']], ['num', 'Number'], ['chevron', 'Opens a screen (›)', 'bool'], ['trail', 'Icon at the end', 'icon'], ['badge', 'Pill'], ['badgeTint', 'Pill color', 'tint'], ['bst', 'Pill size', ['small', 'button', 'gray button']], ['pct', 'Progress %', 'num'], ['valueTint', 'Value color', 'tint']], make: { title: 'Row' },
    tapIf: e => e.chevron || e.look === 'button' || e.look === 'main button' || e.look === 'destructive' || e.lead === 'circle',
    html(e) {
      const lead = e.lead === 'circle' ? ic('circle', '--t:var(--secondary)') : e.lead === 'check' ? ic('checkmark.circle.fill', '--t:var(--green)') : e.lead === 'number' ? `<span class="num" data-p="num">${esc(e.num || '1')}</span>` : e.lead === 'dot' ? '<span class="num">•</span>' : '';
      const it = `--t:${tint(e.tint || (e.look === 'destructive' ? 'red' : 'accent'))}`, icon = !e.icon ? '' : e.boxed ? `<span class="bxd" style="${it}">${ic(e.icon)}</span>` : ic(e.icon, it);
      return `${lead}${icon}<div class="mid">${tx(e, 'caption', 'f-caption2 sec', 'div')}${e.tag ? `<div class="tg">${tx(e, 'title', 'tt')}${tx(e, 'tag', 'f-caption2')}</div>` : tx(e, 'title', 'tt', 'div')}${e.detail ? `<div class="f-${e.ds || 'caption'}" data-p="detail" style="color:${tint(e.dt || 'secondary')}">${esc(e.detail).replace(/\n/g, '<br>')}</div>` : ''}${e.pct != null && e.pct !== '' ? bar(e.pct, e.tint) : ''}${e.flag ? `<div class="f-caption2" data-p="flag" style="font-weight:${e.flagTint ? 400 : 600};color:${tint(e.flagTint || 'orange')}">${esc(e.flag)}</div>` : ''}</div>${e.badge ? `<span class="pill ${(e.bst || '').replace(' ', '-')}" data-p="badge" style="--t:${tint(e.badgeTint || 'accent')}">${esc(e.badge)}</span>` : ''}${e.value ? `<span class="val ${e.vs ? `f-${e.vs}` : ''}"><span data-p="value" style="${e.valueTint ? `color:${tint(e.valueTint)}` : ''}">${esc(e.value).replace(/\n/g, '<br>')}</span>${tx(e, 'value2', 'f-caption sec', 'div')}</span>` : ''}${e.trail ? ic(e.trail, `--t:var(--accent)`) : ''}${e.chevron ? ic('chevron.right', '--t:var(--tertiary);font-size:.8em') : ''}`;
    }, cls: e => `l-${(e.look || 'plain').replace(' ', '-')}${e.icon ? (e.boxed ? ' i-box' : ' i-icon') : ''}${e.lead === 'circle' || e.lead === 'check' ? ' i-lead' : e.lead === 'number' ? ' i-num' : e.lead === 'dot' ? ' i-dot' : ''}` },
  toggle: { name: 'Switch', icon: 'switch.2', cat: 'Rows', row: true, fields: [F.title, F.detail, F.on], make: { title: 'Switch', on: true }, html: e => `<div class="mid">${tx(e, 'title', 'tt', 'div')}${tx(e, 'detail', 'f-caption sec', 'div')}</div><span class="sw${e.on ? ' on' : ''}"></span>` },
  field: { name: 'Text field', icon: 'character.cursor.ibeam', cat: 'Rows', row: true, fields: [['title', 'Label'], F.text, ['ph', 'Placeholder'], ['lines', 'Lines', 'num'], ['unit', 'Unit']], make: { ph: 'Type here' }, html: e => `${tx(e, 'title', 'tt')}<div class="mid${e.title ? ' r' : ''}">${e.text ? tx(e, 'text') : tx(e, 'ph', 'ter')}</div>${tx(e, 'unit', 'sec')}`, css: e => e.lines > 1 ? `min-height:${e.lines * 22 + 24}px;align-items:flex-start` : '' },
  stepper: { name: 'Stepper', icon: 'plusminus', cat: 'Rows', row: true, fields: [F.title, F.detail, F.value], make: { title: 'Amount', value: '1' }, html: e => `<div class="mid">${tx(e, 'title', `tt${e.detail ? ' b6' : ''}`, 'div')}${tx(e, 'detail', 'f-caption sec', 'div')}</div>${tx(e, 'value', 'val')}<span class="stp">${ic('minus')}<u></u>${ic('plus')}</span>` },
  picker: { name: 'Menu picker', icon: 'chevron.up.chevron.down', cat: 'Rows', row: true, fields: [F.title, F.value], make: { title: 'Choose', value: 'First' }, html: e => `<div class="mid">${tx(e, 'title', 'tt', 'div')}</div><span class="val" >${esc(e.value)}</span>${ic('chevron.up.chevron.down', '--t:var(--secondary);font-size:.8em')}` },
  date: { name: 'Date or time', icon: 'calendar', cat: 'Rows', row: true, fields: [F.title, F.value], make: { title: 'Day', value: 'Dec 28, 2026' }, html: e => `<div class="mid">${tx(e, 'title', 'tt', 'div')}</div><span class="datev" data-p="value">${esc(e.value)}</span>` },
  daynav: { name: 'Day switcher', icon: 'arrow.left.and.right', cat: 'Rows', row: true, tap: true, fields: [F.title], make: { title: 'Today' }, html: e => `${ic('chevron.left', '--t:var(--accent)')}<div class="mid c f-headline">${tx(e, 'title')}</div>${ic('chevron.right', '--t:var(--tertiary)')}`, cls: () => 'i-mid' },

  // ---- Content
  text: { name: 'Text', icon: 'textformat', cat: 'Content', fields: [['text', 'Text', 'area'], ['style', 'Size', TEXT_STYLES], F.tint, ['align', 'Align', ['left', 'center', 'right']], ['bold', 'Bold', 'bool'], ['italic', 'Italic', 'bool']], make: { text: 'Text', style: 'body' }, html: e => tx(e, 'text'), cls: e => `f-${e.style || 'body'}`, css: e => `${e.tint ? `color:${tint(e.tint)};` : ''}${e.align ? `text-align:${e.align};` : ''}${e.bold ? 'font-weight:700;' : ''}${e.italic ? 'font-style:italic;' : ''}` },
  label: { name: 'Icon and text', icon: 'tag', cat: 'Content', fields: [F.text, F.icon, ['style', 'Size', TEXT_STYLES], F.tint], make: { text: 'Label', icon: 'star' }, html: e => ic(e.icon) + tx(e, 'text'), cls: e => `f-${e.style || 'body'}`, css: e => e.tint ? `color:${tint(e.tint)}` : '' },
  symbol: { name: 'Icon', icon: 'star', cat: 'Content', fields: [F.icon, ['size', 'Size', 'num'], F.tint], make: { icon: 'star.fill', size: 48 }, html: e => ic(e.icon || 'star', `font-size:${e.size || 48}px;--t:${tint(e.tint || 'primary')}`) },
  stat: { name: 'Big number', icon: 'number', cat: 'Content', fields: [F.value, ['unit', 'Beside it'], ['right', 'Right side'], ['soft', 'Right side in gray', 'bool'], F.pct, F.tint, ['note', 'Note']], make: { value: '1,240', unit: 'of 2,000', right: '760 left', pct: 62, tint: 'green' }, html: e => `<div class="top">${tx(e, 'value', 'big')}${tx(e, 'unit', 'sec')}<span class="gap"></span>${tx(e, 'right', e.soft ? 'sec' : 'f-headline')}</div>${e.pct != null && e.pct !== '' ? bar(e.pct, e.tint || 'green') : ''}${tx(e, 'note', 'f-footnote sec', 'div')}` },
  progress: { name: 'Progress bar', icon: 'chart.bar.xaxis', cat: 'Content', fields: [F.title, F.value, F.pct, F.tint, F.detail], make: { title: 'Protein', value: '60 / 120 g', pct: 50, tint: 'green' }, html: e => `<div class="top">${tx(e, 'title')}<span class="gap"></span>${tx(e, 'value', 'sec')}</div>${bar(e.pct, e.tint)}${tx(e, 'detail', `f-caption ${e.tint === 'orange' ? 'over' : 'sec'}`, 'div')}` },
  gauge: { name: 'Ring', icon: 'circle.dotted', cat: 'Content', fields: [F.pct, ['text', 'Inside'], F.title, ['line', 'Line with an icon'], F.icon, ['lineTint', 'Line color', 'tint'], F.detail, F.tint, ['size', 'Size', 'num']], make: { pct: 60, text: '2/3', title: 'To go', tint: 'accent' }, html: e => `<div class="rg" style="font-size:${(e.size || 56) * .29}px">${ring(e, e.size || 56)}${tx(e, 'text', 'in')}</div>${e.title || e.detail ? `<div class="mid">${tx(e, 'title', 'f-headline', 'div')}${e.line ? `<div class="gl" style="color:${tint(e.lineTint || 'orange')}">${ic(e.icon || 'flame.fill')}${tx(e, 'line')}</div>` : ''}${tx(e, 'detail', 'f-caption sec', 'div')}</div>` : ''}` },
  chart: { name: 'Chart', icon: 'chart.bar', cat: 'Content', fields: [F.title, ['kind', 'Kind', ['bar', 'line']], F.tint, ['goal', 'Goal line'], ['hi', 'Top of the scale'], ['lo', 'Bottom of the scale'], F.h, ['note', 'Note']], make: { title: 'Calories', kind: 'bar', h: 160 }, html: chart },
  map: { name: 'Map', icon: 'map', cat: 'Content', fields: [F.h, ['route', 'Show route', 'bool'], ['dotted', 'Dotted', 'bool'], F.tint], make: { h: 220, route: true }, html: mapArt, css: e => `height:${e.h || 220}px` },
  image: { name: 'Picture', icon: 'photo', cat: 'Content', fields: [F.h, ['cap', 'Caption']], make: { h: 160 }, html: e => `${e.img && IMAGES[e.img] ? `<img src="${IMAGES[e.img]}">` : `<div class="noimg">${ic('photo')}</div>`}`, css: e => `height:${e.h || 160}px` },
  empty: { name: 'Empty message', icon: 'tray', cat: 'Content', kids: 'small', axis: 'y', fields: [F.icon, F.title, ['text', 'Text', 'area'], F.tint], make: { icon: 'tray', title: 'Nothing Here', text: 'Say what to do next.', kids: [] }, html: (e, k) => `${ic(e.icon, `font-size:48px;--t:${tint(e.tint || 'secondary')}`)}${tx(e, 'title', 'f-title2 b', 'div')}${tx(e, 'text', 'f-subheadline sec', 'div')}${k.map(x => x.html).join('')}` },
  wheel: { name: 'Wheel', icon: 'dial.medium', cat: 'Content', fields: [F.title, F.value, ['before', 'Above'], ['after', 'Below']], make: { title: 'Rounds', value: '8', before: '7', after: '9' }, html: e => `${tx(e, 'title', 'f-caption2 sec', 'div')}<div class="wh"><span class="ter">${esc(e.before)}</span>${tx(e, 'value', 'now')}<span class="ter">${esc(e.after)}</span></div>` },
  spacer: { name: 'Space', icon: 'arrow.up.and.down', cat: 'Content', fields: [F.h], make: { h: 24 }, html: () => '', css: e => `height:${e.h || 24}px` },
  divider: { name: 'Line', icon: 'minus', cat: 'Content', fields: [], make: {}, html: () => '<hr>' },
  box: { name: 'Placeholder box', icon: 'square.dashed', cat: 'Content', fields: [F.text, F.h, F.tint], make: { text: 'Something goes here', h: 100, tint: 'gray' }, html: e => tx(e, 'text'), css: e => `height:${e.h || 100}px;--t:${tint(e.tint || 'gray')}` },

  // ---- Pop-ups
  alert: { name: 'Alert', icon: 'exclamationmark.bubble', cat: 'Pop-ups', kids: 'small', axis: 'x', fields: [F.title, ['text', 'Message', 'area'], ['field', 'Text field']], make: { title: 'Are You Sure?', text: 'Say what happens.', kids: [{ t: 'button', text: 'Cancel', style: 'plain', link: 'back' }, { t: 'button', text: 'OK', style: 'plain' }] }, html: (e, k) => `${tx(e, 'title', 'f-headline', 'div')}${tx(e, 'text', 'f-subheadline sec', 'div')}${e.field ? `<div class="af" data-p="field">${esc(e.field)}</div>` : ''}<div class="btns" data-kids>${k.map(x => x.html).join('')}</div>` },
  actions: { name: 'Choices', icon: 'list.bullet.below.rectangle', cat: 'Pop-ups', kids: 'small', axis: 'y', fields: [F.title, ['text', 'Message', 'area']], make: { title: 'Delete this?', kids: [{ t: 'button', text: 'Delete', style: 'destructive' }, { t: 'button', text: 'Cancel', style: 'plain', link: 'back' }] }, html: (e, k) => `${tx(e, 'title', 'f-headline', 'div')}${tx(e, 'text', 'f-footnote sec', 'div')}<div class="btns" data-kids>${k.map(x => x.html).join('')}</div>` },
  menu: { name: 'Menu', icon: 'filemenu.and.selection', cat: 'Pop-ups', kids: 'small', axis: 'y', fields: [], make: { kids: [{ t: 'button', text: 'Edit', icon: 'pencil', style: 'plain' }, { t: 'button', text: 'Delete', icon: 'trash', style: 'destructive' }] }, html: (e, k) => k.map(x => x.html).join('') },

  // ---- Watch face
  cCirc: { name: 'Circular', icon: 'circle', cat: 'Complications', face: true, tap: true, w: 46, h: 46, fields: [['text', 'Number'], ['title', 'Small label'], F.icon, ['pct', 'Ring filled %', 'num'], F.tint], make: { text: '840', title: 'cal', pct: 58, tint: 'accent' }, html: e => `${e.pct != null && e.pct !== '' ? ring({ ...e, tint: e.tint || 'accent' }, 46).replace(/width:46px;height:46px/, 'width:100%;height:100%') : '<div class="disk"></div>'}<div class="in">${e.icon ? ic(e.icon, `font-size:18px;--t:${tint(e.tint || 'primary')}`) : ''}${tx(e, 'text', 'n')}${tx(e, 'title', 'l')}</div>` },
  cCorner: { name: 'Corner', icon: 'arrow.up.left.circle', cat: 'Complications', face: true, tap: true, w: 58, h: 58, fields: [F.text, F.title, F.icon, ['pct', 'Curve filled %', 'num'], F.tint, ['corner', 'Corner', ['tl', 'tr', 'bl', 'br']]], make: { text: '840', pct: 58, corner: 'tl' },
    html(e) {
      const flip = { tl: '', tr: 'scale(-1 1) translate(-100 0)', bl: 'scale(1 -1) translate(0 -100)', br: 'scale(-1 -1) translate(-100 -100)' }[e.corner || 'tl'];
      const len = 116, arc = 'M22 98A76 76 0 0 1 98 22', has = e.pct != null && e.pct !== '';
      return `<svg viewBox="0 0 100 100">${has ? `<g transform="${flip}" fill="none" stroke-width="9" stroke-linecap="round"><path d="${arc}" stroke="#444"/><path d="${arc}" stroke="${tint(e.tint || 'accent')}" stroke-dasharray="${len * pct(e.pct) / 100} 400"/></g>` : ''}</svg><div class="in c-${e.corner || 'tl'}">${e.icon ? ic(e.icon, 'font-size:16px') : ''}${tx(e, 'text', 'n')}${has ? '' : tx(e, 'title', 'l')}</div>`;
    } },
  cRect: { name: 'Rectangular', icon: 'rectangle', cat: 'Complications', face: true, tap: true, w: 168, h: 62, fields: [['caption', 'Top line'], ['title', 'Main text', 'area'], ['detail', 'Bottom line'], F.tint], make: { caption: 'Edging', title: 'Measure the total length', detail: '840 cal left' }, html: e => `${tx(e, 'caption', 'f-caption2 capt', 'div')}${tx(e, 'title', 'f-headline', 'div')}${tx(e, 'detail', 'f-caption2', 'div')}`, css: e => `--t:${tint(e.tint || 'accent')}` },
  slot: { name: 'Empty slot', icon: 'plus.circle.dashed', cat: 'Complications', face: true, w: 48, h: 48, fields: [['takes', 'Size', ['circ', 'corner', 'rect', 'inline']], ['corner', 'Corner', ['tl', 'tr', 'bl', 'br']]], make: { takes: 'circ' }, cls: e => 'k-' + (e.takes || 'circ'), html: () => '<b>+</b>' },
  cInline: { name: 'Inline', icon: 'text.aligncenter', cat: 'Complications', face: true, tap: true, w: 160, h: 20, fields: [F.text, F.icon], make: { text: '3 to-dos · 840 cal left' }, html: e => (e.icon ? ic(e.icon) : '') + tx(e, 'text') },
  faceTime: { name: 'Time', icon: 'clock', cat: 'Complications', face: true, w: 110, h: 50, fields: [F.text, ['size', 'Size', 'num'], F.tint], make: { text: '10:09', size: 46 }, html: e => tx(e, 'text'), css: e => `font-size:${e.size || 46}px;${e.tint ? `color:${tint(e.tint)}` : ''}` },
  dial: { name: 'Clock hands', icon: 'clock.fill', cat: 'Complications', face: true, w: 170, h: 170, fields: [], make: {}, html: () => `<svg viewBox="0 0 200 200">${Array.from({ length: 60 }, (_, i) => `<line x1="100" y1="4" x2="100" y2="${i % 5 ? 9 : 15}" stroke="${i % 5 ? '#666' : '#eee'}" stroke-width="${i % 5 ? 1 : 2.5}" transform="rotate(${i * 6} 100 100)"/>`).join('')}<g stroke-linecap="round"><line x1="100" y1="100" x2="100" y2="50" stroke="#fff" stroke-width="7" transform="rotate(304 100 100)"/><line x1="100" y1="100" x2="100" y2="22" stroke="#fff" stroke-width="6" transform="rotate(54 100 100)"/><line x1="100" y1="118" x2="100" y2="14" stroke="var(--orange)" stroke-width="2" transform="rotate(180 100 100)"/></g><circle cx="100" cy="100" r="5" fill="var(--orange)"/></svg>` },
};
const IMAGES = {};
const SMALL = ['button', 'tile', 'barbtn', 'seg', 'tab', 'chip', 'hdrbtn'];
const NATIVE_SMALL = { tiles: 'tile', navbar: 'barbtn', segmented: 'seg', tabbar: 'tab', chips: 'chip' };

const label = e => String(e.title || e.text || e.header || e.value || e.ph || e.caption || (e.icon ? e.icon : '')).split('\n')[0].slice(0, 60);
const describe = e => { const l = label(e), n = TYPES[e.t]?.name || e.t; return l ? `${n} “${l}”` : n; };
const isTap = e => !!(TYPES[e.t]?.tap || TYPES[e.t]?.tapIf?.(e));

/** May `e` go inside a component of type `parent` ("root" = straight on the screen)? */
function accepts(parent, e) {
  if (parent === 'root') return true;
  const want = TYPES[parent]?.kids, T = TYPES[e.t];
  if (!want || !T || T.face) return false;
  if (['navbar', 'section', 'tabbar', 'bottombar', 'alert', 'actions', 'menu'].includes(e.t)) return parent === 'navbar' && e.t === 'segmented';
  if (want === 'small') return SMALL.includes(e.t) || (e.t === 'row' && isTap(e)) || (parent === 'navbar' && e.t === 'segmented');
  return true;
}
/** `e` as it should be inside `parent`: a button dropped among tiles becomes a tile, and so on. Its words, icon and link stay. */
function fit(e, parent) {
  const words = e.text || e.title || '', turn = (t, more = {}) => {
    const out = { id: e.id, t, text: words, ...more };
    for (const k of ['icon', 'tint', 'link', 'note']) if (e[k]) out[k] = e[k];
    return out;
  };
  if (NATIVE_SMALL[parent]) {
    const t = NATIVE_SMALL[parent];
    if (e.t === t || e.t === 'segmented') return e;
    return turn(t, t === 'barbtn' ? { side: 'right' } : t === 'tile' && !e.icon ? { icon: 'star' } : {});
  }
  if (parent === 'section') {
    if (e.t === 'hdrbtn') return e;
    if (SMALL.includes(e.t)) return { ...turn('row', { look: e.style === 'destructive' ? 'destructive' : 'button' }), title: words || 'Button', text: undefined };
    return e;
  }
  if (['tile', 'barbtn', 'seg', 'tab', 'chip', 'hdrbtn'].includes(e.t) || (TYPES[parent]?.kids === 'small' && e.t === 'row')) {
    return turn('button', { style: e.look === 'destructive' ? 'destructive' : ['alert', 'actions', 'menu'].includes(parent) ? 'plain' : 'bordered', text: words || (e.icon ? '' : 'Button') });
  }
  return e;
}

function drawEl(e) {
  const T = TYPES[e.t];
  if (!T) return '';
  const kids = (e.kids || []).map(el => ({ el, html: drawEl(el) }));
  let css = T.css ? T.css(e) : '';
  if (e.free) css += `;position:absolute;left:${e.free.x}px;top:${e.free.y}px;${e.free.w ? `width:${e.free.w}px;` : ''}${e.free.h ? `height:${e.free.h}px;` : ''}`;
  return `<div class="el e-${e.t}${T.row ? ' rowish' : ''} ${T.cls ? T.cls(e) : ''}${e.free ? ' free' : ''}${e.hidden ? ' hid' : ''}" data-id="${esc(e.id)}" style="${css.replace(/"/g, '&quot;')}">${T.html(e, kids)}</div>`;
}

/** The whole screen. Tab bars and bottom panels sit under the scrolling part. */
function drawScreen(s) {
  const flow = [], pinned = [], free = [], head = [];
  for (const e of s.els) (e.free ? free : TYPES[e.t]?.pin ? pinned : e.t === 'navbar' ? head : flow).push(drawEl(e));
  const phone = s.kind === 'phone' || s.kind === 'cover';
  const status = phone ? `<div class="status"><b>9:41</b><u></u><span>${ic('cellularbars')}${ic('wifi')}${ic('battery.75percent')}</span></div>` : s.kind === 'sheet' ? '<div class="grab"></div>' : s.kind === 'watch' ? '<div class="wstatus">10:09</div>' : '';
  return `${s.bg ? faceBack(s.bg) : ''}${status}${head.join('')}<div class="flow">${flow.join('')}</div>${pinned.length ? `<div class="pins">${pinned.join('')}</div>` : ''}${free.join('')}`;
}
const KINDS = { phone: 'Screen', sheet: 'Sheet', cover: 'Full screen', dialog: 'Pop-up', widget: 'Widget', watch: 'Watch screen', face: 'Watch face', comp: 'Complication' };
