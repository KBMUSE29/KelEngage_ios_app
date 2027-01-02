/* What the iPhone's Snapshot and To-dos screens show, worked out by Engage web's own rules (NA, from
 * engage-rules.js), so the phone and the web app list the same things in the same order. Read only: nothing here
 * returns ops. S is the state the web app builds ({meta, groups, projects, tasks, waiting, …}); today is YYYY-MM-DD. */
/* Logger's saves from the phone, made as Engage web makes them (from-work.js, exercise.js, today.js): the entry
 * envelope from KH.entries.createEntry, test: true before the Health cutover, never a delete (removeEntry marks it). */
function newEntry(S, a, NA, KH, draft, source) {
  if (NA.testPeriod(S.meta)) draft.test = true;
  return NA.addEntry(KH.entries.createEntry(draft, NA.DEVICE_ID, new Date(a.now), source, a.new_id));
}
/** This week's plan file, as Training reads it (plan/current, validated), or undefined. */
function planFile(S, NA, KH) {
  var d = NA.planDoc(S); if (!d) return undefined;
  var f = Object.assign({}, d); delete f.id; delete f.updated;
  var ok = KH.plan.validatePlanFile(f); return ok.success ? ok.data : undefined;
}
/** One workout a day, however many exercises it has (Kel, 2026-12-27): done once any of them is. A day with everything
 * skipped isn't counted. `items` are plan items, `isDone` tells whether one is done. */
