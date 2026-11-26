// Todd's change (1.0.15): the Settings > Advanced features switch. Off: the gate answers at once, the consent sheet
// never appears and nothing is sent; on: straight through, so the first real use still asks for consent. Local
// Simplify, clean-up, tags and substitutions keep working while off.
import 'dart:io';

import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/sample_recipes.dart';
import 'package:coquina/data/settings/preferences_file.dart';
import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/ai/fake_recipe_ai.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/services/agreements/agreements.dart';
import 'package:coquina/services/ai/advanced_features_gate.dart';
import 'package:coquina/services/ai/ai_gate.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:coquina/services/tidy/tidy_ai.dart';
import 'package:flutter_test/flutter_test.dart';

class _Inner implements AiGateway {
  int asks = 0;
  int quotaReads = 0;

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asks++;
    return const AiResultOk('{"ok":1}', 9);
  }

  @override
  Future<AiQuota?> remaining() async {
    quotaReads++;
    return const AiQuota(0, 10, null, false, balance: 10);
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('advanced'));
  tearDown(() => dir.deleteSync(recursive: true));

  (AdvancedFeaturesGate, AiGate) gates(_Inner inner, bool Function() on, void Function() asked) {
    final AiGate consent =
        AiGate(inner, agreements: AccountAgreements(file: AccountAgreements.fileIn(dir)), uid: () => 'u1');
    consent.askConsent = () async {
      asked();
      return true;
    };
    return (AdvancedFeaturesGate(consent, () async => on()), consent);
  }

  test('off: refused at once, no consent sheet, nothing sent, for every kind', () async {
    final _Inner inner = _Inner();
    int sheets = 0;
    final (AdvancedFeaturesGate g, _) = gates(inner, () => false, () => sheets++);
    for (final AiKind k in AiKind.values) {
      final AiResult r = await g.ask(k, '{"title":"x"}');
      expect(r, isA<AiResultError>());
      expect((r as AiResultError).message, AdvancedFeaturesGate.offMessage);
    }
    expect(inner.asks, 0);
    expect(sheets, 0);
  });

  test('on: the first real use still asks for consent once, then goes through', () async {
    final _Inner inner = _Inner();
    int sheets = 0;
    final (AdvancedFeaturesGate g, _) = gates(inner, () => true, () => sheets++);
    expect(await g.ask(AiKind.simplify, '{}'), isA<AiResultOk>());
    expect(await g.ask(AiKind.tidy, '{}'), isA<AiResultOk>());
    expect(sheets, 1);
    expect(inner.asks, 2);
  });

  test('switched off after consent: still nothing sent; back on: no second sheet', () async {
    final _Inner inner = _Inner();
    int sheets = 0;
    bool on = true;
    final (AdvancedFeaturesGate g, _) = gates(inner, () => on, () => sheets++);
    await g.ask(AiKind.scan, '{}');
    on = false;
    expect(await g.ask(AiKind.scan, '{}'), isA<AiResultError>());
    expect(inner.asks, 1);
    on = true;
    expect(await g.ask(AiKind.scan, '{}'), isA<AiResultOk>());
    expect(sheets, 1);
    expect(inner.asks, 2);
  });

  test('a settings read that fails sends nothing', () async {
    final _Inner inner = _Inner();
    final AdvancedFeaturesGate g = AdvancedFeaturesGate(inner, () async => throw StateError('disk'));
    expect(await g.ask(AiKind.learnFormat, '{}'), isA<AiResultError>());
    expect(inner.asks, 0);
  });

  group('the app container', () {
    Future<(CloudServices, FakeAiGateway)> open({required bool on}) async {
      final FakeAiGateway fake = FakeAiGateway(limit: 30);
      final DataContainer data = DataContainer.inMemory(
        settings: InMemorySettings(starterDone: true, firstRunDone: true),
        auth: FakeAuthService(initialUser: const AuthUser('u1', 'cook@example.com', 'Cook', null)),
      );
      await data.settings.setAdvancedFeaturesEnabled(on);
      final CloudServices c = CloudServices.inMemory(data: data, aiGateway: fake);
      addTearDown(c.close);
      return (c, fake);
    }

    test('every AI path goes through the switch: off sends nothing', () async {
      final (CloudServices c, FakeAiGateway fake) = await open(on: false);
      expect(c.aiGateway, isA<AdvancedFeaturesGate>());
      expect(await c.aiGateway.ask(AiKind.scan, '{}'), isA<AiResultError>());
      final List<Recipe> recipes = SampleRecipes.all();
      final AiRun<Object?> organized = await c.tidyAi.organize(recipes);
      expect(organized.used, 0);
      expect(organized.stopped, AdvancedFeaturesGate.offMessage);
      expect(fake.asked, isEmpty);
    });

    test('local Simplify (and clean-up, tags, substitutions) still work while off', () async {
      final (CloudServices c, FakeAiGateway fake) = await open(on: false);
      final Recipe recipe = SampleRecipes.all().first;
      final List<Step> steps = await c.ai.simplify(recipe);
      expect(steps, isNotEmpty);
      expect(steps, await FakeRecipeAi().simplify(recipe));
      await c.ai.cleanUp(recipe);
      await c.ai.suggestTags(recipe);
      await c.ai.substitute('buttermilk');
      expect(fake.asked, isEmpty);
    });

    test('on: requests reach the gateway as before', () async {
      final (CloudServices c, FakeAiGateway fake) = await open(on: true);
      expect(await c.aiGateway.ask(AiKind.simplify, '{}'), isA<AiResultOk>());
      expect(fake.asked, hasLength(1));
    });
  });

  group('the setting', () {
    test('in memory: default on, remembered, back on after a wipe', () async {
      final InMemorySettings s = InMemorySettings();
      expect(await s.advancedFeaturesEnabled.first, isTrue);
      await s.setAdvancedFeaturesEnabled(false);
      expect(await s.advancedFeaturesEnabled.first, isFalse);
      await s.clearAll();
      expect(await s.advancedFeaturesEnabled.first, isTrue);
    });

    test('on disk: key advanced_features_enabled, default on, survives a reopen', () async {
      final File f = File('${dir.path}${Platform.pathSeparator}settings.preferences_pb');
      final DataStoreSettings s = DataStoreSettings(PreferencesFile(f));
      expect(await s.advancedFeaturesEnabled.first, isTrue);
      await s.setAdvancedFeaturesEnabled(false);
      final DataStoreSettings again = DataStoreSettings(PreferencesFile(f));
      expect(await again.advancedFeaturesEnabled.first, isFalse);
      expect(SettingsKeys.advancedFeaturesEnabled, 'advanced_features_enabled');
      await again.clearAll();
      expect(await again.advancedFeaturesEnabled.first, isTrue);
    });
  });
}
