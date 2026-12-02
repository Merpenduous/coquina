// Phase 8 billing (app 1.0.13): one RevenueCat event -> the action ledger. Called by revenueCatWebhook (index.js) and
// by the emulator tests. See index.js for the webhook itself and lib/ledger.js for the rules.
'use strict';

const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');
const { PATHS } = require('../config');
const quota = require('./quota');
const ledger = require('./ledger');
const familySync = require('./familySync');

async function existingUid(ids) {
  for (const id of ids) {
    try {
      await getAuth().getUser(id);
      return id;
    } catch (_) {
      // not a Firebase user (an alias, or an account already deleted)
    }
  }
  return null;
}

/** Applies one RevenueCat event to the ledger. Exported for the emulator tests. */
async function applyRevenueCatEvent(db, event, { resolveUid = existingUid,
  refreshFamilies = (uid) => require('../families').refreshFamiliesOf(uid) } = {}) {
  const action = ledger.eventAction(event);
  if (action === 'ignore') return { status: 'ignored', type: event && event.type };
  const actions = ledger.packActions(event.product_id);
  if (!actions) return { status: 'ignored', reason: 'product', product: String(event.product_id || '') };
  const id = ledger.purchaseId(event);
  if (!id) return { status: 'ignored', reason: 'no-transaction' };
  const uid = await resolveUid(ledger.candidateUids(event));
  const now = new Date();
  const purchaseRef = db.collection(PATHS.purchases).doc(id);
  const globalRef = db.collection(PATHS.usageCollection).doc(quota.globalUsageId(now));
  const out = await db.runTransaction(async (tx) => {
    const snap = await tx.get(purchaseRef);
    const existing = snap.exists ? snap.data() : null;
    const owner = (existing && existing.uid) || uid;
    const plan = ledger.planPurchase(action, existing, actions);
    if (!plan) return { status: 'repeat', id };
    // Family sync window (2026-12-02, lib/familySync.js): a refund, or a reversed one, moves the person's
    // lastPurchaseAt to their newest pack that still counts. Read here, before any write in the transaction.
    let recount = null;
    if (plan.delta !== 0 && owner && action !== 'credit') {
      const mine = await tx.get(db.collection(PATHS.purchases).where('uid', '==', owner));
      recount = familySync.lastCountingPurchase(mine.docs.map((d) => ({ id: d.id, data: d.data() })), id, action === 'unrefund');
    }
    const record = {
      ...plan.record, productId: String(event.product_id), actions, store: String(event.store || ''),
      environment: String(event.environment || ''), uid: owner || null,
      lastEvent: String(event.type), lastEventId: String(event.id || ''), updatedAt: FieldValue.serverTimestamp(),
    };
    if (!existing) record.createdAt = FieldValue.serverTimestamp();
    if (plan.delta !== 0 && !owner) {
      // Nobody to credit (anonymous buyer): kept, so it can be assigned by hand; RevenueCat is not asked again.
      tx.set(purchaseRef, { ...record, unassigned: true }, { merge: true });
      return { status: 'unassigned', id };
    }
    // Todd 2026-12-01 ("add a $5 limit to testers"): a test purchase (SANDBOX: TestFlight, nobody is charged) still
    // credits its actions, so testers can try the features, but is marked (testBought / testRefunded) and never
    // raises the app-wide caps. bought still counts it, as before (cloud sync is unchanged; see the PR).
    const test = ledger.isTestEnvironment(event.environment) || ledger.isTestEnvironment(existing && existing.environment);
    // DB review CP-1: a real purchase's net revenue raises this month's paid cap (ledger.paidCapMicros). It is kept on
    // the purchase (netMicros), so a refund, or a reversed refund, moves the month by exactly that much.
    const net = test || plan.delta === 0 ? 0
      : (action === 'credit' ? ledger.netRevenueMicros(event) : Math.max(0, Number(existing && existing.netMicros) || 0));
    if (action === 'credit' && !test && plan.delta > 0) record.netMicros = net;
    tx.set(purchaseRef, record, { merge: true });
    if (plan.delta !== 0) {
      const field = plan.delta > 0 ? 'bought' : 'refunded';
      const change = {
        balance: FieldValue.increment(plan.delta), [field]: FieldValue.increment(Math.abs(plan.delta)),
        updatedAt: FieldValue.serverTimestamp(),
      };
      if (test) change[plan.delta > 0 ? 'testBought' : 'testRefunded'] = FieldValue.increment(Math.abs(plan.delta));
      // Family sync window: a credited REAL pack starts the person's 12 months now (any member's purchase renews it).
      // Test packs (SANDBOX, e.g. TestFlight) never do (packs-only economics review, 2026-12-02).
      if (action === 'credit') {
        if (!test) change.lastPurchaseAt = FieldValue.serverTimestamp();
      } else if (!test) {
        change.lastPurchaseAt = recount == null ? FieldValue.delete() : Timestamp.fromMillis(recount);
      }
      tx.set(db.doc(PATHS.actions(owner)), change, { merge: true });
      // Real packs sold this month raise this month's caps (and a refund lowers them again). Test packs do neither.
      if (!test) {
        tx.set(globalRef, { packActions: FieldValue.increment(plan.delta),
          bonusMicros: FieldValue.increment(Math.sign(plan.delta) * ledger.bonusMicrosFor(Math.abs(plan.delta))),
          packNetMicros: FieldValue.increment(Math.sign(plan.delta) * net),
          month: quota.monthKey(now) }, { merge: true });
      }
    }
    return { status: action, id, delta: plan.delta, test, owner };
  });
  // Every family the buyer is in sees its new end date at once (best effort: familyStatus recomputes it anyway).
  if (out.owner && out.delta) {
    await refreshFamilies(out.owner);
  }
  const { owner, ...rest } = out; // eslint-disable-line no-unused-vars
  return rest;
}


module.exports = { applyRevenueCatEvent, existingUid };
