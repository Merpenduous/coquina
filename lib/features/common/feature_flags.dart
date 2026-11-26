// Switches for whole features that are parked, not deleted.

/// Todd's change (1.0.2): "Drop meal train for now". False hides every way into meal trains (the Groups screen's
/// "Meal trains" section and the sign-in benefit line that names them). The screens, routes, data, sync and reminders
/// are all still here: set this back to true to bring them back.
const bool kMealTrainsEnabled = false;

/// Todd's feedback (1.0.9): a store named Kroger can fill the customer's Kroger cart (best guesses, review, send).
/// OFF until Bluegrass has Kroger developer credentials and the krogerToken function: see HANDOVER.md "Kroger".
const bool kKrogerEnabled = false;
