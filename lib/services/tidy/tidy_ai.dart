// Port of core/tidy/TidyAi.kt: runs the `organize` and `tidy` AI kinds and checks every answer. Never retries by itself
// and never makes a result up.
//
// Accepted deviation (lib/domain/PORTING.md "Kotlin bugs mirrored for now"): RecipeNumbers.of/same throw on number words
// spelled with Turkish İ/ı, and Kotlin let that throw end the whole run, losing every result already gathered. Here a
// throw while checking one answer counts that answer as refused (the help was spent: `used` goes up, the recipe is
// skipped as NOT_SAFE) and the run goes on; a throw from the gateway itself stops the run with GENERIC_MESSAGE, keeping
// what came so far.
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:meta/meta.dart';

import '../../domain/cloud_contracts.dart';
import '../../domain/model/models.dart';
import '../../domain/tidy/clean_up.dart';
import '../../domain/tidy/organize.dart';
import '../../domain/tidy/tidy_filters.dart';
import '../../domain/parse/parsing.dart' show StepLinker;
import '../ai/ai_backed_recipe_ai.dart';
import '../ai/functions_ai_gateway.dart';

/// Can AI run right now, and what will it cost? Asked BEFORE anything is sent.
sealed class AiReadiness {
  const AiReadiness();

  static const AiReadinessSignedOut signedOut = AiReadinessSignedOut();
  static const AiReadinessOffline offline = AiReadinessOffline();
  static const AiReadinessNotOnYet notOnYet = AiReadinessNotOnYet();
}

final class AiReadinessSignedOut extends AiReadiness {
  const AiReadinessSignedOut();

  @override
  bool operator ==(Object other) => other is AiReadinessSignedOut;

  @override
  int get hashCode => 1;

  @override
  String toString() => 'SignedOut';
}

final class AiReadinessOffline extends AiReadiness {
  const AiReadinessOffline();

  @override
  bool operator ==(Object other) => other is AiReadinessOffline;

  @override
  int get hashCode => 2;

  @override
  String toString() => 'Offline';
}

final class AiReadinessNotOnYet extends AiReadiness {
  const AiReadinessNotOnYet();

  @override
  bool operator ==(Object other) => other is AiReadinessNotOnYet;

  @override
  int get hashCode => 3;

  @override
  String toString() => 'NotOnYet';
}

@immutable
final class AiReadinessReady extends AiReadiness {
  const AiReadinessReady(this.quota);

  final AiQuota quota;

  /// Uses that can actually be spent now (the month's and today's, whichever is less).
  int get usesLeft {
    final int? today = quota.remainingToday;
    return today == null || quota.remaining < today ? quota.remaining : today;
  }

  @override
  bool operator ==(Object other) => other is AiReadinessReady && other.quota == quota;

  @override
  int get hashCode => quota.hashCode;

  @override
  String toString() => 'Ready(quota=$quota)';
}

/// One AI run. [results] is what came back checked; [skipped] = (title, why) left as they were; [stopped] = why the run
/// ended early, or null when it got to the end. [used] = answers that came, or the server's own count when more.
@immutable
final class AiRun<T> {
  const AiRun(this.results, this.skipped, this.used, this.stopped);

  final List<(Recipe, T)> results;
  final List<(String, String)> skipped;
  final int used;
  final String? stopped;

  AiRun<T> copyWith({List<(String, String)>? skipped}) => AiRun<T>(results, skipped ?? this.skipped, used, stopped);

  @override
  String toString() => 'AiRun(results=$results, skipped=$skipped, used=$used, stopped=$stopped)';
}

class TidyAi {
  TidyAi(this._gateway, this._signedIn, {this.offlineWaits = const <Duration>[], this.batchCleanUp = false});

  /// Todd's change (1.0.38, "batch Clean up like Organize"): Clean up sends up to [cleanUpBatch] recipes per call
  /// (`tidybatch`, one use per recipe it changed). On in the app; off for tests' fakes, which answer `tidy` only. A
  /// server from before 1.0.38 answers "not switched on" with nothing counted: the run then goes one recipe at a time.
  final bool batchCleanUp;
  bool _batchUnsupported = false;