function workoutDays(items, isDone) {
  var days = {};
  items.forEach(function (it) { var done = isDone(it); if (it.skipped && !done) return; days[it.day] = days[it.day] || done; });
  var all = Object.keys(days);
  return { total: all.length, done: all.filter(function (d) { return days[d]; }).length };
}
/** The latest plausible weigh-in on or before a day, as exercise.js's weighIn finds it. */
function weighIn(S, KH, day) {
  return (S.entries || []).filter(function (e) { return e && e.type === 'weight' && !e.deleted && e.date <= day && KH.weight.isPlausibleWeightKg(e.kg); })
    .sort(function (a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : 0; }).pop() || null;
}
function pastDay(d, today) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(d || '') || d > today) throw new Error('Pick a day, today or earlier.');
}
/** + Weight's checks (today.js save-weight): the range, then a jump from the nearest other weigh-in unless confirmed. */
function weightCheck(S, KH, kg, date, unit, skipID, confirmed) {
  var others = (S.entries || []).filter(function (x) { return x && x.id !== skipID; });
  var check = KH.weight.checkWeighIn(kg, date, KH.weight.getNearestWeighIn(others, date));
  if (check.kind === 'out-of-range') throw new Error(unit === 'imperial' ? 'Enter a weight between 80 and 500 lb.' : 'Enter a weight between 36.3 and 226.8 kg.');
  if (check.kind === 'jump' && !confirmed) throw new Error('JUMP:' + KH.weight.describeWeighInJump(kg, check, unit) + ' Check the number, or tap Save Anyway.');
}
var BODY = {
  weight: function (S, today, a, NA, KH) {
    var kg = a.data.unit === 'lb' ? KH.units.lbToKg(+a.data.value) : +a.data.value;
    if (!KH.weight.isPlausibleWeightKg(kg)) throw new Error('That weight is outside 80 to 500 lb, so it isn’t saved.');
    if (a.data.check) weightCheck(S, KH, kg, a.data.date, NA.healthUnits(S.meta), null, !!a.data.confirm);
    var draft = { type: 'weight', date: a.data.date, kg: Math.round(kg * 1000) / 1000 }, note = String(a.data.note || '').trim();
    if (note) draft.note = note.slice(0, 200);
    return { ops: newEntry(S, a, NA, KH, draft, 'manual'), note: 'Weight saved' };
  },
  /* + Meal › Enter by hand (today.js save-meal): what was eaten with Kel's own numbers; a blank macro counts as 0. */
  typed_meal: function (S, today, a, NA, KH) {
    var d = a.data, desc = String(d.description || '').trim(), cal = NA.parseNum(String(d.calories == null ? '' : d.calories));
    if (!desc) throw new Error('Say what you ate.');
    if (!isFinite(cal)) throw new Error('Enter the calories (a number).');
    pastDay(d.date, today);
    var m = {};
    ['protein', 'carbs', 'fat'].forEach(function (k) {
      var raw = String(d[k] == null ? '' : d[k]).trim(), n = raw ? NA.parseNum(raw) : 0;
      if (!isFinite(n)) throw new Error('Protein, carbs and fat need to be numbers.');
      m[k] = n;
    });
    var draft = { type: 'meal', date: d.date, description: desc.slice(0, 300), items: [], calories: cal, protein: m.protein, carbs: m.carbs, fat: m.fat };
    return { ops: newEntry(S, a, NA, KH, draft, 'manual'), note: 'Meal saved' };
  },
  /* Estimate with AI, reviewed and saved by Kel (estimate.js he-save): the draft he checked, with its items and the answer
   * as it came (rawEstimate), source 'ai-assisted'. A tap on Save is his say-so (#5, #6). Also save as a recipe puts the
   * recipe in the same commit. */
  estimated_meal: function (S, today, a, NA, KH) {
    var d = a.data, name = String(d.description || '').trim(), vals = {};
    ['calories', 'protein', 'carbs', 'fat'].forEach(function (k) {
      var n = NA.parseNum(String(d[k] == null ? '' : d[k]));
      if (!isFinite(n) || n < 0) throw new Error('Calories, protein, carbs and fat need to be numbers.');
      vals[k] = n;
    });
    if (!name) throw new Error('Give the meal a name.');
    pastDay(d.date, today);
    var items = Array.isArray(d.items) ? d.items : [];
    var draft = { type: 'meal', date: d.date, description: name.slice(0, 300), items: items, calories: Math.round(vals.calories),
      protein: vals.protein, carbs: vals.carbs, fat: vals.fat };
    if (d.raw && typeof d.raw === 'object') draft.rawEstimate = d.raw;
    var ops = d.as_recipe && items.length ? NA.recipeFromMeal(name, items, a.now, d.recipe_id) : [];
    return { ops: ops.concat(newEntry(S, a, NA, KH, draft, 'ai-assisted')), note: d.as_recipe ? 'Meal saved, and kept as a recipe' : 'Meal saved' };
  },
  /* + Exercise (exercise.js hx-save): one entry per row, calories from the MET table and the day's weigh-in unless
   * typed (never AI, never-happen #7); a row counted by the Apple Watch saves 0 kcal. */
  exercise: function (S, today, a, NA, KH) {
    var d = a.data, XR = KH.exerciseRows; pastDay(d.date, today);
    var w = weighIn(S, KH, d.date), rows = XR.effectiveRows(d.rows || [], w ? w.kg : undefined);
    if (!rows.length) throw new Error('Add an exercise first.');
    if (!XR.canSaveRows(rows)) {
      var noCal = rows.some(function (r) { return !r.watch && (String(r.calories).trim() === '' || !(Number(r.calories) >= 0)); });
      throw new Error(noCal ? 'Enter the calories for each exercise (or log a weight to have them computed).' : 'Each exercise needs a name and minutes (or sets and reps).');
    }
    var ids = a.data.ids || [], ops = [];
    rows.forEach(function (r, i) {
      var draft = XR.rowToDraft(r, d.date); if (NA.testPeriod(S.meta)) draft.test = true;
      ops = ops.concat(NA.addEntry(KH.entries.createEntry(draft, NA.DEVICE_ID, new Date(a.now), r.source || 'manual', ids[i] || a.new_id + '-' + i)));
    });
    return { ops: ops, note: rows.length === 1 ? 'Exercise saved' : rows.length + ' exercises saved' };
  },
  /* Edit a weigh-in (edit-entry.js): the weight with + Weight's checks against the other weigh-ins, and a note. */
  edit_weight: function (S, today, a, NA, KH) {
    var e = NA.byId(S.entries || [], a.id);
    if (!e || e.deleted || e.type !== 'weight') throw new Error('That weigh-in is gone.');
    var u = NA.healthUnits(S.meta), kg = KH.units.weightToKg(NA.parseNum(String(a.data.value)), u);
    weightCheck(S, KH, kg, e.date, u, e.id, !!a.data.confirm);
    return { ops: NA.editEntry(S, a.id, { kg: kg, note: String(a.data.note || '').trim().slice(0, 200) }, a.now), note: 'Weigh-in saved' };
  },
  /* Edit an exercise (edit-entry.js): activity, minutes, calories, a run's distance (emptied, it goes) and a note. */
  edit_exercise: function (S, today, a, NA, KH) {
    var e = NA.byId(S.entries || [], a.id);
    if (!e || e.deleted || e.type !== 'exercise') throw new Error('That exercise is gone.');
    var d = a.data, act = String(d.activity || '').trim(), min = NA.parseNum(String(d.minutes)), burned = NA.parseNum(String(d.calories));
    if (!act) throw new Error('Name the activity.');
    if (!isFinite(min) || min < 0) throw new Error('Enter the minutes (a number).');
    if (!isFinite(burned) || burned < 0) throw new Error('Enter the calories burned (a number).');
    var patch = { activity: act.slice(0, 120), durationMin: min, caloriesBurned: Math.round(burned), note: String(d.note || '').trim().slice(0, 200) };
    var distTxt = String(d.distance == null ? '' : d.distance).trim(), dist = NA.parseNum(distTxt);
    if (distTxt && (!isFinite(dist) || dist <= 0)) throw new Error('Enter the distance (a number), or leave it empty.');
    if (distTxt) patch.distanceKm = Math.round(KH.runs.distanceToKm(dist, NA.healthUnits(S.meta)) * 100) / 100;
    else if (e.distanceKm !== undefined) patch.distanceKm = null;
    return { ops: NA.editEntry(S, a.id, patch, a.now), note: 'Exercise saved' };
  },
  scanned_food: function (S, today, a, NA, KH) {
    var f = a.data, n = Number(f.servings) || 1;
    var item = { name: String(f.name || 'Scanned food'), quantity: (n === 1 ? '' : n + ' × ') + (f.quantity || 'serving'), calories: +f.calories || 0, p: +f.protein || 0, c: +f.carbs || 0, f: +f.fat || 0, foodId: 'off:' + f.barcode };
    var draft = { type: 'meal', date: f.date, description: item.name.slice(0, 300), items: [item], calories: item.calories, protein: item.p, carbs: item.c, fat: item.f };
    return { ops: newEntry(S, a, NA, KH, draft, 'barcode'), note: draft.description + ' logged' };
  },
  recent_meal: function (S, today, a, NA, KH) {
    var all = (S.entries || []).filter(function (e) { return e && !e.deleted; }), key = String(a.data.key || '').trim().toLowerCase();
    var pick = function (d) { return KH.recentMeals.listRecentMeals(all, d).filter(function (x) { return x.key === key; })[0]; };
    var r = pick(a.data.date) || pick(today);
    if (!r) throw new Error('That meal isn’t in your recent meals anymore.');
    var m = r.usual, draft = { type: 'meal', date: a.data.date, description: m.description.trim(), items: m.items || [], calories: m.calories, protein: m.protein, carbs: m.carbs, fat: m.fat };
    return { ops: newEntry(S, a, NA, KH, draft, KH.entries.COPY_SOURCE), note: draft.description + ' logged' };
  },
  plan_done: function (S, today, a, NA, KH) {
    var week = KH.planWeek.currentWeek(planFile(S, NA, KH), today);
    var it = week ? week.items.filter(function (x) { return x.id === a.id; })[0] : null;
    if (!it) throw new Error('That training item isn’t in this week’s plan anymore.');
    var all = (S.entries || []).filter(function (e) { return e && !e.deleted; });
    if (KH.planWeek.isItemLogged(it, all)) return { ops: [], note: '' }; // another exercise that day doesn't stand in for this tap
    var w = all.filter(function (e) { return e.type === 'weight' && e.date <= it.day && KH.weight.isPlausibleWeightKg(e.kg); })
      .sort(function (x, y) { return x.date < y.date ? -1 : x.date > y.date ? 1 : 0; }).pop();
    var draft = KH.exerciseRows.rowToDraft(KH.exerciseRows.rowFromPlanItem(it, w ? w.kg : undefined), it.day);
    return { ops: newEntry(S, a, NA, KH, draft, KH.plan.PLAN_SOURCE), note: it.activity + ' logged' };
  },
  edit_meal: function (S, today, a, NA, KH) {
    var e = NA.byId(S.entries || [], a.id);
    if (!e || e.deleted || e.type !== 'meal') throw new Error('That meal is gone.');
    var d = a.data, patch = {}, desc = String(d.description || '').trim();
    if (!desc) throw new Error('A meal needs a name.');
    ['calories', 'protein', 'carbs', 'fat'].forEach(function (k) {
      var v = +d[k]; if (!isFinite(v) || v < 0) throw new Error('Numbers can’t be negative.'); patch[k] = Math.round(v * 10) / 10;
    });
    patch.description = desc.slice(0, 300);
    patch.calories = Math.round(patch.calories);
    if (Array.isArray(d.items)) {
      // Edited in Change Meal's item list (fb-mxtdqoypsmyva), saved as they are.
      patch.items = d.items;
    } else {
      // Without items shown, one item stands for the meal when its numbers change, so the items still add up.
      var same = ['calories', 'protein', 'carbs', 'fat'].every(function (k) { return patch[k] === e[k]; });
      if (!same) patch.items = [{ name: patch.description, quantity: '', calories: patch.calories, p: patch.protein, c: patch.carbs, f: patch.fat }];
    }
    var ops = [];
    // Also save as a recipe (fb-mxc8sk8ywxx09): the recipe first, then the meal, in one commit.
    if (d.as_recipe && patch.items && patch.items.length) ops = NA.recipeFromMeal(patch.description, patch.items, a.now, a.new_id);
    return { ops: ops.concat(NA.editEntry(S, a.id, patch, a.now)), note: d.as_recipe ? 'Meal saved, and kept as a recipe' : 'Meal saved' };
  },
  delete_entry: function (S, today, a, NA) {
    var e = NA.byId(S.entries || [], a.id);
    if (!e || e.deleted) return { ops: [], note: '' };
    return { ops: NA.removeEntry(S, a.id, a.now), note: 'Deleted' };
  },
  soul_focus_add: function (S, today, a, NA) {
    return { ops: NA.addSoulFocus(S, a.data.text, a.now, a.new_id, null), note: 'Added' };
  },
  soul_focus_set: function (S, today, a, NA) {
    var st = a.data.status;
    return { ops: NA.setSoulFocus(S, a.id, st, a.now), note: st === 'done' ? 'Done' : st === 'dropped' ? 'Dropped' : 'Back on the list' };
  },
  practice: function (S, today, a, NA) {
    return { ops: NA.tickPractice(S, today, !!a.data.on, a.now), note: a.data.on ? 'Practice done today' : 'Practice not done' };
  },
  restore_entry: function (S, today, a, NA) {
    var e = NA.byId(S.entries || [], a.id);
    if (!e || !e.deleted) return { ops: [], note: '' };
    return { ops: NA.restoreEntry(S, a.id, a.now), note: 'Restored' };
  },
  /* Undo of a check-off, at once or later the same day: what Engage web's Undo saves (NA.checkOff › undo), worked out
   * from the to-do's log entry. Nothing is deleted: the entry is marked undone and a repeat's next copy is archived. */
  uncheck: function (S, today, a, NA) {
    function upd(path, data) { return { op: 'update', path: path, data: Object.assign(data, { updated: a.now }) }; }
    var t = NA.byId(S.tasks || [], a.id);
    if (!t || !NA.isLive(t)) throw new Error('That to-do isn’t in Kel Engage anymore.');
    if (t.status !== 'done') return { ops: [], note: '' };
    var entry = (S.log || []).filter(function (l) { return l && l.task_id === t.id && !l.undone && (l.kind || 'done') === 'done'; })
      .sort(function (x, y) { return x.ts < y.ts ? 1 : x.ts > y.ts ? -1 : 0; })[0];
    var ops = [], next = entry ? NA.byId(S.tasks || [], 't-r-' + entry.id) : null;
    if (next && next.status === 'done') throw new Error('It has come back and been done again since, so undo that one first.');
    var waits = (S.waiting || []).some(function (w) { return w && w.task_id === t.id && !w.received_at && !w.archived; });
    ops.push(upd('tasks/' + t.id, { status: waits ? 'waiting' : 'queued', done_at: null }));
    if (entry) ops.push(upd('log/' + entry.id, { undone: true }));
    if (next && NA.isLive(next)) ops.push(upd('tasks/' + next.id, { status: 'archived', archived_at: a.now }));
    if (t.project_id) {
      // One op per document: the plan's own order decides which step is next.
      NA.normalizePlan(NA.applyOps(S, ops), t.project_id, a.now).forEach(function (o) {
        var mine = ops.filter(function (x) { return x.path === o.path; })[0];
        if (mine) Object.assign(mine.data, o.data); else ops.push(o);
      });
    }
    return { ops: ops, note: 'Back on your list' };
  },
  /* Undo of a workout's Done: removes the entry that tap made. Other exercise that day still counts. */
  plan_undone: function (S, today, a, NA, KH) {
    var week = KH.planWeek.currentWeek(planFile(S, NA, KH), today);
    var it = week ? week.items.filter(function (x) { return x.id === a.id; })[0] : null;
    if (!it) throw new Error('That training item isn’t in this week’s plan anymore.');
    var mine = (S.entries || []).filter(function (e) { return e && !e.deleted && KH.planWeek.isItemLogged(it, [e]); })[0];
    if (!mine) throw new Error('It’s done because other exercise is logged that day. To undo it, delete that exercise in Body.');
    return { ops: NA.removeEntry(S, mine.id, a.now), note: it.activity + ' isn’t done' };
  }
};

