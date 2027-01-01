/* Changing tasks, checklists, Next Action, projects, briefing items, targets and streaks from the phone (Kel's picks,
 * 2026-12-30), and what those screens show. Every op comes from Engage web's own rules (NA, KH); a form carries `was`, the
 * values it opened with, and only the fields Kel changed are saved, each refused when it changed elsewhere since
 * (never-happen #2). Nothing is ever deleted: removing archives (#3). Loaded after derive-actions.js and derive-body.js. */
(function () {
  var g = globalThis;
  var CHANGED = 'This changed somewhere else while you were editing. Close it and open it again to see the latest.';
  var MODES = ['sedentary', 'light', 'moderate', 'active', 'very-active'];
  var MODE_LABELS = { sedentary: 'Mostly sitting', light: 'Light', moderate: 'Moderate', active: 'Active', 'very-active': 'Very active' };
  // Forms and lists come back through Swift, which doesn't keep the order of an object's keys.
  function plain(v) {
    if (v === undefined || v === null) return null;
    if (Array.isArray(v)) return v.map(plain);
    if (typeof v !== 'object') return v;
    var o = {}; Object.keys(v).sort().forEach(function (k) { o[k] = plain(v[k]); }); return o;
  }
  function same(a, b) { return JSON.stringify(plain(a)) === JSON.stringify(plain(b)); }
  function clean(v) { return String(v == null ? '' : v).replace(/\s+/g, ' ').trim(); }
  function isDay(d) { return /^\d{4}-\d{2}-\d{2}$/.test(d || ''); }
  function live(S) { return (S.entries || []).filter(function (e) { return e && !e.deleted; }); }

  /** Several rules in one save, each seeing the one before it, with one op per document. */
  function chain(S, NA) {
    var ops = [], state = S;
    return {
      state: function () { return state; },
      add: function (more) {
        if (!more.length) return;
        state = NA.applyOps(state, more);
        more.forEach(function (o) {
          var mine = ops.filter(function (x) { return x.path === o.path; })[0];
          if (mine) Object.assign(mine.data, o.data); else ops.push({ op: o.op, path: o.path, data: Object.assign({}, o.data) });
        });
      },
      ops: ops
    };
  }
  function one(S, NA, ops) { var c = chain(S, NA); c.add(ops); return c.ops; }
  /* What's left of the day's calories, said after a meal is saved (fb pick s3). */
  ['typed_meal', 'estimated_meal', 'scanned_food', 'recent_meal', 'recipe_log'].forEach(function (kind) {
    var made = BODY[kind]; if (!made) return;
    BODY[kind] = function (S, today, a, NA, KH) {
      var r = made(S, today, a, NA, KH); if (!r.ops.length || (a.data && a.data.date) !== today) return r;
      var day = KEPhone.day(NA.applyOps(S, r.ops), today, today), bar = day.progress && day.progress[0]; if (!bar || !(bar.target > 0)) return r;
      var n = Math.round(bar.target - bar.consumed), left = Math.abs(n).toLocaleString('en-US') + (n < 0 ? ' cal over today' : ' cal left today');
      return Object.assign({}, r, { note: r.note + ' · ' + left });
    };
  });
  function openTask(S, NA, id) {
    var t = NA.byId(S.tasks || [], id);
    if (!t || !NA.isLive(t)) throw new Error('That task isn’t in Kel Engage anymore.');
    return t;
  }
  function project(S, NA, id) {
    var p = NA.byId(S.projects || [], id);
    if (!p || p.status === 'archived') throw new Error('That project isn’t in Kel Engage anymore.');
    return p;
  }
  function placeChoices(S) {
    var NA = g.NA, raw = S.meta && S.meta.places && S.meta.places.length ? S.meta.places : NA.DEFAULT_PLACES;
    return NA.placesOf({ places: raw.map(function (x) { return NA.placesOf({ place: x })[0]; }) });
  }
  function timeChoices(S) { return (S.meta && Array.isArray(S.meta.time_choices) && S.meta.time_choices) || [5, 15, 30, 60]; }
  function projectChoices(S, NA, keep) {
    var out = [];
    NA.groupsSorted(S).forEach(function (gr) {
      NA.projectsIn(S, gr.id).forEach(function (p) {
        if (p.id === keep || (p.status !== 'done' && p.status !== 'archived')) out.push({ id: p.id, name: p.name || '', group: gr.name || '' });
      });
    });
    return out;
  }
  function repeatOf(f) { return f.repeat_unit ? { every: Math.max(1, Math.min(99, Math.round(+f.repeat_every || 1))), unit: f.repeat_unit } : null; }
  /* High and Low are saved on the to-do ('' is Normal). A repeating to-do's next copy is made without it, also by the web app
   * and the Companion, so a copy that says nothing has the one it was copied from. */
  KEPhone.priority = function (S, t) {
    if (t.priority !== undefined) return t.priority === 'high' || t.priority === 'low' ? t.priority : '';
    if (!t.repeat_of) return '';
    var last = (S.tasks || []).filter(function (x) { return x && x !== t && x.done_at && x.priority !== undefined && (x.id === t.repeat_of || x.repeat_of === t.repeat_of); })
      .sort(function (a, b) { return a.done_at < b.done_at ? 1 : -1; })[0];
    return last ? KEPhone.priority(S, last) : '';
  };
  /* High first, Low last; each keeps the order it came in. */
  KEPhone.byPriority = function (list, of) {
    return ['high', '', 'low'].reduce(function (out, p) { return out.concat(list.filter(function (x) { return of(x) === p; })); }, []);
  };
  function level(v) { if (v !== 'high' && v !== 'low' && v !== '') throw new Error('Pick High, Normal or Low.'); return v || null; }
  function link(v) {
    var s = String(v || '').trim(); if (!s) return null;
    if (!/^https:\/\/[^\s/]+\.[^\s]+$/i.test(s)) throw new Error('A link starts with https:// and has no spaces.');
    return s.slice(0, 2000);
  }

  // ---------- one task ----------
  function form(t, NA, S) {
    return {
      priority: KEPhone.priority(S, t),
      title: t.title || '', notes: t.notes || '', due: isDay(t.due) ? t.due : '', minutes: typeof t.minutes === 'number' && t.minutes > 0 ? t.minutes : 0,
      places: NA.placesOf(t), link: t.link || '', repeat_unit: (t.repeat && t.repeat.unit) || '', repeat_every: (t.repeat && t.repeat.every) || 1, project_id: t.project_id || ''
    };
  }
  /* The editor's form for a task, or an empty one ('' = a new to-do, 'project:<id>' = a new step). */
  KEPhone.taskForm = function (S, today, arg) {
    var NA = g.NA, isNew = !arg || String(arg).indexOf('project:') === 0, t = isNew ? null : NA.byId(S.tasks || [], arg);
    if (!isNew && (!t || !NA.isLive(t))) return null;
    var f = form(t || { project_id: isNew && arg ? String(arg).slice(8) : null }, NA, S);
    return { form: f, projects: projectChoices(S, NA, f.project_id), places: placeChoices(S).concat(f.places.filter(function (p) { return placeChoices(S).indexOf(p) < 0; })),
      times: timeChoices(S), quick_dues: NA.quickDues(today), next_full: NA.nextFive(S).length >= NA.NEXT_MAX };
  };
  BODY.task_edit = function (S, today, a, NA) {
    var t = openTask(S, NA, a.id), now = form(t, NA, S), f = a.data.form, was = a.data.was, c = chain(S, NA), patch = {};
    if (t.status === 'done') throw new Error('It’s done. Put it back on your list first.');
    function changed(k) {
      if (same(f[k], was[k])) return false;
      if (!same(now[k], was[k]) && !same(now[k], f[k])) throw new Error(CHANGED);
      return !same(now[k], f[k]);
    }
    if (changed('title')) { patch.title = clean(f.title); if (!patch.title) throw new Error('A task needs a title.'); }
    if (changed('minutes')) patch.minutes = f.minutes > 0 ? Math.round(f.minutes) : null;
    if (changed('places')) { patch.places = NA.cleanPlaces({ places: f.places }); patch.place = null; }
    if (changed('priority')) patch.priority = level(f.priority);
    if (changed('link')) patch.link = link(f.link);
    if (changed('notes')) c.add(NA.setTaskNotes(S, a.id, f.notes, a.now));
    var moves = changed('project_id'), into = moves ? f.project_id : now.project_id;
    if (!into) {
      if (changed('due')) { if (f.due && !isDay(f.due)) throw new Error('Pick a day.'); patch.due = f.due || null; }
      var ru = changed('repeat_unit'), re = changed('repeat_every');
      if (ru || (re && f.repeat_unit)) { patch.repeat = repeatOf(f); if (!patch.repeat) patch.hidden_until = null; }
    }
    if (Object.keys(patch).length) { patch.updated = a.now; c.add([NA.upd('tasks', a.id, patch)]); }
    if (moves) { if (f.project_id) project(S, NA, f.project_id); c.add(NA.moveToProject(c.state(), a.id, f.project_id || null, a.now)); }
    return { ops: c.ops, note: 'Saved' };
  };
  /* A to-do or step with all its details; optionally waiting on someone, or in Next Action. */
  BODY.task_add = function (S, today, a, NA) {
    var d = a.data, f = d.form, title = clean(f.title), pid = f.project_id || null, c = chain(S, NA);
    if (!title) throw new Error('Write what the to-do is.');
    if (pid) project(S, NA, pid);
    if (String(f.notes || '').length > NA.NOTES_MAX) throw new Error('Notes can be up to ' + NA.NOTES_MAX + ' characters.');
    if (NA.byId(S.tasks || [], a.new_id)) return { ops: [], note: '' };
    c.add(NA.addTask(S, { title: title, project_id: pid, minutes: f.minutes > 0 ? Math.round(f.minutes) : null, places: f.places || [], first: !!d.first,
      notes: f.notes, due: pid ? null : f.due, link: link(f.link), repeat: pid ? null : repeatOf(f) }, a.now, a.new_id));
    if (!pid && f.priority) c.add([NA.upd('tasks', a.new_id, { priority: level(f.priority) })]);
    if (d.waiting) {
      var person = clean(d.waiting.person); if (!person) throw new Error('Say who you are waiting on.');
      c.add(NA.markWaiting(c.state(), a.new_id, person.slice(0, 80), isDay(d.waiting.follow_up) ? d.waiting.follow_up : null, a.now, d.waiting.id));
    } else if (d.next) c.add(NA.addToNextFive(c.state(), a.new_id, a.now));
    var p = pid ? NA.byId(S.projects, pid) : null;
    return { ops: c.ops, note: d.waiting ? 'Added to Waiting' : (p ? 'Added to ' + (p.name || 'the plan') : d.first ? 'Added to the top' : 'Added') + (d.next ? ' and Next Action' : '') };
  };
  BODY.task_remove = function (S, today, a, NA) {
    var t = NA.byId(S.tasks || [], a.id); if (!t || !NA.isLive(t)) return { ops: [], note: '' };
    return { ops: NA.archiveTask(S, a.id, a.now), note: 'Removed' };
  };
  /* Undo of Remove: back as it was, and its plan's next step worked out again. */
  BODY.task_restore = function (S, today, a, NA) {
    var t = NA.byId(S.tasks || [], a.id); if (!t) throw new Error('That task is gone.');
    if (NA.isLive(t)) return { ops: [], note: '' };
    var waits = (S.waiting || []).some(function (w) { return w && w.task_id === t.id && !w.received_at && !w.archived; }), c = chain(S, NA);
    c.add([NA.upd('tasks', t.id, { status: t.done_at ? 'done' : waits ? 'waiting' : 'queued', archived_at: null, updated: a.now })]);
    if (t.project_id) c.add(NA.normalizePlan(c.state(), t.project_id, a.now));
    return { ops: c.ops, note: 'Back on your list' };
  };
  BODY.task_wait = function (S, today, a, NA) {
    var t = openTask(S, NA, a.id), person = clean(a.data.person);
    if (!person) throw new Error('Say who you are waiting on.');
    if (t.status === 'waiting') throw new Error('You’re already waiting on someone for this.');
    if (t.status === 'done') throw new Error('It’s already done.');
    return { ops: NA.markWaiting(S, a.id, person.slice(0, 80), isDay(a.data.follow_up) ? a.data.follow_up : null, a.now, a.new_id), note: 'Waiting on ' + person.slice(0, 80) };
  };
  /* To the top or bottom of its list, or a list dragged into a new order (only while it's the same list). */
  BODY.task_move = function (S, today, a, NA) {
    openTask(S, NA, a.id);
    return { ops: one(S, NA, a.data.to === 'top' ? NA.moveTaskToTop(S, a.id, a.now) : NA.moveTaskToBottom(S, a.id, a.now)), note: a.data.to === 'top' ? 'Moved to the top' : 'Moved to the bottom' };
  };
  function sameList(ids, was) { if (!same(ids, was)) throw new Error('Your list changed while you moved it. Try again.'); }
  BODY.todos_order = function (S, today, a, NA) {
    // The rules want every open to-do as of now, so hidden repeats keep their places.
    var open = NA.openTodos(S), shown = NA.openTodos(S, today).map(function (t) { return t.id; });
    sameList(shown, a.data.was);
    var q = a.data.ids.slice();
    var ids = open.map(function (t) { return shown.indexOf(t.id) < 0 ? t.id : q.shift(); });
    var c = chain(S, NA), t = a.id ? openTask(S, NA, a.id) : null, moved = t && KEPhone.priority(S, t) !== a.data.priority;
    c.add(NA.reorderTodos(S, ids, a.now));
    if (moved) c.add([NA.upd('tasks', a.id, { priority: level(a.data.priority), updated: a.now })]);
    return { ops: c.ops, note: moved ? 'Moved · ' + said(a.data.priority) : 'Order saved' };
  };
  function said(p) { return (p === 'high' ? 'High' : p === 'low' ? 'Low' : 'Normal') + ' priority'; }
  BODY.task_priority = function (S, today, a, NA) {
    var t = openTask(S, NA, a.id); if (KEPhone.priority(S, t) === a.data.priority) return { ops: [], note: '' };
    return { ops: [NA.upd('tasks', a.id, { priority: level(a.data.priority), updated: a.now })], note: said(a.data.priority) };
  };
  /* Everyone Kel is waiting on, as Actions shows them: in Kel's order once dragged, until then overdue follow-ups first. */
  KEPhone.waitingOrder = function (S, soon, later) {
    var at = {}, all = soon.concat(later); (S.waiting || []).forEach(function (w) { if (w && typeof w.order === 'number') at[w.id] = w.order; });
    var mine = all.filter(function (r) { return at[r.id] !== undefined; }).sort(function (a, b) { return at[a.id] - at[b.id]; }), rest = all.filter(function (r) { return at[r.id] === undefined; });
    return mine.concat(rest.filter(function (r) { return r.overdue; }), rest.filter(function (r) { return !r.overdue; })).map(function (r) { return r.id; });
  };
  BODY.waiting_order = function (S, today, a, NA) {
    sameList(KEPhone.waiting(S, today).order, a.data.was);
    if (!same(a.data.ids.slice().sort(), a.data.was.slice().sort())) throw new Error('Your list changed while you moved it. Try again.');
    var ops = []; a.data.ids.forEach(function (id, k) { if (NA.byId(S.waiting, id).order !== k + 1) ops.push(NA.upd('waiting', id, { order: k + 1, updated: a.now })); });
    return { ops: ops, note: 'Order saved' };
  };
  /* The active projects as one list (Actions), which keeps each group's own order in step. */
  BODY.all_projects_order = function (S, today, a, NA) {
    sameList(NA.projectsFlat(S, 1, today).map(function (x) { return x.project.id; }), a.data.was);
    return { ops: NA.reorderAllProjects(S, a.data.ids, a.now), note: 'Order saved' };
  };
  BODY.plan_order = function (S, today, a, NA) {
    var ids = NA.planOf(S, a.id).filter(function (t) { return t.status !== 'done'; }).map(function (t) { return t.id; });
    sameList(ids, a.data.was);
    return { ops: one(S, NA, NA.reorderPlan(S, a.id, a.data.ids, a.now)), note: 'Order saved' };
  };
  /* Everything past due to today; Undo puts each day back, but only where it is still today. */
  BODY.overdue_today = function (S, today, a, NA) {
    var n = NA.overdueTodos(S, today).length;
    return { ops: NA.moveAllToTodayOps(S, today, a.now), note: n === 1 ? '1 moved to today' : n + ' moved to today' };
  };
  BODY.overdue_undo = function (S, today, a, NA) {
    var ops = [];
    Object.keys(a.data.days || {}).forEach(function (id) {
      var t = NA.byId(S.tasks || [], id);
      if (t && NA.isLive(t) && t.status !== 'done' && t.due === a.data.moved_to) ops = ops.concat(NA.dueOps(S, id, a.data.days[id], a.now));
    });
    return { ops: ops, note: 'Due days put back' };
  };

  // ---------- checklist ----------
  function listed(S, NA, a) {
    var t = openTask(S, NA, a.id), list = NA.checklistOf(t);
    return { t: t, list: list };
  }
  BODY.check_add = function (S, today, a, NA) {
    listed(S, NA, a);
    var n = 0, r = NA.addCheckItems(S, a.id, a.data.text, a.now, function () { n += 1; return a.new_id + (n > 1 ? '-' + n : ''); });
    if (!r.added) throw new Error(r.skipped ? 'A checklist holds up to ' + NA.CHECK_MAX + ' items.' : 'Write the item first.');
    return { ops: r.ops, note: (r.added === 1 ? 'Added' : r.added + ' items added') + (r.skipped ? '; ' + r.skipped + ' didn’t fit' : '') };
  };
  BODY.check_rename = function (S, today, a, NA) {
    var x = listed(S, NA, a), it = NA.byId(x.list, a.data.item);
    if (!it) throw new Error('That item is gone.');
    if (it.text !== a.data.was && it.text !== a.data.text) throw new Error(CHANGED);
    if (!clean(a.data.text)) throw new Error('An item needs some words. To take it off, remove it.');
    return { ops: NA.renameCheckItem(S, a.id, a.data.item, a.data.text, a.now), note: 'Saved' };
  };
  BODY.check_remove = function (S, today, a, NA) { listed(S, NA, a); return { ops: NA.removeCheckItem(S, a.id, a.data.item, a.now), note: 'Item removed' }; };
  BODY.check_order = function (S, today, a, NA) {
    var x = listed(S, NA, a); sameList(x.list.map(function (c) { return c.id; }), a.data.was);
    return { ops: NA.reorderChecklist(S, a.id, a.data.ids, a.now), note: 'Order saved' };
  };
  BODY.check_clear = function (S, today, a, NA) { listed(S, NA, a); return { ops: NA.clearTickedItems(S, a.id, a.now), note: 'Ticked items cleared' }; };
  BODY.check_untick = function (S, today, a, NA) { listed(S, NA, a); return { ops: NA.untickAllItems(S, a.id, a.now), note: 'All unticked' }; };
  /* Undo of the three above: the list as it was, only while it is still what that change left. */
  BODY.check_restore = function (S, today, a, NA) {
    var x = listed(S, NA, a);
    if (!same(x.list, a.data.after)) throw new Error('The checklist changed since, so it was left as it is.');
    return { ops: [NA.upd('tasks', a.id, { checklist: a.data.before, updated: a.now })], note: 'Checklist put back' };
  };
  /* What Undo needs: the checklist now, and after `op`. */
  KEPhone.checkUndo = function (S, today, arg) {
    var NA = g.NA, a = JSON.parse(arg), t = NA.byId(S.tasks || [], a.id); if (!t) return null;
    var ops = a.op === 'remove' ? NA.removeCheckItem(S, a.id, a.item, t.updated) : a.op === 'clear' ? NA.clearTickedItems(S, a.id, t.updated) : NA.untickAllItems(S, a.id, t.updated);
    return ops.length ? { before: NA.checklistOf(t), after: ops[0].data.checklist } : null;
  };

  // ---------- Next Action ----------
  KEPhone.nextPicker = function (S, today) {
    var NA = g.NA, ids = NA.nextFive(S).map(function (x) { return x.task.id; });
    function row(x) { return { id: x.task.id, title: NA.plainText(x.task.title || ''), project: x.project ? x.project.name || '' : null }; }
    return { max: NA.NEXT_MAX, picked: NA.nextFive(S).map(row), choices: NA.nextFiveChoices(S, today).filter(function (x) { return ids.indexOf(x.task.id) < 0; }).map(row) };
  };
  BODY.next_set = function (S, today, a, NA) {
    sameList(NA.nextFive(S).map(function (x) { return x.task.id; }), a.data.was);
    return { ops: NA.setNextFive(S, a.data.ids, a.now), note: 'Next Action saved' };
  };
  BODY.next_one = function (S, today, a, NA) {
    var t = openTask(S, NA, a.id);
    if (!a.data.on) return { ops: NA.isPinned(S, a.id) ? NA.removeFromNextFive(S, a.id, a.now) : [], note: 'Off Next Action' };
    if (!NA.isOpen(t)) throw new Error('Only open tasks can go in Next Action.');
    if (!NA.isPinned(S, a.id) && NA.nextFive(S).length >= NA.NEXT_MAX) throw new Error('Next Action is full (' + NA.NEXT_MAX + '). Take one off first.');
    return { ops: NA.addToNextFive(S, a.id, a.now), note: 'In Next Action' };
  };

  // ---------- projects ----------
  function projectForm(p) { return { name: p.name || '', group_id: p.group_id || '', link: p.repo_design_url || '' }; }
  KEPhone.projectForm = function (S, today, arg) {
    var NA = g.NA, p = arg ? NA.byId(S.projects || [], arg) : null, groups = NA.groupsSorted(S).map(function (x) { return { id: x.id, name: x.name || '' }; });
    if (arg && !p) return null;
    return { form: p ? projectForm(p) : { name: '', group_id: groups.length ? groups[0].id : '', link: '' }, groups: groups, status: p ? p.status || 'active' : 'active' };
  };
  BODY.project_add = function (S, today, a, NA) {
    var f = a.data.form, name = clean(f.name);
    if (!name) throw new Error('Give the project a name.');
    if (!NA.byId(S.groups || [], f.group_id)) throw new Error('Choose a group.');
    if (NA.byId(S.projects || [], a.new_id)) return { ops: [], note: '' };
    return { ops: NA.addProject(S, { name: name, group_id: f.group_id, repo_design_url: link(f.link) }, a.now, a.new_id), note: 'Project added' };
  };
  BODY.project_edit = function (S, today, a, NA) {
    var p = project(S, NA, a.id), now = projectForm(p), f = a.data.form, was = a.data.was, patch = {};
    function changed(k) {
      if (same(f[k], was[k])) return false;
      if (!same(now[k], was[k]) && !same(now[k], f[k])) throw new Error(CHANGED);
      return !same(now[k], f[k]);
    }
    if (changed('name')) { patch.name = clean(f.name); if (!patch.name) throw new Error('Give the project a name.'); }
    if (changed('link')) patch.repo_design_url = link(f.link);
    if (changed('group_id')) {
      if (!NA.byId(S.groups || [], f.group_id)) throw new Error('Choose a group.');
      patch.group_id = f.group_id;
      patch.priority = NA.projectsIn(S, f.group_id).reduce(function (m, x) { return Math.max(m, typeof x.priority === 'number' ? x.priority : 0); }, 0) + 1;
    }
    if (!Object.keys(patch).length) return { ops: [], note: '' };
    patch.updated = a.now;
    return { ops: [NA.upd('projects', a.id, patch)], note: 'Project saved' };
  };
  BODY.project_status = function (S, today, a, NA) {
    var p = project(S, NA, a.id), to = a.data.status, c = chain(S, NA);
    if (['active', 'parked', 'done'].indexOf(to) < 0) throw new Error('That isn’t a project status.');
    if ((p.status || 'active') === to) return { ops: [], note: '' };
    c.add(NA.setProjectStatus(S, a.id, to, a.now));
    if (to === 'active') c.add(NA.normalizePlan(c.state(), a.id, a.now));
    return { ops: c.ops, note: { parked: 'Parked. It’s off Snapshot until you resume it.', active: 'Back on your active list.', done: 'Closed. It stays under Done.' }[to] };
  };
  /* A group's active projects dragged into a new order. */
  BODY.projects_order = function (S, today, a, NA) {
    var ids = NA.projectsIn(S, a.id).filter(function (p) { return ['parked', 'done', 'archived'].indexOf(p.status) < 0; }).map(function (p) { return p.id; });
    sameList(ids, a.data.was);
    return { ops: NA.reorderShownProjects(S, a.id, a.data.ids, a.now), note: 'Order saved' };
  };
  /* A project's design notes, as saved (markdown, shown as text by the phone), and the link to the original. */
  KEPhone.design = function (S, today, arg) {
    var NA = g.NA, p = NA.byId(S.projects || [], arg); if (!p) return null;
    var d = (S.docs || []).filter(function (x) { return x && x.kind === 'design' && x.project_id === p.id; })[0] || NA.byId(S.docs || [], 'design-' + p.id), src = d && d.source_url, url = src || p.repo_design_url;
    return {
      name: p.name || '', link: /^https:\/\//.test(url || '') ? url : null, source: src ? d.source_name || 'the original' : null, version: d ? d.doc_version || 1 : null,
      updated: d && d.updated ? NA.localDate(d.updated) : null, sections: ((d && d.sections) || []).map(function (s, i) { return { id: i, title: String(s.title || ''), text: String(s.text || '') }; })
    };
  };

  // ---------- history ----------
  KEPhone.history = function (S, today) {
    var NA = g.NA, done = (S.log || []).filter(function (l) { return l && l.ts && !l.undone && (l.kind || 'done') === 'done'; });
    var monday = NA.weekOf(today), first = today.slice(0, 8) + '01';
    function item(i, n) { return { id: String(i.id || i.task_id || '') + '#' + n, text: NA.plainText(String(i.text || '')), ts: i.ts || '', change: i.kind === 'change' }; }
    function event(e, n) { return { id: String(n), title: String(e.title || ''), time: e.all_day ? 'All day' : String(e.time || '') }; }
    var days = (S.history || []).filter(function (h) { return h && isDay(h.date) && h.date < today; }).sort(function (a, b) { return a.date < b.date ? 1 : -1; }).map(function (h) {
      return { day: h.date, done: (Array.isArray(h.done) ? h.done : []).filter(Boolean).map(item), events: (Array.isArray(h.events) ? h.events : []).filter(Boolean).map(event) };
    });
    // A day the morning record hasn't reached yet still shows, from the log.
    var have = {}; days.forEach(function (d) { have[d.day] = true; });
    var extra = {};
    done.forEach(function (l) { var d = NA.localDate(l.ts); if (!have[d] && (d === today || d >= NA.addDays(today, -7))) (extra[d] = extra[d] || []).push(l); });
    Object.keys(extra).forEach(function (d) { days.push({ day: d, done: extra[d].sort(function (a, b) { return a.ts < b.ts ? -1 : 1; }).map(item), events: [] }); });
    days.sort(function (a, b) { return a.day < b.day ? 1 : -1; });
    return {
      week: done.filter(function (l) { return NA.localDate(l.ts) >= monday; }).length, last_week: NA.doneCountBetween(S, NA.addDays(monday, -7), monday),
      month: done.filter(function (l) { return NA.localDate(l.ts) >= first; }).length, streak: NA.streak(S, today), best: NA.bestStreak(S, today), days: days
    };
  };

  // ---------- briefing ----------
  function briefingItem(S, NA, ref) {
    var at = String(ref || '').split('|'), b = NA.byId(S.briefings || [], at[0]), d = b ? NA.briefingTodoDraft(b, +at[1], +at[2]) : null;
    if (!d) throw new Error('That briefing isn’t here anymore.');
    return d;
  }
  /* A to-do from a briefing item, filled in for Kel to check. */
  KEPhone.briefingTodo = function (S, today, arg) {
    var NA = g.NA, d = briefingItem(S, NA, arg), f = KEPhone.taskForm(S, today, '');
    f.form.title = d.title; f.form.notes = String(d.notes || '').slice(0, NA.NOTES_MAX); f.form.due = d.due; f.form.link = d.link;
    f.said = d.when; f.section = d.section; f.already = !!NA.briefingTodoOf(S, d.ref, d.link, d.text);
    return f;
  };
  BODY.briefing_todo = function (S, today, a, NA) {
    var d = briefingItem(S, NA, a.data.ref), f = a.data.form, title = clean(f.title), pid = f.project_id || null, c = chain(S, NA);
    if (!title) throw new Error('Write what the to-do is.');
    if (pid) project(S, NA, pid);
    if (NA.briefingTodoOf(S, d.ref, d.link, d.text)) throw new Error('That’s already on your list.');
    var from = { kind: 'briefing', briefing_id: d.ref.split('|')[0], ref: d.ref, section: d.section, text: d.text.slice(0, 300) };
    if (d.thread) from.thread = d.thread;
    c.add(NA.addTask(S, { title: title, project_id: pid, first: !!a.data.first, places: f.places || [], notes: f.notes, due: f.due, link: link(f.link), from: from,
      minutes: f.minutes > 0 ? Math.round(f.minutes) : null, repeat: pid ? null : repeatOf(f) }, a.now, a.new_id));
    if (!pid && f.priority) c.add([NA.upd('tasks', a.new_id, { priority: level(f.priority) })]);
    if (a.data.next) c.add(NA.addToNextFive(c.state(), a.new_id, a.now));
    return { ops: c.ops, note: 'Added to your to-dos' + (a.data.next ? ' and Next Action' : '') };
  };
  BODY.email_done = function (S, today, a, NA) {
    var d = briefingItem(S, NA, a.id);
    return { ops: NA.dismissEmail(S, { link: d.link, text: d.text }, a.now), note: 'Marked handled' };
  };
  BODY.email_undo = function (S, today, a, NA) {
    var d = briefingItem(S, NA, a.id);
    return { ops: NA.undoDismissEmail(S, d.thread, a.now), note: 'Back in the briefing' };
  };

  // ---------- targets ----------
  function text(n, digits) { return n == null || !isFinite(n) ? '' : String(Math.round(n * Math.pow(10, digits || 0)) / Math.pow(10, digits || 0)); }
  function targetsForm(S, NA, KH) {
    var h = (S.meta && S.meta.health) || {}, m = h.macroTargets || {}, u = NA.healthUnits(S.meta);
    return { calories: text(h.dailyCalorieTarget), protein: text(m.p), carbs: text(m.c), fat: text(m.f), units: u,
      goal: typeof h.goalWeightKg === 'number' ? text(KH.units.displayWeight(h.goalWeightKg, u), 1) : '' };
  }
  KEPhone.targets = function (S, today) {
    var NA = g.NA, KH = g.KH, h = (S.meta && S.meta.health) || {}, u = NA.healthUnits(S.meta), w = weighIn(S, KH, today);
    return { form: targetsForm(S, NA, KH), weigh_in: w ? { date: w.date, text: KH.units.formatWeight(w.kg, u) } : null,
      calc: { height: h.heightCm ? text(u === 'imperial' ? KH.units.cmToIn(h.heightCm) : h.heightCm, 1) : '', age: text(h.age), sex: h.biologicalSex || '', activity: h.activityLevel || '', weeks: text(h.goalTimeframeWeeks) },
      activities: MODES.map(function (id) { return { id: id, label: MODE_LABELS[id] }; }) };
  };
  /* lb ↔ kg for a goal being typed. arg: {goal, from, to}. */
  KEPhone.goalIn = function (S, today, arg) {
    var a = JSON.parse(arg), n = g.NA.parseNum(a.goal);
    return isFinite(n) ? text(g.KH.units.displayWeight(g.KH.units.weightToKg(n, a.from), a.to), 1) : String(a.goal || '');
  };
  function calcOf(NA, KH, a) {
    var h = NA.parseNum(a.height), age = NA.parseNum(a.age), weeks = NA.parseNum(a.weeks), goal = NA.parseNum(a.goal);
    var cm = a.units === 'imperial' ? KH.units.inToCm(h) : h, kg = KH.units.weightToKg(goal, a.units);
    if (!(cm > 50 && cm < 300) || !(age >= 13 && age < 130 && Math.round(age) === age) || ['female', 'male'].indexOf(a.sex) < 0 || MODES.indexOf(a.activity) < 0 || !KH.weight.isPlausibleWeightKg(kg) || !(weeks > 0 && weeks <= 520))
      throw new Error('Fill in height, age (13 or older), sex, activity, a goal weight and the number of weeks.');
    return { goalKg: kg, calc: { heightCm: cm, age: age, biologicalSex: a.sex, activityLevel: a.activity, goalTimeframeWeeks: weeks } };
  }
  /* A suggested calorie target (Mifflin-St Jeor, KH.calorieTarget). arg: {height, age, sex, activity, goal, weeks, units}. */
  KEPhone.suggestCalories = function (S, today, arg) {
    var NA = g.NA, KH = g.KH, a = JSON.parse(arg), w = weighIn(S, KH, today);
    if (!w) return { problem: 'Log a weight first. The calculator starts from your latest weigh-in.' };
    var x; try { x = calcOf(NA, KH, a); } catch (e) { return { problem: e.message }; }
    var r = KH.calorieTarget.computeSuggestedCalorieTarget(Object.assign({ currentWeightKg: w.kg, goalWeightKg: x.goalKg }, x.calc)), d = Math.round(r.dailyDeficitKcal), lines = [];
    if (r.cappedToSafePace) lines.push('That date needs a faster loss than the safe pace of ' + KH.units.formatWeight(-r.weeklyChangeKg, a.units) + ' a week, so this is set for the safe pace' +
      (r.weeksAtSafePace ? ': about ' + Math.ceil(r.weeksAtSafePace) + ' weeks.' : '.'));
    lines.push('Maintenance is about ' + Math.round(r.tdee).toLocaleString('en-US') + '; ' + (d < 0 ? -d + ' under' : d > 0 ? d + ' over' : 'no change') + (r.cappedToSafePace ? ' for the safe pace' : ' to reach the goal in time') +
      (r.suggestedDailyCalorieTarget > Math.round(r.tdee + r.dailyDeficitKcal) ? ', raised to the ' + KH.calorieTarget.MIN_SAFE_CALORIE_TARGET.toLocaleString('en-US') + ' floor' : '') + '.');
    return { calories: r.suggestedDailyCalorieTarget, lines: lines };
  };
  BODY.targets = function (S, today, a, NA, KH) {
    var f = a.data.form, was = a.data.was;
    if (!same(targetsForm(S, NA, KH), was)) throw new Error(CHANGED);
    var calc = a.data.calc ? calcOf(NA, KH, a.data.calc).calc : undefined, h = (S.meta && S.meta.health) || {}, goal = f.goal;
    var ops = NA.setHealthTargets(S, { calories: f.calories, protein: f.protein, carbs: f.carbs, fat: f.fat, goal: goal, units: f.units, calc: calc }, a.now);
    // A goal Kel didn't touch keeps its exact weight, not the rounded one shown.
    if (f.goal === was.goal && f.units === was.units && typeof h.goalWeightKg === 'number' && ops[0] && ops[0].data.health) ops[0].data.health.goalWeightKg = h.goalWeightKg;
    return { ops: ops, note: 'Targets saved' };
  };

  // ---------- streaks and runs ----------
  KEPhone.streaks = function (S, today, arg) {
    var NA = g.NA, KH = g.KH, L = KH.loggingStreak, day = isDay(arg) && arg <= today ? arg : today, file = planFile(S, NA, KH), all = live(S), rest = L.restDaysOf(file);
    var log = L.loggingStreak(NA.doneDays(S), all, rest, today), plan = file ? KH.streak.planStreak(file, KH.planWeek.exerciseDays(all), today) : null;
    return { day: day, done: NA.doneDays(S).has(day), complete: L.isCompleteDay(day, all, rest), rest: rest.has(day), current: log.current, best: log.best,
      training: plan ? { current: plan.current, best: plan.best, next: plan.nextMilestone } : null };
  };
  BODY.day_done = function (S, today, a, NA, KH) {
    var d = a.id, on = !!a.data.on; pastDay(d, today);
    if (NA.doneDays(S).has(d) === on) return { ops: [], note: '' };
    if (on && !KH.loggingStreak.isCompleteDay(d, live(S), KH.loggingStreak.restDaysOf(planFile(S, NA, KH)))) throw new Error('Log a meal and an exercise first (a rest day in your plan counts for the exercise).');
    return { ops: NA.markDay(S, d, on, a.now), note: on ? (d === today ? 'Today is logged' : 'Day logged') : 'Not finished yet' };
  };
  KEPhone.runStats = function (S, today) {
    var NA = g.NA, KH = g.KH, R = KH.runs, u = NA.healthUnits(S.meta), all = NA.countedEntries(S, []).filter(function (e) { return e.date <= today; });
    function between(a, b) { return R.runsOf(all.filter(function (e) { return e.date >= a && e.date < b; })); }
    function dist(l) { return R.formatDistance(l.reduce(function (t, r) { return t + r.distanceKm; }, 0), u); }
    var from = KH.dates.addDays(today, -89), end = KH.dates.addDays(today, 1), runs = between(from, end), sum = R.runsSummary(runs, u);
    if (!sum) return null;
    var ws = KH.planWeek.weekStartFor(today), last = KH.dates.addDays(ws, -7), m = today.slice(0, 8) + '01', pm = KH.dates.addDays(m, -1).slice(0, 8) + '01';
    var month = between(m, end), before = between(pm, m), long = R.longestRun(runs);
    return {
      week: dist(between(ws, end)), last_week: dist(between(last, ws)), month: dist(month), month_runs: month.length, month_pace: R.averagePace(month, u) || '', last_month: dist(before), last_month_runs: before.length,
      count: sum.count, total: sum.total, best_pace: sum.bestPace, average_pace: R.averagePace(runs, u) || '', longest: R.formatDistance(long.distanceKm, u), longest_day: long.date,
      runs: runs.slice(0, 40).map(function (e, i) {
        return { id: e.id, name: e.activity || 'Run', day: e.date, distance: R.formatDistance(e.distanceKm, u), time: R.formatDuration(e.durationMin), pace: R.formatPace(e.durationMin, e.distanceKm, u), versus: R.paceVersus(e, runs[i + 1], u) || '' };
      })
    };
  };

  // ---------- a workout from words ----------
  /* Claude's reading of a described workout (names, minutes and sets only), checked as the web checks it, as + Exercise
   * rows. Calories come from the MET table and the day's weigh-in, never from the answer (never-happen #7). */
  KEPhone.exerciseFromWords = function (S, today, arg) {
    var KH = g.KH, a = JSON.parse(arg), parsed = KH.exerciseParse.checkExerciseParse(a.answer); if (!parsed) return { rows: [], notes: '' };
    var w = weighIn(S, KH, isDay(a.date) ? a.date : today), rows = KH.exerciseRows.rowsFromParse(parsed, w ? w.kg : undefined);
    var out = KEPhone.exercise(S, today, JSON.stringify({ op: 'rows', rows: rows, date: a.date }));
    return { rows: out.rows, note: out.note, units: out.units, notes: parsed.notes || '' };
  };
})();