  static const int cleanUpBatch = 6;

  /// Recipes per call a Clean up run sends now (for the progress line).
  int get cleanUpPerCall => batchCleanUp && !_batchUnsupported ? cleanUpBatch : 1;

  /// Payload room per batch (the server takes 20,000 characters; one recipe alone may be up to 12,000).
  static const int _batchPayloadChars = 18000;

  final AiGateway _gateway;
  final bool Function() _signedIn;

  /// Todd's change (1.0.36, a Clean up run on an iPhone "Stopped early. Can't reach advanced features" after 28 of its
  /// recipes, 2026-11-28 05:18Z, with no failed request in the server's log: the phone lost the connection, most likely
  /// locked or in the background). When the gateway can't reach the server AND the quota can't be read either (really
  /// offline), the run waits these and asks again for the same recipe instead of stopping. On an iPhone a wait is
  /// paused while the app is suspended and finishes when it comes back, so the run carries on where it was. Empty =
  /// stop at once (tests).
  final List<Duration> offlineWaits;

  /// The app's waits: about two minutes of trying while the app is open.
  static const List<Duration> appOfflineWaits = <Duration>[
    Duration(seconds: 5), Duration(seconds: 10), Duration(seconds: 15), Duration(seconds: 20), //
    Duration(seconds: 30), Duration(seconds: 30), Duration(seconds: 30),
  ];

  Future<AiReadiness> readiness() async {
    if (!_signedIn()) return AiReadiness.signedOut;
    final AiQuota? quota = await _gateway.remaining();
    final AiGateway g = _gateway;
    if (quota != null) return AiReadinessReady(quota);
    if (g is AiServerStatus && g.serverMissing) return AiReadiness.notOnYet;
    return AiReadiness.offline;
  }

  /// [keepGoing] is asked between uses: false = stop there and hand back what came so far.
  Future<AiRun<OrganizeSuggestion>> organize(
    List<Recipe> recipes, {
    bool Function()? keepGoing,
    void Function(int done, int total)? onProgress,
    void Function(AiRun<OrganizeSuggestion> soFar)? onStep,
  }) =>
      _run<OrganizeSuggestion>(
        _chunked(recipes, OrganizeLogic.batch),
        AiKind.organize,
        OrganizeLogic.payload,
        keepGoing ?? () => true,
        onProgress ?? (int _, int _) {},
        onStep,
        (List<Recipe> batch, String text) {
          final AiAnswer<List<OrganizeSuggestion>> a =
              OrganizeLogic.parse(batch, TidyFilters.scrubOrganizeAnswer(batch, text)); // Todd's change (1.0.25)
          return switch (a) {
            AiAnswerOk<List<OrganizeSuggestion>>(:final List<OrganizeSuggestion> value) =>
              AiAnswerOk<List<(Recipe, OrganizeSuggestion)>>(<(Recipe, OrganizeSuggestion)>[
                for (int i = 0; i < batch.length && i < value.length; i++) (batch[i], value[i]),
              ]),
            AiAnswerRefused() => a,
            AiAnswerStub() => const AiAnswerStub(),
          } as AiAnswer<List<(Recipe, OrganizeSuggestion)>>;
        },
      );

