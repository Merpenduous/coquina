// Todd's change (1.0.39): advanced features off one by one, and "for the whole family". A feature that is off is
// refused by the gate (nothing sent), whatever screen asked; the others go through. Tidy everything leaves it out.
import 'package:coquina/domain/advanced_feature.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/parse/parsing.dart';
import 'package:coquina/features/tidy/tidy_everything.dart';
import 'package:coquina/services/ai/advanced_features_gate.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:flutter_test/flutter_test.dart';

class _Inner implements AiGateway {
  final List<AiKind> asked = <AiKind>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asked.add(kind);
    return const AiResultOk('{}', 9);
  }

  @override
  Future<AiQuota?> remaining() async => const AiQuota(0, 10, null, false);
}

void main() {
  test('stored as names; unknown names are ignored; every kind maps to at most one feature', () {
    final Set<AdvancedFeature> off = <AdvancedFeature>{AdvancedFeature.snap, AdvancedFeature.cleanUp};
    expect(AdvancedFeature.encode(off), 'cleanUp,snap');
    expect(AdvancedFeature.parse('cleanUp, snap,fromTheFuture'), off);
    expect(AdvancedFeature.parse(''), isEmpty);
    for (final AiKind k in AiKind.values) {
      expect(AdvancedFeature.values.where((AdvancedFeature f) => f.kinds.contains(k)).length, lessThanOrEqualTo(1),
          reason: k.wire);
    }
    expect(AdvancedFeature.of(AiKind.tidyBatch), AdvancedFeature.cleanUp);
    expect(AdvancedFeature.of(AiKind.ask), isNull, reason: 'main switch only');
  });

  test('a switched-off feature is refused and nothing is sent; the rest still go', () async {
    final _Inner inner = _Inner();
    Set<AdvancedFeature> off = <AdvancedFeature>{AdvancedFeature.cleanUp};
    final AdvancedFeaturesGate g = AdvancedFeaturesGate(inner, () async => true, off: () async => off);
    final AiResult r = await g.ask(AiKind.tidy, '{}');
    expect((r as AiResultError).message, AdvancedFeaturesGate.featureOffMessage(AdvancedFeature.cleanUp));
    expect(await g.ask(AiKind.tidyBatch, '{}'), isA<AiResultError>());
    expect(await g.ask(AiKind.organize, '{}'), isA<AiResultOk>());
    expect(await g.ask(AiKind.ask, '{}'), isA<AiResultOk>());
    expect(inner.asked, <AiKind>[AiKind.organize, AiKind.ask]);
    off = <AdvancedFeature>{};
    expect(await g.ask(AiKind.tidy, '{}'), isA<AiResultOk>());
  });

  test('a settings read that fails sends nothing for a switchable feature', () async {
    final _Inner inner = _Inner();
    final AdvancedFeaturesGate g =
        AdvancedFeaturesGate(inner, () async => true, off: () async => throw StateError('disk'));
    expect(await g.ask(AiKind.simplify, '{}'), isA<AiResultError>());
    expect(inner.asked, isEmpty);
  });

  test('"for the whole family" off refuses every kind, even with this phone switched on', () async {
    final _Inner inner = _Inner();
    bool familyOff = true;
    final AdvancedFeaturesGate g = AdvancedFeaturesGate(inner, () async => true)..familyOff = () => familyOff;
    for (final AiKind k in AiKind.values) {
      expect(((await g.ask(k, '{}')) as AiResultError).message, AdvancedFeaturesGate.familyOffMessage);
    }
    expect(inner.asked, isEmpty);
    familyOff = false;
    expect(await g.ask(AiKind.ask, '{}'), isA<AiResultOk>());
  });

  test('Tidy everything leaves out what is switched off (and Simplify off means level off)', () async {
    final FakeAuthService auth = FakeAuthService()..setUser(const AuthUser('u1', null, 'Cook', null));
    final CloudServices cloud = CloudServices.inMemory(auth: auth, aiGateway: _Inner());
    addTearDown(cloud.close);
    await cloud.data.recipes.save(Recipe('', 'Soup',
        ingredients: <Ingredient>[IngredientParser.parse('1 can beans')],
        steps: const <Step>[Step('Boil.'), Step('Serve.')]));
    await cloud.data.settings.setAdvancedOff(AdvancedFeature.encode(<AdvancedFeature>{
      AdvancedFeature.cleanUp,
      AdvancedFeature.simplify,
    }));
    final TidyEverythingController vm = TidyEverythingController(cloud);
    addTearDown(vm.dispose);
    final EverythingPlan p = await vm.planFor(await cloud.data.recipes.all(), SimplifyLevel.further);
    expect(p.cleanUp, isEmpty);
    expect(p.organize.length, 1);
    expect(p.level, SimplifyLevel.off);
    expect(p.uses, 1);
    expect(TidyAi.canCleanUp((await cloud.data.recipes.all()).single), isTrue, reason: 'left out only by the switch');
  });
}
