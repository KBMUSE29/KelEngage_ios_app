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
