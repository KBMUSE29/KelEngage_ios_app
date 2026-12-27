/* The Weekly Review on the phone: the week that ended (or ends today, on a Sunday) in numbers and finished things, then
 * Plan the Week, by Engage web's own rules (rules/actions.js, weekplan.js). Read only until Kel taps Save. */
(function () {
  function live(S) { return (S.entries || []).filter(function (e) { return e && !e.deleted; }); }
  /** Monday to Sunday in numbers; days after today aren't counted. */
  function numbers(S, from, to, today) {
    var NA = globalThis.NA, KH = globalThis.KH, end = to < today ? to : today, u = NA.healthUnits(S.meta), hs = NA.healthSettings(S.meta);
    var out = { workouts_done: 0, workouts_planned: 0, exercise_minutes: 0, distance: 0, calories: null, logged_days: 0, weight_change: null, practice: 0, journal: 0, mind: 0 };
    var file = planFile(S, NA, KH), entries = live(S), seen = {}, items = [];
    if (file) {
      var P = KH.planWeek, cur = P.currentWeek(file, today), weeks = P.previousWeeks(file, cur ? cur.weekStart : NA.addDays(today, 1), 6).concat(cur ? [cur] : []);
      weeks.forEach(function (w) { (w.items || []).forEach(function (it) {
        if (seen[it.id] || it.day < from || it.day > to) return;
        seen[it.id] = 1; items.push(it);
      }); });
      var w = workoutDays(items, function (it) { return P.isItemDone(it, entries); });
      out.workouts_planned = w.total; out.workouts_done = w.done;
    }
    var km = 0, total = 0, mind = {};
    for (var d = from; d <= end; d = NA.addDays(d, 1)) {
      var counted = NA.dayView(S, d, null).counted, meals = counted.filter(function (e) { return e.type === 'meal'; });
      counted.forEach(function (e) { if (e.type === 'exercise') { out.exercise_minutes += +e.durationMin || 0; km += +e.distanceKm || 0; } });
      if (meals.length) { out.logged_days++; total += KH.totals.computeDailyTotals(meals).calories; }
      if (NA.mindDay(S, d).done > 0) out.mind++;
    }
    out.exercise_minutes = Math.round(out.exercise_minutes);
    out.distance = Math.round((u === 'imperial' ? km / 1.609344 : km) * 10) / 10;
    if (out.logged_days) out.calories = Math.round(total / out.logged_days);
    var before = weighIn(S, KH, NA.addDays(from, -1)), last = weighIn(S, KH, end);
    // Against the last weigh-in of the ten days before, so an old one doesn't count as this week's change.
    if (before && last && last.date >= from && before.date >= NA.addDays(from, -10)) out.weight_change = Math.round(KH.units.kgToLb(last.kg - before.kg) * (u === 'imperial' ? 1 : 0.45359237) * 10) / 10;
    var days = {}, wrote = {};
    (S.soul_curriculum || []).forEach(function (c) { ((c && c.weeks) || []).forEach(function (w) { (w.done || []).forEach(function (x) { if (x >= from && x <= end) days[x] = 1; }); }); });
    (S.soul_journal_index || []).forEach(function (x) { if (x && !x.deleted && x.date >= from && x.date <= end) wrote[x.date] = 1; });
    out.practice = Object.keys(days).length; out.journal = Object.keys(wrote).length;
    out.target = hs ? hs.dailyCalorieTarget : null;
    return out;
  }
  function plan(S, today) { var NA = globalThis.NA, w = NA.weekPlan(S, today); return w && w.week === NA.planWeekStart(today) ? w : null; }
  function lesson(l) { return { section: l.section || '', trigger: l.trigger || '', move: l.move || '', source: l.source || '' }; }

  KEPhone.weekReview = function (S, today) {
    var NA = globalThis.NA, r = NA.weekRecap(S, today), mine = plan(S, today), start = NA.planWeekStart(today);
    var soul = Array.isArray(S.soul_curriculum) || Array.isArray(S.soul_journal_index);
    return {
      from: r.from, to: r.to, ends_today: r.to === today, count: r.count, groups: r.groups, recap: mine && mine.recap || '',
      now: numbers(S, r.from, r.to, today), before: numbers(S, NA.addDays(r.from, -7), NA.addDays(r.to, -7), today),
      weight_unit: NA.healthUnits(S.meta) === 'imperial' ? 'lb' : 'kg', distance_unit: NA.healthUnits(S.meta) === 'imperial' ? 'mi' : 'km', has_soul: soul,
      week: start, week_end: NA.addDays(start, 6), planned: !!mine, plan_day: NA.isPlanDay(today),
      focus: NA.weekFocus(S, today), projects: mine ? NA.weekProjectIds(S, today) : [],
      tasks: mine ? NA.weekTasks(S, today).map(function (x) { return { id: x.task.id, title: NA.plainText(x.task.title || ''), project: x.project ? x.project.name || '' : null, done: x.task.status === 'done' }; }) : [],
      lessons: mine ? (mine.lessons || []).map(lesson) : [], updated: mine && mine.updated || ''
    };
  };
  /** What there is to pick from; arg: the picked projects' ids as JSON. */
  KEPhone.weekChoices = function (S, today, arg) {
    var NA = globalThis.NA, picked = JSON.parse(arg || '[]');
    return {
      max: { projects: NA.WEEK_PROJECTS_MAX, tasks: NA.WEEK_TASKS_MAX, lessons: NA.WEEK_LESSONS_MAX },
      projects: NA.groupsSorted(S).map(function (g) {
        return { id: g.id, name: g.name || '', items: NA.projectsIn(S, g.id, ['active']).map(function (p) { var n = NA.nextActionOf(S, p.id); return { id: p.id, title: p.name || '', detail: n ? 'Next: ' + NA.plainText(n.title || '') : '' }; }) };
      }).filter(function (g) { return g.items.length; }),
      tasks: NA.weekTaskChoices(S, today, picked).map(function (g) {
        return { id: g.key, name: g.label, items: g.items.map(function (x) {
          return { id: x.task.id, title: NA.plainText(x.task.title || ''), detail: [x.project ? x.project.name : '', x.task.due ? 'Due ' + x.task.due.slice(5).replace('-', '/') : x.task.minutes ? NA.fmtMinutes(x.task.minutes) : ''].filter(Boolean).join(' · ') };
        }) };
      })
    };
  };
  BODY.week_save = function (S, today, a, NA) {
    var d = a.data, mine = plan(S, today);
    if (d.week !== NA.planWeekStart(today)) throw new Error('A new week has started. Close this and open it again.');
    if ((mine && mine.updated || '') !== d.was || NA.weekFocus(S, today) !== d.was_focus) throw new Error('This week’s plan was changed in Engage web after you opened it. Close this to see the newer one.');
    var ops = NA.setWeekPlan(S, today, { projects: d.projects, tasks: d.tasks, lessons: d.lessons, focus: d.focus, recap: mine && mine.recap }, a.now);
    return { ops: ops, note: 'The week is planned' };
  };

  /** A to-do Siri heard, with what else was said about it. */
  BODY.siri_todo = function (S, today, a, NA) { return { ops: NA.addTask(S, a.data, a.now, a.id), note: 'Added' }; };

  /** Siri's "what's next": the focus and the first few things to do. */
  KEPhone.whatsNext = function (S, today) {
    var NA = globalThis.NA, due = NA.openTodos(S, today).filter(function (t) { return t.due && t.due <= today; });
    var seen = {}, list = due.concat(KEPhone.actions(S, today).next_five).filter(function (t) { if (seen[t.id]) return false; seen[t.id] = 1; return true; });
    return { titles: list.slice(0, 3).map(function (t) { return NA.plainText(t.title || ''); }), more: Math.max(0, list.length - 3) };
  };
})();
