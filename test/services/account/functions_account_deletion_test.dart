// Port of core/src/test/.../account/FunctionsAccountDeletionTest.kt (6 tests): the `deleteAccount` callable seam with
// a fake callable: signed-in, offline, sign-in expired, server failure.
import 'package:coquina/domain/account_deletion.dart';
import 'package:coquina/services/account/functions_account_deletion.dart';
import 'package:coquina/services/ai/ai_callable.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> called;

  setUp(() => called = <String>[]);

  FunctionsAccountDeletion deletion({bool online = true, bool signedIn = true, AiCallError? fail}) => FunctionsAccountDeletion(
        callable: (String name, Map<String, Object?>? _, int _) async {
          called.add(name);
          if (fail != null) throw AiCallException(fail);
          return <String, Object?>{'ok': true};
        },
        isOnline: () async => online,
        isSignedIn: () => signedIn,
      );

  test('signedInAndOnlineCallsDeleteAccount', () async {
    expect(await deletion().deleteCloudAccount(), const AccountDeletionResultDeleted());
    expect(called, <String>[AccountDeletion.callable]);
  });

  test('clientWaitsAtLeastAsLongAsTheServerAllows', () async {
    int timeout = 0;
    await FunctionsAccountDeletion(
      callable: (String _, Map<String, Object?>? _, int t) async {
        timeout = t;
        return null;
      },
      isOnline: () async => true,
      isSignedIn: () => true,
    ).deleteCloudAccount();
    // functions/index.js deleteAccount: timeoutSeconds 300. Giving up sooner reports a failure for a delete that is
    // still running (and then succeeds) on the server.
    expect(timeout, greaterThanOrEqualTo(300), reason: 'timeout $timeout');
  });

  test('offlineNeverCallsTheServer', () async {
    expect(await deletion(online: false).deleteCloudAccount(), const AccountDeletionResultOffline());
    expect(called, isEmpty);
  });

  test('signedOutAsksToSignInAgain', () async {
    expect(await deletion(signedIn: false).deleteCloudAccount(), const AccountDeletionResultSignInAgain());
    expect(called, isEmpty);
  });

  test('unauthenticatedMeansSignInAgain', () async {
    expect(await deletion(fail: AiCallError.unauthenticated).deleteCloudAccount(), const AccountDeletionResultSignInAgain());
  });

  test('serverInternalWhileOnlineIsAFailureNotOffline', () async {
    final AccountDeletionResult r = await deletion(fail: AiCallError.unavailable).deleteCloudAccount();
    expect(r, isA<AccountDeletionResultFailed>());
  });
}
