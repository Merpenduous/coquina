// Daily scale reminders (Todd 2026-12-02: "remind me on how to migrate up as we gain users"). lib/scaleWatch.js does
// the work: it compares the month's app-wide counters with the limits Coquina grows into, logs one `coquina.scale` line
// per metric, and one `coquina.scale.alert` line the first time this month a metric passes 70% or 90% of its limit
// (emailed to Todd by the policy `node firebase/tools/ops-setup.js alerts --apply` creates). It limits nothing.
// Cost: about 60 document reads and at most one write a day, whatever the number of users. Playbook: docs/SCALE.md.
'use strict';

const { onSchedule } = require('firebase-functions/v2/scheduler');
const { getFirestore } = require('firebase-admin/firestore');
const { REGION } = require('./config');
const { SCALE_WATCH } = require('./scaleConfig');
const { runScaleWatch } = require('./lib/scaleWatch');

const scaleWatch = onSchedule({ schedule: SCALE_WATCH.schedule, timeZone: SCALE_WATCH.timeZone, region: REGION,
  timeoutSeconds: 120, memory: '256MiB' }, async () => {
  await runScaleWatch(getFirestore());
});

module.exports = { scaleWatch };
