// Twins of the Kotlin DeleteAccountTest (app/src/test/.../DeleteAccountTest.kt, 4 tests): Settings > Delete account
// (Play requirement) with a fake `deleteAccount` callable (Kotlin LocalAccountDeletion = accountDeletionProvider).
// Golden 25-account-delete-confirm.
import 'dart:io';

import 'package:coquina/data/app_paths.dart';
import 'package:coquina/data/data_container.dart';
import 'package:coquina/data/local_data_wipe.dart';
import 'package:coquina/domain/account_deletion.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/domain/fakes/cloud_fakes.dart';
import 'package:coquina/domain/fakes/fake_account_deletion.dart';
import 'package:coquina/features/account/delete_account.dart';
import 'package:coquina/features/shell/providers.dart';
import 'package:coquina/features/shell/routes.dart';
import 'package:coquina/services/auth/apple_revoke.dart';
import 'package:coquina/services/cloud_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/goldens.dart';
import '../support/harness.dart';

const AuthUser _ada = AuthUser('u-ada', 'ada@example.com', 'Ada Lovelace', null);

Future<CloudServices> _container(WidgetTester tester, FakeAuthService auth) => testCloud(tester, auth: auth, seed: true);

Future<void> _show(WidgetTester tester, CloudServices c, FakeAccountDeletion deletion) async {
  phone(tester);
  await pumpApp(tester, c, start: Routes.account, overrides: <Override>[accountDeletionProvider.overrideWithValue(deletion)]);
}

Future<void> _wait(WidgetTester tester, String text) => waitForText(tester, text, substring: true, ignoreCase: true);

Future<int> _recipeCount(WidgetTester tester, CloudServices c) async => (await tester.runAsync(c.data.recipes.count))!;

Future<void> _scrollTap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

Future<void> _confirmDialog(WidgetTester tester, String button) async {
  await waitUntil(tester, () => find.widgetWithText(TextButton, button).evaluate().isNotEmpty, what: 'the "$button" button');
  await tester.tap(find.widgetWithText(TextButton, button));
  await tester.pump();
}

