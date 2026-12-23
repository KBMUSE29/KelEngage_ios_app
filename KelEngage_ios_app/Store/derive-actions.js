/* What the iPhone's Snapshot and To-dos screens show, worked out by Engage web's own rules (NA, from
 * engage-rules.js), so the phone and the web app list the same things in the same order. Read only: nothing here
 * returns ops. S is the state the web app builds ({meta, groups, projects, tasks, waiting, …}); today is YYYY-MM-DD. */
var KEPhone = {
  actions: function (S, today) {
    var NA = this.NA || globalThis.NA;
    function slim(t, p) {
      return {
        id: t.id, title: t.title || '', due: /^\d{4}-\d{2}-\d{2}$/.test(t.due || '') ? t.due : null,
        minutes: typeof t.minutes === 'number' && t.minutes > 0 ? t.minutes : null, places: NA.placesOf(t),
        repeat: t.repeat ? NA.fmtRepeat(t.repeat) : null, project: p ? p.name || '' : null, hidden_until: t.hidden_until || null
      };
    }
    var snap = NA.snapshot(S, today, 3, null);
    return {
      schema: NA.SCHEMA_VERSION, read_only: NA.isReadOnly(S.meta), focus: NA.weekFocus(S, today) || '',
      waiting: NA.activeWaiting(S).length, follow_ups: NA.dueFollowUps(S, today).length,
      next_five: NA.nextFive(S).map(function (x) { return slim(x.task, x.project); }),
      todos: { top: snap.todos.items.map(function (t) { return slim(t); }), total: snap.todos.total },
      past_due: NA.pastDueCount(S, today), due_today: NA.dueTodayCount(S, today), done_today: NA.todosDoneToday(S, today),
      groups: snap.groups.map(function (g) {
        return { id: g.group.id, name: g.group.name || '', total: g.total, items: g.items.map(function (i) { return slim(i.task, i.project); }) };
      }),
      projects: NA.projectsSnapshot(S, 3, today).map(function (g) {
        return { id: g.group.id, name: g.group.name || '', projects: g.projects.map(function (x) {
          return { id: x.project.id, name: x.project.name || '', open: x.open, waiting: !!x.waiting, week: !!x.week, steps: x.tasks.map(function (t) { return slim(t); }) };
        }) };
      }),
      all_todos: NA.openTodos(S, today).map(function (t) { return slim(t); }),
      due_first: NA.dueFirst(NA.openTodos(S, today)).map(function (t) { return t.id; }),
      later: NA.comingBack(S, today).map(function (t) { return slim(t); }),
      todos_time: NA.todosTimeLabel(S, today) || ''
    };
  },

  /* Projects, as the web app's Projects tab: each group with its projects in priority order, for every filter. */
  projects: function (S, today) {
    var NA = this.NA || globalThis.NA;
    function line(p) {
      var t = NA.nextActionOf(S, p.id), st = NA.projectState(S, p.id), text, tone = '';
      if (p.status === 'done') text = 'Closed';
      else if (p.status === 'parked') text = t ? 'Parked · next: ' + t.title : 'Parked';
      else if (t) text = t.title;
      else if (st.allWaiting) { text = 'Waiting on someone'; tone = 'amber'; }
      else { text = 'Plan is empty'; tone = 'muted'; }
      return {
        id: p.id, name: p.name || '', status: p.status || 'active', priority: p.priority || 0, closed: p.closed_at ? NA.localDate(p.closed_at) : null,
        line: text, tone: tone, minutes: t && p.status === 'active' && t.minutes > 0 ? t.minutes : null,
        left: p.status === 'active' ? st.open + st.waiting : 0, done: st.done, total: st.total,
        pct: p.status === 'active' && st.total ? NA.projectPct(S, p.id) : null, quiet: NA.quietWeeks(S, p, today) || 0
      };
    }
    return { schema: NA.SCHEMA_VERSION, read_only: NA.isReadOnly(S.meta), groups: NA.groupsSorted(S).map(function (g) {
      return { id: g.id, name: g.name || '', projects: NA.projectsIn(S, g.id).map(line) };
    }) };
  },

  /* One project's page: the header and the Plan tab. */
  project: function (S, today, id) {
    var NA = this.NA || globalThis.NA;
    var p = NA.byId(S.projects, id); if (!p) return null;
    var g = NA.byId(S.groups, p.group_id), st = NA.projectState(S, p.id), last = NA.lastStepDone(S, p.id);
    return {
      id: p.id, name: p.name || '', group: g ? g.name || '' : null, priority: p.priority || 0, status: p.status || 'active',
      done: st.done, total: st.total, last_done: last || null, last_ago: last ? NA.daysBetween(last, today) : null,
      time_left: NA.timeLeftLabel(S, p.id) || '', time_done: NA.timeDoneLabel(S, p.id) || '',
      plan: NA.planOf(S, p.id).map(function (t, i) {
        return {
          id: t.id, n: i + 1, title: t.title || '', status: t.status || 'queued',
          minutes: t.minutes > 0 ? t.minutes : null, places: NA.fmtPlaces(t) || '', checklist: NA.checkCount(t) || '', took: NA.estTookLabel(t) || ''
        };
      })
    };
  },

  /* Waiting, as the web app's Waiting screen: Follow up soon, then Later. */
  waiting: function (S, today) {
    var NA = this.NA || globalThis.NA;
    var v = NA.waitingView(S, today);
    function row(r) {
      var w = r.waiting, since = w.since || '';
      return {
        id: w.id, person: w.person || '', task: r.task.title || '', project: r.project ? r.project.name || '' : null,
        since: since ? since.slice(0, 10) : null, ago: since ? NA.fmtAgo(since, today) || '' : '',
        days: since ? NA.daysBetween(since.slice(0, 10), today) : 0, follow_up: w.follow_up || null, overdue: !!r.overdue
      };
    }
    return { schema: NA.SCHEMA_VERSION, read_only: NA.isReadOnly(S.meta), soon: v.soon.map(row), later: v.later.map(row) };
  },

  /* Saving from the phone (S-4, H-20261223-2): the ops a tap makes, worked out by the web app's own rules on the phone's
   * copy. arg is JSON {kind, id, now, log_id, days}. Returns {ops, switched, schema, note}; ops [] means nothing to do.
   * The phone adds if_version and commits them; it never builds an op itself. */
  save: function (S, today, arg) {
    var NA = this.NA || globalThis.NA, a = JSON.parse(arg), ops = [], note = '';
    function day(d) { var m = NA.fmtDay(d); return m.charAt(0) + m.slice(1, 3).toLowerCase() + m.slice(3); } // "Dec 30", as the web app writes it
    var store = S.meta && S.meta.store, switched = !!(store && typeof store.switched === 'string' && store.switched);
    if (NA.isReadOnly(S.meta)) return { ops: [], switched: switched, schema: NA.SCHEMA_VERSION, note: 'read only' };
    if (a.kind === 'check_off') {
      var r = NA.checkOff(S, a.id, a.now, a.log_id); ops = r.ops;
      if (r.promoted) note = 'Next: ' + (r.promoted.title || '');
      else if (r.allWaiting) note = 'Waiting on someone';
      else if (r.planEmpty) note = 'Plan is empty';
      else if (r.repeatsOn) note = 'Back ' + day(r.repeatsOn);
    } else if (a.kind === 'received') {
      ops = NA.byId(S.waiting || [], a.id) ? NA.markReceived(S, a.id, a.now) : [];
    } else if (a.kind === 'nudged') {
      ops = NA.nudgedOps(S, a.id, today, a.now);
      if (ops.length) note = 'Follow up ' + day(NA.addDays(today, NA.NUDGE_DAYS));
    } else if (a.kind === 'mind_score') {
      ops = NA.saveMindScore(S, { date: today, game: a.id, score: a.days || 0 }, a.now);
      if (!ops.length) note = 'Practice: the first play of the day is the one kept';
    } else if (a.kind === 'snooze') {
      ops = NA.byId(S.waiting || [], a.id) ? NA.snooze(S, a.id, a.days || 1, today, a.now) : [];
    } else {
      throw new Error('Unknown save ' + a.kind);
    }
    // A new document carries its id (H-20261223-2): saveMindScore, for one, leaves it to the path.
    ops = ops.map(function (o) {
      if (o.op !== 'set' || !o.data || o.data.id) return o;
      return { op: o.op, path: o.path, data: Object.assign({ id: o.path.split('/')[1] }, o.data) };
    });
    return { ops: ops, switched: switched, schema: NA.SCHEMA_VERSION, note: note };
  }
};
