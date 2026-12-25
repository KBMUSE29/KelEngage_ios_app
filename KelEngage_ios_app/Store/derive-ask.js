/* What goes to the Claude app with a question about a to-do or step: the same details Engage web's Ask gives
 * (actions/ask.js taskContext). Null when the task is gone. */
KEPhone.askTask = function (S, today, id) {
  var NA = globalThis.NA, t = NA.byId(S.tasks || [], id); if (!t) return null;
  function clip(s, n) { s = String(s || '').replace(/\s+/g, ' ').trim(); return s.length > n ? s.slice(0, n - 1) + '…' : s; }
  function names(l) { return l.map(function (x) { return '"' + clip(x.title, 90) + '"'; }).join('; '); }
  var p = t.project_id ? NA.byId(S.projects || [], t.project_id) : null, out = [];
  out.push((p ? 'A step in the project "' + p.name + '": ' : 'A to-do: ') + t.title);
  out.push('Status: ' + t.status + (t.minutes ? ' · estimated ' + NA.fmtMinutes(t.minutes).toLowerCase() : '') + (t.due ? ' · due ' + t.due : ''));
  if (t.notes) out.push('Notes: ' + String(t.notes).slice(0, 3000));
  if (t.link) out.push('Link: ' + (typeof t.link === 'string' ? t.link : t.link.url || ''));
  var list = (t.checklist || []).slice(0, 40).map(function (c) { return (c.done ? '[x] ' : '[ ] ') + clip(c.text || c.title, 200); });
  if (list.length) out.push('Checklist:\n' + list.join('\n'));
  var w = t.status === 'waiting' ? NA.activeWaiting(S).filter(function (x) { return x.task_id === t.id; })[0] : null;
  if (w) out.push('Waiting on ' + w.person + ' since ' + w.since);
  if (p) {
    var plan = NA.planOf(S, p.id), i = plan.map(function (x) { return x.id; }).indexOf(t.id);
    var done = plan.filter(function (x) { return x.status === 'done'; }).slice(-3), ahead = plan.slice(i + 1).filter(NA.isOpen).slice(0, 4);
    if (done.length) out.push('Recently done in this project: ' + names(done));
    if (ahead.length) out.push('Coming up after it: ' + names(ahead));
  }
  return out.join('\n');
};
