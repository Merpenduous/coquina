// Meal Train (app 1.0.33): a sign-up calendar where people pick a day to bring someone a meal, and the person the
// meals are for (the receiver) adds when and where to deliver, for the whole train or a single day.
//
// Data (same documents the app writes; per-field `_ts` + isDeleted, so pushFields):
//   groups/{g}/mealTrains/{t}            {groupId, organizerUid, recipientName, householdSize, allergies, startEpochDay,
//                                         endEpochDay, daysNeededMask, takeoutOk, createdAt, updatedAt, recipientUid?}
//   .../private/details                  {address, dropoffWindow, dropoffNotes, updatedAt}: organizer, receiver and
//                                         people with a day only
//   .../slots/{t}-{epochDay}             {trainId, epochDay, volunteerUid, volunteerName, dishTitle, recipeId, takeout,
//                                         note, deliveryNote?, updatedAt}
//   .../claims/{uid}                     {slotId, updatedAt}: lets the rules see "this person has a day"
// Rules: only the organizer creates days; anyone in the group takes an open day or gives their own back; the receiver
// edits the private details and each day's deliveryNote.
import { h, add, toast, dialog, confirmDialog } from '../dom.js';
import { state, uid, changed } from '../store.js';
import { onUserChange } from '../user_resets.js';
import { watchCollection, watchDoc, pushFields, createDoc, deleteDoc } from '../firebase.js';
import {
  newTrainFields, newSlotFields, slotId, trainDays, todayEpochDay, isoOfEpochDay, epochDayOfIso, dateOfEpochDay,
  weekdayOf, newId,
} from '../model.js';
import { nameForOthers } from '../person_name.js';

const subs = new Map(); // path -> {unsub, data}
const DOW = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
// A data change, not a navigation: store.changed leaves a half-filled Add a recipe or Cookbook form alone (a pretend
// hashchange rebuilt it, and the typed fields were lost whenever a class recipe or a train changed in the background).
const rerender = () => changed();

/** Live data at [path] (collection or doc), shared between renders; returns what is known so far. */
function live(path, kind) {
  if (!subs.has(path)) {
    const entry = { data: kind === 'doc' ? undefined : null, error: null };
    const onErr = (e) => { entry.error = e; entry.data = kind === 'doc' ? null : new Map(); rerender(); };
    if (kind === 'doc') entry.unsub = watchDoc(path, (d) => { entry.data = d; rerender(); }, onErr);
    else {
      const i = path.lastIndexOf('/');
      entry.unsub = watchCollection(path.slice(0, i), path.slice(i + 1), (d) => { entry.data = d; rerender(); }, onErr);
    }
    subs.set(path, entry);
  }
  return subs.get(path);
}

/** Stop listening to everything except what [keep] starts with (called when leaving a train). */
export function dropMealTrainSubs(keep = '') {
  for (const [p, e] of subs) if (!keep || !p.startsWith(keep)) { e.unsub?.(); subs.delete(p); }
}

// Sign-out ends every listener with an error, which left an empty list here for good: start again at the next sign-in.
onUserChange(() => dropMealTrainSubs());

const dayLong = (d) => {
  const { y, m, d: dd } = dateOfEpochDay(d);
  return `${DOW[weekdayOf(d)]}, ${MONTHS[m - 1]} ${dd}${y !== dateOfEpochDay(todayEpochDay()).y ? `, ${y}` : ''}`;
};
/** The volunteer name the group sees on a day I take (core PersonNames, as the app's MealTrainRepository). */
const myName = () => nameForOthers(state.user);

/** The trains of one group, for its page. */
export function groupTrainsSection(g) {
  const trains = live(`groups/${g.id}/mealTrains`).data;
  const list = trains ? [...trains.values()].sort((a, b) => (b.startEpochDay || 0) - (a.startEpochDay || 0)) : null;
  return h('section.panel',
    h('div.row.between', h('h2', 'Meal trains'), h('button.btn.small', { onclick: () => createTrainDialog(g) }, '+ Start a meal train')),
    list == null ? h('p.muted', 'Loading…') : list.length ? h('div.train-list', list.map((t) => h('a.train-card', { href: `#/groups/${encodeURIComponent(g.id)}/train/${encodeURIComponent(t.id)}` },
      h('strong', `Meals for ${t.recipientName || 'someone'}`),
      h('span.muted.small', `${dayLong(t.startEpochDay)} – ${dayLong(t.endEpochDay)}`))))
      : h('p.muted', 'No meal trains in this group yet.'));
}

