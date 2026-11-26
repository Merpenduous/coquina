// Port of ui/account/DeleteAccount.kt: Settings > "Delete account" (signed in; Play's account-deletion requirement)
// or "Delete data on this phone" (signed out), the deleter (free of widgets, so it is unit-testable) and the runner
// that keeps a delete going after the screen is gone.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/account_deletion.dart';
import '../../domain/cloud_contracts.dart';
import '../../services/auth/apple_revoke.dart';
import '../../services/cloud_services.dart';
import '../common/platform_words.dart';
import '../cooking/timers.dart';
import '../shell/providers.dart';

/// Kotlin `AccountDeleter.Outcome`.
sealed class DeleteOutcome {
  const DeleteOutcome();
}

/// Everything is gone: go to the first-run welcome.
final class DeleteOutcomeDone extends DeleteOutcome {
  const DeleteOutcomeDone();

  @override
  bool operator ==(Object other) => other is DeleteOutcomeDone;

  @override
  int get hashCode => 0x446F6E;

  @override
  String toString() => 'Done';
}

final class DeleteOutcomeProblem extends DeleteOutcome {
  const DeleteOutcomeProblem(this.message, {this.offline = false});

  final String message;
  final bool offline;

  @override
  bool operator ==(Object other) => other is DeleteOutcomeProblem && other.message == message && other.offline == offline;

  @override
  int get hashCode => Object.hash(message, offline);

  @override
  String toString() => 'Problem(message=$message, offline=$offline)';
}

/// Signed in -> the `deleteAccount` callable -> sign out -> wipe the phone. Signed out -> wipe the phone only. Nothing
/// local is touched unless the cloud half succeeded.
class AccountDeleter {
  AccountDeleter(this._auth, this._deletion, this._wipeLocal,
      {this._apple = const NoAppleRevoker(), this._stopSync, this._startSync});

  final AuthService _auth;

  /// 1.0.16: sync is stopped while the server deletes, so nothing queued is pushed back up into an account being
  /// deleted (the sign-in token stays valid for a while after the server removes the user); started again only when
  /// the delete failed. On success the wipe halts it for good.
  final void Function()? _stopSync;
  final void Function()? _startSync;
  final AccountDeletion _deletion;
  final Future<void> Function() _wipeLocal;
  final AppleRevoker _apple;

  Future<DeleteOutcome> deleteAccount() async {
    // 1.0.13 (Apple TN3194): an Apple account confirms with Apple once more and its tokens are revoked first. Closing
    // the Apple sheet stops here with nothing deleted; a failed revoke does not stop the deletion.
    if (await _apple.revokeIfApple() == AppleRevokeOutcome.cancelled) {
      return const DeleteOutcomeProblem(appleConfirmNeeded);
    }
    _quietly(_stopSync);
    final AccountDeletionResult r;
    try {
      r = await _deletion.deleteCloudAccount();
    } on Object {
      _quietly(_startSync);
      rethrow;
    }
    if (r is! AccountDeletionResultDeleted) _quietly(_startSync);
    switch (r) {
      case AccountDeletionResultDeleted():
        // The Auth user is already gone server-side; these must not stop the local wipe.
        try {
          await _auth.signOut();
        } on Object {
          // Kotlin runCatching.
        }
        await _wipeLocal();
        return const DeleteOutcomeDone();
      case AccountDeletionResultOffline():
        return const DeleteOutcomeProblem(AccountDeletionMessages.offline, offline: true);
      case AccountDeletionResultSignInAgain():
        return const DeleteOutcomeProblem(AccountDeletionMessages.signInAgain);
      case AccountDeletionResultFailed(:final String message):
        return DeleteOutcomeProblem(message);
    }
  }

  static void _quietly(void Function()? f) {
    try {
      f?.call();
    } on Object {
      // a sync that cannot stop or start must not block the delete or its message
    }
  }

  /// "Delete data on this phone": local only. Never calls the server.
  Future<DeleteOutcome> deletePhoneData() async {
    await _wipeLocal();
    return const DeleteOutcomeDone();
  }
}

