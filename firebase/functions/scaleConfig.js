// Scale reminders (Todd 2026-12-02: "make notes and remind me on how to migrate up as we gain users"). The numbers the
// daily scaleWatch job (lib/scaleWatch.js) compares Coquina's own counters with, and the user tiers of the playbook
// (docs/SCALE.md, "Migrate up as users grow"). Its own file so it never collides with config.js.
//
// Nothing here limits anything: changing a number only changes when a reminder is logged and emailed.
'use strict';

const SCALE_WATCH = Object.freeze({
  /** Shares of a limit at which ONE reminder is logged (coquina.scale.alert) and emailed, once per month each. */
  alertLevels: Object.freeze([0.7, 0.9]),
  /**
   * The Anthropic monthly spend limit Todd set in the Claude Console (Settings > Limits), in US dollars. The server
   * cannot read it: when Todd changes it there, change it here too (a one-line PR) so the reminder follows.
   */
  anthropicOrgLimitDollars: 450,
  /** Added on top of the app's own AI ceilings when suggesting a new Anthropic limit (moderation, learn-format, slack). */
  anthropicSlackDollars: 75,
  /** RevenueCat is free while a month's tracked revenue stays under this (then 1% of all of it). */
  revenueCatFreeDollars: 2500,
  /** Store commission assumed when turning net pack revenue back into what buyers paid (Small Business rates). */
  assumedStoreCommission: 0.15,
  /** Where the job keeps which reminders it has sent this month (server only: no rule matches ops/*). */
  stateDoc: 'ops/scaleWatch',
  /** Once a day, after the other nightly jobs (America/Chicago). */
  schedule: '20 4 * * *',
  timeZone: 'America/Chicago',
});

/**
 * The playbook's tiers, in monthly active users (MAU). `todo` is the one-line reminder the email carries; the full
 * steps, who must OK them and how to undo them are in docs/SCALE.md under the same heading.
 */
const SCALE_TIERS = Object.freeze([
  { id: '1k', mau: 1000, todo: 'Expo free plan covers 1,000 app update users a month: Todd picks Expo Starter ($19 a month) '
    + 'or sets OTA_PRODUCTION=off in coquina-app. Enrol in Apple\'s Small Business Program if not done.' },
  { id: '3.5k', mau: 3500, todo: 'The $100 Google Cloud stop trips near 3,700 monthly users: Todd decides the new budget '
    + '(suggested 3x last month\'s bill, alerts at 50/90/100%). Voice cap must be 4,000,000 (WaveNet) by now.' },
  { id: '10k', mau: 10000, todo: 'Anthropic limit to about $1,350 (Todd); link the Cloud project for Play Integrity and ask '
    + 'for more than 10,000 requests a day; then App Check enforce (docs/APP_CHECK.md step 3).' },
  { id: '25k', mau: 25000, todo: 'Paid AI ceiling 1000 -> 2500 once a month\'s paid AI passes $600 (Todd), with the '
    + 'Anthropic limit raised first; replace estimates with real numbers.' },
  { id: '50k', mau: 50000, todo: 'Cloudflare Workers Paid ($5 a month) before 100,000 requests a day; voice cap to '
    + '12,000,000 (Todd, up to ~$32 a month); Expo Production ($199) near 39,000 app users.' },
  { id: '100k', mau: 100000, todo: 'Answer and barcode caches, Batch API for bulk Clean up, higher Anthropic usage tier, '
    + 'Google support plan, committed use discounts on the steady floor.' },
  { id: '500k', mau: 500000, todo: 'Store fee rises past $1M a year per store: re-run the numbers; revisit regions, '
    + 'min/max instances and commitments with real traffic.' },
]);

module.exports = { SCALE_WATCH, SCALE_TIERS };