/** "Start a meal train": [g] = the group it belongs to (null = pick one). */
export async function createTrainDialog(g = null) {
  const groups = [...(state.groups?.values() || [])];
  const today = todayEpochDay();
  const res = await dialog('Start a meal train', (close) => {
    const pick = g ? null : h('select', groups.map((x) => h('option', { value: x.id }, x.name)));
    const who = h('input', { required: true, maxlength: 60, placeholder: 'e.g. the Johnsons' });
    const start = h('input', { type: 'date', value: isoOfEpochDay(today + 1), required: true });
    const end = h('input', { type: 'date', value: isoOfEpochDay(today + 14), required: true });
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map((d, i) => h('label.check', h('input', { type: 'checkbox', value: i, checked: true }), d));
    const size = h('input', { type: 'number', min: 1, max: 30, placeholder: 'e.g. 4' });
    const allergies = h('input', { maxlength: 200, placeholder: 'e.g. no nuts' });
    const takeout = h('input', { type: 'checkbox', checked: true });
    const address = h('input', { maxlength: 200, placeholder: 'Only people with a day see it' });
    const windowIn = h('input', { maxlength: 80, placeholder: 'e.g. 5–6 pm' });
    const notes = h('textarea', { rows: 2, maxlength: 500, placeholder: 'e.g. leave it in the cooler on the porch' });
    if (!g && !groups.length) return h('p', 'A meal train belongs to a group. Create a group first, then start the train from it.');
    return h('form.form', {
      onsubmit: (e) => {
        e.preventDefault();
        const s = epochDayOfIso(start.value);
        const en = epochDayOfIso(end.value);
        if (!who.value.trim() || s == null || en == null) return;
        const mask = days.reduce((m, l) => (l.querySelector('input').checked ? m | (1 << Number(l.querySelector('input').value)) : m), 0);
        if (!mask) { toast('Pick at least one day of the week.'); return; }
        if (en < s) { toast('The last day is before the first.'); return; }
        if (en - s > 90) { toast('A meal train can run up to 90 days.'); return; }
        const n = parseInt(size.value, 10);
        close({
          groupId: g ? g.id : pick.value, recipientName: who.value.trim(), startEpochDay: s, endEpochDay: en, daysNeededMask: mask,
          householdSize: Number.isInteger(n) && n > 0 ? n : null, allergies: allergies.value.trim() || null, takeoutOk: takeout.checked,
          address: address.value.trim() || null, dropoffWindow: windowIn.value.trim() || null, dropoffNotes: notes.value.trim() || null,
        });
      },
    },
    pick ? h('label', 'Group', pick) : null,
    h('label', 'Meals for', who),
    h('div.row.wrap', h('label', 'First day', start), h('label', 'Last day', end)),
    h('fieldset', h('legend', 'Days that need a meal'), h('div.row.wrap', days)),
    h('div.row.wrap', h('label', 'People eating', size), h('label', 'Allergies or dislikes', allergies)),
    h('label.check', takeout, 'Takeout or a gift card is fine too'),
    h('fieldset', h('legend', 'When and where (private)'), h('label', 'Address', address), h('label', 'Drop-off window', windowIn), h('label', 'Notes', notes)),
    h('div.row.end', h('button.btn', { type: 'submit' }, 'Start the train')));
  }, { wide: true });
  if (!res) return;
  try {
    const now = Date.now();
    const id = newId();
    const base = `groups/${res.groupId}`;
    await pushFields(base, 'mealTrains', id, newTrainFields({ ...res, organizerUid: uid(), now }));
    await pushFields(`${base}/mealTrains/${id}`, 'private', 'details', {
      address: res.address, dropoffWindow: res.dropoffWindow, dropoffNotes: res.dropoffNotes, updatedAt: now,
    });
    for (const d of trainDays(res.startEpochDay, res.endEpochDay, res.daysNeededMask)) {
      await pushFields(`${base}/mealTrains/${id}`, 'slots', slotId(id, d), newSlotFields(id, d, now));
    }
    toast(`Meal train for ${res.recipientName} started. Share the group's invite so people can sign up.`);
    location.hash = `#/groups/${encodeURIComponent(res.groupId)}/train/${encodeURIComponent(id)}`;
  } catch {
    toast("Couldn't start the meal train. Check your connection and try again.");
  }
}

