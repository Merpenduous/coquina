// Family sync window (AI economics review, Todd 2026-12-02: "your recommendations"): a family's shared plan, grocery
// list, meal wishes and pantry sync for FAMILY_SYNC.months after the family's LAST pack purchase. Any member's purchase
// renews it. Before 2026-12-02 one pack switched it on for ever; families that synced then are grandfathered until
// FAMILY_SYNC.grandfatherUntil (at least 12 months from the deploy) or their own window, whichever is later.
//
//   users/{uid}/entitlements/actions  lastPurchaseAt  when this person's newest REAL pack that still counts (credited,
//                                                     not refunded, environment not SANDBOX) was bought; written by
//                                                     the RevenueCat webhook only (lib/revenueCat.js). Test packs
//                                                     (TestFlight) and the starter (lib/starter.js) never set it.
//   families/{fid}                    entitled        true while the family syncs (read by every app build and the site)
//                                     syncUntil       Timestamp the window ends; null with entitled = no end date (the
//                                                     family allowlist), null without = never had a pack
// Both written only by the server (families.js familyStatus / refreshFamilySync); clients can't (firestore.rules
// families/{fid} update allows only name / advancedOff). Pure helpers here, for unit tests.
'use strict';

const { FAMILY_SYNC } = require('../config');

function toMillis(v) {
  if (v == null) return null;
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v.toMillis === 'function') return v.toMillis(); // Firestore Timestamp
  if (v instanceof Date) return v.getTime();
  return null;
}

/** [ms] plus [months] calendar months (UTC), clamped to the month's last day (31 Jan + 1 month = 28/29 Feb). */
function addMonths(ms, months) {
  const d = new Date(ms);
  const y = d.getUTCFullYear();
  const m = d.getUTCMonth() + months;
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  return Date.UTC(y, m, Math.min(d.getUTCDate(), last), d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds(), d.getUTCMilliseconds());
}

/**
 * A ledger that holds a REAL pack (packs-only economics review, 2026-12-02: test packs never unlock family sync): real
 * actions bought minus real actions refunded above 0. Test (SANDBOX, e.g. TestFlight) packs are bought / refunded too,
 * marked testBought / testRefunded (lib/revenueCat.js). The starter's fields (starterBalance, ...) never count.
 */
function everBought(actions) {
  const n = (k) => (actions && typeof actions[k] === 'number' ? Math.max(0, actions[k]) : 0);
  return (n('bought') - n('testBought')) - (n('refunded') - n('testRefunded')) > 0;
}

const grandfatherMs = () => Date.parse(FAMILY_SYNC.grandfatherUntil);

/**
 * When one member's purchases keep the family syncing until (epoch ms), Infinity for the family allowlist (no end), or
 * null when they never had a pack. Pure.
 */
function memberUntil({ actions, allowlisted = false }) {
  if (allowlisted) return Infinity;
  const last = toMillis(actions && actions.lastPurchaseAt);
  let until = last == null ? null : addMonths(last, FAMILY_SYNC.months);
  // Grandfathered: anyone with a pack on record keeps at least the cut-over date. A purchase after the change always
  // reaches past it, so this only ever helps the families that synced before.
  if (everBought(actions)) until = Math.max(until ?? 0, grandfatherMs());
  return until;
}

/** The family's end date: the latest of its members' (null = none of them ever had a pack). Pure. */
function familyUntil(memberUntils) {
  let best = null;
  for (const u of memberUntils) if (u != null && (best == null || u > best)) best = u;
  return best;
}

/** Does a family with end date [until] sync at [nowMs]? Pure. */
function syncsAt(until, nowMs) {
  return until != null && until > nowMs;
}

/** The fields families/{fid} should hold for [until] at [nowMs]: {entitled, syncUntilMs} (null = no date). Pure. */
function familyFields(until, nowMs) {
  return { entitled: syncsAt(until, nowMs), syncUntilMs: until == null || until === Infinity ? null : until };
}

/**
 * Pure: the newest REAL (not SANDBOX) purchase that still counts, from purchases/{id} docs of one person ({id, data}), with the one being
 * changed now ([changedId]) taken as [changedCounts]. Epoch ms or null.
 */
function lastCountingPurchase(docs, changedId, changedCounts) {
  let best = null;
  for (const { id, data } of docs) {
    // Real purchases only: a test (SANDBOX) pack never keeps a family syncing.
    if (data && String(data.environment || '').trim().toUpperCase() === 'SANDBOX') continue;
    const counts = id === changedId ? changedCounts : (data && data.credited !== false && data.refunded !== true);
    const at = toMillis(data && data.createdAt);
    if (counts && at != null && (best == null || at > best)) best = at;
  }
  return best;
}

module.exports = { toMillis, addMonths, everBought, memberUntil, familyUntil, syncsAt, familyFields, lastCountingPurchase,
  grandfatherMs };
