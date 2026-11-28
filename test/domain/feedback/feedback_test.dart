// Port of domain/src/test/.../feedback/FeedbackTest.kt (5 tests), plus one Dart-only check against firestore.rules.
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart' show AuthUser;
import 'package:coquina/domain/feedback/feedback.dart';
import 'package:test/test.dart';

void main() {
  const DeviceInfo device = DeviceInfo('0.2.3 (5)', 'Google Pixel 8', 'Android 15 (API 35)');
  const AuthUser ada = AuthUser('u-ada', 'ada@example.com', 'Ada', null);

  test('validation_emptyBlank_2000_2001', () {
    expect(FeedbackValidator.problem(''), FeedbackMessages.empty);
    expect(FeedbackValidator.problem('   \n '), FeedbackMessages.empty);
    expect(FeedbackValidator.problem('x'), isNull);
    expect(FeedbackValidator.problem('a' * 2000), isNull);
    expect(FeedbackValidator.problem('a' * 2001), FeedbackMessages.tooLong);
  });

  test('signedOut_payload_hasNullUidAndEmail', () {
    final FeedbackPayload p = FeedbackPayload.build(FeedbackType.bug, ' Crash on save ', 'Recipes', true, device, null);
    expect(p.uid, isNull);
    expect(p.email, isNull);
    expect(p.type, 'bug');
    expect(p.message, 'Crash on save');
    expect(p.screen, 'Recipes');
    expect(p.status, 'new');
  });

  test('signedIn_payload_fields_andExactKeySet', () {
    final FeedbackPayload p = FeedbackPayload.build(FeedbackType.idea, 'Dark mode timer', 'Plan', true, device, ada);
    final Map<String, Object?> f = p.toFields();
    expect(
      f.keys.toList(),
      <String>['type', 'message', 'screen', 'appVersion', 'device', 'os', 'uid', 'email', 'status'],
    );
    expect(f['type'], 'idea');
    expect(f['uid'], 'u-ada');
    expect(f['email'], 'ada@example.com');
    expect(f['appVersion'], '0.2.3 (5)');
    expect(f['device'], 'Google Pixel 8');
    expect(f['os'], 'Android 15 (API 35)');
  });

  test('screenLeftOut_whenNotIncluded_andAutoFieldsClipped', () {
    final DeviceInfo long = DeviceInfo('v' * 99, 'd' * 500, 'o' * 99);
    final FeedbackPayload p =
        FeedbackPayload.build(FeedbackType.other, 'hi', 'Pantry', false, long, ada.copyWith(email: ' '));
    expect(p.screen, '');
    expect(p.type, 'other');
    expect(p.appVersion.length, FeedbackLimits.appVersionMax);
    expect(p.device.length, FeedbackLimits.deviceMax);
    expect(p.os.length, FeedbackLimits.osMax);
    expect(p.email, isNull);
  });

  test('build_refusesInvalidMessage', () {
    // Kotlin: runCatching { ... }.isFailure (any Throwable). The Dart port throws ArgumentError.
    Object? failure;
    try {
      FeedbackPayload.build(FeedbackType.bug, '', 'x', true, device, null);
    } catch (e) {
      failure = e;
    }
    expect(failure, isNotNull);
  });

  // ---- Dart-only (not in FeedbackTest.kt): the limits must match firestore.rules, which old and new phones share.
  final File rulesFile = File(File('firebase/firestore.rules').existsSync() ? 'firebase/firestore.rules' : '../firebase/firestore.rules');
  test('dartOnly_limitsAndKeysMatchFirestoreRules', () {
    final String all = rulesFile.readAsStringSync();
    final int from = all.indexOf('function feedbackOk');
    final int to = all.indexOf('match /feedback/{id}');
    expect(from, greaterThanOrEqualTo(0));
    expect(to, greaterThan(from));
    final String rules = all.substring(from, to);
    int sizeOf(String field) =>
        int.parse(RegExp('d\\.$field\\.size\\(\\) <= (\\d+)').firstMatch(rules)!.group(1)!);
    expect(sizeOf('message'), FeedbackLimits.messageMax);
    expect(sizeOf('screen'), FeedbackLimits.screenMax);
    expect(sizeOf('appVersion'), FeedbackLimits.appVersionMax);
    expect(sizeOf('device'), FeedbackLimits.deviceMax);
    expect(sizeOf('os'), FeedbackLimits.osMax);
    expect(FeedbackLimits.messageMax, 2000);
    expect(FeedbackLimits.screenMax, 100);
    expect(FeedbackLimits.appVersionMax, 40);
    expect(FeedbackLimits.deviceMax, 100);
    expect(FeedbackLimits.osMax, 40);
    expect(rules.contains("d.status == '${FeedbackLimits.statusNew}'"), isTrue);
    expect(all.contains('match /${FeedbackLimits.collection}/{id}'), isTrue);
    // The exact key set: toFields() plus the server timestamp the sender adds.
    final String keyList = RegExp(r'let keys = \[([^\]]*)\]').firstMatch(rules)!.group(1)!;
    final List<String> ruleKeys =
        RegExp("'([A-Za-z]+)'").allMatches(keyList).map((RegExpMatch m) => m.group(1)!).toList();
    final FeedbackPayload p = FeedbackPayload.build(FeedbackType.bug, 'x', 's', true, device, ada);
    expect(<String>{...p.toFields().keys, 'createdAt'}, ruleKeys.toSet());
    final String types = RegExp(r'd\.type in \[([^\]]*)\]').firstMatch(rules)!.group(1)!;
    expect(
      RegExp("'([a-z]+)'").allMatches(types).map((RegExpMatch m) => m.group(1)!).toList(),
      FeedbackType.values.map((FeedbackType t) => t.wire).toList(),
    );
  }, skip: rulesFile.existsSync() ? false : 'firestore.rules not found at ${rulesFile.absolute.path}');
}