/** One train: the sign-up calendar, the receiver's details and per-day notes. */
export function renderTrain(main, g, trainId) {
  const tpath = `groups/${g.id}/mealTrains/${trainId}`;
  dropMealTrainSubs(`groups/${g.id}/mealTrains`);
  const trains = live(`groups/${g.id}/mealTrains`).data;
  const t = trains?.get(trainId);
  if (!t) {
    add(main, h('p.crumb', h('a', { href: `#/groups/${encodeURIComponent(g.id)}` }, `← ${g.name}`)),
      h('div.empty', trains ? 'That meal train has ended or was removed.' : 'Loading…'));
    return;
  }
  const slotsMap = live(`${tpath}/slots`).data || new Map();
  const details = live(`${tpath}/private/details`, 'doc');
  const me = uid();
  const organizer = t.organizerUid === me;
  const receiver = t.recipientUid === me;
  const slots = [...slotsMap.values()].filter((s) => Number.isInteger(s.epochDay)).sort((a, b) => a.epochDay - b.epochDay);
  const mine = slots.filter((s) => s.volunteerUid === me);
  const today = todayEpochDay();
  const canSeePrivate = organizer || receiver || mine.length > 0;
  const open = slots.filter((s) => !s.volunteerUid && s.epochDay >= today).length;
  const members = Object.entries(g.members || {}).map(([id, m]) => ({ id, ...m }));

  add(main,
    h('p.crumb', h('a', { href: `#/groups/${encodeURIComponent(g.id)}` }, `← ${g.name}`)),
    h('div.page-head', h('h1', `Meals for ${t.recipientName || 'someone'}`),
      organizer ? h('div.tools', h('button.btn.ghost.small.danger-text', { onclick: () => endTrain(g, t) }, 'End this train')) : null),
    h('p.lede', `${dayLong(t.startEpochDay)} to ${dayLong(t.endEpochDay)} · ${open ? `${open} open day${open === 1 ? '' : 's'}` : 'every day is covered'}`),
    h('div.train-facts',
      t.householdSize ? h('span.tag.soft', `${t.householdSize} people`) : null,
      t.allergies ? h('span.tag', `Allergies: ${t.allergies}`) : null,
      h('span.tag.soft', t.takeoutOk ? 'Takeout or gift cards welcome' : 'Home-cooked meals, please')),
    organizer ? h('section.panel', h('h2', 'Meals are for'),
      h('p.muted', 'Pick the group member the meals are for, so they can add when and where to deliver.'),
      h('select', {
        'aria-label': 'Meals are for',
        onchange: (e) => pushFields(`groups/${g.id}`, 'mealTrains', t.id, { recipientUid: e.target.value || null, updatedAt: Date.now() })
          .catch(() => toast("Couldn't save that.")),
      }, h('option', { value: '' }, 'Nobody in the group yet'),
      members.map((m) => h('option', { value: m.id, selected: t.recipientUid === m.id ? true : null }, m.id === me ? `${m.name} (you)` : m.name)))) : null,
    canSeePrivate ? detailsPanel(g, t, details, organizer || receiver) : h('p.muted.small', 'The address and drop-off details show once you sign up for a day.'),
    h('section.panel.wide', h('h2', 'Sign-up calendar'),
      h('p.muted', receiver ? 'People signing up to bring you meals. Add a note to any day for that person.' : 'Pick an open day to bring a meal.'),
      calendar(g, t, slots, { me, receiver, organizer, today })));
}

