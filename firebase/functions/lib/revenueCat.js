// Phase 8 billing (app 1.0.13): one RevenueCat event -> the action ledger. Called by revenueCatWebhook (index.js) and
// by the emulator tests. See index.js for the webhook itself and lib/ledger.js for the rules.
'use strict';

const { FieldValue } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');
const { PATHS } = require('../config');
const quota = require('./quota');
const ledger = require('./ledger');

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
async function applyRevenueCatEvent(db, event, { resolveUid = existingUid } = {}) {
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
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(purchaseRef);
    const existing = snap.exists ? snap.data() : null;
    const owner = (existing && existing.uid) || uid;
    const plan = ledger.planPurchase(action, existing, actions);
    if (!plan) return { status: 'repeat', id };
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
    tx.set(purchaseRef, record, { merge: true });
    if (plan.delta !== 0) {
      const field = plan.delta > 0 ? 'bought' : 'refunded';
      tx.set(db.doc(PATHS.actions(owner)), {
        balance: FieldValue.increment(plan.delta), [field]: FieldValue.increment(Math.abs(plan.delta)),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
      // Packs sold this month raise this month's caps (and a refund lowers them again).
      tx.set(globalRef, { packActions: FieldValue.increment(plan.delta),
        bonusMicros: FieldValue.increment(Math.sign(plan.delta) * ledger.bonusMicrosFor(Math.abs(plan.delta))),
        month: quota.monthKey(now) }, { merge: true });
    }
    return { status: action, id, delta: plan.delta };
  });
}


module.exports = { applyRevenueCatEvent, existingUid };
