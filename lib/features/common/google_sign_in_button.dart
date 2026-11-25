// Port of ui/account/GoogleSignInButton.kt ("Continue with Google", shared by first run, Account and the signed-out
// Groups tab). Phase 5d ported it for Groups; the account chunk uses the same widget.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../services/auth/firebase_auth_service.dart' show FlutterUiHost;
import '../../services/cloud_services.dart';
import '../shell/providers.dart';
import 'state_flow_builder.dart';

const String continueWithGoogle = 'Continue with Google';
const String lastSignInProblemPrefix = 'Last sign-in problem: ';

String lastSignInProblemLine(String problem) => lastSignInProblemPrefix + problem;

/// Never crashes: with no web client id (or no Firebase) it explains "Google sign-in is being set up" instead. A
/// closed sheet says nothing; any other failure shows the service's plain-English message under the button, plus a
/// muted "Last sign-in problem" line with Google's short code.
class GoogleSignInButton extends ConsumerStatefulWidget {
  const GoogleSignInButton({super.key, this.onSignedIn, this.primary = false, this.showLastProblem = true});

  final VoidCallback? onSignedIn;

  /// Filled tomato pill (first run, Account) or outlined (secondary placements).
  final bool primary;

  /// The muted "Last sign-in problem" line (first run and Account show it).
  final bool showLastProblem;

  @override
  ConsumerState<GoogleSignInButton> createState() => _GoogleSignInButtonState();
}

class _GoogleSignInButtonState extends ConsumerState<GoogleSignInButton> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  String? _message;
  bool _busy = false;

  Future<void> _signIn() async {
    if (!_cloud.auth.googleSignInAvailable) {
      setState(() => _message = AuthService.notConfiguredMessage);
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    AuthResult result;
    try {
      result = await _cloud.auth.signInWithGoogle(FlutterUiHost.instance);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    setState(() {
      _message = switch (result) {
        AuthResultSuccess() => null,
        AuthResultCancelled() => null,
        AuthResultNotConfigured(:final String message) => message,
        AuthResultError(:final String message) => message,
      };
    });
    if (result is AuthResultSuccess) widget.onSignedIn?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String text = _busy ? 'Signing in…' : continueWithGoogle;
    void tap() => unawaited(_signIn());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (widget.primary)
          PrimaryPillButton(text, onPressed: tap, icon: Icons.account_circle_rounded, enabled: !_busy)
        else
          OutlinePillButton(text, onPressed: tap, icon: Icons.account_circle_rounded, enabled: !_busy),
        if (_message != null) ...<Widget>[
          const SizedBox(height: Spacing.sm),
          NoteCard(icon: Icons.info_rounded, bold: '', text: _message!, tone: NoteTone.warn),
        ],
        StateFlowBuilder<String?>(
          flow: _cloud.auth.lastSignInProblem,
          builder: (BuildContext context, String? problem) {
            // Not repeated when the warning card above already quotes the same code.
            if (problem == null || !widget.showLastProblem || _busy || (_message?.contains(problem) ?? false)) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Text(
                lastSignInProblemLine(problem),
                style: Theme.of(context).textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
              ),
            );
          },
        ),
      ],
    );
  }
}
