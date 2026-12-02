// The nightly feedback digest (Todd 2026-12-02): an owner-only page. The digest is made on the server each night
// (firebase/functions/feedbackDigest.js) and kept where no client can read it (ops/*); this page asks the
// feedbackDigest callable for it, and the callable answers only the owner's verified account (anyone else gets
// "permission-denied" and this page says so). The Account page shows the link to the owner only; that is a
// convenience, not the gate.
//
//   #/digest              the newest digest
//   #/digest/YYYY-MM-DD   that day's
//
// Everything in a digest is shown as text: summaries, labels and reply drafts were written by a model from feedback
// strangers typed, so nothing here is HTML or a link. Words and order: digest_view.js.
import { h, add, toast } from '../dom.js';
import { state, changed } from '../store.js';
import { call } from '../firebase.js';
import { DIGEST_INTRO, DIGEST_NONE, DIGEST_RUNNING, DIGEST_NOT_OWNER, DIGEST_FAILED, plain, severityWord,
  flagWords, itemMeta, countWord, statTiles, platformLine, costLine, sectionsOf, isDay } from '../digest_view.js';

let css = false;
function styles() {
  if (css) return;
  css = true;
  document.head.append(h('link', { rel: 'stylesheet', href: '/digest.css' }));
}

// What this tab has asked the server for: the list, and each day's digest once opened.
const s = { uid: null, status: 'idle', list: [], running: false, days: new Map(), asking: new Set() };

const denied = (e) => /permission-denied|unauthenticated/.test(String(e?.code || ''));

async function loadList() {
  s.status = 'loading';
  try {
    const r = await call('feedbackDigest', { step: 'list' });
    s.list = Array.isArray(r?.digests) ? r.digests : [];
    s.running = r?.running === true;
    s.status = 'ready';
  } catch (e) {
    s.status = denied(e) ? 'denied' : 'failed';
  }
  changed();
}

async function loadDay(day) {
  if (s.asking.has(day)) return;
  s.asking.add(day);
  try {
    const r = await call('feedbackDigest', { step: 'get', day });
    s.days.set(day, r?.ok ? r.digest : null);
  } catch (e) {
    if (denied(e)) s.status = 'denied';
    else toast(DIGEST_FAILED);
  } finally {
    s.asking.delete(day);
  }
  changed();
}

async function copy(text) {
  try {
    await navigator.clipboard.writeText(text);
    toast('Draft copied.');
  } catch {
    toast("Couldn't copy here. Select the text instead.");
  }
}

function item(it, { openReply }) {
  const flags = flagWords(it.flags);
  const meta = itemMeta(it);
  const draft = plain(it.replyDraft, 800);
  return h('li.dg-item',
    h('p.dg-summary', plain(it.summary, 240)),
    h('p.muted.small', meta),
    flags.map((f) => h('p.dg-flag.small', f)),
    draft ? h('details.dg-reply', { open: openReply },
      h('summary', 'Draft reply'),
      h('p.dg-reply-text', draft),
      h('button.btn.ghost.small', { type: 'button', onclick: () => copy(draft) }, 'Copy draft')) : null);
}

function group(g, key) {
  const items = Array.isArray(g.items) ? g.items : [];
  const sev = severityWord(g.severity);
  const open = key === 'urgent' || key === 'questions';
  return h('article.dg-group',
    h('div.dg-group-head',
      h('strong.dg-label', plain(g.label, 120)),
      h('span.dg-count', countWord(g)),
      sev ? h(`span.dg-sev.${g.severity === 'crash' ? 'crash' : g.severity === 'broken_feature' ? 'broken' : 'minor'}`, sev) : null),
    platformLine(g) ? h('p.muted.small.dg-where', platformLine(g)) : null,
    items.length > 1 || !open
      ? h('details.dg-items-wrap', { open },
        h('summary', items.length === 1 ? 'Show the item' : `Show all ${items.length}`),
        h('ul.dg-items', items.map((it) => item(it, { openReply: key === 'questions' }))))
      : h('ul.dg-items', items.map((it) => item(it, { openReply: key === 'questions' }))));
}