  /// Recipes with nothing to tidy or too long for one use are skipped before a use is spent on them.
  Future<AiRun<CleanedText>> cleanUp(
    List<Recipe> recipes, {
    bool Function()? keepGoing,
    void Function(int done, int total)? onProgress,
    void Function(AiRun<CleanedText> soFar)? onStep,
  }) async {
    final List<Recipe> fits = recipes.where(canCleanUp).toList();
    final List<Recipe> left = recipes.where((Recipe r) => !canCleanUp(r)).toList();
    if (batchCleanUp && !_batchUnsupported && fits.isNotEmpty) {
      final AiRun<CleanedText> batched = await _cleanUpBatched(fits, keepGoing, onProgress, onStep);
      final bool oldServer = batched.stopped == FunctionsAiGateway.notOnYetMessage && batched.used == 0 &&
          batched.results.isEmpty;
      if (!oldServer) {
        return batched.copyWith(skipped: <(String, String)>[
          for (final Recipe r in left) (r.title, CleanUpLogic.hasText(r) ? tooLong : nothingToTidy),
          ...batched.skipped,
        ]);
      }
      _batchUnsupported = true; // a server from before 1.0.38: one at a time from here on
    }
    final AiRun<CleanedText> run = await _run<CleanedText>(
      <List<Recipe>>[for (final Recipe r in fits) <Recipe>[r]],
      AiKind.tidy,
      (List<Recipe> b) => CleanUpLogic.payload(b.single),
      keepGoing ?? () => true,
      onProgress ?? (int _, int _) {},
      onStep,
      (List<Recipe> batch, String text) {
        final Recipe recipe = batch.single;
        final AiAnswer<CleanedText> a = CleanUpLogic.parse(recipe, text);
        return switch (a) {
          // Todd's change (1.0.25): format-only edits are put back (TidyFilters.dropTrivial).
          AiAnswerOk<CleanedText>(:final CleanedText value) => AiAnswerOk<List<(Recipe, CleanedText)>>(
              <(Recipe, CleanedText)>[(recipe, TidyFilters.dropTrivial(recipe, value))]),
          AiAnswerRefused() => a,
          AiAnswerStub() => const AiAnswerStub(),
        } as AiAnswer<List<(Recipe, CleanedText)>>;
      },
    );
    return run.copyWith(skipped: <(String, String)>[
      for (final Recipe r in left) (r.title, CleanUpLogic.hasText(r) ? tooLong : nothingToTidy),
      ...run.skipped,
    ]);
  }

  /// Todd's change (1.0.38): batch Clean up. Each recipe in an answer is checked on its own, exactly as a single
  /// `tidy` answer is (CleanUpLogic.parse + TidyFilters.dropTrivial); one the server refused, or one that fails the
  /// phone's own check, is left as it was and listed in skipped, and the others in the batch still land.
  Future<AiRun<CleanedText>> _cleanUpBatched(
    List<Recipe> fits,
    bool Function()? keepGoing,
    void Function(int done, int total)? onProgress,
    void Function(AiRun<CleanedText> soFar)? onStep,
  ) async {
    final List<(String, String)> inBatch = <(String, String)>[];
    final AiRun<CleanedText> run = await _run<CleanedText>(
      cleanUpBatches(fits),
      AiKind.tidyBatch,
      CleanUpLogic.batchPayload,
      keepGoing ?? () => true,
      onProgress ?? (int _, int _) {},
      onStep == null
          ? null
          : (AiRun<CleanedText> soFar) => onStep(soFar.copyWith(skipped: <(String, String)>[...soFar.skipped, ...inBatch])),
      (List<Recipe> batch, String text) => _checkBatch(batch, text, inBatch),
    );
    return run.copyWith(skipped: <(String, String)>[...run.skipped, ...inBatch]);
  }

  static AiAnswer<List<(Recipe, CleanedText)>> _checkBatch(
      List<Recipe> batch, String text, List<(String, String)> skipped) {
    final Map<String, Object?>? obj = AiJson.parseObject(text);
    if (obj == null) return const AiAnswerRefused('unreadable');
    if (AiJson.isStub(obj)) return const AiAnswerStub();
    // Read the entries with plain jsonDecode: AiJson keeps true/false/numbers as kotlinx literals, not bools.
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on Object {
      return const AiAnswerRefused('unreadable');
    }
    final Object? list = decoded is Map ? decoded['recipes'] : null;
    if (list is! List) return const AiAnswerRefused('unreadable');
    final Map<String, Map<Object?, Object?>> byId = <String, Map<Object?, Object?>>{};
    for (final Object? e in list) {
      if (e is Map && e['id'] is String) byId.putIfAbsent(e['id'] as String, () => e);
    }
    final List<(Recipe, CleanedText)> ok = <(Recipe, CleanedText)>[];
    for (int i = 0; i < batch.length; i++) {
      final Recipe recipe = batch[i];
      final Map<Object?, Object?>? e = byId['r$i'];
      if (e == null || e['refused'] == true) {
        skipped.add((recipe.title, notAnswered));
        continue;
      }
      AiAnswer<CleanedText> a;
      try {
        a = CleanUpLogic.parse(recipe, jsonEncode(<String, Object?>{
          'title': e['title'], 'ingredients': e['ingredients'], 'steps': e['steps'], 'changes': e['changes'], //
        }));
      } on Object {
        a = const AiAnswerRefused('number'); // see the header
      }
      switch (a) {
        case AiAnswerOk<CleanedText>(:final CleanedText value):
          ok.add((recipe, TidyFilters.dropTrivial(recipe, value)));
        case AiAnswerStub():
          return const AiAnswerStub();
        case AiAnswerRefused():
          skipped.add((recipe.title, notSafe));
      }
    }
    return AiAnswerOk<List<(Recipe, CleanedText)>>(ok);
  }

