/* Feedback on the phone, by Engage web's own rules (rules/shared.js): the same statuses and answers as its Feedback screen.
 * An item about this app (app: 'ios') is an `ios_feedback` document, which Engage web never reads: it stays between this
 * app, the shared store and the Xcode session. Items sent before that (build 15) stay in `feedback`, and both show here.
 * One about Engage web goes to `feedback`, where its builds look. Each marked-up picture is a document (feedback_pictures)
 * saved in the same commit and named in the item's phone_pictures; Engage web takes the ones on `feedback` items. */
(function () {
  function own(S, id) { return (S.ios_feedback || []).some(function (x) { return x.id === id; }); }
  /** The state the rules see for this item, so they find it in whichever collection it's in. */
  function seen(S, id) { return own(S, id) ? Object.assign({}, S, { feedback: S.ios_feedback }) : S; }
  /** The rules write to `feedback`; an item of ours goes back to its own collection. */
  function ours(ops) { return ops.map(function (o) { return Object.assign({}, o, { path: o.path.replace(/^feedback\//, 'ios_feedback/') }); }); }
  function item(S, NA, id) {
    var x = NA.byId(seen(S, id).feedback || [], id); if (!x) throw new Error('That feedback isn’t in Kel Engage anymore.'); return x;
  }
  /** Only what's offered on the screen: a build may have moved the item on since. */
  function still(x, statuses) { if (statuses.indexOf(x.status) < 0) throw new Error('This changed in Kel Engage since you opened it. Look at it again.'); return x; }

  BODY.feedback_add = function (S, today, a, NA) {
    var d = a.data, pics = (d.pictures || []).slice(0, NA.FEEDBACK_MAX_IMAGES), text = String(d.text || '').trim();
    if (!text && pics.length) text = '(see pictures)';
    var ops = NA.addFeedback(S, { kind: d.kind, panel: d.panel, text: text, screen: d.screen, images: [], now: false }, a.now, a.new_id);
    if (pics.length) ops[0].data.phone_pictures = pics.map(function (p) { return p.id; });
    if (d.app === 'ios') { ops[0].data.app = 'ios'; ops = ours(ops); }
    return { ops: ops.concat(pics.map(function (p, i) {
      return NA.put('feedback_pictures', p.id, { id: p.id, created: a.now, updated: a.now, owner: null, feedback_id: a.new_id, n: i + 1, screen: NA.cleanWhere(p.place), type: 'image/jpeg', data: p.data });
    })), note: 'Feedback sent' };
  };
  BODY.feedback_edit = function (S, today, a, NA) {
    var x = item(S, NA, a.id), d = a.data, text = String(d.text || '').trim(), was = x.text || '';
    if (was !== d.was) throw new Error('This was changed in Kel Engage after you opened it. Close it to see the newer version, then change it again.');
    if (!text && (x.phone_pictures || []).length) text = '(see pictures)';
    return { ops: NA.editFeedback(S, a.id, { kind: d.kind, text: text, screen: x.screen, now: x.now }, a.now), note: 'Saved' };
  };
  BODY.feedback_answer = function (S, today, a, NA) { still(item(S, NA, a.id), ['needs_answer']); return { ops: NA.answerFeedback(S, a.id, a.data.text, a.now), note: 'Answer sent' }; };
  BODY.feedback_approve = function (S, today, a, NA) { still(item(S, NA, a.id), ['needs_ok']); return { ops: NA.approveFeedback(S, a.id, a.now), note: 'OK sent' }; };
  BODY.feedback_result = function (S, today, a, NA) {
    still(item(S, NA, a.id), ['shipped']);
    return { ops: NA.feedbackResult(S, a.id, !!a.data.works, a.now, a.data.text), note: a.data.works ? 'Marked as working' : 'Sent back' };
  };
  BODY.feedback_withdraw = function (S, today, a, NA) {
    var x = item(S, NA, a.id); if (!NA.canEditFeedback(x)) throw new Error('This one can’t be withdrawn now.');
    return { ops: NA.withdrawFeedback(S, a.id, a.now), note: 'Withdrawn' };
  };
  BODY.feedback_pick = function (S, today, a, NA) { return { ops: NA.pickSuggestion(S, a.id, a.now), note: 'Picked' }; };
  BODY.feedback_skip = function (S, today, a, NA) { still(item(S, NA, a.id), ['suggested']); return { ops: NA.skipSuggestion(S, a.id, a.now), note: 'Skipped' }; };

  // An answer or a result goes to the collection its item is in.
  ['edit', 'answer', 'approve', 'result', 'withdraw', 'pick', 'skip'].forEach(function (k) {
    var rule = BODY['feedback_' + k];
    BODY['feedback_' + k] = function (S, today, a, NA) {
      if (!own(S, a.id)) return rule(S, today, a, NA);
      var r = rule(seen(S, a.id), today, a, NA); return Object.assign({}, r, { ops: ours(r.ops) });
    };
  });

  var STATUS = { 'new': 'New', triaged: 'Ready to build', building: 'Being built', reopened: 'Reopened', needs_answer: 'Claude has a question',
    needs_ok: 'Needs your OK', suggested: 'Suggested by Claude', shipped: 'Built · test it', verified: 'Works', declined: 'Declined' };
  KEPhone.feedback = function (S, today, now) {
    var NA = globalThis.NA, mine = S.ios_feedback || [],
      v = NA.feedbackView(Object.assign({}, S, { feedback: mine.concat((S.feedback || []).filter(function (x) { return !own(S, x.id); })) }), now);
    function row(x) {
      return {
        id: x.id, kind: x.kind === 'bug' ? 'bug' : 'idea', step: x.kind === 'step', ios: x.app === 'ios', text: x.text || '', place: x.screen || '',
        panel: NA.PANEL_LABELS[x.panel] || '', status: x.status, label: x.kind === 'idea' && x.status === 'reopened' ? 'Needs tweaks' : STATUS[x.status] || x.status,
        version: x.version || null, created: x.created ? NA.localDate(x.created) : null, note: x.note || null, question: x.question || null, answer: x.answer || null,
        broken: x.broken_detail || null, can_edit: NA.canEditFeedback(x), pictures: x.phone_pictures || [], web_pictures: NA.cleanImageIds(x.images).length,
        moved: x.moved_pictures || []
      };
    }
    return { read_only: NA.isReadOnly(S.meta), needs_you: v.needsYou.map(row), queued: v.queued.map(row), suggested: v.suggested.map(row), done: v.done.slice(0, 40).map(row) };
  };
})();