var KEPhone = {
  actions: function (S, today) {
    var NA = this.NA || globalThis.NA;
    function slim(t, p) {
      return {
        id: t.id, title: NA.plainText(t.title || ''), due: /^\d{4}-\d{2}-\d{2}$/.test(t.due || '') ? t.due : null,
        minutes: typeof t.minutes === 'number' && t.minutes > 0 ? t.minutes : null, places: NA.placesOf(t),
        repeat: t.repeat ? NA.fmtRepeat(t.repeat) : null, project: p ? p.name || '' : null, hidden_until: t.hidden_until || null,
        next: NA.checkNext(t) || null, quick: NA.isQuick(t), soon: NA.isDueSoon(t, today), priority: KEPhone.priority(S, t), pinned: NA.isPinned(S, t.id)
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
      done: (S.tasks || []).filter(function (t) { return t && NA.isLive(t) && t.status === 'done' && t.done_at && NA.localDate(t.done_at) === today; })
        .sort(function (x, y) { return x.done_at < y.done_at ? 1 : x.done_at > y.done_at ? -1 : 0; })
        .map(function (t) { return slim(t, t.project_id ? NA.byId(S.projects || [], t.project_id) : null); }),
      due_first: KEPhone.byPriority(NA.dueFirst(NA.openTodos(S, today)), function (t) { return KEPhone.priority(S, t); }).map(function (t) { return t.id; }),
      my_order: KEPhone.byPriority(NA.openTodos(S, today), function (t) { return KEPhone.priority(S, t); }).map(function (t) { return t.id; }),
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
        minutes_left: p.status === 'active' ? NA.timeLeft(S, p.id).minutes || null : null,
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
      minutes_left: NA.timeLeft(S, p.id).minutes || null, time_left: NA.timeLeftLabel(S, p.id) || '', time_done: NA.timeDoneLabel(S, p.id) || '',
      plan: NA.planOf(S, p.id).map(function (t, i) {
        var w = t.status === 'waiting' ? NA.activeWaiting(S).filter(function (x) { return x.task_id === t.id; })[0] : null, days = w && w.since ? NA.daysBetween(w.since.slice(0, 10), today) : 0;
        return {
          waiting: w && w.person ? 'Waiting on ' + w.person + (days > 0 ? ', ' + days + (days === 1 ? ' day' : ' days') : '') : null, pinned: NA.isPinned(S, t.id),
          id: t.id, n: i + 1, title: NA.plainText(t.title || ''), status: t.status || 'queued',
          minutes: t.minutes > 0 ? t.minutes : null, places: NA.fmtPlaces(t) || '', checklist: NA.checkCount(t) || '', took: NA.estTookLabel(t) || '', next: t.status === 'done' ? null : NA.checkNext(t) || null
        };
      })
    };
  },

  /* One to-do or step's sheet (H-20261224-4): its notes, checklist and link cut into words and https links by the web's
   * own NA.taskLinkView, so the phone never decides what is a link: each address once, in the sentence that first mentions
   * it; the to-do's own link only when nothing else has it (Kel, 2026-12-26). null when the task is gone. */
  task: function (S, today, id) {
    var NA = this.NA || globalThis.NA;
    var t = NA.byId(S.tasks, id); if (!t || t.status === 'archived') return null;
    var p = t.project_id ? NA.byId(S.projects, t.project_id) : null, view = NA.taskLinkView(t), notes = [];
    function part(q) { return { text: q.text, url: q.url || null }; }
    view.notes.forEach(function (b, i) {
      if (i) notes.push(part({ text: '\n\n' }));
      if (b.kind !== 'ul') { notes = notes.concat(b.parts.map(part)); return; }
      b.items.forEach(function (item, n) { notes = notes.concat([part({ text: (n ? '\n' : '') + '\u2022 ' })], item.map(part)); });
    });
    return {
      id: t.id, title: t.title || '', status: t.status || 'queued', project: p ? p.name || '' : null, notes: notes, link: view.link, pinned: NA.isPinned(S, t.id),
      due: /^\d{4}-\d{2}-\d{2}$/.test(t.due || '') ? t.due : null, minutes: t.minutes > 0 ? t.minutes : null, places: NA.placesOf(t), repeat: t.repeat ? NA.fmtRepeat(t.repeat) : null,
      checklist: NA.checklistOf(t).map(function (c) { return { id: c.id, words: NA.plainText(c.text || ''), done: !!c.done, parts: view.steps[c.id].map(part), text: c.text || '' }; })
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
    var soon = v.soon.map(row), later = v.later.map(row);
    return { schema: NA.SCHEMA_VERSION, read_only: NA.isReadOnly(S.meta), soon: soon, later: later, order: KEPhone.waitingOrder(S, soon, later) };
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
      var task = NA.byId(S.tasks || [], a.id);
      if (!task || !NA.isLive(task)) return { ops: [], switched: switched, schema: NA.SCHEMA_VERSION, note: '', problem: 'That to-do isn’t in Kel Engage anymore.' };
      var r = NA.checkOff(S, a.id, a.now, a.log_id); ops = r.ops;
      // Sent well after the tap (no signal): done when Kel tapped it, but changed when it's sent.
      if (a.sent) ops = ops.map(function (o) { return o.op === 'update' ? { op: o.op, path: o.path, data: Object.assign({}, o.data, { updated: a.sent }) } : o; });
      if (r.promoted) note = 'Next: ' + (r.promoted.title || '');
      else if (r.allWaiting) note = 'Waiting on someone';
      else if (r.planEmpty) note = 'Plan is empty';
      else if (r.repeatsOn) note = 'Back ' + day(r.repeatsOn);
    } else if (a.kind === 'check_step') {
      // Set to what Kel tapped, never flipped, so sending it again on a newer checklist can't undo it.
      var of = NA.byId(S.tasks || [], a.id), step = of && NA.isLive(of) ? NA.byId(NA.checklistOf(of), a.data.item) : null;
      if (!step) return { ops: [], switched: switched, schema: NA.SCHEMA_VERSION, note: '', problem: 'That step isn’t in Kel Engage anymore.' };
      if (!!step.done !== !!a.data.done) { ops = NA.toggleCheckItem(S, a.id, a.data.item, a.sent || a.now); note = a.data.done ? 'Checked' : 'Unchecked'; }
    } else if (a.kind === 'received') {
      ops = NA.byId(S.waiting || [], a.id) ? NA.markReceived(S, a.id, a.now) : [];
    } else if (a.kind === 'nudged') {
      ops = NA.nudgedOps(S, a.id, today, a.now);
      if (ops.length) note = 'Follow up ' + day(NA.addDays(today, NA.NUDGE_DAYS));
    } else if (a.kind === 'mind_score') {
      ops = NA.saveMindScore(S, { date: today, game: a.id, score: a.days || 0, max: a.data && a.data.max }, a.now);
      if (!ops.length) note = 'Practice: the first play of the day is the one kept';
    } else if (a.kind === 'snooze') {
      ops = NA.byId(S.waiting || [], a.id) ? NA.snooze(S, a.id, a.days || 1, today, a.now) : [];
    } else if (a.kind === 'add_todo') {
      ops = NA.addTask(S, { title: a.data.title, first: !!a.data.top }, a.now, a.new_id);
      note = a.data.top ? 'Added to the top' : 'Added';
    } else if (BODY[a.kind]) {
      // What Kel should fix (a weight out of range, a meal that's gone) comes back as `problem`, not a stop.
      var r2; try { r2 = BODY[a.kind](S, today, a, NA, globalThis.KH); } catch (x) {
        var msg = String(x && x.message || x), jump = msg.indexOf('JUMP:') === 0;
        return { ops: [], switched: switched, schema: NA.SCHEMA_VERSION, note: '', problem: jump ? msg.slice(5) : msg, confirm: jump };
      }
      ops = r2.ops; note = r2.note || '';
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