  /// [fits] in batches of at most [cleanUpBatch] recipes and [_batchPayloadChars] of payload, in order.
  static List<List<Recipe>> cleanUpBatches(List<Recipe> fits) {
    final List<List<Recipe>> out = <List<Recipe>>[];
    List<Recipe> current = <Recipe>[];
    int chars = 0;
    for (final Recipe r in fits) {
      final int n = CleanUpLogic.payload(r).length + 20;
      if (current.isNotEmpty && (current.length >= cleanUpBatch || chars + n > _batchPayloadChars)) {
        out.add(current);
        current = <Recipe>[];
        chars = 0;
      }
      current.add(r);
      chars += n;
    }
    if (current.isNotEmpty) out.add(current);
    return out;
  }

  /// Todd's change (1.0.39, "Tidy everything"): one Simplify pass over many recipes, one recipe per use (the same
  /// `simplify` kind the recipe screen uses). [pass] 1 simplifies each recipe's steps; 2 and 3 are the bolder "Go
  /// further" passes, sent with the recipe's current simplified steps AS its steps (the server reads `pass`). A result
  /// is (the recipe as sent, the new simplified steps). A pass 2/3 answer that is not shorter-or-equal and different
  /// is not a refusal, just nothing more to do: that recipe gets no result (and the server gives the use back).
  Future<AiRun<List<Step>>> simplify(
    List<Recipe> recipes, {
    int pass = 1,
    bool Function()? keepGoing,
    void Function(int done, int total)? onProgress,
    void Function(AiRun<List<Step>> soFar)? onStep,
  }) =>
      _run<List<Step>>(
        <List<Recipe>>[for (final Recipe r in recipes) <Recipe>[r]],
        AiKind.simplify,
        (List<Recipe> b) => simplifyPayload(b.single, pass),
        keepGoing ?? () => true,
        onProgress ?? (int _, int _) {},
        onStep,
        (List<Recipe> batch, String text) => checkSimplify(batch.single, text, pass),
      );

  static String simplifyPayload(Recipe recipe, int pass) {
    final String base = AiBackedRecipeAi.simplifyPayload(recipe);
    return pass <= 1 ? base : '${base.substring(0, base.length - 1)},"pass":${pass.clamp(2, 3)}}';
  }

