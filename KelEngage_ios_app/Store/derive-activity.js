/* The day's active calories from Apple Health, read by the phone itself (Kel, 2026-12-27; it replaces the Shortcut). The
 * same one "Daily activity" entry a day that Engage web keeps for the Shortcut (apple-health.js, KH.dailyActivity): never
 * lowered, never a second one, so running both can't count a day twice. */
(function () {
  BODY.daily_activity = function (S, today, a, NA, KH) {
    var DA = KH.dailyActivity, P = KH.planWeek, all = S.entries || [], entries = all.slice(), ops = [], from = NA.addDays(today, -7);
    function isDaily(e) { return e.type === 'exercise' && e.source === DA.HEALTH_SYNC_SOURCE && String(e.activity).trim().toLowerCase() === 'daily activity'; }
    a.data.days.forEach(function (d) {
      var kcal = Math.round(+d.kcal);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(d.date || '') || d.date > today || d.date < from || !(kcal > 0 && kcal < 20000)) return;
      var day = all.filter(function (e) { return e && e.date === d.date; }), was = DA.findDailyActivityEntry(day);
      if (!was) {
        // One Kel removed stays removed.
        if (day.some(isDaily)) return;
        // A past day with calories logged by hand was already counted that way.
        if (d.date < today && day.some(function (e) { return e.type === 'exercise' && !e.deleted && e.caloriesBurned > 0; })) return;
      }
      var act = DA.planDailyActivityNeverLower({ id: d.id, date: d.date, kind: 'workout', activity: DA.DAILY_ACTIVITY, durationMin: was ? was.durationMin : 0, caloriesBurned: kcal }, was);
      if (act.kind === 'add') {
        var made = newEntry(S, Object.assign({}, a, { new_id: act.id }), NA, KH, act.draft, DA.HEALTH_SYNC_SOURCE);
        ops = ops.concat(made); entries.push(Object.assign({}, act.draft, { id: act.id, source: DA.HEALTH_SYNC_SOURCE, deleted: false }));
      } else if (act.kind === 'update') {
        ops = ops.concat(NA.editEntry(S, act.entryId, act.patch, a.now));
        entries = entries.map(function (e) { return e && e.id === act.entryId ? Object.assign({}, e, act.patch) : e; });
      }
    });
    // Kel's standing rule (2026-11-24): over 800, the day's planned workouts are counted by the Watch.
    var file = ops.length ? planFile(S, NA, KH) : null;
    (file ? P.itemsToAutoCredit(file, entries.filter(Boolean), today) : []).slice(0, 40).forEach(function (it, i) {
      ops = ops.concat(newEntry(S, Object.assign({}, a, { new_id: a.new_id + '-' + i }), NA, KH, KH.exerciseRows.watchCreditDraft(it), KH.plan.PLAN_SOURCE));
    });
    return { ops: ops, note: '' };
  };
})();
/* An interval workout the Watch finished (Kel, 2026-12-31): one entry per exercise, as + Exercise saves it, with the calories
 * from the MET table and the latest weigh-in, or 0 when Kel set the workout as counted by the Watch. Any exercise logged that day also
 * marks the day's planned workout done. The entries' ids come from the finish, so the same one arriving twice is logged once. */
(function () {
  BODY.interval_log = function (S, today, a, NA, KH) {
    var XR = KH.exerciseRows, d = a.data; pastDay(d.date, today);
    var w = weighIn(S, KH, d.date), have = {}, ops = [];
    (S.entries || []).forEach(function (e) { if (e) have[e.id] = true; });
    d.exercises.forEach(function (x, i) {
      var id = a.id + '-' + i; if (have[id]) return;
      var kg = w ? w.kg : undefined, act = KH.activities.findActivity(x.name), row = act ? XR.rowFromActivity(act, kg) : XR.updateRow(XR.emptyRow(kg), { activity: x.name }, kg);
      // The minutes are measured, so no sets: their number of reps isn't known.
      row = Object.assign(XR.updateRow(row, { minutes: String(Math.round(x.seconds / 6) / 10), sets: '', reps: '' }, kg), { watch: !!d.watch });
      var draft = XR.rowToDraft(row, d.date);
      if (!draft.note) draft.note = d.name + ': ' + x.rounds + (x.rounds === 1 ? ' round' : ' rounds');
      ops = ops.concat(newEntry(S, Object.assign({}, a, { new_id: id }), NA, KH, draft, 'manual'));
    });
    return { ops: ops, note: ops.length ? d.name + ' logged' : '' };
  };
})();