const String deleteAccountTitle = 'Delete your Coquina account?';
/// 1.0.13: platform-aware (App Store 2.3.10), and it names what else now goes (ideas, feedback, reports, blocks,
/// unused advanced feature actions). No subscription exists any more (packs are one-time purchases).
String get deleteAccountBody => 'This permanently removes:\n'
    '• Your Coquina account and its ${PlatformWords.signIn}\n'
    '• Everything synced to the cloud: recipes, meal plan, pantry, grocery list, cook notes and backed-up photos\n'
    '• Recipes you shared to groups, and your place in those groups (a group left with no one in it is deleted)\n'
    '• Meal trains you organized, and the days you signed up for (they open up again for others)\n'
    '• Ideas you posted and your votes, feedback you sent, reports you made and people you blocked\n'
    '• Your advanced feature actions, including any you bought and have not used\n'
    '• Every recipe, photo and setting on this phone\n\n'
    "This can't be undone.";
const String appleConfirmNeeded =
    'To delete an account that signs in with Apple, confirm with Apple first. Nothing was deleted.';
const String deleteLocalTitle = 'Delete everything on this phone?';
const String deleteLocalBody =
    'This removes every recipe, meal plan, pantry item, grocery list, cook note and photo on this phone, and resets '
    "your settings. You'll start again at the welcome screen. Anything you backed up or synced while signed in "
    'stays in your account: to delete that too, sign in and choose Delete account.\n\n'
    "This can't be undone.";

/// Kotlin `AccountDeletionRunner.State`.
sealed class DeletionState {
  const DeletionState();
}

final class DeletionIdle extends DeletionState {
  const DeletionIdle();

  @override
  bool operator ==(Object other) => other is DeletionIdle;

  @override
  int get hashCode => 1;
}

final class DeletionWorking extends DeletionState {
  const DeletionWorking();

  @override
  bool operator ==(Object other) => other is DeletionWorking;

  @override
  int get hashCode => 2;
}

final class DeletionFinished extends DeletionState {
  const DeletionFinished(this.outcome);

  final DeleteOutcome outcome;

  @override
  bool operator ==(Object other) => other is DeletionFinished && other.outcome == outcome;

  @override
  int get hashCode => outcome.hashCode;

  @override
  String toString() => 'Finished($outcome)';
}

/// Runs a delete outside any screen's lifetime: one per [CloudServices] (so per process). A screen's own future would
/// be dropped when the screen leaves, which could stop the flow after the cloud account is already gone but before the
/// phone is wiped. The screen only watches [state] and acknowledges a finished outcome with [consume].
class AccountDeletionRunner {
  AccountDeletionRunner();

  final ValueNotifier<DeletionState> state = ValueNotifier<DeletionState>(const DeletionIdle());

  /// Starts [block] unless a delete is already running. Returns false when one is.
  bool start(Future<DeleteOutcome> Function() block) {
    if (state.value is DeletionWorking) return false;
    state.value = const DeletionWorking();
    unawaited(() async {
      DeleteOutcome outcome;
      try {
        outcome = await block();
      } on Object {
        outcome = const DeleteOutcomeProblem(AccountDeletionMessages.failed);
      }
      state.value = DeletionFinished(outcome);
    }());
    return true;
  }

  /// The screen has shown / acted on the finished outcome.
  void consume() {
    if (state.value is DeletionFinished) state.value = const DeletionIdle();
  }

  static final Expando<AccountDeletionRunner> _runners = Expando<AccountDeletionRunner>('deletion runner');

  /// App-scoped: the same runner for the life of the container (the process), never a screen's.
  static AccountDeletionRunner forContainer(CloudServices container) =>
      _runners[container] ??= AccountDeletionRunner();
}

/// After this long the section says "still working" (the server allows the delete up to 300 s).
const int stillWorkingAfterMs = 15000;
const String stillWorkingText =
    "Still working. A big account can take a few minutes. Keep Coquina open until it's done.";

/// Account > Settings: "Delete account" (signed in) or "Delete data on this phone" (signed out).
class DeleteSettingsSection extends ConsumerStatefulWidget {
  const DeleteSettingsSection({super.key, required this.signedIn, required this.onDeleted});

  final bool signedIn;
  final VoidCallback onDeleted;

  @override
  ConsumerState<DeleteSettingsSection> createState() => _DeleteSettingsSectionState();
}