function detailsPanel(g, t, details, canEdit) {
  const d = details.data;
  if (d === undefined) return h('section.panel', h('h2', 'When and where'), h('p.muted', 'Loading…'));
  if (details.error) return h('section.panel', h('h2', 'When and where'), h('p.muted', "You can't see these details yet."));
  return h('section.panel', h('h2', 'When and where'),
    h('dl.details',
      h('dt', 'Address'), h('dd', d?.address || '—'),
      h('dt', 'Drop-off window'), h('dd', d?.dropoffWindow || '—'),
      h('dt', 'Notes'), h('dd', d?.dropoffNotes || '—')),
    canEdit ? h('button.btn.ghost.small', { onclick: () => editDetails(g, t, d || {}) }, 'Edit') : null);
}

async function editDetails(g, t, d) {
  const res = await dialog('When and where', (close) => {
    const a = h('input', { value: d.address || '', maxlength: 200 });
    const w = h('input', { value: d.dropoffWindow || '', maxlength: 80, placeholder: 'e.g. 5–6 pm' });
    const n = h('textarea', { rows: 3, maxlength: 500, value: d.dropoffNotes || '' });
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); close({ address: a.value.trim() || null, dropoffWindow: w.value.trim() || null, dropoffNotes: n.value.trim() || null }); } },
      h('label', 'Address', a), h('label', 'Drop-off window', w), h('label', 'Notes for everyone bringing a meal', n),
      h('p.muted.small', 'Only the organizer, the person the meals are for, and people with a day can see this.'),
      h('div.row.end', h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (!res) return;
  pushFields(`groups/${g.id}/mealTrains/${t.id}`, 'private', 'details', { ...res, updatedAt: Date.now() })
    .then(() => toast('Saved')).catch(() => toast("Couldn't save. Only the organizer or the person the meals are for can change this."));
}

function calendar(g, t, slots, ctx) {
  if (!slots.length) return h('p.muted', 'No days yet.');
  const byDay = new Map(slots.map((s) => [s.epochDay, s]));
  const first = slots[0].epochDay - weekdayOf(slots[0].epochDay);
  const last = slots[slots.length - 1].epochDay;
  const grid = h('div.month.train-cal', DOW.map((d) => h('div.dow', d)));
  for (let d = first; d <= last + (6 - weekdayOf(last)); d++) {
    const s = byDay.get(d);
    const { d: dd, m } = dateOfEpochDay(d);
    const past = d < ctx.today;
    grid.append(h('div.day', { class: [s ? '' : 'other', past ? 'past' : '', d === ctx.today ? 'today' : ''].join(' ') },
      h('div.day-head', h('span.num', dd === 1 || d === first ? `${MONTHS[m - 1].slice(0, 3)} ${dd}` : String(dd))),
      s ? slotCell(g, t, s, past, ctx) : null));
  }
  return grid;
}

function slotCell(g, t, s, past, ctx) {
  const taken = !!s.volunteerUid;
  const mineDay = s.volunteerUid === ctx.me;
  const note = s.deliveryNote ? h('div.delivery-note', { title: 'Note from the person the meals are for' }, `📝 ${s.deliveryNote}`) : null;
  return h('div.slot',
    taken
      ? h('button.slot-taken', { class: mineDay ? 'mine' : '', onclick: mineDay ? () => editClaim(g, t, s) : null, disabled: mineDay ? null : true },
        h('strong', mineDay ? 'You' : (s.volunteerName || 'Someone')), s.dishTitle ? h('span', s.dishTitle) : s.takeout ? h('span', 'Takeout') : null)
      : past ? h('span.muted.small', 'Open') : h('button.btn.small.slot-open', { onclick: () => claim(g, t, s) }, 'Bring a meal'),
    (mineDay || ctx.receiver || ctx.organizer) ? note : null,
    ctx.receiver && !past ? h('button.link.small', { onclick: () => editDeliveryNote(g, t, s) }, s.deliveryNote ? 'Edit note' : 'Add a note') : null);
}

