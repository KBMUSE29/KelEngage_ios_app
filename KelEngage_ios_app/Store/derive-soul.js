/* Soul's lessons and songs on the phone, by Engage web's own rules (rules/soul.js). Claude's drafts are checked here, and
 * nothing is saved until Kel taps Save (never-happen #5). Work sections of the lessons doc never leave the phone (#8). */
(function () {
  var MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  function name(m) { return MONTHS[+m.slice(5, 7) - 1] || m; }
  /** As the web's planMonth: this month while it has no plan, and next month from the 25th. */
  function planMonth(NA, S, today) {
    var m = today.slice(0, 7), n = NA.nextMonth(m);
    if (+today.slice(8, 10) >= 25) return NA.curriculumFor(S, n) ? null : n;
    return NA.curriculumFor(S, m) ? null : m;
  }
  function lesson(l) { return { section: l.section || '', trigger: l.trigger || '', move: l.move || '', source: l.source || '' }; }
  function week(w, i) {
    return Object.assign(lesson(w), { n: i + 1, title: w.title || '', prompt: w.prompt || '', practice: w.practice || '', lookback: w.lookback || '', done: (w.done || []).length });
  }
  KEPhone.soulLessons = function (S, today) {
    var NA = globalThis.NA, t = NA.lessonToday(S, today), p = planMonth(NA, S, today), card = NA.soulCard(S, today, today + 'T12:00:00.000Z');
    return {
      now: t ? Object.assign(week(t.week, t.index), { sunday: t.sunday }) : null,
      practice_days: card.week.practice, journal_days: card.week.journal, plan: p ? { month: p, name: name(p) } : null,
      picked: NA.weekLessons(S, today).map(lesson),
      months: (S.soul_curriculum || []).filter(function (c) { return /^\d{4}-\d{2}$/.test(c.month || '') && Array.isArray(c.weeks); })
        .sort(function (a, b) { return a.month < b.month ? 1 : -1; })
        .map(function (c) { return { id: c.month, name: name(c.month) + ' ' + c.month.slice(0, 4), current: c.month === today.slice(0, 7) ? NA.lessonWeek(today) + 1 : null, weeks: c.weeks.map(week) }; })
    };
  };
  /** arg: the lessons doc as Google Docs gives it. */
  KEPhone.lessonsFromDoc = function (S, today, arg) {
    var list = globalThis.NA.lessonsFromDoc(JSON.parse(arg));
    if (list.length < 4) throw new Error('Your Audible Lessons doc needs at least four lessons outside the work sections.');
    return list;
  };
  function checked(NA, d) {
    var w = NA.checkLessonPlan(d.answer, d.lessons); if (!w) throw new Error('The plan didn’t come back right. Try again.'); return w;
  }
  KEPhone.lessonDraft = function (S, today, arg) { return checked(globalThis.NA, JSON.parse(arg)).map(week); };
  BODY.lessons_save = function (S, today, a, NA) {
    if (a.data.month !== planMonth(NA, S, today)) throw new Error('This month already has a plan.');
    return { ops: NA.saveCurriculum(S, a.data.month, checked(NA, a.data), a.now), note: name(a.data.month) + '’s lessons are saved' };
  };

  KEPhone.soulSongs = function (S) {
    var NA = globalThis.NA;
    return NA.soulSongs(S).slice(0, 50).map(function (x) {
      return { id: x.id, title: x.title || 'Untitled', kind: x.kind === 'topic' ? 'Memorize' : 'Moment', style: x.style || '', created: x.created ? NA.localDate(x.created) : null,
        making: x.status !== 'ready', takes: (x.takes || []).map(function (t) { return NA.sunoSongUrl(t.id); }).filter(Boolean), playlist: NA.sunoPlaylistUrl(x.playlist_id) };
    });
  };
  KEPhone.songDraft = function (S, today, arg) {
    var s = globalThis.NA.checkSong(JSON.parse(arg)); if (!s) throw new Error('The song didn’t come back right. Try again.'); return s;
  };
  /** The safety card when the words need it: then Claude isn't asked at all, as on the web. */
  KEPhone.soulSafety = function (S, today, arg) { var NA = globalThis.NA; return { card: NA.soulCrisis(arg) ? NA.SOUL_SAFETY : null }; };
  /** A song Kel made in Suno, kept with its links. What it was made from isn't stored for a moment, only the day. */
  BODY.song_save = function (S, today, a, NA) {
    var d = a.data, ids = (d.clips || []).filter(NA.isSunoId);
    if (!ids.length) throw new Error('That isn’t a link to a Suno song.');
    var op = NA.saveSoulSong(S, { id: a.new_id, kind: d.kind, source: d.kind === 'topic' ? d.source : today, song: d.song, clipIds: ids }, a.now)[0];
    var ready = NA.finishSoulSong({ soul_songs: [Object.assign({ id: a.new_id }, op.data)] }, a.new_id, { clips: ids.map(function (id) { return { id: id, status: 'complete' }; }) }, a.now)[0];
    return { ops: [Object.assign({}, op, { data: Object.assign({}, op.data, ready.data) })], note: 'Song saved' };
  };
})();