class _DeleteSettingsSectionState extends ConsumerState<DeleteSettingsSection> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final AccountDeletionRunner _runner = AccountDeletionRunner.forContainer(_cloud);
  late final AccountDeleter _deleter;
  DeleteOutcomeProblem? _problem;
  bool _stillWorking = false;
  Timer? _stillTimer;

  @override
  void initState() {
    super.initState();
    // Everything the delete needs is taken now: it may finish after this screen is gone (no ref then).
    final CloudServices cloud = _cloud;
    final TimerManager timers = ref.read(timerManagerProvider);
    _deleter = AccountDeleter(cloud.auth, ref.read(accountDeletionProvider), () async {
      timers.cancelAll();
      await cloud.wipeLocalData();
    }, apple: cloud.appleRevoker, stopSync: cloud.sync.stop, startSync: cloud.sync.start);
    _runner.state.addListener(_onState);
    // A finished delete is acted on here, even if it finished while this screen was away.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onState());
    if (_runner.state.value is DeletionWorking) _startStillTimer();
  }

  @override
  void dispose() {
    _runner.state.removeListener(_onState);
    _stillTimer?.cancel();
    super.dispose();
  }

  void _startStillTimer() {
    _stillTimer?.cancel();
    _stillTimer = Timer(const Duration(milliseconds: stillWorkingAfterMs), () {
      if (mounted) setState(() => _stillWorking = true);
    });
  }

  void _onState() {
    if (!mounted) return;
    final DeletionState s = _runner.state.value;
    setState(() {
      if (s is! DeletionWorking) {
        _stillTimer?.cancel();
        _stillWorking = false;
      }
    });
    if (s is DeletionFinished) {
      _runner.consume();
      switch (s.outcome) {
        case DeleteOutcomeDone():
          widget.onDeleted();
        case final DeleteOutcomeProblem p:
          setState(() => _problem = p);
      }
    }
  }

  Future<void> _confirm() async {
    setState(() => _problem = null);
    final bool signedIn = widget.signedIn;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme t = Theme.of(context).textTheme;
    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: Icon(Icons.delete_forever_rounded, color: scheme.error),
        title: Text(signedIn ? deleteAccountTitle : deleteLocalTitle, style: t.headlineSmall),
        content: SingleChildScrollView(
          child: Text(signedIn ? deleteAccountBody : deleteLocalBody, style: t.bodyMedium),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(signedIn ? 'Keep my account' : 'Keep my data'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            child: Text(signedIn ? 'Delete account' : 'Delete data'),
          ),
        ],
      ),
    );
    if (!(go ?? false) || !mounted) return;
    setState(() => _problem = null);
    final bool started = _runner.start(() async {
      if (!signedIn) return _deleter.deletePhoneData();
      // No photo may upload after the server has cleared the account.
      return _cloud.photoBackup.whilePaused(() async {
        final DeleteOutcome o = await _deleter.deleteAccount();
        if (o is DeleteOutcomeProblem) await _cloud.photoBackup.hold();
        return o;
      });
    });
    if (started) _startStillTimer();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool working = _runner.state.value is DeletionWorking;
    final Color red = scheme.error;
    // Back is disabled for the whole delete (the runner keeps going regardless, but leaving mid-way hides the result).
    return PopScope(
      canPop: !working,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(header: true, child: const CategoryHeading('Account and data')),
          const SizedBox(height: Spacing.sm),
          OutlinedButton(
            onPressed: working ? null : () => unawaited(_confirm()),
            style: OutlinedButton.styleFrom(
              shape: Radii.pill,
              side: BorderSide(color: working ? red.withValues(alpha: 0.38) : red),
              foregroundColor: red,
              minimumSize: const Size(0, 48),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.delete_forever_rounded, size: 20),
                const SizedBox(width: Spacing.sm),
                Flexible(
                  child: Text(
                    working ? 'Deleting…' : (widget.signedIn ? 'Delete account' : 'Delete data on this phone'),
                    style: text.labelLarge,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Spacing.sm),
          Text(
            working && _stillWorking
                ? stillWorkingText
                : widget.signedIn
                    ? 'Removes your account, your cloud data and everything on this phone.'
                    : "You're signed out, so this removes only what is on this phone.",
            style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (_problem != null) ...<Widget>[
            const SizedBox(height: Spacing.sm),
            NoteCard(
              icon: _problem!.offline ? Icons.cloud_off_rounded : Icons.delete_forever_rounded,
              bold: _problem!.offline ? "You're offline." : 'Not deleted.',
              text: _problem!.message,
              tone: NoteTone.warn,
            ),
          ],
        ],
      ),
    );
  }
}

/// True while a delete runs: Account hides its back arrow. Rebuilds [builder] as the runner's state changes.
class DeletionWorkingBuilder extends ConsumerWidget {
  const DeletionWorkingBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, bool working) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AccountDeletionRunner runner = AccountDeletionRunner.forContainer(ref.read(cloudServicesProvider));
    return ValueListenableBuilder<DeletionState>(
      valueListenable: runner.state,
      builder: (BuildContext context, DeletionState s, _) => builder(context, s is DeletionWorking),
    );
  }
}