void main() {
  setUpAll(loadAppFonts);

  testScreen('signedIn_deleteAccount_callsServer_signsOut_wipesPhone_andShowsWelcome', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    final CloudServices c = await _container(tester, auth);
    expect(await _recipeCount(tester, c) > 0, isTrue);
    final FakeAccountDeletion deletion = FakeAccountDeletion();
    await _show(tester, c, deletion);
    await _wait(tester, 'Ada Lovelace');
    await _scrollTap(tester, find.text('Delete account').first);
    await _wait(tester, deleteAccountTitle);
    await _wait(tester, "can't be undone");
    await tester.pump(const Duration(milliseconds: 300)); // the dialog's fade-in
    await shot(tester, '25-account-delete-confirm');
    await _confirmDialog(tester, 'Delete account');

    await _wait(tester, 'Latin for kitchen');
    expect(deletion.calls, 1);
    expect(auth.signedInUser.value, isNull);
    expect(await _recipeCount(tester, c), 0);
    await tester.runAsync(() async {
      expect(await c.data.settings.firstRunDone.first, isFalse);
      expect(await c.data.settings.isSeeded(), isFalse);
    });
  });

  testScreen('offline_saysConnectAndRemovesNothing', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    final CloudServices c = await _container(tester, auth);
    final int before = await _recipeCount(tester, c);
    final FakeAccountDeletion deletion = FakeAccountDeletion(result: const AccountDeletionResultOffline());
    await _show(tester, c, deletion);
    await _wait(tester, 'Ada Lovelace');
    await _scrollTap(tester, find.text('Delete account').first);
    await _confirmDialog(tester, 'Delete account');
    await _wait(tester, AccountDeletionMessages.offline);
    expect(deletion.calls, 1);
    expect(auth.signedInUser.value, isNotNull);
    expect(await _recipeCount(tester, c), before);
    expect(await tester.runAsync(() => c.data.settings.firstRunDone.first), isTrue);
  });

  testScreen('signedOut_deleteDataOnThisPhone_isLocalOnly', (WidgetTester tester) async {
    final FakeAuthService auth = FakeAuthService();
    final CloudServices c = await _container(tester, auth);
    expect(await _recipeCount(tester, c) > 0, isTrue);
    final FakeAccountDeletion deletion = FakeAccountDeletion();
    await _show(tester, c, deletion);
    await _wait(tester, 'Delete data on this phone');
    await _scrollTap(tester, find.text('Delete data on this phone'));
    await _wait(tester, deleteLocalTitle);
    await _confirmDialog(tester, 'Delete data');
    await _wait(tester, 'Latin for kitchen');
    expect(deletion.calls, 0); // never touches the server
    expect(await _recipeCount(tester, c), 0);
  });

  test('deleterWipesNothingUnlessTheServerSaysDeleted', () async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    int wiped = 0;
    final AccountDeleter failing =
        AccountDeleter(auth, FakeAccountDeletion(result: const AccountDeletionResultFailed('nope')), () async => wiped++);
    final DeleteOutcome outcome = await failing.deleteAccount();
    expect(outcome, isA<DeleteOutcomeProblem>());
    expect(wiped, 0);
    expect(auth.signedInUser.value, isNotNull);

    final AccountDeleter again =
        AccountDeleter(auth, FakeAccountDeletion(result: const AccountDeletionResultSignInAgain()), () async => wiped++);
    expect(((await again.deleteAccount()) as DeleteOutcomeProblem).message, AccountDeletionMessages.signInAgain);
    expect(wiped, 0);

    final AccountDeleter ok = AccountDeleter(auth, FakeAccountDeletion(), () async => wiped++);
    expect(await ok.deleteAccount(), const DeleteOutcomeDone());
    expect(wiped, 1);
    expect(auth.signedInUser.value, isNull);
  });

  // 1.0.16 (Todd's deleted account "came back"): sync is stopped while the server deletes, so nothing queued is pushed
  // back up; it starts again only when the delete failed. A refused delete keeps everything and says NOT deleted.
  test('syncIsStoppedDuringTheDelete_andStartsAgainOnlyWhenItFailed', () async {
    final FakeAuthService auth = FakeAuthService(initialUser: _ada);
    final List<String> log = <String>[];
    AccountDeleter deleter(AccountDeletionResult r) => AccountDeleter(
          auth,
          _Logged(r, log),
          () async => log.add('wipe'),
          stopSync: () => log.add('stop'),
          startSync: () => log.add('start'),
        );
    final DeleteOutcome refused =
        await deleter(const AccountDeletionResultFailed(AccountDeletionMessages.notVerified)).deleteAccount();
    expect(log, <String>['stop', 'server', 'start']);
    expect((refused as DeleteOutcomeProblem).message, startsWith('Your account was NOT deleted'));
    expect(auth.signedInUser.value, isNotNull, reason: 'a refused delete never signs out');
    log.clear();
    expect(await deleter(const AccountDeletionResultDeleted()).deleteAccount(), const DeleteOutcomeDone());
    expect(log, <String>['stop', 'server', 'wipe'], reason: 'deleted: sync stays stopped and the phone is wiped');
    expect(auth.signedInUser.value, isNull);
  });

  test('theWipeRemovesTheAppFilesAndTheCacheFolder', () async {
    final Directory root = Directory.systemTemp.createTempSync('wipe16');
    addTearDown(() => root.deleteSync(recursive: true));
    final AppPaths paths = AppPaths(
        filesDir: Directory('${root.path}${Platform.pathSeparator}files')..createSync(),
        cacheDir: Directory('${root.path}${Platform.pathSeparator}cache')..createSync());
    for (final String name in LocalDataWipe.appFiles) {
      File('${paths.filesDir.path}${Platform.pathSeparator}$name').writeAsStringSync('{}');
    }
    File('${paths.cacheDir.path}${Platform.pathSeparator}Coquina-2026-11-26.coquina').writeAsStringSync('zip');
    Directory('${paths.cacheDir.path}${Platform.pathSeparator}images').createSync();
    final DataContainer data = DataContainer.inMemory();
    addTearDown(data.close);
    await LocalDataWipe.wipe(
        db: data.db, settings: data.settings, tidyStore: data.tidyStore, auth: FakeAuthService(initialUser: _ada), paths: paths);
    for (final String name in LocalDataWipe.appFiles) {
      expect(File('${paths.filesDir.path}${Platform.pathSeparator}$name').existsSync(), isFalse, reason: name);
    }
    expect(paths.cacheDir.listSync(), isEmpty);
  });

  // 1.0.13 (Apple TN3194): an Apple account confirms with Apple and its tokens are revoked before anything goes.
  test('appleAccount_revokedFirst_cancelStopsWithNothingDeleted_aFailedRevokeStillDeletes', () async {
    for (final AppleRevokeOutcome o in AppleRevokeOutcome.values) {
      final FakeAuthService auth = FakeAuthService(initialUser: _ada);
      final FakeAccountDeletion deletion = FakeAccountDeletion();
      int wiped = 0;
      final _Apple apple = _Apple(o);
      final DeleteOutcome out = await AccountDeleter(auth, deletion, () async => wiped++, apple: apple).deleteAccount();
      expect(apple.calls, 1, reason: '$o');
      if (o == AppleRevokeOutcome.cancelled) {
        expect(out, const DeleteOutcomeProblem(appleConfirmNeeded), reason: '$o');
        expect(deletion.calls, 0);
        expect(wiped, 0);
      } else {
        expect(out, const DeleteOutcomeDone(), reason: '$o');
        expect(deletion.calls, 1);
      }
    }
  });

  test('theDeleteDialogNamesWhatElseGoes', () {
    expect(deleteAccountBody, contains('Ideas you posted'));
    expect(deleteAccountBody, contains('advanced feature actions'));
    expect(deleteAccountBody, isNot(contains('subscription')));
  });
}

class _Logged extends AccountDeletion {
  _Logged(this.result, this.log);

  final AccountDeletionResult result;
  final List<String> log;

  @override
  Future<AccountDeletionResult> deleteCloudAccount() async {
    log.add('server');
    return result;
  }
}

class _Apple implements AppleRevoker {
  _Apple(this.outcome);

  final AppleRevokeOutcome outcome;
  int calls = 0;

  @override
  Future<AppleRevokeOutcome> revokeIfApple() async {
    calls++;
    return outcome;
  }

  @override
  String? get lastProblem => null;
}
