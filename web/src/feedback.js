// Feedback's pure part (no Firebase or DOM, so node --test can load it): the feedback/{autoId} doc in exactly the shape
// firestore.rules feedbackOk accepts, with the app's limits (coquina-app packages/core/src/feedback/feedback.ts).

/** Sizes shared with firestore.rules (feedbackOk) and the app's FeedbackLimits. */
export const LIMITS = { message: 2000, screen: 100, appVersion: 40, device: 100, os: 40 };
export const TYPES = [['bug', 'Bug'], ['idea', 'Idea'], ['other', 'Other']];

/**
 * What the website's feedback and Adapt consent record say about the code that sent them (Todd, 2026-12-02: "update the
 * label in feedback", as the app's "2.0.0 (1013) · update 12.02.26.9a"): "web · build 202612021530", the build stamp
 * (yyyymmddHHMM, UTC) that dist/build.txt and the Account page show. Without a stamp (an old build): "web", as before.
 * It stays in the existing appVersion field (at most 40 characters), so firestore.rules needs no change.
 */
export function webVersionText(build) {
  return Number.isSafeInteger(build) && build > 0 ? `web · build ${build}`.slice(0, LIMITS.appVersion) : 'web';
}

/** Pure: the doc minus createdAt (the server's time), or null when the message is blank or too long. */
export function feedbackPayload({ type, message, screen, includeScreen, user, browser, build = null }) {
  const text = String(message || '').trim();
  if (!text || text.length > LIMITS.message || !TYPES.some(([t]) => t === type)) return null;
  const clip = (s, n) => String(s || '').slice(0, n);
  return {
    type,
    message: text,
    screen: includeScreen ? clip(screen, LIMITS.screen) : '',
    appVersion: webVersionText(build),
    device: clip(browser?.device || 'Web browser', LIMITS.device),
    os: clip(browser?.os || '', LIMITS.os),
    uid: user?.uid ?? null,
    email: user?.email ?? null,
    status: 'new',
  };
}