async function claimDialog(t, s, existing = null) {
  return dialog(`Bring a meal on ${dayLong(s.epochDay)}`, (close) => {
    const dish = h('input', { maxlength: 100, value: existing?.dishTitle || '', placeholder: 'e.g. chicken pot pie (optional)' });
    const takeout = h('input', { type: 'checkbox', checked: !!existing?.takeout });
    const note = h('input', { maxlength: 200, value: existing?.note || '', placeholder: 'e.g. I can drop off by 6' });
    return h('form.form', {
      onsubmit: (e) => { e.preventDefault(); close({ dishTitle: dish.value.trim() || null, takeout: takeout.checked, note: note.value.trim() || null }); },
    },
    h('label', 'What you\'re bringing', dish),
    t.takeoutOk ? h('label.check', takeout, 'Takeout or a gift card') : null,
    h('label', 'Note for the family (optional)', note),
    h('div.row.end',
      existing ? h('button.btn.ghost.danger-text', { type: 'button', onclick: () => close({ giveBack: true }) }, 'Give this day back') : null,
      h('button.btn', { type: 'submit' }, existing ? 'Save' : 'Sign me up')));
  });
}

async function claim(g, t, s) {
  const res = await claimDialog(t, s);
  if (!res) return;
  const path = `groups/${g.id}/mealTrains/${t.id}`;
  try {
    await pushFields(path, 'slots', s.id, {
      volunteerUid: uid(), volunteerName: myName(), dishTitle: res.dishTitle, recipeId: null, takeout: !!res.takeout, note: res.note, updatedAt: Date.now(),
    });
    // The claim index lets the rules show this person the address and drop-off details.
    await pushFields(path, 'claims', uid(), { slotId: s.id, updatedAt: Date.now() }).catch(() => {});
    toast(`Thank you! You're bringing a meal on ${dayLong(s.epochDay)}.`);
  } catch {
    toast('Someone may have just taken that day. Pick another one.');
  }
}

async function editClaim(g, t, s) {
  const res = await claimDialog(t, s, s);
  if (!res) return;
  const path = `groups/${g.id}/mealTrains/${t.id}`;
  if (res.giveBack) {
    if (!(await confirmDialog('Give this day back?', 'It opens up again so someone else can take it.', 'Give it back'))) return;
    pushFields(path, 'slots', s.id, { volunteerUid: null, volunteerName: null, dishTitle: null, recipeId: null, takeout: false, note: null, updatedAt: Date.now() })
      .then(() => toast('Day given back.')).catch(() => toast("Couldn't give it back. Try again."));
    return;
  }
  pushFields(path, 'slots', s.id, { dishTitle: res.dishTitle, takeout: !!res.takeout, note: res.note, updatedAt: Date.now() })
    .then(() => toast('Saved')).catch(() => toast("Couldn't save."));
}

async function editDeliveryNote(g, t, s) {
  const note = await dialog(`Note for ${dayLong(s.epochDay)}`, (close) => {
    const i = h('textarea', { rows: 3, maxlength: 300, value: s.deliveryNote || '', placeholder: 'e.g. we\'re out until 7 that day, leave it with the neighbor' });
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); close({ v: i.value.trim() || null }); } },
      i, h('p.muted.small', 'The person bringing the meal that day sees this.'), h('div.row.end', h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (!note) return;
  pushFields(`groups/${g.id}/mealTrains/${t.id}`, 'slots', s.id, { deliveryNote: note.v, updatedAt: Date.now() })
    .then(() => toast('Note saved')).catch(() => toast("Couldn't save the note."));
}

async function endTrain(g, t) {
  if (!(await confirmDialog('End this meal train?', 'It disappears for everyone in the group.', 'End it', true))) return;
  try {
    await deleteDoc(`groups/${g.id}`, 'mealTrains', t.id);
    location.hash = `#/groups/${encodeURIComponent(g.id)}`;
    toast('Meal train ended.');
  } catch { toast("Couldn't end it."); }
}

export { createDoc };
