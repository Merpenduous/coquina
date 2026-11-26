// 1.0.13: the one door for every advanced feature (services/ai/ai_gate.dart): no actions -> the example, nothing
// sent; first use -> the consent sheet (Allow / Not now), remembered per account; then the server.
import 'dart:io';

import 'package:coquina/domain/cloud_contracts.dart';
import 'package:coquina/services/agreements/agreements.dart';
import 'package:coquina/services/ai/ai_gate.dart';
import 'package:coquina/services/ai/functions_ai_gateway.dart';
import 'package:test/test.dart';

class _Inner implements AiGateway {
  _Inner(this.quota);

  AiQuota? quota;
  int asks = 0;
  AiResult answer = const AiResultOk('{"ok":1}', 9);

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    asks++;
    return answer;
  }

  @override
  Future<AiQuota?> remaining() async => quota;
}

class _Remote implements AgreementsRemote {
  final Map<String, Map<String, Object?>> docs = <String, Map<String, Object?>>{};
  int writes = 0;

  @override
  Future<Map<String, Object?>?> read(String uid) async => docs[uid];

  @override
  Future<void> write(String uid, Agreement a) async {
    writes++;
    (docs[uid] ??= <String, Object?>{})[a.versionField] = a.version;
  }
}

const AiQuota _buyer = AiQuota(0, 10, null, false, balance: 10);
const AiQuota _broke = AiQuota(0, 0, null, false, balance: 0);
const AiQuota _family = AiQuota(5, 300, null, true, plusSource: EntitlementSource.family, balance: 0);
const AiQuota _oldServer = AiQuota(0, 15, null, false);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('gate'));
  tearDown(() => dir.deleteSync(recursive: true));

  AiGate gate(_Inner inner, {String? uid = 'u1', _Remote? remote, int Function()? asked, bool allow = true}) {
    final String? who = uid;
    final AiGate g = AiGate(inner,
        agreements: AccountAgreements(file: AccountAgreements.fileIn(dir), remote: remote), uid: () => who);
    g.askConsent = () async => allow;
    return g;
  }

  test('first use asks once; Allow is remembered (phone and account); the request then goes through', () async {
    final _Inner inner = _Inner(_buyer);
    final _Remote remote = _Remote();
    final AiGate g = gate(inner, remote: remote);
    int asked = 0;
    g.askConsent = () async {
      asked++;
      return true;
    };
    expect(await g.ask(AiKind.simplify, '{}'), isA<AiResultOk>());
    expect(await g.ask(AiKind.tidy, '{}'), isA<AiResultOk>());
    expect(asked, 1);
    expect(inner.asks, 2);
    expect(remote.writes, 1);
    // a reinstall (no phone file) with the same account: the account copy answers, no sheet
    final AiGate again = AiGate(inner,
        agreements: AccountAgreements(file: File('${dir.path}/other.json'), remote: remote), uid: () => 'u1');
    again.askConsent = () async => fail('must not ask again');
    expect(await again.ask(AiKind.simplify, '{}'), isA<AiResultOk>());
  });

  test('Not now: nothing is sent, the feature does not run, and it asks again next time', () async {
    final _Inner inner = _Inner(_buyer);
    final AiGate g = gate(inner, allow: false);
    expect(await g.ask(AiKind.scan, '{}'), const AiResultError(FunctionsAiGateway.notAllowedMessage));
    expect(inner.asks, 0);
    int asked = 0;
    g.askConsent = () async {
      asked++;
      return false;
    };
    await g.ask(AiKind.scan, '{}');
    expect(asked, 1);
  });

  test('no way to ask (no navigator yet) counts as Not now', () async {
    final _Inner inner = _Inner(_buyer);
    final AiGate g = gate(inner)..askConsent = null;
    expect(await g.ask(AiKind.simplify, '{}'), const AiResultError(FunctionsAiGateway.notAllowedMessage));
    expect(inner.asks, 0);
  });

  test('two features at once share one sheet', () async {
    final _Inner inner = _Inner(_buyer);
    final AiGate g = gate(inner);
    int asked = 0;
    g.askConsent = () async {
      asked++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return true;
    };
    await Future.wait(<Future<AiResult>>[g.ask(AiKind.tidy, '{}'), g.ask(AiKind.tidy, '{}')]);
    expect(asked, 1);
    expect(inner.asks, 2);
  });

  test('no actions: the example opens, no consent sheet, nothing sent', () async {
    final _Inner inner = _Inner(_broke);
    final AiGate g = gate(inner);
    int opened = 0;
    g.onOutOfActions = () => opened++;
    g.askConsent = () async => fail('no sheet when nothing can run');
    final AiResult r = await g.ask(AiKind.simplify, '{}');
    expect(r, isA<AiResultLimitReached>());
    expect((r as AiResultLimitReached).outOfActions, isTrue);
    expect(r.message, FunctionsAiGateway.outOfActionsMessage);
    expect(opened, 1);
    expect(inner.asks, 0);
  });

  test('the family allowlist and an older server (no ledger) are never blocked on the phone', () async {
    for (final AiQuota q in <AiQuota>[_family, _oldServer]) {
      final _Inner inner = _Inner(q);
      final AiGate g = gate(inner);
      g.onOutOfActions = () => fail('not out of actions: $q');
      expect(await g.ask(AiKind.organize, '{}'), isA<AiResultOk>(), reason: '$q');
      expect(inner.asks, 1);
    }
  });

  test('the balance follows the answers: the last action spent, then the example', () async {
    final _Inner inner = _Inner(const AiQuota(0, 1, null, false, balance: 1))..answer = const AiResultOk('{}', 0);
    final AiGate g = gate(inner);
    int opened = 0;
    g.onOutOfActions = () => opened++;
    expect(await g.ask(AiKind.tidy, '{}'), isA<AiResultOk>());
    expect(g.knownQuota('u1')!.balance, 0);
    expect((await g.ask(AiKind.tidy, '{}') as AiResultLimitReached).outOfActions, isTrue);
    expect(inner.asks, 1);
    expect(opened, 1);
  });

  test('signed out: straight to the inner gateway (it answers "sign in")', () async {
    final _Inner inner = _Inner(_buyer);
    final AiGate g = gate(inner, uid: null)..askConsent = () async => fail('no sheet while signed out');
    await g.ask(AiKind.simplify, '{}');
    expect(inner.asks, 1);
  });

  test('consent is per account', () async {
    final _Inner inner = _Inner(_buyer);
    String who = 'a';
    final AiGate g = AiGate(inner, agreements: AccountAgreements(file: AccountAgreements.fileIn(dir)), uid: () => who);
    int asked = 0;
    g.askConsent = () async {
      asked++;
      return true;
    };
    await g.ask(AiKind.simplify, '{}');
    who = 'b';
    await g.ask(AiKind.simplify, '{}');
    who = 'a';
    await g.ask(AiKind.simplify, '{}');
    expect(asked, 2);
  });

  test('the gate passes on whether the functions are deployed', () {
    final FunctionsAiGateway f =
        FunctionsAiGateway(callable: (String n, Map<String, Object?>? d, int t) async => null, signedIn: () => true);
    final AiGate g = AiGate(f, agreements: AccountAgreements(), uid: () => 'u');
    expect(g.serverMissing, isFalse);
  });

  test('the 1.0.13 server: balance in getQuota, the buy-a-pack refusal', () {
    final AiQuota q = AiResponses.toQuota(<String, Object?>{
      'used': 0, 'limit': 12, 'plus': false, 'source': null, 'ledger': true, 'balance': 12})!;
    expect(q.ledger, isTrue);
    expect(q.balance, 12);
    expect(AiResponses.toQuota(<String, Object?>{'used': 3, 'limit': 15, 'plus': false})!.ledger, isFalse);
    final AiResult r = AiResponses.toResult(<String, Object?>{'ok': false, 'reason': 'balance', 'message': 'Buy one'});
    expect(r, const AiResultLimitReached('Buy one', null, outOfActions: true));
  });
}
