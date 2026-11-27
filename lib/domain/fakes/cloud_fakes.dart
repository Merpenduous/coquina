// Port of domain/fakes/CloudFakes.kt: fakes for every milestone-2 contract. Defaults behave like a signed-out, offline
// app with nothing set up, which is exactly what the app ships as until the real implementations are wired in
// AppContainer.create(). Tests flip the knobs (signInAllowed, setUser, setEntitlement, ...).
//
// Mapping: constructor parameters that have a Kotlin default are named, with the same defaults
// (`FakeAuthService(initialUser = ada)` -> `FakeAuthService(initialUser: ada)`, `FakeSyncService(SyncStatus.Idle)` ->
// `FakeSyncService(initial: const SyncStatusIdle())`). `var x; private set` is a private field with a public getter.
// `suspend fun` -> `Future`; the bodies run synchronously up to their first await, as the Kotlin bodies (which never
// suspend) do. `Pair<AiKind, String>` -> the record `(AiKind, String)`. Kotlin `object FakeUiHost` ->
// [FakeUiHost.instance].
import '../cloud_contracts.dart';
import '../kotlin_compat.dart';

/// Signed out by default. With [signInAllowed] = false (the app default) sign-in answers NotConfigured, so the UI shows
/// "Google sign-in is being set up". Tests pass `signInAllowed: true` to get [demoUser] back.
class FakeAuthService with AuthService {
  FakeAuthService({
    AuthUser? initialUser,
    this.signInAllowed = false,
    this.demoUser = const AuthUser('demo-uid', 'cook@example.com', 'Demo Cook', null),
  }) : _user = MutableStateFlow<AuthUser?>(initialUser);

  bool signInAllowed;
  final AuthUser demoUser;

  final MutableStateFlow<AuthUser?> _user;

  @override
  late final StateFlow<AuthUser?> signedInUser = _user.asStateFlow();

  @override
  bool get googleSignInAvailable => signInAllowed;

  int _signInCalls = 0;

  int get signInCalls => _signInCalls;

  final MutableStateFlow<String?> _problem = MutableStateFlow<String?>(null);

  @override
  late final StateFlow<String?> lastSignInProblem = _problem.asStateFlow();

  /// When set (and [signInAllowed]), the next sign-ins answer this instead of [demoUser]; an Error also sets
  /// [lastSignInProblem].
  AuthResult? scriptedResult;

  /// What an Error from [scriptedResult] leaves in [lastSignInProblem] (the real service keeps just Google's code).
  String? scriptedProblem;

  @override
  Future<AuthResult> signInWithGoogle(UiHost host) async => _signIn();

  @override
  Future<AuthResult> signInWithGoogleIdToken(String idToken) async => _signIn();

  @override
  Future<void> signOut() async {
    _user.value = null;
  }

  void setUser(AuthUser? value) {
    _user.value = value;
  }

  void setLastSignInProblem(String? value) {
    _problem.value = value;
  }

  AuthResult _signIn() {
    _signInCalls++;
    if (!signInAllowed) return const AuthResultNotConfigured();
    final AuthResult? r = scriptedResult;
    if (r != null) {
      if (r is AuthResultError) _problem.value = scriptedProblem ?? r.message;
      if (r is AuthResultSuccess) {
        _problem.value = null;
        _user.value = r.user;
      }
      return r;
    }
    _problem.value = null;
    _user.value = demoUser;
    return AuthResultSuccess(demoUser);
  }

  /// Todd's change (1.0.23): the one test credential "Reviewer sign-in" accepts. Null (the default) = not set up, so
  /// the form answers [EmailSignInMessages.notSetUp]. Any other email/password answers [EmailSignInMessages.noMatch].
  ({String email, String password})? reviewerCredential;

  /// The account a matching reviewer sign-in gives: no display name, as a Firebase email/password account has none.
  AuthUser reviewerUserFor(String email) => AuthUser('reviewer-uid', email, null, null);

  /// When set, the next reviewer sign-ins answer this instead (an Error leaves [lastSignInProblem] alone, as the
  /// real service does).
  AuthResult? scriptedEmailResult;

  /// Every email sign-in call, in order (tests check the form passes exactly what was typed).
  final List<(String, String)> emailSignInCalls = <(String, String)>[];

  @override
  Future<AuthResult> signInWithEmailAndPassword(String email, String password) async {
    emailSignInCalls.add((email, password));
    final AuthResult? r = scriptedEmailResult;
    if (r != null) {
      if (r is AuthResultSuccess) _user.value = r.user;
      return r;
    }
    final ({String email, String password})? ok = reviewerCredential;
    if (ok == null) return const AuthResultNotConfigured(message: EmailSignInMessages.notSetUp);
    if (email.trim() != ok.email || password != ok.password) return const AuthResultError(EmailSignInMessages.noMatch);
    final AuthUser user = reviewerUserFor(ok.email);
    _user.value = user;
    return AuthResultSuccess(user);
  }

  /// Phase 7: "Continue with Apple" is offered only when a test sets this (Android and the app default never show it).
  bool appleSignInAllowed = false;

  /// When set, the next Apple sign-ins answer this instead of [demoUser] (same rules as [scriptedResult]).
  AuthResult? scriptedAppleResult;

  int _appleSignInCalls = 0;

  int get appleSignInCalls => _appleSignInCalls;

