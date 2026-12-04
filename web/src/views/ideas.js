// The ideas board inside the Feedback dialog's "Ideas and votes" tab: the app's IdeasScreen.tsx embedded in its
// Feedback sheet (coquina-app apps/mobile/src/ui/screens/IdeasScreen.tsx, onBack null). Top (score) and Newest; one
// vote each, up or down (the same arrow again clears it, the other switches it); Filters (Mine, Shipped); first names
// only, as the app (core Ideas.fromFields shows a stored email-derived label as "A Coquina cook"). New ideas come from
// Send feedback, so there is no "Share an idea" here (as the app). Todd (the app's isIdeaAdmin, which the rules check
// too) gets Review ideas and Manage: approve or reject, status, hide. Report or Block is on someone else's idea, and a
// blocked person's ideas are hidden. Ideas are other people's text: only ever text.
import { h, clear, toast } from '../dom.js';
import { IDEA_STATUS_LABELS, IDEA_WAITING_FOR_REVIEW, IdeaProblem, Ideas, IdeaVote, isIdeaAdmin } from '@coquina/core-src/ideas/ideas';
import { ContentReports } from '@coquina/core-src/safety/safety';
import { ideasRemote } from '../ideas_remote.js';
import { filterSummary, hiddenWhy, manageOptions, shownIdeas, toReview } from '../ideas_board.js';
import { blocked, choose, confirmBlock, reportDialog } from './safety.js';

