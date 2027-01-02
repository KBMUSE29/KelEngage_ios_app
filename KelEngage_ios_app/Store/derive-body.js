/* What the iPhone's Body, Mind and Briefing screens show, worked out by Engage web's own rules (NA and KH, from
 * engage-rules.js), so the phone and the web app give the same numbers. Read only: nothing here returns ops (saves go
 * through KEPhone.save in derive-actions.js). S is the state the web app builds; today is YYYY-MM-DD. Loaded after
 * derive-actions.js, which defines KEPhone. */
(function () {
  var g = globalThis;
  function NA() { return g.NA; }
  function KH() { return g.KH; }
  function units(S) { return NA().healthUnits(S.meta); }
  function fw(S, kg) { return KH().units.formatWeight(kg, units(S)); }
  function hour(e) { var d = e.createdAt ? new Date(e.createdAt) : null; return d && !isNaN(d) ? d.getHours() : null; }
  function clock(e) {
    var d = e.createdAt ? new Date(e.createdAt) : null; if (!d || isNaN(d)) return '';
    var h = d.getHours(), m = d.getMinutes();
    return ((h % 12) || 12) + ':' + (m < 10 ? '0' : '') + m + (h < 12 ? ' AM' : ' PM');
  }
  function num(v) { return typeof v === 'number' && isFinite(v) ? v : 0; }

  /* One day of Logger (Body › Logger): targets, the weigh-ins, food by part of the day, and exercise. arg: the day. */
  KEPhone.day = function (S, today, arg) {
    var day = /^\d{4}-\d{2}-\d{2}$/.test(arg || '') && arg <= today ? arg : today;
    var view = NA().dayView(S, day, null), list = view.counted, settings = NA().healthSettings(S.meta);
    var progress = null, shares = null;
    if (settings) {
      var tot = KH().totals.computeDailyTotals(list), p = KH().targetProgress.computeTargetProgress(tot, settings);
      function bar(name, x, unit) { return { name: name, unit: unit, consumed: x.consumed, target: x.target, remaining: x.remaining, percent: x.percent, exceeded: !!x.exceeded }; }
      progress = [bar('Calories', p.calories, ''), bar('Protein', p.protein, 'g'), bar('Carbs', p.carbs, 'g'), bar('Fat', p.fat, 'g')];
      shares = KH().totals.macroShares(tot);
    }
    var food = list.filter(function (e) { return e.type === 'meal'; }).slice()
      .sort(function (a, b) { return String(a.createdAt || '') < String(b.createdAt || '') ? -1 : String(a.createdAt || '') > String(b.createdAt || '') ? 1 : 0; });
    var parts = [{ name: 'Morning', meals: [] }, { name: 'Midday', meals: [] }, { name: 'Evening', meals: [] }];
    food.forEach(function (e) {
      var h = hour(e), i = h === null ? 1 : h < 11 ? 0 : h < 16 ? 1 : 2, rc = NA().recipeOfEntry ? NA().recipeOfEntry(S, e) : null;
      parts[i].meals.push({ id: e.id, name: e.description || 'Meal', time: clock(e), calories: num(e.calories), protein: num(e.protein), carbs: num(e.carbs), fat: num(e.fat), recipe_id: rc ? rc.id : null,
        items: (Array.isArray(e.items) ? e.items : []).map(function (it) {
          return { name: String(it.name || ''), quantity: String(it.quantity || ''), calories: it.calories == null ? null : num(it.calories),
            p: it.p == null ? null : num(it.p), c: it.c == null ? null : num(it.c), f: it.f == null ? null : num(it.f), foodId: it.foodId || null };
        }) });
    });
    parts = parts.filter(function (p) { return p.meals.length; }).map(function (p) {
      return { name: p.name, meals: p.meals, calories: Math.round(p.meals.reduce(function (n, m) { return n + m.calories; }, 0)), protein: Math.round(p.meals.reduce(function (n, m) { return n + m.protein; }, 0)) };
    });
    var exercise = list.filter(function (e) { return e.type === 'exercise'; }).map(function (e) {
      var u = NA().healthUnits(S.meta), km = +e.distanceKm > 0 ? KH().runs.displayDistance(+e.distanceKm, u) : null;
      return { id: e.id, name: e.activity || 'Exercise', minutes: num(e.durationMin), calories: num(e.caloriesBurned), source: e.source || '',
        note: e.note || '', distance: km == null ? null : Math.round(km * 100) / 100, takes_distance: KH().runs.takesDistance(e.activity || '') };
    });
    var weights = list.filter(function (e) { return e.type === 'weight'; }).map(function (e) {
      return { id: e.id, text: fw(S, e.kg), value: Math.round(KH().units.displayWeight(e.kg, NA().healthUnits(S.meta)) * 10) / 10, note: e.note || '' };
    });
    return {
      day: day, label: KH().dates.dayLabel(day, today), is_today: day === today, has_targets: !!settings,
      progress: progress, shares: shares, food: parts, food_count: food.length, exercise: exercise, weights: weights,
      weight_unit: KH().units.weightUnitLabel(NA().healthUnits(S.meta)), distance_unit: KH().runs.distanceUnitLabel(NA().healthUnits(S.meta)),
      exercise_minutes: Math.round(exercise.reduce(function (n, e) { return n + e.minutes; }, 0)),
      exercise_calories: Math.round(exercise.reduce(function (n, e) { return n + e.calories; }, 0))
    };
  };

  /* Today's own screen, from the store instead of the snapshot Kel Engage sends while open: the to-dos (as the work
   * snapshot lists them), calories against the target (as Logger counts them) and today's training. */
  KEPhone.today = function (S, today) {
    var d = KEPhone.day(S, today, today), w = KEPhone.training(S, today), cal = d.progress ? d.progress[0] : null;
    var eaten = d.food.reduce(function (n, p) { return n + p.meals.reduce(function (m, x) { return m + x.calories; }, 0); }, 0);
    var todayPlan = w.days.filter(function (x) { return x.is_today; })[0];
    return {
      todos: NA().openTodos(S, today).map(function (t) {
        return { id: t.id, title: NA().plainText(t.title || ''), minutes: typeof t.minutes === 'number' && t.minutes > 0 ? Math.round(t.minutes) : null, project: null,
          due: /^\d{4}-\d{2}-\d{2}$/.test(t.due || '') ? t.due : null };
      }),
      calories: { eaten: Math.round(eaten), target: cal ? cal.target : null },
      // A workout Kel skipped on the web (2026.12.24-2) says so; it isn't done and Done still logs it.
      plan: todayPlan ? todayPlan.items.map(function (it) { return { id: it.id, activity: it.activity, detail: [it.detail, it.skipped ? 'Skipped' : ''].filter(Boolean).join(' · ') || null, done: it.done }; }) : [],
      // The Recent list + Meal shows (the week before today), as the snapshot sends it.
      recent: KH().recentMeals.listRecentMeals((S.entries || []).filter(function (e) { return e && !e.deleted; }), today).slice(0, 30).map(function (r) {
        return { key: r.key, name: r.latest.description.trim(), calories: Math.round(r.usual.calories) };
      })
    };
  };

  /* Soul from the store (soul_* reach a phone only when Kel gave it the Soul permission; otherwise all is empty).
   * The Working on list, today's practice, past Talk it through sessions and the journal's days (date, first line and
   * a link to the day's Google Doc; the journal text itself stays in Drive). */
  KEPhone.soul = function (S, today) {
    var R = NA(), les = R.lessonToday(S, today);
    var focus = function (st) { return R.soulFocusList(S, st).map(function (x) { return { id: x.id, text: x.text || '', updated: (x.updated || '').slice(0, 10) }; }); };
    var done = focus('done').concat(focus('dropped')).sort(function (a, b) { return a.updated < b.updated ? 1 : -1; }).slice(0, 10);
    return {
      allowed: Array.isArray(S.soul_focus) || Array.isArray(S.soul_sessions) || Array.isArray(S.soul_journal_index) || Array.isArray(S.soul_curriculum),
      focus: focus('active'), finished: done,
      practice: les ? { title: les.week.title || '', text: les.week.practice || '', done: les.done } : null,
      sessions: R.soulSessions(S).slice(0, 30).map(function (x) {
        return { id: x.id, date: x.date || (x.created || '').slice(0, 10), mood: x.mood || null, mood_label: x.mood ? R.MOODS[x.mood] || '' : '', summary: x.summary || '' };
      }),
      journal: R.journalIndex(S).slice(0, 60).map(function (x) {
        var link = x.drive_file_id ? R.journalLink(x.drive_file_id) : (/^https:\/\//.test(x.link || '') ? x.link : null);
        return { id: x.id, date: x.date || '', first_line: x.first_line || '', entries: x.entries || 1, link: link };
      })
    };
  };

  /* Mind › Card Palace (read on the phone; building the palace and playing it stay on the web): the primary palace's
   * level and best runs, its route (floors and rooms in order, five spots each) and the character for every card. */
  KEPhone.palace = function (S) {
    var R = NA(), p = R.palace(S);
    if (!p) return { has: false };
    var level = R.palaceLevel(p), last = R.palaceLastRun(S), n = 0, t = R.palaceBestTime(S, level);
    return {
      has: true, name: R.palaceName(p), level: level, max_level: R.palaceMaxLevel(p), cards: R.palaceLevelCards(p, level),
      best: R.palaceBest(S, level), perfect: R.palacePerfectCount(S, level), best_time: t == null ? null : R.palaceTime(t),
      last: last ? { date: last.date, level: last.level, right: last.right || 0, cards: last.cards || 0, time: last.seconds ? R.palaceTime(last.seconds) : null } : null,
      floors: (p.floors || []).map(function (f) {
        return { id: f.id, name: f.name || '', rooms: R.palaceRooms(p, f.id).map(function (r) {
          var first = 0; (p.rooms || []).some(function (x, i) { if (x.id === r.id) { first = i * R.PALACE_SPOTS.length + 1; return true; } return false; });
          return { id: r.id, name: r.name || '', type: r.type || 'Room', first: first, last: first + R.PALACE_SPOTS.length - 1 };
        }) };
      }),
      spots: R.PALACE_SPOTS,
      deck: R.palaceDeck().map(function (id) { return { id: id, short: R.palaceCardShort(id), name: R.palaceCardName(id), character: R.palaceCharacter(p, id) }; })
    };
  };

  /* The lists Engage web sends the Companion while it's open (R.workSnapshot plus from-work.js's Health side), built
   * here from the store, so the Watch, Reminders and notifications stay current without Engage web open. */
  KEPhone.snapshot = function (S, today, now) {
    var R = NA(), K = KH(), snap = R.workSnapshot(S, today, now || new Date().toISOString());
    var all = (S.entries || []).filter(function (e) { return e && !e.deleted; }), settings = R.healthSettings(S.meta);
    var eaten = K.totals.computeDailyTotals(R.dayView(S, today, []).counted).calories;
    var w = all.filter(function (e) { return e.type === 'weight' && e.date <= today && K.weight.isPlausibleWeightKg(e.kg); })
      .sort(function (a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : 0; }).pop();
    var t = KEPhone.today(S, today);
    snap.health = {
      today: today, units: R.healthUnits(S.meta),
      calories: { eaten: Math.round(eaten), target: settings ? settings.dailyCalorieTarget : null },
      weight: w ? { date: w.date, kg: Math.round(w.kg * 100) / 100 } : null,
      plan: t.plan, recent: t.recent
    };
    return snap;
  };

  /* + Exercise's sheet, worked out with web's own rules (exercise.js): the activity search, a row from a pick, a row
   * after an edit (calories recomputed from the day's weigh-in unless typed), and the weigh-in note. arg is JSON:
   * {op: 'search', q} | {op: 'pick', name, date} | {op: 'blank', date} | {op: 'update', row, patch, date} |
   * {op: 'rows', rows, date} | {op: 'edit_calories', activity, minutes, date}. */
  KEPhone.exercise = function (S, today, arg) {
    var R = NA(), K = KH(), XR = K.exerciseRows, a = JSON.parse(arg || '{}'), day = a.date || today;
    var w = (S.entries || []).filter(function (e) { return e && e.type === 'weight' && !e.deleted && e.date <= day && K.weight.isPlausibleWeightKg(e.kg); })
      .sort(function (x, y) { return x.date < y.date ? -1 : x.date > y.date ? 1 : 0; }).pop(), kg = w ? w.kg : undefined, u = R.healthUnits(S.meta);
    function out(r) {
      return Object.assign({}, r, { takes_distance: K.runs.takesDistance(r.activity) && r.kind !== 'strength', watch: !!r.watch, distanceKm: r.distanceKm || '' });
    }
    var note = w ? 'Calories are computed from your weigh-in on ' + w.date + ' (' + K.units.formatWeight(w.kg, u) + ') with the MET table. Typing calories keeps yours.'
      : 'Log a weight to have calories computed; until then, type them.';
    var units = { weight: K.units.weightUnitLabel(u), distance: K.runs.distanceUnitLabel(u), imperial: u === 'imperial' };
    if (a.op === 'search') return { hits: K.activities.searchActivities(String(a.q || ''), 8).map(function (x) { return { name: x.name, kind: x.kind }; }) };
    if (a.op === 'pick') { var act = K.activities.findActivity(a.name); return { row: act ? out(XR.rowFromActivity(act, kg)) : null, note: note, units: units }; }
    if (a.op === 'blank') return { row: out(XR.emptyRow(kg)), note: note, units: units };
    if (a.op === 'update') {
      var p = a.patch || {};
      if (p.weight !== undefined) { var n = R.parseNum(String(p.weight)); p.weightKg = String(p.weight).trim() === '' ? '' : isFinite(n) ? String(Math.round(K.units.weightToKg(n, u) * 10) / 10) : a.row.weightKg; delete p.weight; }
      if (p.distance !== undefined) { var dn = R.parseNum(String(p.distance)); p.distanceKm = String(p.distance).trim() === '' ? '' : isFinite(dn) && dn > 0 ? String(K.runs.distanceToKm(dn, u)) : a.row.distanceKm; delete p.distance; }
      var next = Object.keys(p).length === 1 && (p.watch !== undefined || p.distanceKm !== undefined) ? Object.assign({}, a.row, p) : XR.updateRow(a.row, p, kg);
      return { row: out(next), note: note, units: units };
    }
    if (a.op === 'rows') {
      var rows = XR.effectiveRows(a.rows || [], kg);
      return { rows: rows.map(out), note: note, units: units, can_save: XR.canSaveRows(rows) };
    }
    if (a.op === 'edit_calories') {
      var min = R.parseNum(String(a.minutes)), name = String(a.activity || '').trim();
      var c = kg !== undefined && name && min > 0 ? K.metTable.computeCaloriesBurned({ activity: name, durationMin: min, bodyWeightKg: kg }) : 0;
      return { calories: c > 0 ? Math.round(c) : null, units: units };
    }
    throw new Error('Unknown exercise step ' + a.op);
  };

  /* The Companion's estimate, checked again as Engage web checks Claude's answer (KH.estimate.checkEstimate, total rows
   * dropped); null when it isn't a usable estimate. */
  KEPhone.checkEstimate = function (S, today, arg) { return KH().estimate.checkEstimate(JSON.parse(arg || 'null')); };

  /* A meal's items in Change Meal (mealEdit.ts, as Engage web's items editor): a new amount scales an item when both
   * amounts start with a number; removing or adding an item moves each total by the change, so a total Kel typed
   * keeps its own adjustment. arg: {op: 'amount'|'remove'|'add', items, totals, i, quantity, item}. */
  KEPhone.mealItems = function (S, today, arg) {
    var K = KH(), a = JSON.parse(arg || '{}'), before = a.items || [], after = before.slice(), t = a.totals || {};
    function clean(it) {
      var o = { name: String(it.name || '').trim().slice(0, 200), quantity: String(it.quantity || '').trim().slice(0, 200) };
      ['calories', 'p', 'c', 'f'].forEach(function (k) { var v = it[k]; if (v !== null && v !== undefined && v !== '' && isFinite(+v)) o[k] = Math.max(0, +v); });
      if (it.foodId) o.foodId = it.foodId;
      return o;
    }
    before = before.map(clean); after = before.slice();
    if (a.op === 'amount') after[a.i] = K.mealEdit.setItemQuantity(before[a.i], a.quantity);
    else if (a.op === 'remove') after.splice(a.i, 1);
    else if (a.op === 'add') { var it = clean(a.item || {}); if (!it.name) throw new Error('Name the item.'); after.push(it); }
    var totals = K.mealEdit.retotal({ calories: +t.calories || 0, protein: +t.protein || 0, carbs: +t.carbs || 0, fat: +t.fat || 0 }, before, after);
    return { items: after, totals: totals };
  };

  /* Body › Trends: the weight trend against the goal, calories by day against the target, over arg days (30 or 90). */
  KEPhone.trends = function (S, today, arg) {
    var range = +arg === 90 ? 90 : 30, start = KH().dates.addDays(today, -(range - 1)), u = units(S);
    var all = NA().countedEntries(S, []).filter(function (e) { return e.date >= start && e.date <= today; });
    var pts = KH().trends.smoothWeightTrend(KH().trends.dailyWeightPoints(all.filter(function (e) { return e.type === 'weight'; })));
    var hs = NA().healthSettings(S.meta), goal = hs && typeof hs.goalWeightKg === 'number' ? hs.goalWeightKg : null;
    var disp = function (kg) { return KH().units.displayWeight(kg, u); };
    var weight = pts.map(function (p) { return { date: p.date, value: Math.round(disp(p.kg) * 10) / 10, trend: Math.round(disp(p.smoothedKg) * 10) / 10 }; });
    var summary = '', month = '';
    if (pts.length) {
      var last = pts[pts.length - 1];
      summary = fw(S, last.kg) + ' · trend ' + fw(S, last.smoothedKg);
      if (goal !== null) { var d = last.smoothedKg - goal; summary += Math.abs(d) < 0.05 ? ' · at your goal' : ' · ' + fw(S, Math.abs(d)) + (d > 0 ? ' above' : ' below') + ' your goal'; }
      var since = KH().dates.addDays(today, -29), m = pts.filter(function (p) { return p.date >= since; });
      if (m.length > 1) {
        var dk = m[m.length - 1].kg - m[0].kg, dd = disp(m[m.length - 1].kg) - disp(m[0].kg);
        month = 'Last 30 days: ' + (Math.abs(dd) < 0.05 ? 'no change' : (dk < 0 ? 'down ' : 'up ') + fw(S, Math.abs(dk)));
      }
    }
    var meals = all.filter(function (e) { return e.type === 'meal'; }), burned = {};
    all.forEach(function (e) { if (e.type === 'exercise') burned[e.date] = (burned[e.date] || 0) + num(e.caloriesBurned); });
    var cal = KH().trends.dailyNutritionPoints(meals, 'calories').map(function (p) { return { date: p.date, value: p.value, burned: Math.round(burned[p.date] || 0) }; });
    var protein = KH().trends.dailyNutritionPoints(meals, 'protein');
    // Every day with exercise, also one with no meals logged.
    var active = Object.keys(burned).filter(function (d) { return burned[d] > 0; }).sort().map(function (d) { return { date: d, value: Math.round(burned[d]) }; });
    var logged = cal.length, avg = logged ? Math.round(cal.reduce(function (n, p) { return n + p.value; }, 0) / logged) : null;
    function n(v) { return Math.round(v).toLocaleString('en-US'); }
    var target = hs ? hs.dailyCalorieTarget : 0, off = avg === null || !(target > 0) ? null : avg - target, want = hs ? hs.macroTargets.p : 0, met = protein.filter(function (p) { return want > 0 && p.value >= want; }).length;
    return {
      says: {
        calories: avg === null ? '' : 'You averaged ' + n(avg) + ' cal a day' + (off === null ? '' : Math.abs(off) < 25 ? ', right at your target' : ', ' + n(Math.abs(off)) + (off > 0 ? ' over' : ' under') + ' your target') + '.',
        protein: want > 0 && protein.length ? 'You reached your protein target on ' + met + ' of ' + protein.length + (protein.length === 1 ? ' day.' : ' days.') : '',
        burned: active.length ? 'You exercised on ' + active.length + ' of ' + range + ' days.' : ''
      }, active: active,
      range: range, start: start, unit: KH().units.weightUnitLabel(u), weight: weight, goal: goal === null ? null : Math.round(disp(goal) * 10) / 10,
      weight_summary: summary, weight_month: month, calories: cal, protein: protein, calorie_target: hs ? hs.dailyCalorieTarget : null,
      protein_target: hs ? hs.macroTargets.p : null, average_calories: avg, logged_days: logged
    };
  };

  /* Body › Training: this week's plan, day by day, with what's done (a plan item is done when an exercise entry from
   * the plan matches it, as on the web). */
  KEPhone.training = function (S, today) {
    var d = NA().planDoc(S), file;
    if (d) { var f = Object.assign({}, d); delete f.id; delete f.updated; var ok = KH().plan.validatePlanFile(f); file = ok.success ? ok.data : undefined; }
    var P = KH().planWeek, week = file ? P.currentWeek(file, today) : null;
    var entries = (S.entries || []).filter(function (e) { return e && !e.deleted; });
    function isDone(it) { return P.isItemDone(it, entries); }
    function item(it) {
      var parts = [];
      if (it.sets !== undefined) parts.push(it.sets + ' × ' + (it.reps !== undefined ? it.reps : 10));
      if (it.durationMin !== undefined) parts.push(Math.round(it.durationMin) + ' min');
      var done = P.isItemDone(it, entries);
      return { id: it.id, activity: it.activity || '', detail: parts.join(' · '), note: it.note || '', done: done, skipped: !!it.skipped && !done };
    }
    var goals = file && Array.isArray(file.goals) ? file.goals.map(function (gl) { return P.goalItemSummary(gl, today); }) : [];
    if (!week) return { has_plan: !!file, goals: goals, schedule: file && file.goal ? P.scheduleSummary(file.goal) : '', days: [], done: 0, total: 0, earlier: [] };
    var days = KH().plan.planDays(week.weekStart).map(function (day) {
      return { day: day, label: KH().dates.dayLabel(day, today), is_today: day === today, past: day < today, items: week.items.filter(function (it) { return it.day === day; }).map(item) };
    });
    var earlier = P.previousWeeks(file, week.weekStart, 4).filter(function (w) { return w.items.length; }).reverse().map(function (w) {
      var n = workoutDays(w.items, isDone);
      return { start: w.weekStart, done: n.done, total: n.total };
    });
    var all = workoutDays(week.items, isDone);
    return { has_plan: true, goals: goals, schedule: file.goal ? P.scheduleSummary(file.goal) : '', days: days,
      done: all.done, total: all.total, earlier: earlier };
  };

  /* Body › Recipes: the live recipes, most logged first (or A to Z when arg is 'az'), with their tags. */
  KEPhone.recipes = function (S, today, arg) {
    var list = NA().recipesList(S, arg === 'az' ? 'az' : ''), n = NA().recipeLogCounts(S);
    return {
      tags: NA().recipeTags(list),
      recipes: list.map(function (r) {
        var ps = r.per_serving || {};
        return { id: r.id, name: r.name || 'Recipe', tags: r.tags || [], calories: num(ps.calories), protein: num(ps.protein), servings: num(r.servings) || null,
          logged: n[r.id] || 0, text: NA().recipeText(r) };
      })
    };
  };

  /* One recipe: ingredients scaled to arg servings' factor is done on the phone with NA.scaleIngredient; here, as saved. */
  KEPhone.recipe = function (S, today, arg) {
    var r = (S.recipes || []).filter(function (x) { return x && x.id === arg && !x.archived && !x.deleted; })[0];
    if (!r) return null;
    var ps = r.per_serving || {}, eaten = KH().totals.computeDailyTotals(NA().dayView(S, today, null).counted).calories;
    var aim = NA().mealAim(S.meta, eaten), sug = NA().suggestServings(ps.calories, aim);
    return {
      id: r.id, name: r.name || 'Recipe', servings: num(r.servings) || null, tags: r.tags || [], notes: r.notes || '', source: r.source || '',
      per_serving: { calories: num(ps.calories), protein: num(ps.protein), carbs: num(ps.carbs), fat: num(ps.fat) },
      ingredients: r.ingredients || [], steps: r.steps || [], items: (r.items || []).map(function (it) { return NA().itemLine(it); }),
      suggested: sug, suggested_label: NA().servingsLabel(sug), aim: aim, logged: NA().recipeLogCounts(S)[r.id] || 0,
      scaled: [0.5, 1, 1.5, 2, 3].map(function (k) { return { k: k, lines: (r.ingredients || []).map(function (l) { return NA().scaleIngredient(l, k); }) }; })
    };
  };

  /* Mind › Today and Progress: the three games, today's scores, the streak, and each game's progress. */
  KEPhone.mind = function (S, today) {
    var day = NA().mindDay(S, today);
    return {
      done: day.done, total: NA().MIND_GAMES.length, streak: NA().mindStreak(S, today), longest: NA().mindLongestStreak(S, today),
      games: day.games.map(function (gm) {
        var pr = NA().mindProgress(S, gm.id, today), line = NA().mindCardLine(S, gm.id, today), wk = NA().mindWeekAvgs(S, gm.id, today), mb = NA().mindMonthBest(S, gm.id, today);
        return {
          id: gm.id, name: gm.name, unit: gm.unit, how: gm.how, why: gm.why, start: gm.start || null, count: gm.id === 'words' ? NA().mindWordCount(S, today) : null, today: gm.result ? gm.result.score : null,
          yesterday: line.yesterday, best_before: line.best, best: pr.best, plays: pr.plays, points: pr.points,
          average: NA().mindAvgLine(S, gm.id, today), first_avg: pr.firstAvg, recent_avg: pr.recentAvg, change: pr.change,
          this_week: wk.thisWeek, last_week: wk.lastWeek, month: mb.month, month_best: mb.best
        };
      })
    };
  };

  /* Actions › Briefing: the newest briefing (or arg's), its summary, Needs attention, and the feed, as the web groups it. */
  KEPhone.briefing = function (S, today, arg) {
    var list = (S.briefings || []).filter(function (b) { return b && b.created; })
      .sort(function (a, b) { return a.created < b.created ? 1 : a.created > b.created ? -1 : 0; });
    var cur = list[0];
    if (arg) list.forEach(function (b) { if (b.id === arg) cur = b; });
    var head = list.slice(0, 12).map(function (b) { return { id: b.id, title: b.title || b.slot || 'Briefing', created: b.created }; });
    if (!cur) return { id: null, title: '', summary: '', created: null, latest: false, sections: [], earlier: head };
    var GROUPS = [{ key: 'news', title: 'News', from: ['news', 'reading'] }, { key: 'email', title: 'Email', from: ['email', 'kids'] }];
    var DROPPED = { calendar: 1, todos: 1, waiting: 1, attention: 1, info: 1 };
    function isMail(it) { return !!NA().gmailThreadId(it.link); }
    function items(pick) {
      var out = [];
      (Array.isArray(cur.sections) ? cur.sections : []).forEach(function (sec, si) {
        (Array.isArray(sec.items) ? sec.items : []).forEach(function (it, ii) {
          if (typeof it === 'string') it = { text: it };
          if (it && pick(sec, it) && !NA().isDismissed(S, it.link, cur.created)) {
            var link = typeof it.link === 'string' && /^https:\/\//.test(it.link) ? (NA().gmailPhoneLink ? NA().gmailPhoneLink(it.link) : NA().gmailLink(it.link)) : null;
            out.push({ text: it.text || '', detail: it.detail || '', when: it.when || '', flag: !!it.flag, link: link && /^https:\/\//.test(link) ? link : null,
              ref: cur.id + '|' + si + '|' + ii, mail: isMail(it), todo: !!NA().briefingTodoOf(S, cur.id + '|' + si + '|' + ii, it.link, it.text) });
          }
        });
      });
      return out;
    }
    var sections = [{ key: 'attention', title: 'Needs attention', items: items(function (sec) { return sec.key === 'attention'; }) }];
    GROUPS.forEach(function (gr) {
      sections.push({ key: gr.key, title: gr.title, items: items(function (sec, it) { return gr.from.indexOf(sec.key) >= 0 || (gr.key === 'email' && sec.key === 'info' && isMail(it)); }) });
    });
    (Array.isArray(cur.sections) ? cur.sections : []).forEach(function (sec) {
      var known = DROPPED[sec.key] || GROUPS.some(function (gr) { return gr.from.indexOf(sec.key) >= 0; });
      if (!known && !sections.some(function (x) { return x.key === sec.key; })) sections.push({ key: sec.key || '', title: sec.title || sec.key || '', items: items(function (s2) { return s2 === sec; }) });
    });
    return { id: cur.id, title: cur.title || '', summary: cur.summary || '', created: cur.created, latest: cur === list[0],
      sections: sections.filter(function (x) { return x.items.length; }), earlier: head };
  };
})();
