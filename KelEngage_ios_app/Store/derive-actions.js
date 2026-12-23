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
  }
};