  static AiAnswer<List<(Recipe, List<Step>)>> checkSimplify(Recipe recipe, String text, int pass) {
    final Map<String, Object?>? obj = AiJson.parseObject(text);
    if (obj != null && AiJson.isStub(obj)) return const AiAnswerStub();
    final List<Step>? steps = AiBackedRecipeAi.parseSteps(text);
    if (pass <= 1) {
      if (steps == null || !AiBackedRecipeAi.acceptableStepCount(recipe.steps.length, steps.length)) {
        return const AiAnswerRefused('steps');
      }
      return AiAnswerOk<List<(Recipe, List<Step>)>>(
          <(Recipe, List<Step>)>[(recipe, StepLinker.link(recipe.ingredients, steps))]);
    }
    String norm(Iterable<Step> s) => s.map((Step it) => it.text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '')).join('|');
    if (steps == null || steps.isEmpty || steps.length > recipe.steps.length || norm(steps) == norm(recipe.steps)) {
      return const AiAnswerOk<List<(Recipe, List<Step>)>>(<(Recipe, List<Step>)>[]);
    }
    return AiAnswerOk<List<(Recipe, List<Step>)>>(
        <(Recipe, List<Step>)>[(recipe, StepLinker.link(recipe.ingredients, steps))]);
  }

  static List<List<Recipe>> _chunked(List<Recipe> xs, int size) => <List<Recipe>>[
        for (int i = 0; i < xs.length; i += size) xs.sublist(i, i + size > xs.length ? xs.length : i + size),
      ];

  Future<AiRun<T>> _run<T>(
    List<List<Recipe>> batches,
    AiKind kind,
    String Function(List<Recipe>) payload,
    bool Function() keepGoing,
    void Function(int, int) onProgress,
    void Function(AiRun<T>)? onStep,
    AiAnswer<List<(Recipe, T)>> Function(List<Recipe>, String) check,
  ) async {
    final List<(Recipe, T)> results = <(Recipe, T)>[];
    final List<(String, String)> skipped = <(String, String)>[];
    int used = 0;
    AiRun<T> stop(String? message) => AiRun<T>(List<(Recipe, T)>.of(results), List<(String, String)>.of(skipped), used, message);

    // Phase 5 must-do 7 (Phase 5e): anything thrown anywhere in the run (the quota read, a payload, a progress
    // callback) stops it with the generic message and keeps the results already gathered.
    try {
      return await _runChecked(batches, kind, payload, keepGoing, onProgress, check, results, skipped, (int n) => used = n,
          () => used, stop, (String? _) {
        // 1.0.12: after each answer, what came so far (Tidy up saves it, so a killed app keeps the paid-for answers).
        try {
          onStep?.call(stop(null));
        } on Object {
          // saving is a bonus; the run goes on
        }
      });
    } on Object {
      return stop(FunctionsAiGateway.genericMessage);
    }
  }

  Future<AiRun<T>> _runChecked<T>(
    List<List<Recipe>> batches,
    AiKind kind,
    String Function(List<Recipe>) payload,
    bool Function() keepGoing,
    void Function(int, int) onProgress,
    AiAnswer<List<(Recipe, T)>> Function(List<Recipe>, String) check,
    List<(Recipe, T)> results,
    List<(String, String)> skipped,
    void Function(int) setUsed,
    int Function() getUsed,
    AiRun<T> Function(String?) stop,
    void Function(String?) step,
  ) async {
    int refusedInARow = 0;
    if (batches.isEmpty) return stop(null);
    if (!_signedIn()) return stop(FunctionsAiGateway.signInMessage);
    final int? usedBefore = (await _gateway.remaining())?.used;
    for (int i = 0; i < batches.length; i++) {
      final List<Recipe> batch = batches[i];
      if (!keepGoing()) return stop(stopped);
      onProgress(i, batches.length);
      AiResult r;
      try {
        r = await _gateway.ask(kind, payload(batch));
        // 1.0.36: really offline (no answer, no quota either) = wait for the connection, then the same recipe again.
        for (final Duration wait in offlineWaits) {
          if (!(r is AiResultError && r.message == FunctionsAiGateway.offlineMessage)) break;
          if (await _gateway.remaining() != null) break; // the server answers: it was this recipe (handled below)
          await Future<void>.delayed(wait);
          if (!keepGoing()) return stop(stopped);
          r = await _gateway.ask(kind, payload(batch));
        }
      } on Object {
        return stop(FunctionsAiGateway.genericMessage); // deviation: Kotlin lost the run here (see the header)
      }
      switch (r) {
        case AiResultLimitReached():
          return stop(r.message);
        case AiResultError() when r.message == FunctionsAiGateway.refusedMessage:
          // 1.0.12 server: it says itself that its check refused this one (the use was given back). No quota read
          // needed to tell that from being offline: leave it and go on, never ask again.
          refusedInARow++;
          for (final Recipe it in batch) {
            skipped.add((it.title, notAnswered));
          }
          if (refusedInARow >= _maxRefused) return stop(keepsFailing);
        // 1.0.13: "Not now" on the advanced features sheet: nothing was sent, nothing counted.
        case AiResultError() when r.message == FunctionsAiGateway.notAllowedMessage:
          return stop(r.message);
        case AiResultError() when r.message == FunctionsAiGateway.modelDownMessage:
          return stop(r.message); // on our side, and nothing was counted: no "may still count"
        case AiResultError():
          if (r.message == FunctionsAiGateway.notOnYetMessage) return stop(r.message);
          final AiQuota? quota = await _gateway.remaining();
          if (quota != null && usedBefore != null && quota.used - usedBefore > getUsed()) setUsed(quota.used - usedBefore);
          // The server may still be working on it, or its answer was lost: its count is not final yet.
          if (r.message == FunctionsAiGateway.timeoutMessage) return stop('${r.message} $mayCount');
          // The server gives the use back when its own check refuses an answer, and that looks the same as being
          // offline. If the quota still answers, it was this recipe: leave it and go on, never ask again.
          final bool refused = r.message == FunctionsAiGateway.offlineMessage && quota != null;
          if (!refused) {
            return stop(quota == null && r.message == FunctionsAiGateway.offlineMessage ? '${r.message} $mayCount' : r.message);
          }
          refusedInARow++;
          for (final Recipe it in batch) {
            skipped.add((it.title, notAnswered));
          }
          if (refusedInARow >= _maxRefused) return stop(keepsFailing);
        case AiResultOk():
          AiAnswer<List<(Recipe, T)>> a;
          try {
            a = check(batch, r.text);
          } on Object {
            a = const AiAnswerRefused('number'); // deviation: see the header
          }
          switch (a) {
            case AiAnswerOk<List<(Recipe, T)>>(:final List<(Recipe, T)> value):
              // 1.0.36: a Clean up (or Go further) answer that changed nothing is given back by the server
              // (counted: false); the screen counted it anyway and said "Used 28" for a run that cost nothing.
              // 1.0.38: a batch Clean up costs one use per recipe it changed (the server gives the rest back).
              if (r.counted) setUsed(getUsed() + _uses(kind, batch, r.givenBack));
              refusedInARow = 0;
              results.addAll(value);
            // The server counts its stand-in answer too, so the screen must not say it was free.
            case AiAnswerStub():
              setUsed(getUsed() + _uses(kind, batch, 0));
              return stop(FunctionsAiGateway.notOnYetMessage);
            case AiAnswerRefused():
              setUsed(getUsed() + _uses(kind, batch, r.givenBack));
              refusedInARow++;
              for (final Recipe it in batch) {
                skipped.add((it.title, notSafe));
              }
              if (refusedInARow >= _maxRefused) return stop(keepsFailing);
          }
      }
      step(null);
    }
    onProgress(batches.length, batches.length);
    return stop(null);
  }

  /// Uses one answer cost: 1, or for a batch Clean up one per recipe less what the server gave back (at least 1).
  static int _uses(AiKind kind, List<Recipe> batch, int givenBack) =>
      kind == AiKind.tidyBatch ? (batch.length - givenBack).clamp(1, batch.length) : 1;

  static bool canCleanUp(Recipe recipe) => CleanUpLogic.hasText(recipe) && !CleanUpLogic.tooLong(recipe);

  static const int _maxRefused = 2;
  static const String mayCount = 'The last one may still count as 1 advanced feature use.';
  static const String stopped = 'You stopped it here.';
  static const String tooLong = 'too long for advanced features';
  static const String nothingToTidy = 'no ingredients or steps';
  static const String notAnswered = "Advanced features couldn't do this one, so it's unchanged";
  static const String notSafe = "the rewrite changed something it shouldn't, so it's unchanged";
  static const String keepsFailing =
      "Advanced features aren't giving answers we can trust right now, so it stopped. Try again later.";
}
