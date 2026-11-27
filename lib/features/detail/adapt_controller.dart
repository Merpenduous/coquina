// Todd's change (1.0.21): "Adapt to my preferences". The state holder of the Adapt screen: pick or type preferences,
// one `adapt` request (1 use) through the app's gateway (Advanced features switch -> consent -> FunctionsAiGateway),
// the app's own check (AdaptLogic), the review, then Save as a NEW copy. The original recipe is never written.
//
// Todd's change (1.0.22), in the order a tap goes through them:
//   1. the local pre-check (AdaptPreCheck): an obvious no-go asks "Probably not adaptable. Try anyway?"; nothing sent;
//   2. the one-time disclaimer: shown until this phone has accepted the current version; "I understand" writes the
//      server record first (AdaptConsentStore.accept) and only then is anything sent;
//   3. the server's verdict: "not" = nothing to review, no use counted; "partly" = the review lists what could not be
//      changed, and the one use is paid only on Save (kind adaptSave); Cancel costs nothing.
import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/adapt.dart';
import '../../domain/tidy/adapt_precheck.dart';
import '../../domain/tidy/organize.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';
import '../../services/consents/adapt_consent.dart';

enum AdaptStage { pick, asking, review }

@immutable
class AdaptState {
  const AdaptState({
    this.loaded = false,
    this.recipe,
    this.stage = AdaptStage.pick,
    this.picked = const <String>[],
    this.answer,
    this.sent = const <String>[],
    this.message,
    this.saving = false,
    this.probablyNot,
    this.notAdaptable,
  });

  final bool loaded;

  /// The original, as read when the screen opened (null after load = it was deleted).
  final Recipe? recipe;
  final AdaptStage stage;

  /// The chosen preferences in the order chosen: suggestion chips and typed ones alike.
  final List<String> picked;

  /// The checked answer under review.
  final AdaptAnswer? answer;

  /// The preferences [answer] was asked with.
  final List<String> sent;
  final String? message;
  final bool saving;

  /// Todd's change (1.0.22): the preference the local pre-check flagged ("Probably not adaptable. Try anyway?").
  final String? probablyNot;

  /// Todd's change (1.0.22): the server's one-line reason when it judged the recipe can't be adapted ('' = none given).
  final String? notAdaptable;

  AdaptState copyWith({
    bool? loaded,
    Object? recipe = _unset,
    AdaptStage? stage,
    List<String>? picked,
    Object? answer = _unset,
    List<String>? sent,
    Object? message = _unset,
    bool? saving,
    Object? probablyNot = _unset,
    Object? notAdaptable = _unset,
  }) =>
      AdaptState(
        loaded: loaded ?? this.loaded,
        recipe: identical(recipe, _unset) ? this.recipe : recipe as Recipe?,
        stage: stage ?? this.stage,
        picked: picked ?? this.picked,
        answer: identical(answer, _unset) ? this.answer : answer as AdaptAnswer?,
        sent: sent ?? this.sent,
        message: identical(message, _unset) ? this.message : message as String?,
        saving: saving ?? this.saving,
        probablyNot: identical(probablyNot, _unset) ? this.probablyNot : probablyNot as String?,
        notAdaptable: identical(notAdaptable, _unset) ? this.notAdaptable : notAdaptable as String?,
      );
}

const Object _unset = Object();

/// Todd's change (1.0.21): the words the screen shows. Plain and short; never a promise about allergies or diets.
abstract final class AdaptWords {
  static const String button = 'Adapt to my preferences';
  static const String title = 'Adapt to my preferences';
  static const String intro =
      'Pick what to change, or type your own. Coquina rewrites the ingredients and steps and saves a new copy. '
      "The original stays as it is. 1 advanced feature use, none if it can't be adapted.";
  static const String typeHint = 'Something else, e.g. no onions';
  static const String ask = 'Adapt this recipe';
  static const String pickOne = 'Pick or type at least one preference.';
  static const String tooLong = 'This recipe is too long to adapt.';
  static const String nothing = 'This recipe has no ingredients or steps to adapt.';
  static const String unsafe = "Advanced features couldn't adapt this one safely, so nothing was saved.";
  static const String reviewHead = 'Nothing is saved until you tap Save.';
  static const String savesCopy = 'Saves a new recipe. The original stays as it is.';
  static const String save = 'Save as a new recipe';
  static const String again = 'Try other preferences';
  static const String couldNotSave = "Couldn't save the new recipe. Try again.";
  static const String off = 'Advanced features are off. Turn them on in Settings > Advanced features.';
  static const String gone = 'This recipe was deleted.';