function body(d) {
  const tiles = statTiles(d.counts);
  const sections = sectionsOf(d);
  const spam = d.spam && Number(d.spam.count) > 0 ? d.spam : null;
  const unsorted = Array.isArray(d.unclassified) ? d.unclassified : [];
  return [
    h('p.dg-headline', plain(d.headline, 120)),
    h('div.dg-stats', tiles.map(([label, n]) => h(`div.dg-stat${label === 'Urgent bugs' && n > 0 ? '.hot' : ''}`, h('strong', String(n)), h('span', label)))),
    Array.isArray(d.notes) && d.notes.length ? h('div.dg-notes', d.notes.map((n) => h('p.small', plain(n, 300)))) : null,
    sections.length === 0 && !spam ? h('p.muted', 'Nothing but items that could not be sorted.') : null,
    sections.map((sec) => h('section.dg-section',
      h('h2', sec.title, h('span.dg-n', ` ${sec.groups.length}`)),
      sec.groups.map((g) => group(g, sec.key)))),
    spam ? h('section.dg-section',
      h('h2', 'Spam or abuse', h('span.dg-n', ` ${spam.count}`)),
      h('p.muted.small', 'Counted and listed briefly. No reply drafts.'),
      h('ul.dg-brief', (spam.items || []).map((it) => h('li',
        h('span', plain(it.summary, 100)), h('span.muted.small', ` · Feedback ${plain(it.ref, 40)}`),
        flagWords(it.flags).length ? h('span.dg-flag.small', ` · ${flagWords(it.flags).join(' ')}`) : null)))) : null,
    unsorted.length ? h('section.dg-section',
      h('h2', 'Not sorted', h('span.dg-n', ` ${unsorted.length}`)),
      h('p.muted.small', 'The model gave no usable answer for these. Read them with the feedback tool (tools/feedback-digest.js).'),
      h('ul.dg-brief', unsorted.map((it) => h('li', itemMeta(it))))) : null,
    h('p.muted.small.dg-foot', [costLine(d), d.grouped === 'model' ? 'grouped by the model' : 'identical summaries grouped']
      .join(' · ')),
  ];
}

export function renderDigest(main, arg) {
  styles();
  const uid = state.user?.uid ?? null;
  if (s.uid !== uid) Object.assign(s, { uid, status: 'idle', list: [], running: false, days: new Map() });
  if (s.status === 'idle') loadList();
  const page = h('div.dg-page', h('h1', 'Feedback digest'));
  main.append(page);
  if (s.status === 'denied') return page.append(h('p', DIGEST_NOT_OWNER));
  if (s.status === 'failed') return page.append(h('p', DIGEST_FAILED), h('button.btn', { type: 'button', onclick: () => loadList() }, 'Try again'));
  if (s.status !== 'ready') return page.append(h('p.muted', 'Loading…'));
  page.append(h('p.muted.dg-intro', DIGEST_INTRO));
  if (s.running) page.append(h('p.dg-running', DIGEST_RUNNING));
  if (!s.list.length) return page.append(h('p', DIGEST_NONE));
  const day = isDay(arg) && s.list.some((x) => x.day === arg) ? arg : s.list[0].day;
  page.append(h('nav.dg-days', { 'aria-label': 'Digest days' }, s.list.map((x) => h('a.chip', {
    href: `#/digest/${encodeURIComponent(x.day)}`, class: x.day === day ? 'on' : '', 'aria-current': x.day === day ? 'page' : null,
  }, plain(x.label || x.day, 20), Number(x.counts?.urgent) > 0 ? h('span.dg-dot', { 'aria-label': `${x.counts.urgent} urgent` }, '!') : null))));
  if (!s.days.has(day)) {
    loadDay(day);
    return page.append(h('p.muted', 'Loading…'));
  }
  const d = s.days.get(day);
  if (!d) return page.append(h('p', DIGEST_NONE));
  add(page, body(d));
  return page;
}