/** The board for [user] (signed in); returns {el, stop}: stop() ends the live reads when the dialog closes. */
export function ideasBoard(user) {
  const admin = isIdeaAdmin(user.email);
  const s = {
    newest: false, mineOnly: false, shippedOnly: false, filtersOpen: false, review: false,
    list: null, waiting: [], mine: new Map(), busy: new Set(), problem: null,
  };
  const content = h('div.ideas-content');
  const el = h('div.ideas-board', content);
  let drawer = null;
  let live = true;

  blocked.follow(user.uid);
  const offBlocked = blocked.onChange(() => draw());
  const offMine = admin ? () => {} : ideasRemote.watchMine(user.uid,
    (l) => { if (live) { s.waiting = l.filter((i) => i.hidden && Ideas.awaitingReview(i)); draw(); } });
  const off = ideasRemote.watch(admin, (l) => {
    void ideasRemote.myVotes(user.uid, l.map((i) => i.id)).then((m) => {
      if (!live) return;
      s.list = l;
      s.mine = m;
      s.problem = null;
      draw();
    });
  }, () => { if (live) { s.problem = "Couldn't load the ideas just now."; draw(); } });

  async function vote(i, tapped) {
    if (s.busy.has(i.id)) return;
    const from = s.mine.get(i.id) ?? IdeaVote.none;
    const to = IdeaVote.next(from, tapped);
    const withVote = (v) => {
      const m = new Map(s.mine);
      if (v === 0) m.delete(i.id); else m.set(i.id, v);
      return m;
    };
    s.busy.add(i.id);
    s.mine = withVote(to);
    draw();
    try {
      await ideasRemote.vote(user.uid, i, from, to);
    } catch (e) {
      s.mine = withVote(from);
      toast(e instanceof IdeaProblem ? e.message : "Couldn't count that vote just now.");
    } finally {
      s.busy.delete(i.id);
      if (live) draw();
    }
  }

  async function more(i) {
    const n = await choose(i.title, ['Report this idea', `Block ${i.firstName}`]);
    if (n === 0) await reportDialog(ContentReports.of('idea', `ideas/${i.id}`, { targetOwnerUid: i.uid, excerpt: `${i.title}\n${i.detail}` }), 'Report this idea');
    else if (n === 1) await confirmBlock(i.uid, i.firstName);
  }

  async function manage(i) {
    const opts = manageOptions(i);
    const n = await choose(i.title, opts.map(([label]) => label));
    if (n == null) return;
    const [act, value] = opts[n][1];
    const run = act === 'moderate' ? ideasRemote.moderate(i.id, value)
      : act === 'status' ? ideasRemote.setStatus(i.id, value) : ideasRemote.setHidden(i.id, value);
    await run.catch(() => toast("Couldn't change that just now."));
  }

  function row(i) {
    const myVote = s.mine.get(i.id) ?? 0;
    const score = Ideas.score(i);
    const busy = s.busy.has(i.id);
    const canVote = !i.hidden && !busy;
    const arrow = (a) => {
      const on = myVote === a;
      const word = a === 1 ? 'up' : 'down';
      return h('button.idea-arrow', {
        type: 'button', class: on ? 'on' : '', disabled: !canVote, 'aria-pressed': on ? 'true' : 'false',
        'aria-label': on ? `Take back your ${word} vote for ${i.title}` : `Vote ${word} ${i.title}`,
        onclick: () => vote(i, a),
      }, a === 1 ? '▲' : '▼');
    };
    const mineIdea = i.uid === user.uid;
    return h('li.idea',
      h('div.idea-votes', { class: myVote === 0 ? '' : 'voted' },
        arrow(1),
        h('span.idea-score', { 'aria-label': `Score ${score}: ${i.up} up, ${i.down} down` }, String(score)),
        arrow(-1)),
      h('div.idea-text',
        h('div.idea-title', i.title),
        i.detail !== '' ? h('div.idea-detail', i.detail) : null,
        h('div.idea-meta',
          h('span.muted.small', i.firstName),
          i.status !== 'new' ? h('span.idea-status', IDEA_STATUS_LABELS[i.status]) : null,
          i.hidden && Ideas.awaitingReview(i) && !admin ? h('span.muted.small', IDEA_WAITING_FOR_REVIEW)
            : i.hidden ? h('span.idea-hidden', hiddenWhy(i)) : null)),
      h('div.idea-actions',
        admin ? h('button.btn.ghost.small', { type: 'button', 'aria-label': `Manage ${i.title}`, onclick: () => manage(i) }, 'Manage') : null,
        mineIdea ? null : h('button.icon.idea-more', { type: 'button', 'aria-label': 'Report or block', title: 'Report or block', onclick: () => more(i) }, '⋮')));
  }

  function filtersDrawer() {
    const sw = (label, detail, value, set) => h('label.switch-row',
      h('span.switch-text', h('strong', label), h('span.muted.small', detail)),
      h('input', { type: 'checkbox', role: 'switch', checked: value, 'aria-label': label, onchange: (e) => { set(e.currentTarget.checked); draw(); } }));
    const close = () => { s.filtersOpen = false; drawer?.remove(); drawer = null; el.querySelector('.ideas-filter-btn')?.focus(); };
    return h('div.ideas-filters-wrap',
      h('button.ideas-scrim', { type: 'button', 'aria-label': 'Close filters', onclick: close }),
      h('aside.ideas-filters', { 'aria-label': 'Filters' },
        h('h3', 'Filters'),
        sw('Mine', 'Only ideas I sent', s.mineOnly, (v) => { s.mineOnly = v; }),
        sw('Shipped', 'Ideas that are already in the app', s.shippedOnly, (v) => { s.shippedOnly = v; }),
        h('div.row.end', h('button.btn.ghost.small', { type: 'button', onclick: close }, 'Done'))));
  }

  /** The slide-out Filters stay put while their switches redraw the list. */
  function openFilters() {
    if (drawer) return;
    s.filtersOpen = true;
    drawer = filtersDrawer();
    el.append(drawer);
    drawer.querySelector('input')?.focus({ preventScroll: true });
  }

  function draw() {
    if (!live) return;
    const focusKey = document.activeElement && el.contains(document.activeElement) ? document.activeElement.getAttribute('aria-label') : null;
    const shown = shownIdeas({ ...s, admin, blocked: new Set(blocked.map.keys()), me: user.uid });
    const summary = filterSummary(s.mineOnly, s.shippedOnly);
    const filtered = summary !== null;
    clear(content,
      h('div.ideas-intro', h('strong', "Vote up what you want, down what you don't. "), 'Votes help us decide what gets built.'),
      h('div.ideas-bar',
        h('div.seg', { role: 'radiogroup', 'aria-label': 'Order' }, ['Top', 'Newest'].map((label, n) => {
          const on = (n === 1) === s.newest;
          return h('button.seg-btn', { type: 'button', role: 'radio', 'aria-checked': on ? 'true' : 'false', class: on ? 'on' : '',
            onclick: () => { s.newest = n === 1; draw(); } }, label);
        })),
        h('button.seg-btn.ideas-filter-btn', { type: 'button', class: filtered ? 'on' : '', 'aria-label': filtered ? 'Filters, on' : 'Filters',
          onclick: () => openFilters() }, 'Filters')),
      filtered ? h('p.muted.small.ideas-summary', summary) : null,
      admin ? h('button.chip.review-chip', { type: 'button', role: 'checkbox', 'aria-checked': s.review ? 'true' : 'false', class: s.review ? 'on' : '',
        onclick: () => { s.review = !s.review; draw(); } }, `Review ideas (${toReview(s.list)})`) : null,
      s.problem !== null ? h('p', s.problem) : null,
      s.list !== null && shown.length === 0
        ? h('p.muted.ideas-empty', filtered ? 'Nothing here with these filters.' : 'No ideas yet. Be the first: send some feedback.')
        : null,
      h('ul.ideas-list', shown.map(row)));
    if (focusKey) el.querySelector(`[aria-label="${CSS.escape(focusKey)}"]`)?.focus();
  }

  draw();
  return {
    el,
    stop() {
      live = false;
      off();
      offMine();
      offBlocked();
    },
  };
}
