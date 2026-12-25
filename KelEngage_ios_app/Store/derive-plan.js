/* Training plan changes, recipe changes, and Card Palace building and playing, saved from the phone as Engage web saves
 * them (training.js, recipes.js, palace.js, palace-game.js): the ops always come from NA and KH. Adds to BODY and
 * KEPhone (derive-actions.js, derive-body.js).
 *
 * `was` is what the phone's form was opened with. Someone may have changed the same thing in Engage web since; then
 * nothing is saved, so words typed here never go over a newer version without Kel seeing it (never-happen #2). */
(function () {
  /** Compared by content: the phone sends an object's keys in any order. */
  function sorted(v) {
    if (Array.isArray(v)) return v.map(sorted);
    if (!v || typeof v !== 'object') return v === undefined ? null : v;
    var o = {}; Object.keys(v).sort().forEach(function (k) { if (v[k] !== undefined && v[k] !== null) o[k] = sorted(v[k]); }); return o;
  }
  function same(a, b) { return JSON.stringify(sorted(a)) === JSON.stringify(sorted(b)); }
  var CHANGED = 'This was changed in Kel Engage after you opened it. Close it to see the newer version, then change it again.';
  function unchanged(now, was) { if (was !== undefined && was !== null && !same(now, was)) throw new Error(CHANGED); }

  // ---------- training ----------
  /** The plan to change. A saved plan that can't be read is never replaced by an empty one. */
  function plan(S, NA, KH) {
    var f = planFile(S, NA, KH);
    if (!f && NA.planDoc(S)) throw new Error('This iPhone can’t read the training plan. Change it in Kel Engage.');
    return f;
  }
  function week(S, today, NA, KH) {
    var f = plan(S, NA, KH), w = KH.planWeek.currentWeek(f, today);
    if (!w) throw new Error('There’s no plan for this week.');
    return { file: f, week: w };
  }
  function itemIn(w, id) {
    var it = w.items.filter(function (x) { return x.id === id; })[0];
    if (!it) throw new Error('That workout isn’t in this week’s plan anymore.');
    return it;
  }
  function saveWeek(S, a, NA, KH, file, w) { return NA.savePlan(S, KH.planWeek.withWeek(file, w, new Date(a.now)), a.now); }
  function live(S) { return (S.entries || []).filter(function (e) { return e && !e.deleted; }); }
  function notDone(S, KH, it) { if (KH.planWeek.isItemDone(it, live(S))) throw new Error('That workout is already done.'); }
  function goalForm(g) { return { id: g.id, name: g.name || '', type: g.type, date: g.date || '', detail: g.detail || '' }; }
  function scheduleForm(g) { return { days: String(g.daysPerWeek), minutes: String(g.minutesPerSession), pattern: g.weeklyPattern || '', notes: g.notes || '' }; }

  /* Add to the plan, or edit one workout (tp-isave). */
  BODY.plan_item = function (S, today, a, NA, KH) {
    var p = week(S, today, NA, KH), P = KH.planWeek, d = a.data, drafts = p.week.items.map(P.itemToDraft);
    var form = { activity: String(d.activity || ''), minutes: String(d.minutes || '').trim(), sets: String(d.sets || '').trim(), reps: String(d.reps || '').trim(), note: String(d.note || '') };
    var old = d.adding ? P.newDraft(d.day, function () { return a.id; }) : P.itemToDraft(itemIn(p.week, a.id));
    if (d.adding && KH.plan.planDays(p.week.weekStart).indexOf(d.day) < 0) throw new Error('That day isn’t in this week.');
    if (!d.adding) { notDone(S, KH, itemIn(p.week, a.id)); unchanged(old, d.was); }
    if (d.adding && p.week.items.length >= 100) throw new Error('This week’s plan is full.');
    var next = Object.assign({}, old, form);
    if (!P.isDraftValid(next)) throw new Error('A workout needs a name; minutes up to 600, sets 1 to 50, reps up to 500.');
    drafts = d.adding ? drafts.concat([next]) : drafts.map(function (x) { return x.id === a.id ? next : x; });
    return { ops: saveWeek(S, a, NA, KH, p.file, P.withEditedItems(p.week, drafts)), note: d.adding ? 'Added to the plan' : 'Workout saved' };
  };
  BODY.plan_remove = function (S, today, a, NA, KH) {
    var p = week(S, today, NA, KH), it = itemIn(p.week, a.id); notDone(S, KH, it);
    var w = Object.assign({}, p.week, { items: p.week.items.filter(function (x) { return x.id !== a.id; }) });
    return { ops: saveWeek(S, a, NA, KH, p.file, w), note: it.activity + ' removed' };
  };
  /** Undo of a removal: the workout as it was. */
  BODY.plan_restore = function (S, today, a, NA, KH) {
    var p = week(S, today, NA, KH), P = KH.planWeek, d = a.data.draft;
    if (p.week.items.some(function (x) { return x.id === d.id; })) return { ops: [], note: '' };
    return { ops: saveWeek(S, a, NA, KH, p.file, P.withEditedItems(p.week, p.week.items.map(P.itemToDraft).concat([d]))), note: 'Restored' };
  };
  BODY.plan_move = function (S, today, a, NA, KH) {
    var p = week(S, today, NA, KH), it = itemIn(p.week, a.id), to = a.data.day; notDone(S, KH, it);
    if (KH.plan.planDays(p.week.weekStart).indexOf(to) < 0) throw new Error('That day isn’t in this week.');
    if (it.day === to) return { ops: [], note: '' };
    return { ops: saveWeek(S, a, NA, KH, p.file, KH.planWeek.withItemDay(p.week, a.id, to)), note: it.activity + ' moved to ' + KH.dates.dayLabel(to, today) };
  };
  BODY.plan_copy = function (S, today, a, NA, KH) {
    var p = week(S, today, NA, KH), it = itemIn(p.week, a.id), to = a.data.day;
    if (KH.planWeek.otherDays(p.week, it, today).indexOf(to) < 0) throw new Error('Pick another day that’s left this week.');
    var next = KH.planWeek.withItemCopy(p.week, a.id, to, a.data.copy_id);
    if (next === p.week) throw new Error('This week’s plan is full.');
    return { ops: saveWeek(S, a, NA, KH, p.file, next), note: it.activity + ' copied to ' + KH.dates.dayLabel(to, today) };
  };
  BODY.plan_skip = function (S, today, a, NA, KH) {
    var p = week(S, today, NA, KH), it = itemIn(p.week, a.id), on = !!a.data.on; if (on) notDone(S, KH, it);
    if (!!it.skipped === on) return { ops: [], note: '' };
    return { ops: saveWeek(S, a, NA, KH, p.file, KH.planWeek.withItemSkipped(p.week, a.id, on)), note: it.activity + (on ? ' skipped' : ' is back on the plan') };
  };
  /* Watch counted it (tp-watch): done with 0 kcal, any week's workout. */
  BODY.plan_watch = function (S, today, a, NA, KH) {
    var f = plan(S, NA, KH), it = null;
    ((f && f.weeks) || []).slice().reverse().forEach(function (w) { w.items.forEach(function (x) { if (!it && x.id === a.id) it = x; }); });
    if (!it) throw new Error('That workout isn’t in the plan anymore.');
    if (KH.planWeek.isItemLogged(it, live(S))) return { ops: [], note: '' };
    return { ops: newEntry(S, a, NA, KH, KH.exerciseRows.watchCreditDraft(it), KH.plan.PLAN_SOURCE), note: 'Done. Your Watch’s calories already count.' };
  };
  BODY.goal_save = function (S, today, a, NA, KH) {
    var f = plan(S, NA, KH), d = a.data, g = { id: a.id, name: String(d.name || '').trim(), type: d.type };
    var old = ((f && f.goals) || []).filter(function (x) { return x.id === a.id; })[0];
    if (!d.adding) { if (!old) throw new Error('That goal is gone.'); unchanged(goalForm(old), d.was); }
    if (d.date) g.date = d.date;
    var t = String(d.detail || '').replace(/\s+/g, ' ').trim(); if (t) g.detail = t;
    if (!g.name) throw new Error('Give the goal a name.');
    var ok = KH.plan.PlanGoalItemSchema.safeParse(g);
    if (!ok.success) throw new Error('Check the name (up to 60 characters), the day and the detail (up to 300).');
    return { ops: NA.savePlan(S, KH.planWeek.withGoalItem(f, ok.data, new Date(a.now)), a.now), note: d.adding ? 'Goal added' : 'Goal saved' };
  };
  BODY.goal_remove = function (S, today, a, NA, KH) {
    var f = plan(S, NA, KH), g = ((f && f.goals) || []).filter(function (x) { return x.id === a.id; })[0];
    if (!g) return { ops: [], note: '' };
    return { ops: NA.savePlan(S, KH.planWeek.withoutGoalItem(f, a.id, new Date(a.now)), a.now), note: 'Removed: ' + g.name };
  };
  BODY.schedule_save = function (S, today, a, NA, KH) {
    var f = plan(S, NA, KH), old = (f && f.goal) || KH.planWeek.DEFAULT_SCHEDULE, d = a.data;
    unchanged(scheduleForm(old), d.was);
    var g = Object.assign({}, old, { daysPerWeek: NA.parseNum(d.days), minutesPerSession: NA.parseNum(d.minutes) });
    delete g.weeklyPattern; delete g.notes;
    var notes = String(d.notes || '').trim(), pattern = String(d.pattern || '').trim();
    if (notes) g.notes = notes; if (pattern) g.weeklyPattern = pattern;
    var ok = KH.plan.PlanGoalSchema.safeParse(g);
    if (!ok.success) throw new Error('Check the numbers: 1 to 7 days a week, 10 to 240 minutes.');
    return { ops: NA.savePlan(S, KH.planWeek.withGoal(f, ok.data, new Date(a.now)), a.now), note: 'Schedule saved' };
  };

  // ---------- Claude's drafts (POST /api/draft/plan and /api/draft/recipe) ----------
  /** The week Claude's answer would make. `d`: {answer, adjust, feedback, week_start, was}; was is the week it was asked about. */
  function drafted(S, today, a, NA, KH) {
    var P = KH.planWeek, f = plan(S, NA, KH), d = a.data, w = f ? P.currentWeek(f, today) : null, n = 0, at = new Date(a.now);
    function id() { n += 1; return a.id + '-' + n; }
    if (d.adjust ? !w || w.weekStart !== d.week_start : P.weekStartFor(today) !== d.week_start) throw new Error('A new week has started. Close this and plan again.');
    if (d.adjust) unchanged(w, d.was); else if (w && w.items.length) throw new Error(CHANGED);
    var r = KH.planner.checkPlanResponse(d.answer, d.week_start, today);
    if (!r) throw new Error('Claude’s plan couldn’t be read. Try again.');
    var locked = d.adjust ? P.lockedDays(w, today, live(S)) : [];
    return { file: f, before: d.adjust ? w : null, locked: locked, notes: (r.notes || '').trim(),
      week: d.adjust ? P.mergeAdjustedWeek(w, r, locked, d.feedback, at, id) : P.weekFromResponse(r, d.week_start, at, id) };
  }
  BODY.plan_draft = function (S, today, a, NA, KH) {
    var x = drafted(S, today, a, NA, KH);
    return { ops: saveWeek(S, a, NA, KH, x.file, x.week), note: a.data.adjust ? 'Plan updated' : 'This week is planned' };
  };
  /* What the planner is asked, exactly as Engage web asks it (training.js plan()). */
  KEPhone.planRequest = function (S, today, arg) {
    var NA = globalThis.NA, KH = globalThis.KH, P = KH.planWeek, f = plan(S, NA, KH), entries = live(S), feedback = String(arg || '').trim();
    if (!f || !(f.goal || (f.goals && f.goals.length))) throw new Error('Add a goal first. Claude plans the week around your goals.');
    var w = P.currentWeek(f, today), adjust = !!w && w.items.length > 0, ws = adjust ? w.weekStart : P.weekStartFor(today);
    return { adjust: adjust, week_start: ws, was: adjust ? w : null, request: P.buildPlanRequest({ today: today, weekStart: ws, goal: f.goal || P.DEFAULT_SCHEDULE, goals: f.goals,
      weightKg: KH.weight.getLatestWeightKg(entries, today), entries: entries, previousWeeks: P.previousWeeks(f, ws), feedback: feedback || undefined,
      adjusting: adjust ? { week: w, lockedDays: P.lockedDays(w, today, entries) } : undefined }) };
  };
  /* The draft to look over: each day left this week, and whether it changes. */
  KEPhone.planPreview = function (S, today, arg) {
    var NA = globalThis.NA, KH = globalThis.KH, x = drafted(S, today, JSON.parse(arg), NA, KH);
    function on(w, day) { return w ? w.items.filter(function (it) { return it.day === day; }) : []; }
    function sig(l) { return JSON.stringify(l.map(function (it) { return [it.activity, it.durationMin, it.sets, it.reps, it.note || '']; })); }
    return { notes: x.notes, days: KH.plan.planDays(x.week.weekStart).filter(function (d) { return d >= today; }).map(function (d) {
      return { day: d, changed: !!x.before && sig(on(x.before, d)) !== sig(on(x.week, d)), items: on(x.week, d).map(function (it) {
        var parts = []; if (it.sets) parts.push(it.sets + ' × ' + (it.reps || 10)); if (it.durationMin) parts.push(Math.round(it.durationMin) + ' min');
        return { id: it.id, activity: it.activity, detail: parts.join(' · '), note: it.note || '' }; }) };
    }) };
  };
  /* One serving's calories and the day's targets, as the web's New with AI sends them. */
  KEPhone.recipeAim = function (S, today) {
    var NA = globalThis.NA, h = NA.healthSettings(S.meta), m = h && h.macroTargets, eaten = 0;
    live(S).forEach(function (e) { if (e.type === 'meal' && e.date === today) eaten += Number(e.calories) || 0; });
    return { aim: NA.mealAim(S.meta, eaten), macros: m && m.p ? { p: Number(m.p) || 0, c: Number(m.c) || 0, f: Number(m.f) || 0 } : null };
  };
  /* Claude's recipe as the form, checked as the web checks it; null when it isn't usable. */
  KEPhone.recipeDraft = function (S, today, arg) { var r = globalThis.NA.checkRecipe(JSON.parse(arg)); return r ? recipeForm(r) : null; };

  /* Body › Training with what can be changed: `KEPhone.training` plus each workout's form and days, goals and schedule. */
  KEPhone.trainingPlan = function (S, today) {
    var NA = globalThis.NA, KH = globalThis.KH, P = KH.planWeek, out = KEPhone.training(S, today), f = planFile(S, NA, KH);
    var w = f ? P.currentWeek(f, today) : null, entries = live(S);
    function extra(it) {
      var done = P.isItemDone(it, entries), kg = weighIn(S, KH, it.day), kcal = kg && !done ? Number(KH.exerciseRows.rowFromPlanItem(it, kg.kg).calories) : 0;
      var mine = !!w && w.items.some(function (x) { return x.id === it.id; });
      return { draft: P.itemToDraft(it), kcal: kcal > 0 ? Math.round(kcal) : null,
        tomorrow: mine && !done ? P.moveToTomorrowDay(w, it, today) || null : null,
        other_days: mine && !done ? P.otherDays(w, it, today) : [] };
    }
    var by = {}; ((f && f.weeks) || []).forEach(function (x) { x.items.forEach(function (it) { by[it.id] = it; }); });
    out.days.forEach(function (d) { d.items = d.items.map(function (x) { return Object.assign(x, extra(by[x.id])); }); });
    var weeks = w ? P.previousWeeks(f, w.weekStart, 4).filter(function (x) { return x.items.length; }).reverse() : [];
    out.earlier = out.earlier.map(function (e, i) {
      return Object.assign(e, { items: weeks[i].items.map(function (it) {
        return { id: it.id, activity: it.activity, detail: KH.dates.dayLabel(it.day, today), note: it.note || '', done: P.isItemDone(it, entries) };
      }) });
    });
    out.can_edit = !(NA.planDoc(S) && !f);
    out.goal_items = ((f && f.goals) || []).map(function (g) { return Object.assign(goalForm(g), { type_label: P.goalTypeLabel(g.type), summary: P.goalItemSummary(g, today) }); });
    out.max_goals = KH.plan.MAX_GOALS;
    out.schedule_form = scheduleForm((f && f.goal) || P.DEFAULT_SCHEDULE);
    if (!out.schedule) out.schedule = P.scheduleSummary(P.DEFAULT_SCHEDULE) + ' until you set one';
    return out;
  };

  // ---------- recipes ----------
  function recipeOf(S, NA, id) { var r = NA.findRecipe(S, id); if (!r || r.archived || r.deleted) throw new Error('That recipe is gone.'); return r; }
  function recipeForm(r) {
    var ps = r.per_serving || {};
    function n(v) { return v === undefined || v === null ? '' : String(v); }
    return { name: r.name || '', servings: n(r.servings), ingredients: (r.ingredients || []).join('\n'), steps: (r.steps || []).join('\n'),
      calories: n(ps.calories), protein: n(ps.protein), carbs: n(ps.carbs), fat: n(ps.fat), tags: (r.tags || []).join(', '), notes: r.notes || '' };
  }
  BODY.recipe_add = function (S, today, a, NA) { return { ops: NA.addRecipe(S, a.data.form, a.now, a.id, a.data.ai ? 'ai' : 'kel'), note: 'Recipe added' }; };
  BODY.recipe_edit = function (S, today, a, NA) {
    var r = recipeOf(S, NA, a.id), f = a.data.form; unchanged(recipeForm(r), a.data.was);
    // A recipe with ingredient amounts keeps them here; they change when it's logged (rc-save).
    if (NA.hasItems(r)) f = { name: f.name, steps: f.steps, tags: f.tags, notes: f.notes };
    return { ops: NA.editRecipe(S, a.id, f, a.now), note: 'Recipe saved' };
  };
  BODY.recipe_copy = function (S, today, a, NA) { recipeOf(S, NA, a.id); return { ops: NA.duplicateRecipe(S, a.id, a.now, a.data.copy_id), note: 'Copy made' }; };
  BODY.recipe_remove = function (S, today, a, NA) { recipeOf(S, NA, a.id); return { ops: NA.removeRecipe(S, a.id, a.now), note: 'Recipe removed' }; };
  BODY.recipe_restore = function (S, today, a, NA) {
    var r = NA.findRecipe(S, a.id); if (!r || !r.archived) return { ops: [], note: '' };
    return { ops: NA.restoreRecipe(S, a.id, a.now), note: 'Restored' };
  };
  /* Log to meals (rc-log-save, rci-log, rci-log-save): a number of servings, or its ingredients with the amounts changed,
   * which `save_back` also keeps in the recipe, in the same commit. */
  BODY.recipe_log = function (S, today, a, NA, KH) {
    var r = recipeOf(S, NA, a.id), d = a.data, ops = [], draft; pastDay(d.date, today);
    if (NA.hasItems(r)) {
      if (d.save_back) { unchanged(r.items, d.was); ops = NA.saveRecipeItems(S, a.id, d.items, a.now); }
      draft = NA.recipeItemsMeal(r, d.items, d.date);
    } else {
      if (!(d.servings > 0 && d.servings <= 20)) throw new Error('Pick how many servings.');
      draft = NA.recipeMeal(r, d.servings, d.date);
    }
    return { ops: ops.concat(newEntry(S, a, NA, KH, draft, 'recipe')), note: d.save_back ? 'Logged, and the recipe keeps these amounts' : 'Logged to meals' };
  };
  /* What the recipe's form, and Log to Meals, start with. */
  KEPhone.recipeEdit = function (S, today, arg) {
    var NA = globalThis.NA, r = NA.findRecipe(S, arg); if (!r || r.archived || r.deleted) return null;
    return { form: recipeForm(r), items: NA.hasItems(r) ? NA.cleanItems(r.items) : null, items_was: NA.hasItems(r) ? r.items : null };
  };
  /* Log to Meals while amounts change: each ingredient's numbers and the total. `add` makes a line typed by hand into one. */
  KEPhone.recipeItems = function (S, today, arg) {
    var NA = globalThis.NA, a = JSON.parse(arg), items = a.items || [];
    if (a.add) items = items.concat(NA.itemsFromEstimate([a.add], function () { return a.add.id; }));
    return { items: items, numbers: items.map(NA.itemNumbers), totals: NA.itemsTotals(items) };
  };

  // ---------- Card Palace ----------
  /** Changes go to the palace the phone was showing, never to another one made primary since. */
  function palaceNow(S, a, NA) {
    var p = NA.palace(S); if (!p || (a.data && a.data.palace && a.data.palace !== p.id)) throw new Error('Another palace is primary now. Close this and open Card Palace again.');
    return p;
  }
  function rectOf(r) { var o = { x: r.x, y: r.y, w: r.w, h: r.h }; if (typeof r.z === 'number') o.z = r.z; return o; }
  function floorRects(NA, p, floor) { var o = {}; NA.palaceRooms(p, floor).forEach(function (r) { o[r.id] = rectOf(r); }); return o; }
  function roomForm(NA, r) {
    var sp = {}; NA.PALACE_SPOTS.forEach(function (k) { sp[k] = (r.spots && r.spots[k]) || ''; });
    return { name: r.name || '', floor: r.floor, type: r.type || 'Room', spots: sp };
  }
  BODY.palace_setup = function (S, today, a, NA) { return { ops: NA.setupPalace(S, a.data.names, a.now, a.data.new_palace), note: 'Floors saved. Now add your rooms in route order.' }; };
  BODY.palace_add = function (S, today, a, NA) { return { ops: NA.addPalace(S, a.data.name, a.now, a.id), note: 'New palace added. It’s now the primary.' }; };
  BODY.palace_rename = function (S, today, a, NA) { return { ops: NA.renamePalace(S, a.id, a.data.name, a.now), note: 'Renamed' }; };
  BODY.palace_primary = function (S, today, a, NA) { return { ops: NA.setPrimaryPalace(S, a.id, a.now), note: 'Primary palace changed' }; };
  BODY.palace_delete = function (S, today, a, NA) { return { ops: NA.deletePalace(S, a.id, a.now), note: 'Palace deleted' }; };
  BODY.floor_add = function (S, today, a, NA) { palaceNow(S, a, NA); return { ops: NA.addFloor(S, a.data.name, a.now), note: 'Floor added' }; };
  BODY.floor_rename = function (S, today, a, NA) {
    var p = palaceNow(S, a, NA), f = NA.byId(p.floors, a.id); if (!f) throw new Error('That floor is gone.');
    unchanged(f.name, a.data.was);
    return { ops: NA.renameFloor(S, a.id, a.data.name, a.now), note: 'Renamed' };
  };
  BODY.floor_move = function (S, today, a, NA) { palaceNow(S, a, NA); return { ops: NA.moveFloor(S, a.id, a.data.dir, a.now), note: 'Floor moved; its rooms moved with it' }; };
  BODY.room_add = function (S, today, a, NA) { palaceNow(S, a, NA); return { ops: NA.addRoom(S, a.data, a.now, a.id), note: 'Room added' }; };
  BODY.room_edit = function (S, today, a, NA) {
    var p = palaceNow(S, a, NA), r = NA.byId(p.rooms, a.id); if (!r) throw new Error('That room is gone.');
    unchanged(roomForm(NA, r), a.data.was);
    return { ops: NA.editRoom(S, a.id, a.data.form, a.now), note: 'Room saved' };
  };
  BODY.room_remove = function (S, today, a, NA) { palaceNow(S, a, NA); return { ops: NA.removeRoom(S, a.id, a.now), note: 'Room removed' }; };
  /* Drag in the route: the room goes to where `to` is, as X.palaceReorder does. */
  BODY.room_move = function (S, today, a, NA) {
    var ids = palaceNow(S, a, NA).rooms.map(function (r) { return r.id; }), from = ids.indexOf(a.id), to = ids.indexOf(a.data.to);
    if (from < 0 || to < 0) throw new Error('That room is gone.');
    return { ops: from === to ? [] : NA.reorderRooms(S, from, to, a.now), note: 'Route changed' };
  };
  BODY.floor_map = function (S, today, a, NA) {
    var p = palaceNow(S, a, NA); unchanged(floorRects(NA, p, a.id), a.data.was);
    return { ops: NA.saveFloorMap(S, a.id, a.data.rects, a.now), note: 'Floor saved' };
  };
  BODY.palace_level = function (S, today, a, NA) {
    var p = palaceNow(S, a, NA), l = NA.palaceLevel(p);
    if (a.data.unlock ? a.data.level <= l : a.data.level === l) return { ops: [], note: '' };
    return { ops: NA.setPalaceLevel(S, a.data.level, a.now), note: 'Level ' + a.data.level };
  };
  BODY.palace_start = function (S, today, a, NA) { palaceNow(S, a, NA); return { ops: NA.setPalaceStart(S, a.id, a.now), note: 'Start room saved' }; };
  /* A card's character, a value's figure or a suit's material; empty goes back to the suggestion. */
  BODY.palace_words = function (S, today, a, NA) {
    var p = palaceNow(S, a, NA), d = a.data;
    var get = { card: NA.palaceCharacter, rank: NA.palaceFigure, suit: NA.palaceMaterial }[d.of], set = { card: NA.setCharacter, rank: NA.setRankMnemonic, suit: NA.setSuitMnemonic }[d.of];
    unchanged(get(p, a.id), d.was);
    return { ops: set(S, a.id, d.text, a.now), note: 'Saved' };
  };
  /* A finished run (pg-check): a new document, so it can wait for a signal. The next level is saved on its own. */
  BODY.palace_run = function (S, today, a, NA) {
    palaceNow(S, a, NA); var d = a.data;
    return { ops: NA.savePalaceRun(S, { date: d.date, level: d.level, score: NA.palaceScore(d.deal, d.placed), seconds: d.seconds }, a.now, a.new_id), note: 'Run saved' };
  };

  /** A floor as the map draws it: rooms bottom to top, each with its place. */
  function mapOf(NA, p, f) {
    var rooms = NA.palaceRooms(p, f.id), rects = NA.layoutFloor(rooms);
    return { id: f.id, name: f.name || '', rooms: NA.layerOrder(rects).map(function (id) {
      var r = NA.byId(rooms, id); return { id: id, name: r.name || '', type: r.type || 'Room', n: p.rooms.indexOf(r) + 1, rect: rects[id] };
    }) };
  }
  /* Card Palace with what building it needs; `KEPhone.palace` stays the short version for Mind. */
  KEPhone.palaceBuild = function (S) {
    var NA = globalThis.NA, out = KEPhone.palace(S), p = NA.palace(S), list = NA.palaces(S);
    out.types = NA.PALACE_TYPES; out.max_floors = NA.PALACE_MAX_FLOORS;
    out.palaces = list.map(function (x) { return { id: x.id, name: NA.palaceName(x), rooms: x.rooms.length, floors: x.floors.length, primary: !!p && p.id === x.id }; });
    if (!p) return out;
    var lv = out.level;
    out.id = p.id; out.timed = NA.palaceTimed(p, lv); out.level_rooms = NA.palaceLevelRooms(p, lv); out.spots_each = NA.palaceSpotsPerRoom(p, lv);
    out.start = NA.palaceStartRoom(p);
    out.route = p.rooms.map(function (r) { return { id: r.id, form: roomForm(NA, r) }; });
    out.maps = p.floors.map(function (f) { return Object.assign(mapOf(NA, p, f), { was: floorRects(NA, p, f.id) }); });
    out.ranks = NA.PALACE_RANKS.map(function (r) { return { id: r, text: NA.palaceFigure(p, r) }; });
    out.suits = NA.PALACE_SUITS.map(function (x) { return { id: x, text: NA.palaceMaterial(p, x) }; });
    return out;
  };
  /* The map while it's changed, by the web's own snapping, sizing and stacking. */
  KEPhone.palaceMap = function (S, today, arg) {
    var NA = globalThis.NA, a = JSON.parse(arg), rects = Object.assign({}, a.rects), q = rects[a.id], z = q.z;
    if (a.op === 'top') return NA.bringToTop(rects, a.id);
    if (a.op === 'bottom') return NA.sendToBottom(rects, a.id);
    var next = a.op === 'reset' ? NA.resetRect(a.type, { x: q.x + q.w / 2, y: q.y + q.h / 2 })
      : a.op === 'size' ? NA.resizeRect(q, a.handle, a.dx, a.dy)
      : NA.snapRect({ x: q.x + a.dx, y: q.y + a.dy, w: q.w, h: q.h }, Object.keys(rects).filter(function (id) { return id !== a.id; }).map(function (id) { return rects[id]; }));
    if (typeof z === 'number') next.z = z;
    rects[a.id] = next; return rects;
  };
  /* A game (or a practice of one room): the cards on their spots, with each scene, and the floors in play. */
  KEPhone.palaceDeal = function (S, today, arg) {
    var NA = globalThis.NA, a = JSON.parse(arg), p = NA.palace(S); if (!p || !p.rooms.length) return null;
    if (a.room && !NA.byId(p.rooms, a.room)) return null;
    var level = a.level || NA.palaceLevel(p), deal = a.room ? NA.palacePracticeDeal(p, a.room, a.seed) : NA.palaceDeal(p, level, a.seed);
    var used = {}; deal.forEach(function (d) { used[NA.byId(p.rooms, d.room).floor] = true; });
    var deck = NA.palaceDeck();
    return { palace: p.id, level: level, timed: !a.room && NA.palaceTimed(p, level), practice: a.room || null, deal: deal,
      cards: deal.map(function (d) {
        var r = NA.byId(p.rooms, d.room), c = NA.palaceCardParts(d.card);
        return { room: d.room, room_name: r.name || '', floor: r.floor, spot: d.spot, card: d.card, short: NA.palaceCardShort(d.card), name: NA.palaceCardName(d.card),
          red: c.suit === 'H' || c.suit === 'D', order: deck.indexOf(d.card), character: NA.palaceCharacter(p, d.card), scene: NA.palaceScene(p, d) };
      }),
      floors: p.floors.filter(function (f) { return used[f.id]; }).map(function (f) { return mapOf(NA, p, f); }) };
  };
  KEPhone.palaceResult = function (S, today, arg) {
    var NA = globalThis.NA, a = JSON.parse(arg), p = NA.palace(S), sc = NA.palaceScore(a.deal, a.placed), weak = NA.palaceWeakRoom(sc);
    function name(id) { var r = p && NA.byId(p.rooms, id); return r ? r.name : ''; }
    return { right: sc.right, wrong: sc.wrong, missed: sc.missed, of: sc.of, rooms: sc.rooms.map(function (r) { return { id: r.room, name: name(r.room), right: r.right, of: r.of }; }),
      weak: weak, best: NA.palaceBest(S, a.level), best_time: NA.palaceBestTime(S, a.level), next: p && !a.practice ? NA.palaceNextLevel(p, a.level, sc) : null };
  };
})();
