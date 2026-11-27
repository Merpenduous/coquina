// Port of core/ai/AiBackedRecipeAi.kt: the RecipeAi the screens use. Simplify goes to the server AI when it can and
// falls back to the offline rules ([local], FakeRecipeAi) whenever the server can't help: signed out, offline, limit
// reached, an error, an answer that doesn't parse, or the server's model is still the stub ("stub": true).
// Clean-up, tags and substitutions stay local.
//
// Parsing uses kotlinx_json's parseToJsonElement (strict JSON, as Kotlin's non-lenient `Json`); see PORTING.md on the
// two kotlinx parser ports.
import '../../domain/ai/fake_recipe_ai.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/kotlinx_json.dart';
import '../../domain/model/models.dart';
import '../../domain/parse/parsing.dart';

class AiBackedRecipeAi implements RecipeAi {
  AiBackedRecipeAi(this._gateway, {RecipeAi? local}) : _local = local ?? FakeRecipeAi();

  final AiGateway _gateway;
  final RecipeAi _local;

  @override
  Future<List<Step>> simplify(Recipe recipe) async {
    final AiResult answer = await _gateway.ask(AiKind.simplify, simplifyPayload(recipe));
    if (answer is AiResultOk) {
      final List<Step>? steps = parseSteps(answer.text);
      if (steps != null && acceptableStepCount(recipe.steps.length, steps.length)) {
        return StepLinker.link(recipe.ingredients, steps);
      }
    }
    return _local.simplify(recipe);
  }

  /// Todd's change (1.0.26): "Go further". The current simplified steps go up with "pass" 2 or 3 (an older server
  /// ignores it and simply simplifies them again, which is the same thing less boldly). Kept only when the answer has
  /// at least one step, no more steps than now, and says something different; otherwise null and nothing changes.
  @override
  Future<List<Step>?> simplifyFurther(Recipe recipe, List<Step> current, int pass) async {
    final String base = simplifyPayload(recipe.copyWith(steps: current));
    final String payload = '${base.substring(0, base.length - 1)},"pass":${pass.clamp(2, 3)}}';
    final AiResult answer = await _gateway.ask(AiKind.simplify, payload);
    if (answer is! AiResultOk) return null;
    final List<Step>? steps = parseSteps(answer.text);
    if (steps == null || steps.isEmpty || steps.length > current.length) return null;
    String norm(Iterable<Step> s) => s.map((Step it) => it.text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '')).join('|');
    if (norm(steps) == norm(current)) return null;
    return StepLinker.link(recipe.ingredients, steps);
  }

  @override
  Future<CleanUpResult> cleanUp(Recipe recipe) => _local.cleanUp(recipe);

  @override
  Future<List<String>> suggestTags(Recipe recipe) => _local.suggestTags(recipe);

  @override
  Future<String?> substitute(String ingredientName) => _local.substitute(ingredientName);

  /// Same rule as the server's `sensibleStepCount` (functions/lib/model.js).
  static bool acceptableStepCount(int original, int simplified) =>
      (original <= 0 && simplified >= 1) ||
      (simplified >= 1 && simplified <= original && !(original >= 4 && simplified < 2));

  /// {"title", "ingredients": [raw lines], "steps": [step text]} (kotlinx's compact text).
  static String simplifyPayload(Recipe recipe) => JsonObject(<String, JsonElement>{
        'title': JsonPrimitive(recipe.title),
        'ingredients': JsonArray(<JsonElement>[
          for (final Ingredient it in recipe.ingredients) JsonPrimitive(it.raw.kotlinIsBlank ? it.name : it.raw),
        ]),
        'steps': JsonArray(<JsonElement>[for (final Step it in recipe.steps) JsonPrimitive(it.text)]),
      }).toString();

  /// Steps from a model answer `{"steps": ["...", {"text": "...", "detail": "..."}]}`. Null (= use the offline rules)
  /// for a stub answer, bad JSON or no usable steps.
  static List<Step>? parseSteps(String text) {
    JsonObject? obj;
    try {
      final JsonElement e = parseToJsonElement(text);
      obj = e is JsonObject ? e : null;
    } on Object {
      obj = null;
    }
    if (obj == null) return null;
    final JsonElement? stub = obj.content['stub'];
    if (stub is JsonPrimitive && stub.booleanOrNull == true) return null;
    final JsonElement? arr = obj.content['steps'];
    if (arr is! JsonArray) return null;
    final List<Step> steps = <Step>[];
    for (final JsonElement el in arr.content) {
      if (el is JsonPrimitive) {
        final String? t = el.contentOrNull?.kotlinTrim();
        if (t != null && t.isNotEmpty) steps.add(Step(t));
      } else if (el is JsonObject) {
        final JsonElement? te = el.content['text'];
        final String? t = te is JsonPrimitive ? te.contentOrNull?.kotlinTrim() : null;
        if (t == null || t.isEmpty) continue;
        final JsonElement? de = el.content['detail'];
        final String? d = de is JsonPrimitive ? de.contentOrNull?.kotlinTrim() : null;
        steps.add(Step(t, detail: (d != null && d.isNotEmpty) ? d : null));
      }
    }
    return steps.isEmpty ? null : steps;
  }
}
