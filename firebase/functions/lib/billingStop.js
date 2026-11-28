// Todd's change (2026-11-27, $100/month picked on a card at 09:12Z): a hard spending stop for recipe-14bb2.
//
// A Cloud Billing budget ($100/month, billing account 01D67C-206757-53D514, scoped to recipe-14bb2) publishes its
// status to the Pub/Sub topic `billing-kill` several times a day. When the month's cost reaches the budget, the
// stopBilling function (index.js) detaches billing from the project. That is the only reliable "stop": everything paid
// stops at once (Cloud Functions, Storage beyond the free tier, Firestore beyond the free quota, Cloud Scheduler) until
// Todd re-links billing in the console. It is idempotent: a project already without billing is left alone, and
// messages under budget do nothing.
//
// The function's service account needs permission to change the project's billing (Project Billing Manager on
// recipe-14bb2, plus Billing Account User on the billing account is NOT needed to detach). Todd grants it himself.
'use strict';

const PROJECT_ID = 'recipe-14bb2';
const BILLING_API = 'https://cloudbilling.googleapis.com/v1';

/**
 * The budget notification (the Pub/Sub message's JSON data) -> {stop, reason}. Stops only when costAmount >= budgetAmount
 * for a budget in USD; anything unreadable never stops billing.
 */
function decide(notification) {
  const n = notification || {};
  const cost = Number(n.costAmount);
  const budget = Number(n.budgetAmount);
  if (!Number.isFinite(cost) || !Number.isFinite(budget) || budget <= 0) return { stop: false, reason: 'unreadable' };
  if (n.currencyCode && n.currencyCode !== 'USD') return { stop: false, reason: 'not USD' };
  if (cost < budget) return { stop: false, reason: `under budget (${cost.toFixed(2)} of ${budget.toFixed(2)})` };
  return { stop: true, reason: `budget reached (${cost.toFixed(2)} of ${budget.toFixed(2)})` };
}

/** Pub/Sub message data (base64 JSON) -> the notification object, or null. */
function parseMessage(dataBase64) {
  try {
    return JSON.parse(Buffer.from(String(dataBase64 || ''), 'base64').toString('utf8'));
  } catch (e) {
    return null;
  }
}

/**
 * Detaches billing from [projectId] with an authorized [request] ({url, method, data} -> {data}; google-auth-library's
 * client.request). Returns 'already-off' when billing is not enabled (idempotent) or 'detached'.
 */
async function detachBilling(request, projectId = PROJECT_ID) {
  const url = `${BILLING_API}/projects/${projectId}/billingInfo`;
  const info = (await request({ url, method: 'GET' })).data || {};
  if (!info.billingEnabled) return 'already-off';
  await request({ url, method: 'PUT', data: { billingAccountName: '' } });
  return 'detached';
}

module.exports = { PROJECT_ID, decide, parseMessage, detachBilling };