  // Todd's change (1.0.22).
  static const String disclaimerTitle = 'Before you adapt a recipe';
  static const String understand = 'I understand';
  static const String disclaimerNotSaved =
      "Couldn't save your answer. Check your connection and try again. Nothing was sent.";
  static const String probablyNot = 'Probably not adaptable. Try anyway?';
  static String probablyNotWhy(String preference) => '"$preference" takes out what this dish is made of.';
  static const String tryAnyway = 'Try anyway';
  static const String cancel = 'Cancel';
  static const String notAdaptable = "This recipe can't be adapted for that";
  static const String noUse = 'No advanced feature use was counted.';
  static const String partlyHead = 'Not everything could be changed.';
  static String notChanged(List<String> unmet) => 'Not changed: ${unmet.join(', ')}';
  static const String paysOnSave = 'Saving uses 1 advanced feature use. Cancel costs nothing.';
  static const String consentAgain = 'Please read the note about adapted recipes again, then tap Adapt this recipe.';
}

class AdaptController {
  AdaptController(this._cloud, this.recipeId, {this.confirmDisclaimer}) {
    () async {
      Recipe? r;
      try {
        r = await _cloud.data.recipes.get(recipeId);
      } on Object {
        r = null;
      }
      if (_disposed) return;
      state.value = state.value.copyWith(loaded: true, recipe: r);
    }();
  }

  final CloudServices _cloud;
  final String recipeId;

  /// Todd's change (1.0.22): shows the disclaimer and answers true for "I understand" (the screen sets it). Unset =
  /// nobody to ask, so nothing is sent.
  Future<bool> Function()? confirmDisclaimer;

  final ValueNotifier<AdaptState> state = ValueNotifier<AdaptState>(const AdaptState());
  bool _disposed = false;

  void _set(AdaptState s) {
    if (!_disposed) state.value = s;
  }

  void toggle(String preference) {
    final AdaptState s = state.value;
    if (s.stage != AdaptStage.pick) return;
    final List<String> next = List<String>.of(s.picked);
    if (!next.remove(preference)) next.add(preference);
    _set(s.copyWith(picked: AdaptLogic.preferences(next), message: null, probablyNot: null, notAdaptable: null));
  }

  /// A typed preference joins the chosen ones (blank or repeated ones are ignored).
  void addTyped(String text) {
    final AdaptState s = state.value;
    if (s.stage != AdaptStage.pick) return;
    _set(s.copyWith(
        picked: AdaptLogic.preferences(<String>[...s.picked, text]), message: null, probablyNot: null, notAdaptable: null));
  }

  /// Todd's change (1.0.22): "Cancel" on the pre-check question: nothing sent, nothing counted.
  void cancelProbablyNot() => _set(state.value.copyWith(probablyNot: null));

