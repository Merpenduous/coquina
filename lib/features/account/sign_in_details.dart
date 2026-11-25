// Port of ui/account/SignInDetails.kt: the version line at the foot of Settings; a long-press opens "Sign-in details"
// (0.2.6 diagnostic for the Play sign-in failure; 0.2.8 adds App Check, 0.2.11 the last crash). A quiet tool for Todd,
// so a plain tap does nothing. Works signed in or out.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_version.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../services/auth/app_check_diagnostics.dart';
import '../../services/auth/sign_in_diagnostics.dart';
import '../../services/diagnostics/crash_log.dart';
import '../common/platform_actions.dart';
import '../shell/providers.dart';

const String signInDetailsTitle = 'Sign-in details';
const String signInDetailsTextTag = 'sign-in-details-text';
const String settingsVersionTag = 'settings-version';

/// No Firebase (tests, or a build without the real options).
const AppCheckSource noAppCheck = AppCheckSource('none', null, 'Firebase is not available in this build');

/// The version line. [appCheck] = where the App Check section gets its provider and token probe (the container's
/// Firebase in the app).
class SettingsVersionLine extends StatelessWidget {
  const SettingsVersionLine({super.key, this.appCheck});

  final AppCheckSource Function()? appCheck;

  @override
  Widget build(BuildContext context) => Semantics(
        key: const ValueKey<String>(settingsVersionTag),
        onLongPressHint: signInDetailsTitle,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          onLongPress: () => unawaited(showSignInDetails(context, appCheck: appCheck)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            child: Text(
              settingsVersionLabel(),
              style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        ),
      );
}

Future<void> showSignInDetails(BuildContext context, {AppCheckSource Function()? appCheck, int Function()? now}) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: scheme.surface,
    barrierColor: scheme.scrim.withValues(alpha: 0.32),
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
    builder: (BuildContext ctx) =>
        SignInDetailsSheet(onClose: () => Navigator.of(ctx).pop(), appCheck: appCheck, now: now),
  );
}

/// The sheet's content: the last recorded sign-in attempt and what this phone and build say about themselves, the App
/// Check section (checked once each time the sheet opens; only the expiry is ever shown, never the token), and the
/// last crash. Copy puts exactly the text shown on the clipboard.
class SignInDetailsSheet extends ConsumerStatefulWidget {
  const SignInDetailsSheet({super.key, required this.onClose, this.appCheck, this.now});

  final VoidCallback onClose;
  final AppCheckSource Function()? appCheck;
  final int Function()? now;

  @override
  ConsumerState<SignInDetailsSheet> createState() => _SignInDetailsSheetState();
}

class _SignInDetailsSheetState extends ConsumerState<SignInDetailsSheet> {
  String _signIn = '';
  late final AppCheckSource _source;
  TokenCheck? _token;
  String _crash = '${CrashLog.title}\nreading...';
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    try {
      _source = (widget.appCheck ?? () => noAppCheck)();
    } on Object {
      _source = const AppCheckSource('unknown', null, 'could not read the provider');
    }
    unawaited(_load());
  }

  Future<void> _load() async {
    final DiagnosticsFiles files = ref.read(diagnosticsFilesProvider);
    final File? attemptFile = files.signIn;
    final PhoneFacts facts = await SignInDiagnostics.readPhoneFacts();
    final String signIn = SignInDiagnostics.report(
      attemptFile == null ? null : SignInDiagnosticsStore(attemptFile).load(),
      facts,
      webClientId,
    );
    if (mounted) setState(() => _signIn = signIn);
    final File? crashFile = files.crash;
    String crash;
    try {
      crash = crashFile == null
          ? CrashLog.section(null, await CrashLog.lastBadExit())
          : await CrashLog.report(crashFile);
    } on Object {
      crash = '${CrashLog.title}\ncould not be read';
    }
    if (mounted) setState(() => _crash = crash);
    final TokenCheck token = await AppCheckDiagnostics.check(_source);
    if (mounted) setState(() => _token = token);
  }

  String get _text {
    final int now = (widget.now ?? () => DateTime.now().millisecondsSinceEpoch)();
    return '$_signIn\n\n${AppCheckDiagnostics.section(_source.provider, _token, now)}\n\n$_crash';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme t = Theme.of(context).textTheme;
    final String text = _text;
    final PlatformActions platform = ref.read(platformActionsProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Spacing.xl, 0, Spacing.xl, Spacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(upper(signInDetailsTitle), style: t.headlineSmall!.copyWith(color: scheme.onSurface)),
          const SizedBox(height: Spacing.md),
          Text(
            'Kept on this phone only. Copy it to send it on if sign-in or the app is giving trouble.',
            style: t.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: Spacing.md),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: SingleChildScrollView(
              child: SelectableText(
                text,
                key: const ValueKey<String>(signInDetailsTextTag),
                style: t.bodySmall!.copyWith(fontFamily: 'monospace', color: scheme.onSurface),
              ),
            ),
          ),
          const SizedBox(height: Spacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: PrimaryPillButton(
                  _copied ? 'Copied' : 'Copy',
                  icon: Icons.content_copy_rounded,
                  onPressed: () async {
                    final bool ok = await platform.copyText(signInDetailsTitle, text);
                    if (mounted) setState(() => _copied = ok);
                  },
                ),
              ),
              const SizedBox(width: Spacing.md),
              Expanded(child: OutlinePillButton('Close', icon: Icons.close_rounded, onPressed: widget.onClose)),
            ],
          ),
        ],
      ),
    );
  }
}
