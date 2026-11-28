// Todd's change (1.0.37): this phone's push address for family grocery notifications (FamilyNotifyDevices).
import 'dart:async';

import 'package:coquina/data/settings/settings_store.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/services/notify/family_notify.dart';
import 'package:flutter_test/flutter_test.dart';

class _Push implements PushTokens {
  String? tokenValue = 'tok-1';
  bool allowed = true;
  int asked = 0;
  final StreamController<String> refreshes = StreamController<String>.broadcast();

  @override
  Future<bool> askPermission() async {
    asked++;
    return allowed;
  }

  @override
  Future<String?> token() async => tokenValue;

  @override
  Stream<String> get tokenRefresh => refreshes.stream;

  @override
  Stream<(String, String)> get foreground => const Stream<(String, String)>.empty();
}

class _Docs implements DeviceDocs {
  final Map<String, Map<String, Object?>> docs = <String, Map<String, Object?>>{};
  int writes = 0;

  @override
  Future<void> put(String uid, String id, Map<String, Object?> data) async {
    writes++;
    docs['$uid/$id'] = data;
  }

  @override
  Future<void> remove(String uid, String id) async => docs.remove('$uid/$id');
}

void main() {
  late _Push push;
  late _Docs docs;
  late MutableStateFlow<AuthUser?> user;
  late MutableStateFlow<String?> family;
  late InMemorySettings settings;
  late FamilyNotifyDevices devices;

  setUp(() {
    push = _Push();
    docs = _Docs();
    user = MutableStateFlow<AuthUser?>(null);
    family = MutableStateFlow<String?>(null);
    settings = InMemorySettings();
    devices = FamilyNotifyDevices(push: push, docs: docs, user: user, settings: settings, platform: 'android', family: family);
  });
  tearDown(() => devices.dispose());

  final String id = FamilyNotifyDevices.idOf('tok-1');

  test('noFamily_noDocument_andNoPermissionQuestion', () async {
    user.value = const AuthUser('ann', null, 'Ann', null);
    await devices.refresh();
    expect(docs.docs, isEmpty);
    expect(push.asked, 0);
  });

  test('inAFamily_writesTheDeviceOnce_untilSomethingChanges', () async {
    user.value = const AuthUser('ann', null, 'Ann', null);
    family.value = 'f1';
    await devices.refresh();
    await devices.refresh();
    expect(docs.writes, 1);
    expect(docs.docs['ann/$id'], <String, Object?>{'token': 'tok-1', 'platform': 'android', 'familyNotify': true});
    await devices.setOn(false);
    expect(docs.docs['ann/$id']!['familyNotify'], isFalse);
    expect(docs.writes, 2);
  });

  test('signOut_forgetsTheDocumentFirst_soTheNextPersonDoesNotGetThem', () async {
    user.value = const AuthUser('ann', null, 'Ann', null);
    family.value = 'f1';
    await devices.refresh();
    await devices.forget();
    expect(docs.docs, isEmpty);
    expect(await settings.familyNotifyRegistered(), isNull);
  });

  test('noToken_orPermissionRefused_writesNothing', () async {
    user.value = const AuthUser('ann', null, 'Ann', null);
    family.value = 'f1';
    push.tokenValue = null;
    await devices.refresh();
    push.tokenValue = 'tok-1';
    push.allowed = false;
    await devices.refresh();
    expect(docs.docs, isEmpty);
  });
}
