// Port of domain/fakes/FakeAccountDeletion.kt.
import '../account_deletion.dart';

/// Test double for [AccountDeletion]: answers [result] and counts [calls].
class FakeAccountDeletion implements AccountDeletion {
  FakeAccountDeletion({this.result = const AccountDeletionResultDeleted()});

  AccountDeletionResult result;

  int _calls = 0;

  int get calls => _calls;

  @override
  Future<AccountDeletionResult> deleteCloudAccount() async {
    _calls++;
    return result;
  }
}
