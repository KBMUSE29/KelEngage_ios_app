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
/* Sets said to the Watch (Kel, 2026-12-31): "12 goblet squats at 35 pounds, then 10 push-ups". Read here with fixed rules, not AI, and
 * only into rows for Kel to check: nothing is saved. arg: {phrases: [text], date}; answers {rows, note, units, missed: [text]}. */
(function (g) {
  var WORDS = { one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15,
    sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19, twenty: 20, thirty: 30, forty: 40, fifty: 50, sixty: 60, seventy: 70, eighty: 80, ninety: 90 };
  var ACTS = { ran: 'run', running: 'running', jogged: 'jog', walked: 'walk', biked: 'biking', cycled: 'cycling', rowed: 'rower', swam: 'swim', squatted: 'squats', benched: 'bench press', planked: 'plank' };
  var FILLER = /\b(okay|ok|um|uh|so|i|i'm|i've|just|did|do|done|doing|finished|completed|that|that's|was|were|it|its|it's|my|me|a|an|the|of|at|with|for|now|more|and|then|next|set|sets|reps?|repetitions?|times|weight|weights|pair|please|log|record|add|round|rounds|another|same|again|thing|exercise|in|on|using|x)\b/g;
  var N = '(\\d+(?:\\.\\d+)?)';
  /** Number words as digits: "twenty five" is 25, "a hundred and five" 105. */
  function digits(text) {
    var out = [], held = null;
    function end() { if (held !== null) { out.push(String(held)); held = null; } }
    text.split(/\s+/).forEach(function (w, i, all) {
      var v = Object.prototype.hasOwnProperty.call(WORDS, w) ? WORDS[w] : null;
      if (v !== null) {
        if (held !== null && ((held % 10 === 0 && held % 100 !== 0 && v < 10) || (held % 100 === 0 && held > 0))) held += v; else { end(); held = v; }
      } else if (w === 'hundred') { held = (held || 1) * 100; }
      else if (w === 'and' && held !== null && held % 100 === 0 && Object.prototype.hasOwnProperty.call(WORDS, all[i + 1] || '')) { /* a hundred and five */ }
      else { if (w === 'a' && all[i + 1] === 'hundred') return; end(); out.push(w); }
    });
    end();
    return out.join(' ');
  }
  function clean(text) {
    var t = String(text || '').toLowerCase().replace(/[’`]/g, "'").replace(/(\d),(\d{3})\b/g, '$1$2').replace(/[-–—](?=[a-z])/g, ' ').replace(/×/g, ' x ').replace(/(\d)\s*x\s*(?=\d)/g, '$1 x ')
      .replace(/(\d)(lbs?|kgs?|kilos?|pounds?|reps?|sets?|sec|secs|min|mins)\b/g, '$1 $2').replace(/([,;:!?]|\.(?!\d))/g, ' $1 ');
    return digits(t.replace(/\s+/g, ' ').trim()).replace(/(\d+) point (\d+)/g, '$1.$2').replace(/\b(\d+) to (\d+)\b/g, '$2')
      // Heard wrong: "for sets", "to sets".
      .replace(/\bfor sets\b/g, '4 sets').replace(/\b(to|too) sets\b/g, '2 sets');
  }
  /** One spoken set, or null for words with neither an exercise nor a number. */
  function read(part, imperial, KH) {
    var t = ' ' + part.replace(/[,;:!?.](?!\d)/g, ' ').replace(/\s+/g, ' ') + ' ', o = {};
    function take(re, use) { t = t.replace(re, function () { use(arguments); return ' '; }); }
    o.again = /\b(same|again|another)\b/.test(t);
    var kit = '(?:\\s+(?:dumb ?bells?|kettle ?bells?|bar ?bells?|bar|plates?|weights?|vest))?(?:\\s+(?:each|per) (?:hand|side|arm))?';
    take(new RegExp('\\b(?:(?:at|with|using|holding)\\s+)?(?:(?:a|an|2)\\s+)?' + N + '\\s*(pounds?|lbs?|kilos?|kilograms?|kgs?)\\b' + kit), function (m) { o.kg = +m[1] * (/^(p|l)/.test(m[2]) ? 0.45359237 : 1); });
    take(/\b(?:(?:at|with|using)\s+)?(?:no|zero) weights?\b|\b(?:at |with |just )?body ?weight(?: only)?\b(?! exercises)/, function () { o.kg = 0; });
    take(/\b(?:(?:each|per|every|both) (?:sides?|legs?|arms?|hands?)|a side|each)\b/, function () {});
    // "135 for 8": a weight and reps.
    take(new RegExp('\\b' + N + '\\s*(?:for|x|times|by)\\s*(\\d+)\\b(?!\\s*(?:sec|min|sets|rounds))'), function (m) {
      if (+m[1] > +m[2] && +m[1] >= 20) { if (o.kg === undefined) o.kg = +m[1] * (imperial ? 0.45359237 : 1); } else o.sets = +m[1];
      o.reps = +m[2];
    });
    take(new RegExp('\\b' + N + '\\s*(seconds?|secs?|minutes?|mins?|hours?|hrs?)\\b'), function (m) { o.minutes = +m[1] * (/^s/.test(m[2]) ? 1 / 60 : /^h/.test(m[2]) ? 60 : 1); });
    take(/\b(a|an) (minute|hour)\b/, function (m) { if (o.minutes === undefined) o.minutes = m[2] === 'hour' ? 60 : 1; });
    take(/\b(\d+)\s*(?:sets?|rounds?)\b(?:\s*(?:of|x|by)\s*(\d+)\b)?/, function (m) { o.sets = +m[1]; if (m[2]) o.reps = +m[2]; });
    take(/\b(\d+)\s*(?:reps?|repetitions?|times)\b/, function (m) { o.reps = +m[1]; });
    if (o.kg === undefined) take(new RegExp('\\b(?:at|with)\\s+' + N + '\\b'), function (m) { o.kg = +m[1] * (imperial ? 0.45359237 : 1); });
    if (o.reps === undefined && o.minutes === undefined || o.reps === undefined && /\b\d+\b/.test(t)) take(/\b(\d+)\b/, function (m) { o.reps = +m[1]; });
    // "5 x 5 squats 185": what's left is the weight.
    if (o.kg === undefined && o.reps !== undefined) take(new RegExp('\\b' + N + '\\b'), function (m) { o.kg = +m[1] * (imperial ? 0.45359237 : 1); });
    var name = t.replace(FILLER, ' ').replace(/\b\d+(\.\d+)?\b/g, ' ').replace(/[^a-z' ]+/g, ' ').replace(/\s+/g, ' ').trim();
    if (Object.prototype.hasOwnProperty.call(ACTS, name)) name = ACTS[name];
    o.name = name;
    o.numbers = o.reps !== undefined || o.minutes !== undefined || o.kg !== undefined || o.sets !== undefined;
    if (!name && !o.numbers && !o.again) return null;
    var found = name ? match(name, KH) : {};
    // Words that are neither on the list nor counted aren't a set.
    return name && !found.known && !o.numbers ? null : Object.assign(o, found);
  }
  /** The list's exercise. Its own name stays, but one said by another name ("goblet squats") keeps those words. */
  function match(said, KH) {
    var A = KH.activities, tries = [said, said + 's', said.replace(/s$/, ''), said.replace(/es$/, ''), said.replace(/\b(dumb ?bell|bar ?bell|cable|machine)s? /, '')], cap = function (s) { return s.charAt(0).toUpperCase() + s.slice(1); };
    for (var i = 0; i < tries.length; i++) {
      var act = A.findActivity(tries[i]); if (!act) continue;
      var plain = function (s) { return s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim(); };
      return { name: plain(act.name).replace(/ /g, '') === plain(tries[i]).replace(/ /g, '') || act.kind !== 'strength' && !/^calisthenics/i.test(act.name) ? act.name : cap(tries[i]), kind: act.kind, known: true };
    }
    var hit = A.searchActivities(said, 1)[0];
    if (hit && hit.name.toLowerCase().indexOf(said) === 0) return { name: hit.name, kind: hit.kind, known: true };
    return { name: cap(said).slice(0, 120), kind: null, known: false };
  }
  /** Sets said together: "then" always parts them, "and" or a comma only between two whole ones. */
  function parts(text, whole) {
    var out = [];
    text.split(/\s*(?:\band then\b|\bthen\b|\bfollowed by\b|;|\.(?!\d))\s*/).forEach(function (p) {
      var bits = p.split(/\s*(?:,\s*and\b|,|\band\b)\s*/), run = '';
      bits.forEach(function (b, i) {
        run = run ? run + ' ' + b : b;
        var rest = bits.slice(i + 1).join(' ');
        if (!rest || (whole(run) && whole(rest) && whole(bits[i + 1] || ''))) { if (run.trim()) out.push(run); run = ''; }
      });
      if (run.trim()) out.push(run);
    });
    return out;
  }
  KEPhone.spokenSets = function (S, today, arg) {
    var KH = g.KH, XR = KH.exerciseRows, a = JSON.parse(arg || '{}'), base = KEPhone.exercise(S, today, JSON.stringify({ op: 'rows', rows: [], date: a.date })), imperial = base.units.imperial;
    var last = null, rows = [], missed = [];
    (a.phrases || []).forEach(function (phrase) {
      var any = false;
      parts(clean(phrase), function (t) { var r = read(t, imperial, KH); return !!(r && r.name && r.numbers); }).forEach(function (p) {
        var s = read(p, imperial, KH); if (!s) return;
        // "Another set", "same again, 10 reps" or only numbers: the exercise before.
        if (!s.name) { if (!last) return; s = Object.assign({}, last, { sets: s.sets, reps: s.reps !== undefined ? s.reps : last.reps, minutes: s.minutes !== undefined ? s.minutes : last.minutes, kg: s.kg !== undefined ? s.kg : last.kg }); }
        else if (last && last.name === s.name) { if (s.reps === undefined && s.minutes === undefined) { s.reps = last.reps; s.minutes = last.minutes; } if (s.kg === undefined) s.kg = last.kg; }
        any = true; last = s;
        // Sets or reps make it a strength row, whatever the list says, so they show.
        var strength = s.reps !== undefined || s.sets !== undefined || s.kind === 'strength' || s.kg > 0, sets = Math.min(50, Math.max(1, s.sets || 1));
        var row = { key: 'said-' + rows.length, activity: s.name, kind: strength ? 'strength' : 'timed', sets: strength ? String(sets) : '', reps: s.reps !== undefined ? String(s.reps) : '',
          weightKg: s.kg > 0 ? String(Math.round(s.kg * 1000) / 1000) : '', minutes: s.minutes !== undefined ? String(Math.round(s.minutes * sets * 100) / 100) : '', calories: '', caloriesTyped: false, source: 'manual' };
        var same = rows.filter(function (r) { return r.activity === row.activity && r.kind === row.kind && r.reps === row.reps && r.weightKg === row.weightKg && !r.minutes === !row.minutes; })[0];
        if (!same) { rows.push(row); return; }
        if (strength) same.sets = String(+same.sets + sets);
        if (row.minutes) same.minutes = String(Math.round((+same.minutes + +row.minutes) * 100) / 100);
      });
      if (!any) missed.push(phrase);
    });
    var out = rows.length ? KEPhone.exercise(S, today, JSON.stringify({ op: 'rows', rows: rows, date: a.date })) : base;
    return { rows: out.rows, note: out.note, units: out.units, missed: missed };
  };
})(globalThis);
