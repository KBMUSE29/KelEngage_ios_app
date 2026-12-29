// What zooming and moving the canvas costs, on a copy of a design (README): our code a step, and painting the whole view.
const wait = ms => new Promise(r => setTimeout(r, ms));
for (let i = 0; i < 100 && !window.studioReady; i++) await wait(100);
const st = document.querySelector('#stage'), box = st.getBoundingClientRect(), out = [], mid = a => a.sort((x, y) => x - y)[a.length >> 1];
const wheel = o => st.dispatchEvent(new WheelEvent('wheel', { bubbles: true, cancelable: true, clientX: box.left + box.width / 2, clientY: box.top + box.height / 2, ...o }));
const code = o => { const a = []; for (let i = 0; i < 40; i++) { const t = performance.now(); wheel(o); document.querySelector('#over').getBoundingClientRect(); a.push(performance.now() - t); } return mid(a).toFixed(1); };
const paint = async () => { const a = []; for (let i = 0; i < 5; i++) { wheel({ ctrlKey: true, deltaY: i % 2 ? 1 : -1 }); const t = performance.now(); await webkit.messageHandlers.studio.postMessage({ do: 'picture', path: '/tmp/studio-bench.png', rect: [box.left, box.top, box.width, box.height], width: 200 }); a.push(performance.now() - t); } return mid(a).toFixed(0); };
for (const t of ['iphone', 'watch']) {
  setTab(t); const all = () => fitTo(shown().map(screenRect)); all(); await wait(300);
  const far = await paint(), z = code({ ctrlKey: true, deltaY: -1 }); all(); const m = code({ deltaX: 5 });
  goTo(shown()[1].id); await wait(300); const near = await paint(), z2 = code({ ctrlKey: true, deltaY: -1 });
  document.querySelector('#screens').style.display = 'none'; const none = await paint(); document.querySelector('#screens').style.display = '';
  out.push(`${t}: far out ${z} ms to zoom, ${m} ms to move, ${far} ms to paint; close up ${z2} ms to zoom, ${near} ms to paint (empty canvas ${none} ms)`);
  if (window.benchTry) for (const [name, css] of Object.entries(window.benchTry)) { const s = document.createElement('style'); s.textContent = css; document.head.append(s); all(); await wait(200); out.push(`   ${name}: ${await paint()} ms`); s.remove(); }
}
return out.join('\n');
