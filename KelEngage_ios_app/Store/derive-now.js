/* What to do now, the evening, search, what fits, patterns and the race goal (the critic recommendations Kel approved
 * 2027-01-02). All read only but the saves at the end, and every number is counted from Kel's own entries by Engage web's
 * rules; no AI. Loaded after derive-tasks.js. */
(function () {
  var g = globalThis, DAY_NAMES = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  function isDay(d) { return /^\d{4}-\d{2}-\d{2}$/.test(d || ''); }
  function weekday(d) { return new Date(d + 'T12:00:00Z').getUTCDay(); }
  function avg(list) { return list.length ? list.reduce(function (a, b) { return a + b; }, 0) / list.length : 0; }
  function cal(n) { return Math.round(n).toLocaleString('en-US'); }
  function count(n, one) { return n + ' ' + one + (n === 1 ? '' : 's'); }
  function mins(n) { n = Math.round(n); var h = Math.floor(n / 60), m = n % 60; return (h ? h + ' hr' : '') + (h && m ? ' ' : '') + (m || !h ? m + ' min' : ''); }
  function live(S) { return (S.entries || []).filter(function (e) { return e && !e.deleted; }); }
  function clock(m) { var h = Math.floor(m / 60) % 24, r = m % 60; return ((h % 12) || 12) + ':' + (r < 10 ? '0' : '') + r + (h < 12 ? ' AM' : ' PM'); }

  // ---------- Now ----------
  /* One thing to do now, and why; then the rest of the day in order with the minutes it adds up to. arg: {minute: minutes
   * after midnight, busy: [[from, to]] (today's events, null when there's no calendar), skipped: [ids], first: id or null,
   * moved: [ids] Kel moved to a later day today: they wait for it, even in Next Action}. */
  KEPhone.now = function (S, today, arg) {
    var NA = g.NA, KH = g.KH, a = JSON.parse(arg || '{}'), now = a.minute || 0, skipped = a.skipped || [], moved = a.moved || [], END = 21 * 60;
    var busy = (a.busy || []).filter(function (b) { return b[1] > now; }).sort(function (x, y) { return x[0] - y[0]; });
    var next = busy.filter(function (b) { return b[0] > now; })[0], inEvent = busy.some(function (b) { return b[0] <= now; });
    var free = a.busy && next && !inEvent ? next[0] - now : null;
    var ids = {}, list = [];
    function add(t, p, why) { if (!ids[t.id]) { ids[t.id] = 1; list.push({ t: t, p: p, why: why }); } }
    var open = NA.openTodos(S, today), due = KEPhone.byPriority(NA.dueFirst(open), function (t) { return KEPhone.priority(S, t); }).filter(function (t) { return isDay(t.due) && t.due <= today; });
    due.forEach(function (t) { add(t, null, t.due < today ? 'Past due' : 'Due today'); });
    NA.nextFive(S).filter(function (x) { return !(moved.indexOf(x.task.id) >= 0 && isDay(x.task.due) && x.task.due > today); }).forEach(function (x) { add(x.task, x.project, 'In your Next Action'); });
    var first = a.first ? NA.byId(S.tasks || [], a.first) : null;
    if (first && NA.isLive(first) && NA.isOpen(first) && first.status !== 'done') {
      list = list.filter(function (x) { return x.t.id !== first.id; });
      ids[first.id] = 1;
      list.unshift({ t: first, p: first.project_id ? NA.byId(S.projects || [], first.project_id) : null, why: 'You picked this to do first' });
    }
    function fits(x) { return free === null || !(x.t.minutes > 0) || x.t.minutes <= free; }
    var left = list.filter(function (x) { return skipped.indexOf(x.t.id) < 0; });
    if (!left.length) left = list;
    var chosen = first && left[0] && left[0].t.id === first.id ? left[0] : left.filter(fits)[0] || left[0], pick = null;
    if (chosen) {
      var m = chosen.t.minutes > 0 ? chosen.t.minutes : null, why = chosen.why + '.';
      var until = free !== null ? 'you’re free until ' + clock(next[0]) : '';
      if (m) why += ' Takes ' + mins(m) + (until && m <= free ? ', and ' + until : '') + '.';
      else if (until) why += ' ' + until.charAt(0).toUpperCase() + until.slice(1) + '.';
      if (m && free !== null && m > free) why += ' It won’t fit before ' + clock(next[0]) + ', so make a start.';
      pick = { id: chosen.t.id, why: why };
    }
    var week = KH.planWeek.currentWeek(planFile(S, NA, KH), today), entries = live(S), minutes = 0, untimed = 0;
    list.forEach(function (x) { if (x.t.minutes > 0) minutes += x.t.minutes; else untimed++; });
    (week ? week.items : []).forEach(function (it) { if (it.day === today && !it.skipped && !KH.planWeek.isItemDone(it, entries)) minutes += +it.durationMin || 0; });
    // What's left of the day until 9 PM, without the events. Two that overlap count once.
    var room = Math.max(0, END - now), at = now;
    busy.forEach(function (b) { var from = Math.max(at, b[0]), to = Math.min(END, b[1]); if (to > from) { room -= to - from; at = to; } });
    minutes = Math.round(minutes);
    var rest = minutes - (pick && chosen.t.minutes > 0 ? Math.round(chosen.t.minutes) : 0);
    return { pick: pick, order: list.map(function (x) { return x.t.id; }), minutes: minutes, then_minutes: rest, untimed: untimed,
      too_full: now < END && minutes > room ? 'About ' + mins(minutes) + ' to do, and ' + (room ? mins(room) : 'no time') + ' free before 9 PM. Something can wait.' : null };
  };
  /* The Mind games of the day, for Do Today. */
  KEPhone.mindToday = function (S, today) {
    var d = g.NA.mindDay(S, today), left = d.games.filter(function (x) { return !x.result; }).map(function (x) { return x.name; });
    return { done: d.done, total: d.games.length, left: left };
  };

  // ---------- typing shortcuts ----------
  /* "call dentist tomorrow 10 min": a day and a time at the end of what Kel typed, for a button each to check. */
  KEPhone.readTodo = function (S, today, arg) {
    var NA = g.NA, full = String(arg || '').replace(/\s+/g, ' ').trim(), t = full, out = { title: full, due: null, minutes: null };
    var MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
    function cut(re, use) {
      var m = re.exec(t); if (!m || !m.index) return false;
      var v = use(m); if (v === null) return false;
      t = t.slice(0, m.index).trim(); return true;
    }
    function day() {
      return cut(/[\s,]+(?:due |by |on |for )?(today|tonight|tomorrow|tmrw)$/i, function (m) { out.due = /^to(day|night)/i.test(m[1]) ? today : NA.addDays(today, 1); }) ||
        cut(/[\s,]+(?:due |by |on |for )?(next |this )?(sun|mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?)(day)?$/i, function (m) {
          // "sat" and "sun" alone are ordinary words; "on sat" and "saturday" are days.
          if (!m[3] && !m[1] && !/(due|by|on|for) /i.test(m[0])) return null;
          var want = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'].indexOf(m[2].slice(0, 3).toLowerCase()), n = (want - weekday(today) + 7) % 7 || 7;
          if (/next/i.test(m[1] || '') && n < 7 && want !== 0 && want > weekday(today) && weekday(today) !== 0) n += 7;
          out.due = NA.addDays(today, n);
        }) ||
        cut(/[\s,]+next week$/i, function () { out.due = NA.addDays(today, 7); }) ||
        cut(/[\s,]+in (\d{1,2}|a|one|two|three) (day|week)s?$/i, function (m) {
          var n = { a: 1, one: 1, two: 2, three: 3 }[m[1].toLowerCase()] || +m[1]; if (!n) return null;
          out.due = NA.addDays(today, n * (/week/i.test(m[2]) ? 7 : 1));
        }) ||
        cut(/[\s,]+(?:due |by |on |for )?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]* (\d{1,2})(?:st|nd|rd|th)?$/i, function (m) {
          var two = function (n) { return (n < 10 ? '0' : '') + n; }, md = '-' + two(MONTHS.indexOf(m[1].toLowerCase()) + 1) + '-' + two(+m[2]), d = today.slice(0, 4) + md;
          if (d < today) d = (+today.slice(0, 4) + 1) + md;
          if (isNaN(new Date(d + 'T12:00:00Z')) || NA.addDays(d, 0) !== d) return null;
          out.due = d;
        });
    }
    function time() {
      return cut(/[\s,]+(?:for |takes )?(\d{1,3}(?:\.5)?|an?|half an) ?(m|mins?|minutes?|h|hrs?|hours?)$/i, function (m) {
        var n = /^half/i.test(m[1]) ? 0.5 : /^an?$/i.test(m[1]) ? 1 : +m[1]; n = Math.round(/^h/i.test(m[2]) ? n * 60 : n);
        if (!(n >= 1 && n <= 1440)) return null;
        out.minutes = n;
      });
    }
    for (var i = 0; i < 2; i++) { if (!out.due) day(); if (!out.minutes) time(); }
    out.title = t;
    return out;
  };

  // ---------- search everything ----------
  /* Every word, in any order, in to-dos, steps, projects, waiting, done things, food, recipes and exercise. The journal and
   * everything else in Soul stay out (Kel's No to journal search): nothing here reads a soul_ collection. */
  KEPhone.search = function (S, today, arg) {
    var NA = g.NA, plain = function (s) { return String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase(); };
    var words = plain(arg).split(/\s+/).filter(Boolean), MAX = 20;
    function hit() { var all = plain(Array.prototype.join.call(arguments, ' ')); return words.every(function (w) { return all.indexOf(w) >= 0; }); }
    /** Where it was found, when it isn't in the title. */
    function where(title, notes, name) {
      if (hit(title)) return '';
      var flat = NA.plainText(String(notes || '')).replace(/\s+/g, ' '), i = -1;
      words.some(function (w) { i = plain(title).indexOf(w) < 0 ? plain(flat).indexOf(w) : -1; return i >= 0; });
      if (i < 0) return '';
      var from = Math.max(0, i - 20), bit = flat.slice(from, i + 40).trim();
      return name + ': ' + (from ? '…' : '') + bit + (i + 40 < flat.length ? '…' : '');
    }
    var out = { tasks: [], waiting: [], projects: [], done: [], food: [], recipes: [], exercise: [] };
    if (!words.length) return out;
    function byNew(k) { return function (a, b) { return a[k] < b[k] ? 1 : a[k] > b[k] ? -1 : 0; }; }
    var waits = {}; NA.activeWaiting(S).forEach(function (w) { waits[w.task_id] = 1; });
    (S.tasks || []).forEach(function (t) {
      if (!t || !NA.isLive(t)) return;
      var p = t.project_id ? NA.byId(S.projects || [], t.project_id) : null, steps = NA.checklistOf(t).map(function (c) { return c.text; }).join(' · '), more = (t.notes || '') + ' ' + steps;
      if (!hit(t.title, more, p ? p.name : '')) return;
      if (t.status === 'done') { out.done.push({ id: t.id, title: NA.plainText(t.title || ''), day: t.done_at ? NA.localDate(t.done_at) : '', detail: p ? p.name || '' : '' }); return; }
      if (waits[t.id] || (p && ['done', 'archived'].indexOf(p.status) >= 0)) return;
      out.tasks.push({ id: t.id, title: NA.plainText(t.title || ''), day: isDay(t.due) ? t.due : '', detail: [p ? p.name : '', t.minutes > 0 ? mins(t.minutes) : '', where(t.title, more, 'Notes')].filter(Boolean).join(' · ') });
    });
    var w = KEPhone.waiting(S, today);
    out.waiting = w.soon.concat(w.later).filter(function (r) { return hit(r.person, r.task, r.project || ''); });
    (S.projects || []).forEach(function (p) {
      if (!p || p.status === 'archived') return;
      var d = (S.docs || []).filter(function (x) { return x && x.kind === 'design' && x.project_id === p.id; })[0], text = ((d && d.sections) || []).map(function (s) { return (s.title || '') + ' ' + (s.text || ''); }).join(' ');
      if (hit(p.name, text)) out.projects.push({ id: p.id, title: p.name || '', day: '', detail: where(p.name, text, 'Design') || (p.status && p.status !== 'active' ? { done: 'Closed', parked: 'Parked' }[p.status] || '' : '') });
    });
    live(S).forEach(function (e) {
      if (e.type === 'meal' && hit(e.description, (e.items || []).map(function (i) { return i.name; }).join(' '))) out.food.push({ id: e.id, title: e.description || 'Meal', day: e.date, detail: cal(+e.calories || 0) + ' cal' });
      if (e.type === 'exercise' && hit(e.activity, e.note)) {
        var u = NA.healthUnits(S.meta);
        out.exercise.push({ id: e.id, title: e.activity || 'Exercise', day: e.date, detail: [+e.distanceKm > 0 ? g.KH.runs.formatDistance(+e.distanceKm, u) : '', Math.round(+e.durationMin || 0) + ' min'].filter(Boolean).join(' · ') });
      }
    });
    NA.recipesList(S, '').forEach(function (r) { if (hit(r.name, (r.tags || []).join(' '), (r.ingredients || []).join(' '))) out.recipes.push({ id: r.id, title: r.name || 'Recipe', day: '', detail: cal(+(r.per_serving || {}).calories || 0) + ' cal' }); });
    ['done', 'food', 'exercise'].forEach(function (k) { out[k].sort(byNew('day')); });
    Object.keys(out).forEach(function (k) { out[k] = out[k].slice(0, MAX); });
    return out;
  };

  // ---------- what fits ----------
  /* Calories and protein left today, and the recipes that fit, the most protein first; today's planned meals on top. */
  KEPhone.whatFits = function (S, today) {
    var NA = g.NA, day = KEPhone.day(S, today, today), bars = day.progress;
    if (!bars || !(bars[0].target > 0)) return { has_target: false, calories: 0, protein: 0, recipes: [] };
    var left = Math.round(bars[0].target - bars[0].consumed), protein = Math.round(bars[1].target - bars[1].consumed);
    var planned = {};
    ((KEPhone.mealPlan(S, today) || {}).days || []).forEach(function (d) { d.meals.forEach(function (m) { if (m.recipe_id && !m.logged && !planned[m.recipe_id]) planned[m.recipe_id] = d.day; }); });
    var n = NA.recipeLogCounts(S), fit = NA.recipesList(S, '').map(function (r) {
      var ps = r.per_serving || {};
      return { id: r.id, name: r.name || 'Recipe', calories: Math.round(+ps.calories || 0), protein: Math.round(+ps.protein || 0), planned: planned[r.id] || null, logged: n[r.id] || 0 };
    }).filter(function (r) { return r.calories > 0 && r.calories <= left; });
    function rank(r) { return (r.planned === today ? 1000 : 0) + Math.min(r.protein, Math.max(0, protein)); }
    fit.sort(function (a, b) { return rank(b) - rank(a) || b.logged - a.logged || (a.name < b.name ? -1 : 1); });
    return { has_target: true, calories: left, protein: protein, recipes: fit.slice(0, 10).map(function (r) { return { id: r.id, name: r.name, calories: r.calories, protein: r.protein, leaves: left - r.calories, planned: r.planned }; }) };
  };

  // ---------- patterns ----------
  /* Findings, each with the count behind it and at most one thing to do. A difference that is small, or rests on a few days,
   * isn't said: these are counts of what happened, not causes. */
  KEPhone.patterns = function (S, today) {
    var NA = g.NA, KH = g.KH, P = KH.planWeek, out = [], from = NA.addDays(today, -56), entries = live(S), counted = NA.countedEntries(S, []).filter(function (e) { return e.date >= from && e.date < today; });
    function find(group, text, detail, action, bars) { out.push({ id: group + out.length, group: group, text: text, detail: detail, action: action || null, bars: bars || [] }); }
    // Workouts planned on each weekday, and how many were done.
    var file = planFile(S, NA, KH), days = {}, tot = [0, 0];
    if (file) {
      var cur = P.currentWeek(file, today), weeks = P.previousWeeks(file, cur ? cur.weekStart : NA.addDays(today, 1), 8).concat(cur ? [cur] : []), by = {};
      weeks.forEach(function (w) { w.items.forEach(function (it) { if (it.day < today && it.day >= from && !it.skipped) by[it.day] = by[it.day] || P.isItemDone(it, entries); }); });
      Object.keys(by).forEach(function (d) { var k = weekday(d); days[k] = days[k] || [0, 0]; days[k][1]++; tot[1]++; if (by[d]) { days[k][0]++; tot[0]++; } });
      var low = Object.keys(days).filter(function (k) { return days[k][1] >= 4; }).sort(function (a, b) { return days[a][0] / days[a][1] - days[b][0] / days[b][1]; })[0];
      if (low !== undefined) {
        var r = days[low][0] / days[low][1], others = (tot[0] - days[low][0]) / Math.max(1, tot[1] - days[low][1]);
        if (r <= 0.6 && others - r >= 0.2) find('Training', DAY_NAMES[low] + ' is the workout you miss most.', days[low][0] + ' of ' + days[low][1] + ' done on ' + DAY_NAMES[low] + 's · ' + (tot[0] - days[low][0]) + ' of ' + (tot[1] - days[low][1]) + ' on other days', 'training');
      }
    }
    // Food: weekends against weekdays, and days with a workout against days without.
    var food = {}, moved = {};
    counted.forEach(function (e) {
      if (e.type === 'meal') food[e.date] = (food[e.date] || 0) + (+e.calories || 0);
      if (e.type === 'exercise' && +e.durationMin >= 15) moved[e.date] = 1;
    });
    var logged = Object.keys(food).filter(function (d) { return food[d] >= 800; }), end = function (d) { var k = weekday(d); return k === 0 || k === 6; }, eaten = function (d) { return food[d]; };
    var we = logged.filter(end), wd = logged.filter(function (d) { return !end(d); });
    if (we.length >= 4 && wd.length >= 8) {
      var diff = avg(we.map(eaten)) - avg(wd.map(eaten));
      if (Math.abs(diff) >= 100) find('Food', 'Weekends run about ' + cal(Math.round(Math.abs(diff) / 10) * 10) + ' cal ' + (diff > 0 ? 'higher' : 'lower') + ' than weekdays.', count(we.length, 'weekend day') + ' · ' + count(wd.length, 'weekday'), diff > 0 ? 'meals' : null,
        [1, 2, 3, 4, 5, 6, 0].map(function (k) { return { label: DAY_NAMES[k].slice(0, 3), value: Math.round(avg(logged.filter(function (d) { return weekday(d) === k; }).map(eaten))) }; }));
    }
    var on = logged.filter(function (d) { return moved[d]; }), off = logged.filter(function (d) { return !moved[d]; });
    if (on.length >= 6 && off.length >= 6) {
      var gap = avg(on.map(eaten)) - avg(off.map(eaten));
      if (Math.abs(gap) >= 150) find('Food', 'You eat about ' + cal(Math.round(Math.abs(gap) / 10) * 10) + ' cal ' + (gap > 0 ? 'more' : 'less') + ' on days you exercise.', count(on.length, 'exercise day') + ' · ' + count(off.length, 'other day'));
    }
    // Mind: how each game has moved, and on days with exercise.
    var best = null;
    NA.MIND_GAMES.forEach(function (gm) {
      var p = NA.mindProgress(S, gm.id, today), plays = (S.mind || []).filter(function (x) { return x && x.game === gm.id && x.date >= from && x.date < today && typeof x.score === 'number'; });
      if (p.plays >= 10 && p.change !== null && Math.abs(p.change) >= 0.5) find('Mind', 'Your ' + gm.name + ' average is ' + (p.change > 0 ? 'up ' : 'down ') + Math.abs(Math.round(p.change * 10) / 10) + ' since the first week.', count(p.plays, 'play'), p.change < 0 ? 'mind' : null);
      var yes = plays.filter(function (x) { return moved[x.date]; }).map(function (x) { return x.score; }), no = plays.filter(function (x) { return !moved[x.date]; }).map(function (x) { return x.score; });
      if (yes.length >= 8 && no.length >= 8) { var d = avg(yes) - avg(no); if (Math.abs(d) >= 0.5 && (!best || Math.abs(d) > Math.abs(best.d))) best = { d: d, gm: gm, yes: yes, no: no }; }
    });
    if (best) find('Mind', 'You score ' + (best.d > 0 ? 'higher' : 'lower') + ' at ' + best.gm.name + ' on days you exercise.', (Math.round(avg(best.yes) * 10) / 10) + ' on ' + count(best.yes.length, 'exercise day') + ' · ' + (Math.round(avg(best.no) * 10) / 10) + ' on ' + count(best.no.length, 'other day'));
    // When things get done.
    var done = (S.log || []).filter(function (l) { return l && l.ts && !l.undone && (l.kind || 'done') === 'done' && NA.localDate(l.ts) >= from; }), per = [0, 0, 0, 0, 0, 0, 0];
    done.forEach(function (l) { per[weekday(NA.localDate(l.ts))]++; });
    if (done.length >= 30) {
      var top = per.indexOf(Math.max.apply(null, per));
      if (per[top] >= 1.5 * done.length / 7) find('Tasks', 'You finish the most on ' + DAY_NAMES[top] + 's.', per[top] + ' of ' + count(done.length, 'thing') + ' in eight weeks', 'week',
        [1, 2, 3, 4, 5, 6, 0].map(function (k) { return { label: DAY_NAMES[k].slice(0, 3), value: per[k] }; }));
    }
    return out;
  };
  /* The Weekly Review's one suggestion, to accept with a tap: the next step of the project left longest, or the to-do that has
   * been past due longest, put in Next Action. Null when nothing needs saying. */
  KEPhone.weekSuggestion = function (S, today) {
    var NA = g.NA; if (NA.nextFive(S).length >= NA.NEXT_MAX) return null;
    var quiet = (S.projects || []).filter(function (p) { return p && (p.status || 'active') === 'active'; }).map(function (p) { return { p: p, weeks: NA.quietWeeks(S, p, today) || 0, t: NA.nextActionOf(S, p.id) }; })
      .filter(function (x) { return x.weeks >= 2 && x.t && !NA.isPinned(S, x.t.id); }).sort(function (a, b) { return b.weeks - a.weeks; })[0];
    if (quiet) return { id: quiet.t.id, text: 'Nothing has been checked off in ' + (quiet.p.name || 'a project') + ' for ' + count(quiet.weeks, 'week') + '.', offer: 'Put “' + NA.plainText(quiet.t.title || '') + '” in Next Action' };
    var late = NA.overdueTodos(S, today).filter(function (t) { return t.due <= NA.addDays(today, -7) && !NA.isPinned(S, t.id); }).sort(function (a, b) { return a.due < b.due ? -1 : 1; })[0];
    return late ? { id: late.id, text: '“' + NA.plainText(late.title || '') + '” has been past due for ' + count(NA.daysBetween(late.due, today), 'day') + '.', offer: 'Put it in Next Action' } : null;
  };

  // ---------- race goal ----------
  /* A race from Training's goals: how far along, this week, and the next long run. Runs are the entries with a distance. */
  KEPhone.race = function (S, today, arg) {
    var NA = g.NA, KH = g.KH, R = KH.runs, P = KH.planWeek, u = NA.healthUnits(S.meta), file = planFile(S, NA, KH);
    var goal = ((file && file.goals) || []).filter(function (x) { return x.id === arg; })[0]; if (!goal) return null;
    var words = (goal.name + ' ' + (goal.detail || '')).toLowerCase(), km = null, m;
    if ((m = /(\d+(?:\.\d+)?)\s*(mi|miles?|k|km|kilometers?)\b/.exec(words))) km = /^m/.test(m[2]) ? +m[1] * 1.609344 : +m[1];
    else if (/half[ -]?marathon/.test(words)) km = 21.0975; else if (/marathon/.test(words)) km = 42.195;
    function show(v) { return Math.round(R.displayDistance(v, u) * 10) / 10; }
    var all = R.runsOf(NA.countedEntries(S, []).filter(function (e) { return e.date <= today && /run|jog/i.test(e.activity || ''); })), ws = P.weekStartFor(today), recent = all.filter(function (e) { return e.date >= NA.addDays(today, -41); });
    function sum(list) { return list.reduce(function (t, e) { return t + (+e.distanceKm || 0); }, 0); }
    function week(k) { var a = NA.addDays(ws, -7 * k), b = NA.addDays(a, 7); return sum(all.filter(function (e) { return e.date >= a && e.date < b; })); }
    var lastLong = R.longestRun(all.filter(function (e) { return e.date >= NA.addDays(today, -365); })), base = R.longestRun(recent), left = isDay(goal.date) ? NA.daysBetween(today, goal.date) : null, next = null, note = null;
    if (left !== null && left >= 0 && left <= 14) note = 'Two weeks or less to go. Keep long runs short now and arrive rested.';
    else if (base && (left === null || left > 14)) {
      var step = 0.5, aim = Math.ceil(R.displayDistance(+base.distanceKm, u) * 1.07 / step) * step, cap = km ? Math.ceil(R.displayDistance(km, u) * 2) / 2 : null;
      if (cap && aim > cap) aim = cap;
      // The plan's longest run still to come this week, else the next Saturday.
      var w = file ? P.currentWeek(file, today) : null, planned = (w ? w.items : []).filter(function (it) { return it.day >= today && !it.skipped && R.takesDistance(it.activity) && !P.isItemDone(it, live(S)); }).sort(function (a, b) { return (b.durationMin || 0) - (a.durationMin || 0); })[0];
      next = { day: planned ? planned.day : NA.addDays(today, (6 - weekday(today) + 7) % 7), distance: aim, meters: R.distanceToKm(aim, u) * 1000, planned: !!planned };
    }
    return { name: goal.name, day: isDay(goal.date) ? goal.date : null, days_left: left, unit: R.distanceUnitLabel(u), goal: km ? show(km) : null, longest: lastLong ? show(+lastLong.distanceKm) : null, longest_day: lastLong ? lastLong.date : null,
      week: show(week(0)), last_week: show(week(1)), next: next, note: note, weeks: [7, 6, 5, 4, 3, 2, 1, 0].map(function (k) { return { date: NA.addDays(ws, -7 * k), value: show(week(k)) }; }) };
  };

  // ---------- saves ----------
  /* Several to-dos to one day (Do Tomorrow, Still Open). Undo is overdue_undo with the days they had. */
  BODY.due_set = function (S, today, a, NA) {
    var ops = [], n = 0; if (!isDay(a.data.day)) throw new Error('Pick a day.');
    a.data.ids.forEach(function (id) {
      var t = NA.byId(S.tasks || [], id); if (!t || !NA.isLive(t) || t.status === 'done') return;
      if (t.project_id) throw new Error('Project steps don’t have a due day.');
      var more = NA.dueOps(S, id, a.data.day, a.now); if (more.length) n++;
      ops = ops.concat(more);
    });
    var to = a.data.day === NA.addDays(today, 1) ? 'tomorrow' : a.data.day === today ? 'today' : g.KH.dates.dayLabel(a.data.day, today);
    return { ops: ops, note: n === 1 ? 'Moved to ' + to : n + ' moved to ' + to };
  };
  BODY.took = function (S, today, a, NA) {
    var t = NA.byId(S.tasks || [], a.id); if (!t) return { ops: [], note: '' };
    return { ops: NA.setTook(S, a.id, a.data.minutes, a.now), note: 'Took ' + mins(a.data.minutes) };
  };
  /* One thing being worked on is this month's focus; picking another moves it, and the next month starts without one. */
  KEPhone.monthFocus = function (S, today) {
    var x = g.NA.soulFocusList(S, 'active').filter(function (f) { return f.month === today.slice(0, 7); })[0];
    return { id: x ? x.id : null, text: x ? x.text || '' : '' };
  };
  BODY.soul_month = function (S, today, a, NA) {
    var month = today.slice(0, 7), ops = [], it = NA.byId(S.soul_focus || [], a.id);
    if (!it || (it.status || 'active') !== 'active') throw new Error('That isn’t on your Working On list anymore.');
    (S.soul_focus || []).forEach(function (f) {
      if (!f) return;
      if (f.id === a.id ? (f.month === month) !== !!a.data.on : a.data.on && f.month === month) ops.push(NA.upd('soul_focus', f.id, { month: f.id === a.id && a.data.on ? month : null, updated: a.now }));
    });
    return { ops: ops, note: a.data.on ? 'This month’s focus' : 'No longer this month’s focus' };
  };
})();
