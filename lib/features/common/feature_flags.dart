// Switches for whole features that are parked, not deleted.

/// Todd's change (1.0.2): "Drop meal train for now". False hides every way into meal trains (the Groups screen's
/// "Meal trains" section and the sign-in benefit line that names them). The screens, routes, data, sync and reminders
/// are all still here: set this back to true to bring them back.
/// Back on in 1.0.32 (Todd, 2026-11-27): "Meal Train in the new Groups setup means a sign-up calendar where people
/// pick a day to bring someone a meal" = this feature; Groups > Create a group > Meal Train starts one.
const bool kMealTrainsEnabled = true;

/// Todd's feedback (1.0.9): a store named Kroger can fill the customer's Kroger cart (best guesses, review, send).
/// ON since 1.0.45 (credentials and the krogerToken function exist). Who sees it is the server's call: krogerToken's
/// `status` (firebase/functions/lib/kroger.js KROGER; Todd only until he says "turn it on for everyone").
const bool kKrogerEnabled = true;

/// Todd's change (1.0.16): "Drop you might also like". False: the "You might also like" row (suggest/suggestions_row.dart)
/// is not built on the recipe box or the recipe page, so nothing is scored and nothing watches the box for it. The
/// code and its scoring tests stay: set this back to true to bring the row back.
const bool kYouMightAlsoLikeEnabled = false;
