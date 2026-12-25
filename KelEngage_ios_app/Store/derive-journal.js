/* Writing in the journal from the phone, by Engage web's own rules (rules/soul.js): the day's Google Doc, the exact text
 * added to it, the safety check, and the day's row in the list. Kel's words go only to Drive; the store gets the first
 * line and the link, as on the web. */
BODY.journal_index = function (S, today, a, NA) {
  var d = a.data;
  return { ops: NA.indexJournalEntry(S, { date: d.date, text: d.text, fileId: d.file_id, link: null }, a.now), note: 'Saved to your journal' };
};
KEPhone.journal = function (S, today, arg) {
  var NA = globalThis.NA, a = JSON.parse(arg), x = NA.byId(S.soul_journal_index || [], NA.journalIndexId(a.date)), c = NA.SOUL_SAFETY;
  return {
    folder: NA.SOUL_JOURNAL_FOLDER, title: NA.journalTitle(a.date), file_id: (x && x.drive_file_id) || null,
    first: a.text.trim() ? NA.journalChunk(a.text, a.time, true) : '', next: a.text.trim() ? NA.journalChunk(a.text, a.time, false) : '',
    crisis: NA.soulCrisis(a.text), safety: { title: c.title, lines: c.lines, links: c.links.map(function (l) { return { label: l.label, href: l.href }; }) }
  };
};
