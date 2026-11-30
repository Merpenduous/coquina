// Feedback screenshots (Todd, 2026-11-30): up to three JPEGs a signed-in sender attaches to one feedback doc, at
//   feedbackImages/{senderUid}/{feedbackDocId}/{1|2|3}.jpg
// storage.rules let the sender create them once and only Todd's verified account read them. Nobody else, nothing
// public, never on the Ideas board. They are untrusted data: no AI or task opens or follows them. They go after
// RETENTION_DAYS (cleanFeedbackImages, nightly) and with the sender's account (deleteAccount).
'use strict';

const PREFIX = 'feedbackImages/';
const RETENTION_DAYS = 90;
const DAY_MS = 24 * 60 * 60 * 1000;

/** Pure: is a Storage object (name + metadata.timeCreated) older than the retention window at [now]? */
function isExpired(file, now, days = RETENTION_DAYS) {
  const created = Date.parse((file && file.metadata && file.metadata.timeCreated) || '');
  // No readable creation time: leave it; the next run looks again.
  if (!Number.isFinite(created)) return false;
  return now.getTime() - created > days * DAY_MS;
}

/** Pure: feedbackImages/{uid}/{docId}/{n}.jpg -> docId, or null for any other name. */
function feedbackIdOf(name) {
  const m = /^feedbackImages\/[A-Za-z0-9_-]{1,128}\/([A-Za-z0-9]{20})\/[1-3]\.jpg$/.exec(String(name || ''));
  return m ? m[1] : null;
}

/** Pure: Storage object names -> { feedbackDocId: count }. */
function countByFeedback(names) {
  const counts = {};
  for (const n of names) {
    const id = feedbackIdOf(n);
    if (id) counts[id] = (counts[id] || 0) + 1;
  }
  return counts;
}

/**
 * Deletes every feedback image older than RETENTION_DAYS. [bucket] is an Admin SDK bucket or null (none configured).
 * A missing bucket is "nothing to do". Returns { looked, deleted }.
 */
async function deleteOldFeedbackImages(bucket, now = new Date(), days = RETENTION_DAYS) {
  const counts = { looked: 0, deleted: 0 };
  if (!bucket) return counts;
  const notThere = (e) => e && (e.code === 404 || e.code === '404');
  let query = { prefix: PREFIX, maxResults: 500, autoPaginate: false };
  while (query) {
    let files;
    let next;
    try {
      [files, next] = await bucket.getFiles(query);
    } catch (e) {
      if (notThere(e)) return counts;
      throw e;
    }
    counts.looked += files.length;
    const old = files.filter((f) => isExpired(f, now, days));
    for (let i = 0; i < old.length; i += 20) {
      await Promise.all(old.slice(i, i + 20).map(async (f) => {
        try {
          await f.delete();
          counts.deleted += 1;
        } catch (e) {
          if (!notThere(e)) throw e;
        }
      }));
    }
    query = next || null;
  }
  return counts;
}

module.exports = { PREFIX, RETENTION_DAYS, isExpired, feedbackIdOf, countByFeedback, deleteOldFeedbackImages };