  @override
  bool get appleSignInAvailable => appleSignInAllowed;

  @override
  Future<AuthResult> signInWithApple(UiHost host) async {
    _appleSignInCalls++;
    if (!appleSignInAllowed) return const AuthResultNotConfigured(message: AuthService.appleNotConfiguredMessage);
    final AuthResult? r = scriptedAppleResult;
    if (r != null) {
      if (r is AuthResultError) _problem.value = r.message;
      if (r is AuthResultSuccess) {
        _problem.value = null;
        _user.value = r.user;
      }
      return r;
    }
    _problem.value = null;
    _user.value = demoUser;
    return AuthResultSuccess(demoUser);
  }
}

/// No cloud: Room is the whole truth. Reports SignedOut until a test sets something else.
class FakeSyncService implements SyncService {
  FakeSyncService({SyncStatus initial = const SyncStatusSignedOut()}) : _state = MutableStateFlow<SyncStatus>(initial);

  final MutableStateFlow<SyncStatus> _state;

  @override
  late final StateFlow<SyncStatus> status = _state.asStateFlow();

  bool _started = false;

  bool get started => _started;

  int _syncCalls = 0;

  int get syncCalls => _syncCalls;

  @override
  Future<bool> syncNow() async {
    _syncCalls++;
    return _state.value is! SyncStatusError && _state.value != const SyncStatusOffline();
  }

  @override
  void start() {
    _started = true;
  }

  @override
  void stop() {
    _started = false;
  }

  void setStatus(SyncStatus value) {
    _state.value = value;
  }
}

/// Offline stand-in for the server AI: answers every kind with a short canned line and counts asks against [limit].
/// Deterministic, never touches the network.
class FakeAiGateway implements AiGateway {
  FakeAiGateway({this.limit = 20, this.plus = false, LocalDate Function()? today}) : _today = today ?? LocalDate.now;

  int limit;
  bool plus;

  /// Kotlin `today: () -> LocalDate = { LocalDate.now() }`.
  final LocalDate Function() _today;

  int _used = 0;

  int get used => _used;

  final List<(AiKind, String)> asked = <(AiKind, String)>[];

  @override
  Future<AiResult> ask(AiKind kind, String payload) async {
    final LocalDate resets = _firstOfNextMonth(_today());
    if (!plus && _used >= limit) {
      return AiResultLimitReached("You've used this month's $limit AI helps. They come back on the 1st.", resets);
    }
    _used++;
    asked.add((kind, payload));
    return AiResultOk('(demo) ${kind.wire.kotlinLowercase()} ok', plus ? null : limit - _used);
  }

  @override
  Future<AiQuota> remaining() async => AiQuota(_used, limit, _firstOfNextMonth(_today()), plus);

  /// `date.withDayOfMonth(1).plusMonths(1)`: day 1 exists in every month, so plusMonths never has to clamp.
  static LocalDate _firstOfNextMonth(LocalDate date) =>
      date.month == 12 ? LocalDate.of(date.year + 1, 1, 1) : LocalDate.of(date.year, date.month + 1, 1);
}

/// Not on Plus unless a test says so.
class FakeEntitlementService implements EntitlementService {
  FakeEntitlementService({Entitlement initial = Entitlement.none}) : _state = MutableStateFlow<Entitlement>(initial);

  final MutableStateFlow<Entitlement> _state;

  @override
  late final StateFlow<Entitlement> plus = _state.asStateFlow();

  @override
  Future<void> refresh() async {}

  void setEntitlement(Entitlement value) {
    _state.value = value;
  }

  /// Kotlin `grant(source: EntitlementSource = EntitlementSource.PLAY)`; every Kotlin caller passes it positionally.
  void grant([EntitlementSource source = EntitlementSource.play]) {
    _state.value = Entitlement(source: source);
  }
}

/// Play unavailable by default (no product, purchase answers Unavailable). [available] = true gives a demo offer and a
/// purchase that succeeds immediately.
class FakeBillingGateway with BillingGateway {
  FakeBillingGateway({this.available = false});

  bool available;

  final MutableStateFlow<PlaySubscription?> _sub = MutableStateFlow<PlaySubscription?>(null);

  @override
  late final StateFlow<PlaySubscription?> activeSubscription = _sub.asStateFlow();

  @override
  Future<PlusOffer?> plusOffer() async =>
      available ? const PlusOffer(BillingGateway.plusProductId, r'$2.99', 'P1M') : null;

  @override
  Future<PurchaseResult> launchPurchase(UiHost host) async {
    if (!available) return const PurchaseResultUnavailable("Coquina Plus isn't on sale yet.");
    if (_sub.value != null) return const PurchaseResultAlreadyOwned();
    const PlaySubscription s = PlaySubscription(BillingGateway.plusProductId, 'fake-token', true, true);
    _sub.value = s;
    return const PurchaseResultPurchased(s);
  }

  @override
  Future<void> refresh() async {}
}

/// A [UiHost] for tests (Kotlin `object FakeUiHost`). Use [instance]; every instance is equal.
final class FakeUiHost implements UiHost {
  const FakeUiHost();

  static const FakeUiHost instance = FakeUiHost();

  @override
  bool operator ==(Object other) => other is FakeUiHost;

  @override
  int get hashCode => 0x466B55;

  @override
  String toString() => 'FakeUiHost';
}
