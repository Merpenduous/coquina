// Feedback from the website on Firestore and Storage: the app's apps/mobile/src/services/feedbackRemote.ts and
// feedbackImages.ts (coquina-app). One feedback/{autoId} doc (shape: feedback.js, as firestore.rules feedbackOk
// accepts), and up to three screenshots a signed-in sender attaches, shrunk to a JPEG of at most 500 KB and uploaded to
// feedbackImages/{uid}/{feedbackDocId}/{1|2|3}.jpg. storage.rules let the sender create each once and ONLY Todd's
// verified account read them: never public, never on the Ideas board, deleted after 90 days.
import { collection, doc, getDocs, limit, query, serverTimestamp, setDoc, where } from 'firebase/firestore';
import { ref as storageRef, uploadBytes } from 'firebase/storage';
import { db, storage } from './firebase.js';

export const FEEDBACK_IMAGES_MAX = 3;
/** The rules allow 512 KB; aim a little under (as the app). */
const TARGET_BYTES = 500 * 1024;
const SIDES = [1600, 1200, 900];
const QUALITIES = [0.7, 0.5, 0.35];
/** Offline, the write waits in Firestore's local queue: after this long the sheet says sent (the app never waits). */
const QUEUED_AFTER_MS = 5000;

/**
 * Writes one feedback doc ([payload] from feedback.js feedbackPayload) and answers {ok, id}: id names its screenshots'
 * folder. ok false = the server refused it or it failed at once; a write still waiting (offline) counts as sent, since
 * Firestore sends it when the connection is back.
 */
export async function sendFeedbackDoc(payload) {
  try {
    const r = doc(collection(db, 'feedback'));
    const write = setDoc(r, { ...payload, createdAt: serverTimestamp() });
    const queued = new Promise((resolve) => setTimeout(resolve, QUEUED_AFTER_MS));
    await Promise.race([write, queued]);
    write.catch(() => {});
    return { ok: true, id: r.id };
  } catch {
    return { ok: false, id: null };
  }
}

function canvasBlob(canvas, quality) {
  return new Promise((resolve) => canvas.toBlob((b) => resolve(b), 'image/jpeg', quality));
}

/** One picked picture shrunk to a JPEG under the limit, or null if it can't be read. */
export async function shrinkImage(file) {
  let bitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    return null;
  }
  try {
    const { width, height } = bitmap;
    if (!(width > 0 && height > 0)) return null;
    const largest = Math.max(width, height);
    for (const side of [...new Set(SIDES.map((s) => Math.min(s, largest)))]) {
      const scale = side / largest;
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(width * scale));
      canvas.height = Math.max(1, Math.round(height * scale));
      const ctx = canvas.getContext('2d');
      // A white page under transparent screenshots (JPEG has no transparency).
      ctx.fillStyle = '#fff';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      for (const q of QUALITIES) {
        const b = await canvasBlob(canvas, q);
        if (b && b.size > 0 && b.size <= TARGET_BYTES) return b;
      }
    }
    return null;
  } finally {
    bitmap.close?.();
  }
}

/** Uploads the shrunk pictures for one feedback doc; how many made it. */
export async function uploadFeedbackImages(uid, feedbackId, blobs) {
  let sent = 0;
  for (const [i, blob] of blobs.slice(0, FEEDBACK_IMAGES_MAX).entries()) {
    try {
      await uploadBytes(storageRef(storage, `feedbackImages/${uid}/${feedbackId}/${i + 1}.jpg`), blob,
        { contentType: 'image/jpeg', cacheControl: 'private, max-age=0' });
      sent += 1;
    } catch {
      // counted as not sent
    }
  }
  return sent;
}

const withTimeout = (p, ms) => new Promise((resolve, reject) => {
  const t = setTimeout(() => reject(new Error('timeout')), ms);
  p.then((v) => { clearTimeout(t); resolve(v); }, (e) => { clearTimeout(t); reject(e); });
});

/** Feedback "Your feedback": the person's own feedback docs (uid == theirs, as the rules allow), or null when they
 * can't be read. Never throws. */
export async function myFeedbackDocs(uid) {
  if (!uid) return null;
  try {
    const snap = await withTimeout(getDocs(query(collection(db, 'feedback'), where('uid', '==', uid), limit(50))), 10000);
    return snap.docs.map((d) => {
      const f = d.data();
      const at = f.createdAt;
      return { id: d.id, fields: f, createdAt: typeof at === 'number' ? at : typeof at?.toMillis === 'function' ? at.toMillis() : null };
    });
  } catch {
    return null;
  }
}
