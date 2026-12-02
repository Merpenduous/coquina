// Ops alerts (DB review RO-6 / CP-2, 2026-12-02). The few log lines that someone must hear about the same day: the
// cost warnings, the paid AI backstop, the billing kill switch and a failed account deletion. Each is ONE line of JSON
// on stdout/stderr, which Cloud Run (2nd gen functions) turns into a structured entry:
//
//   jsonPayload.coquinaOps = "<event>"   the stable marker the log-based metric and alert policies match on
//   jsonPayload.message    = the same human text these lines always had (so log searches keep working)
//   severity               = WARNING or ERROR
//
// tools/ops-setup.js builds the metric (coquina_ops_events, label event) and the alert policies from OPS_EVENTS, so a
// new event added here and to ALERTS below gets its alert by re-running `node firebase/tools/ops-setup.js alerts`.
// Only numbers, ids and our own words go in: never a payload, an answer, an email or a name.
'use strict';

const MARKER = 'coquinaOps';

/** Every event name. Changing one breaks its alert until ops-setup.js alerts is run again: add, never rename. */
const OPS_EVENTS = Object.freeze({
  STOP_BILLING: 'stop_billing', // budget reached: billing is being / was detached (lib/billingStop.js)
  PAID_PAUSED: 'paid_backstop_reached', // a paid request was refused: the paid month or one account's day cap
  PAID_80: 'paid_backstop_80', // the paid month, or one account's paid day, passed 80% of its cap
  COST_DAY: 'cost_day_warning', // the app's AI cost today passed AI_LIMITS.costWarnDayDollars
  COST_ACCOUNT: 'cost_account_warning', // one account's AI cost this month passed AI_LIMITS.costWarnPersonDollars
  DELETE_ACCOUNT_FAILED: 'delete_account_failed', // deleteAccount threw (e.g. a missing collection-group index)
});

/**
 * The alert policies tools/ops-setup.js keeps in Cloud Monitoring: one per entry, firing when any of its events is
 * logged at least once in 5 minutes. Severity is the policy's (what the email says), not the log line's.
 */
const ALERTS = Object.freeze([
  { id: 'stop-billing', severity: 'CRITICAL', events: [OPS_EVENTS.STOP_BILLING],
    title: 'Coquina: billing kill switch fired',
    doc: 'The $100 Cloud Billing budget was reached and stopBilling is detaching (or detached) billing from the project. '
      + 'Firestore, Functions, Storage and Text-to-Speech stop. Check Billing > Budgets and the stopBilling logs.' },
  { id: 'paid-paused', severity: 'ERROR', events: [OPS_EVENTS.PAID_PAUSED],
    title: 'Coquina: paid AI requests are paused',
    doc: 'A customer who bought actions was refused with "paused": the paid month cap or one account\'s $5 day cap was '
      + 'reached (config.js PAID_LIMITS). Their actions are safe. Check the aiCosts ledger and usage/_paid_YYYY-MM.' },
  { id: 'cost-warning', severity: 'WARNING',
    events: [OPS_EVENTS.PAID_80, OPS_EVENTS.COST_DAY, OPS_EVENTS.COST_ACCOUNT],
    title: 'Coquina: AI cost warning',
    doc: 'An AI cost warning: the paid month or one account\'s paid day passed 80% of its cap, the app\'s day passed '
      + 'AI_LIMITS.costWarnDayDollars, or one account\'s month passed AI_LIMITS.costWarnPersonDollars. Nothing was '
      + 'stopped. Look at the log entry (jsonPayload) and node firebase/tools/ai-costs.js.' },
  { id: 'delete-account-failed', severity: 'ERROR', events: [OPS_EVENTS.DELETE_ACCOUNT_FAILED],
    title: 'Coquina: account deletion failed',
    doc: 'deleteAccount threw. The person asked for their data to be deleted (privacy policy: within 30 days). Check the '
      + 'log entry\'s code; FAILED_PRECONDITION usually means a collection-group index is missing (firestore.indexes.json).' },
]);

/** Pure: the log entry for [event] (an OPS_EVENTS value), as the object that is written as one JSON line. */
function entryOf(severity, event, message, fields = {}) {
  return { ...fields, severity, message: String(message), [MARKER]: event };
}

/** Writes one structured ops line. [severity] 'WARNING' or 'ERROR'. Never throws. */
function opsLog(severity, event, message, fields = {}) {
  try {
    const line = JSON.stringify(entryOf(severity, event, message, fields));
    if (severity === 'ERROR') console.error(line);
    else console.warn(line);
  } catch (_) {
    console.error(String(message)); // a field that cannot be serialized never hides the line itself
  }
}

module.exports = { MARKER, OPS_EVENTS, ALERTS, entryOf, opsLog };
