// What aiRequest tells the app when the model call fails (app 1.0.12).
//
// Until 1.0.12 every failure was the same `unavailable` error, so the app could not tell "our own check refused this
// answer" from "the model is down" from "no network", and it asked getQuota to guess. When that quota read was slow
// (the 1.0.11 freeze held the app's main thread), the app told Todd to check his connection although Wi-Fi was fine.
//
// The code stays `unavailable` on purpose: apps up to 1.0.11 (and TestFlight 116) map only the code, and their
// "skip this recipe and go on" logic depends on it. New apps read `details.reason` instead:
//   refused  the answer came but failed a check (a number or a line changed): asking again would not help
//   model    the model did not answer (timeout, overload, an API error after the model client's own retries)
// `details.counted` is always false: the use is given back on every failure (index.js).
const { ModelAnswerError } = require('./model');

const REFUSED_MESSAGE = "Advanced features couldn't do this one safely, so it's unchanged. No use was counted.";
const MODEL_MESSAGE = 'Advanced features are not answering right now. Try again in a minute. No use was counted.';

function modelFailure(e) {
  const refused = e instanceof ModelAnswerError;
  return {
    code: 'unavailable',
    message: refused ? REFUSED_MESSAGE : MODEL_MESSAGE,
    details: { reason: refused ? 'refused' : 'model', counted: false },
  };
}

module.exports = { modelFailure, REFUSED_MESSAGE, MODEL_MESSAGE };