  /// [anyway] = "Try anyway" after the pre-check flagged it.
  Future<void> ask({bool anyway = false}) async {
    final AdaptState s = state.value;
    final Recipe? recipe = s.recipe;
    if (recipe == null || s.stage != AdaptStage.pick) return;
    final List<String> prefs = AdaptLogic.preferences(s.picked);
    if (prefs.isEmpty) return _set(s.copyWith(message: AdaptWords.pickOne));
    if (!AdaptLogic.hasText(recipe)) return _set(s.copyWith(message: AdaptWords.nothing));
    if (AdaptLogic.tooLong(recipe, prefs)) return _set(s.copyWith(message: AdaptWords.tooLong));
    // Todd's change (1.0.22): 1. the local pre-check (free).
    if (!anyway) {
      final String? flagged = AdaptPreCheck.flag(recipe, prefs);
      if (flagged != null) return _set(s.copyWith(probablyNot: flagged, message: null, notAdaptable: null));
    }
    _set(s.copyWith(probablyNot: null, notAdaptable: null, message: null));
    // 2. the disclaimer (signed out: the gateway answers "sign in" without the network, so nothing to record).
    final String? uid = _cloud.auth.signedInUser.value?.uid;
    if (uid != null && !await _disclaimerAccepted(uid)) return;
    if (_disposed) return;
    _set(state.value.copyWith(stage: AdaptStage.asking, message: null));
    AiResult r;
    try {
      r = await _cloud.aiGateway.ask(AiKind.adapt, AdaptLogic.payload(recipe, prefs));
    } on Object {
      r = const AiResultError(FunctionsAiGateway.genericMessage);
    }
    if (_disposed) return;
    final AdaptState now = state.value.copyWith(stage: AdaptStage.pick);
    switch (r) {
      case AiResultOk(:final String text):
        switch (AdaptLogic.parse(recipe, text)) {
          case AiAnswerOk<AdaptAnswer>(:final AdaptAnswer value) when value.verdict == AdaptVerdict.not:
            _set(now.copyWith(notAdaptable: value.reason));
          case AiAnswerOk<AdaptAnswer>(:final AdaptAnswer value):
            _set(now.copyWith(stage: AdaptStage.review, answer: value, sent: prefs));
          case AiAnswerStub():
            _set(now.copyWith(message: FunctionsAiGateway.notOnYetMessage));
          case AiAnswerRefused():
            _set(now.copyWith(message: AdaptWords.unsafe));
        }
      case AiResultLimitReached(:final String message):
        _set(now.copyWith(message: message));
      // 3. the server's verdict "not": its reason, nothing counted.
      case AiResultError(reason: 'notAdaptable', :final String? detail):
        _set(now.copyWith(notAdaptable: detail ?? ''));
      // The server has no record of the disclaimer: ask again next time.
      case AiResultError(reason: 'consent'):
        if (uid != null) await _cloud.adaptConsent.forget(uid);
        _set(now.copyWith(message: AdaptWords.consentAgain));
      case AiResultError(:final String message):
        _set(now.copyWith(message: message));
    }
  }

  Future<bool> _disclaimerAccepted(String uid) async {
    final AdaptConsentStore store = _cloud.adaptConsent;
    if (await store.acceptedHere(uid)) return true;
    final Future<bool> Function()? confirm = confirmDisclaimer;
    if (confirm == null || !await confirm()) return false;
    try {
      await store.accept(uid);
      return true;
    } on Object {
      _set(state.value.copyWith(message: AdaptWords.disclaimerNotSaved));
      return false;
    }
  }

  /// Back to picking, with the same preferences chosen.
  void tryAgain() => _set(state.value.copyWith(stage: AdaptStage.pick, answer: null, message: null));

  /// Saves the answer as a NEW recipe and gives its id; null when nothing was saved. Todd's change (1.0.22): a "partly"
  /// answer pays its one use here first (kind adaptSave); a refusal (no actions, too old) saves nothing.
  Future<String?> save() async {
    final AdaptState s = state.value;
    final Recipe? recipe = s.recipe;
    final AdaptAnswer? answer = s.answer;
    if (recipe == null || answer == null || s.saving) return null;
    _set(s.copyWith(saving: true, message: null));
    if (answer.paysOnSave) {
      AiResult paid;
      try {
        paid = await _cloud.aiGateway.ask(AiKind.adaptSave, AdaptLogic.savePayload(answer.saveToken ?? ''));
      } on Object {
        paid = const AiResultError(FunctionsAiGateway.genericMessage);
      }
      if (_disposed) return null;
      switch (paid) {
        case AiResultOk():
          break;
        case AiResultLimitReached(:final String message) || AiResultError(:final String message):
          _set(state.value.copyWith(saving: false, message: message));
          return null;
      }
    }
    try {
      final Recipe stored =
          await _cloud.data.recipes.save(AdaptLogic.copy(recipe, s.sent, answer.text, unmet: answer.unmet));
      _set(state.value.copyWith(saving: false));
      return stored.id;
    } on Object {
      _set(state.value.copyWith(saving: false, message: AdaptWords.couldNotSave));
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    state.dispose();
  }
}
