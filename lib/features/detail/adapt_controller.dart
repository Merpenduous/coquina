// Todd's change (1.0.21): "Adapt to my preferences". The state holder of the Adapt screen: pick or type preferences,
// one `adapt` request (1 use) through the app's gateway (Advanced features switch -> consent -> FunctionsAiGateway),
// the app's own check (AdaptLogic), the review, then Save as a NEW copy. The original recipe is never written.
import 'package:flutter/foundation.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/adapt.dart';
import '../../domain/tidy/clean_up.dart' show CleanedText;
import '../../domain/tidy/organize.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';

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
  });

  final bool loaded;

  /// The original, as read when the screen opened (null after load = it was deleted).
  final Recipe? recipe;
  final AdaptStage stage;

  /// The chosen preferences in the order chosen: suggestion chips and typed ones alike.
  final List<String> picked;

  /// The checked answer under review.
  final CleanedText? answer;

  /// The preferences [answer] was asked with.
  final List<String> sent;
  final String? message;
  final bool saving;

  AdaptState copyWith({
    bool? loaded,
    Object? recipe = _unset,
    AdaptStage? stage,
    List<String>? picked,
    Object? answer = _unset,
    List<String>? sent,
    Object? message = _unset,
    bool? saving,
  }) =>
      AdaptState(
        loaded: loaded ?? this.loaded,
        recipe: identical(recipe, _unset) ? this.recipe : recipe as Recipe?,
        stage: stage ?? this.stage,
        picked: picked ?? this.picked,
        answer: identical(answer, _unset) ? this.answer : answer as CleanedText?,
        sent: sent ?? this.sent,
        message: identical(message, _unset) ? this.message : message as String?,
        saving: saving ?? this.saving,
      );
}

const Object _unset = Object();

/// Todd's change (1.0.21): the words the screen shows. Plain and short; never a promise about allergies or diets.
abstract final class AdaptWords {
  static const String button = 'Adapt to my preferences';
  static const String title = 'Adapt to my preferences';
  static const String intro =
      'Pick what to change, or type your own. Coquina rewrites the ingredients and steps and saves a new copy. '
      'The original stays as it is. 1 advanced feature use.';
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
}

class AdaptController {
  AdaptController(this._cloud, this.recipeId) {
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
    _set(s.copyWith(picked: AdaptLogic.preferences(next), message: null));
  }

  /// A typed preference joins the chosen ones (blank or repeated ones are ignored).
  void addTyped(String text) {
    final AdaptState s = state.value;
    if (s.stage != AdaptStage.pick) return;
    _set(s.copyWith(picked: AdaptLogic.preferences(<String>[...s.picked, text]), message: null));
  }

  Future<void> ask() async {
    final AdaptState s = state.value;
    final Recipe? recipe = s.recipe;
    if (recipe == null || s.stage != AdaptStage.pick) return;
    final List<String> prefs = AdaptLogic.preferences(s.picked);
    if (prefs.isEmpty) return _set(s.copyWith(message: AdaptWords.pickOne));
    if (!AdaptLogic.hasText(recipe)) return _set(s.copyWith(message: AdaptWords.nothing));
    if (AdaptLogic.tooLong(recipe, prefs)) return _set(s.copyWith(message: AdaptWords.tooLong));
    _set(s.copyWith(stage: AdaptStage.asking, message: null));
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
          case AiAnswerOk<CleanedText>(:final CleanedText value):
            _set(now.copyWith(stage: AdaptStage.review, answer: value, sent: prefs));
          case AiAnswerStub():
            _set(now.copyWith(message: FunctionsAiGateway.notOnYetMessage));
          case AiAnswerRefused():
            _set(now.copyWith(message: AdaptWords.unsafe));
        }
      case AiResultLimitReached(:final String message):
        _set(now.copyWith(message: message));
      case AiResultError(:final String message):
        _set(now.copyWith(message: message));
    }
  }

  /// Back to picking, with the same preferences chosen.
  void tryAgain() => _set(state.value.copyWith(stage: AdaptStage.pick, answer: null, message: null));

  /// Saves the answer as a NEW recipe and gives its id; null when nothing was saved.
  Future<String?> save() async {
    final AdaptState s = state.value;
    final Recipe? recipe = s.recipe;
    final CleanedText? answer = s.answer;
    if (recipe == null || answer == null || s.saving) return null;
    _set(s.copyWith(saving: true, message: null));
    try {
      final Recipe stored = await _cloud.data.recipes.save(AdaptLogic.copy(recipe, s.sent, answer));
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
