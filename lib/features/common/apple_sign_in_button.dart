// Phase 7 (iPhone): "Continue with Apple", beside "Continue with Google" on first run, Account and the signed-out
// Groups tab. App Review guideline 4.8: an app that offers Google sign-in on iOS must offer Sign in with Apple too, at
// least as prominently, so it goes first. Shown only where the auth service offers it (iOS builds with Firebase);
// callers check [AuthService.appleSignInAvailable] so Android layouts (and their goldens) are untouched.
//
// Same flow and messages pattern as GoogleSignInButton: a closed sheet says nothing; any other failure shows the
// service's plain-English message under the button (the muted "Last sign-in problem" line is GoogleSignInButton's,
// which reads the same shared flow, so it is not repeated here).
//
// Look: Apple's Human Interface Guidelines for the button (black on light, white on dark, the Apple logo, "Continue
// with Apple"), at the app's 48dp pill height so both buttons line up.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../services/auth/firebase_auth_service.dart' show FlutterUiHost;
import '../../services/cloud_services.dart';
import '../shell/providers.dart';

const String continueWithApple = 'Continue with Apple';

class AppleSignInButton extends ConsumerStatefulWidget {
  const AppleSignInButton({super.key, this.onSignedIn});

  final VoidCallback? onSignedIn;

  @override
  ConsumerState<AppleSignInButton> createState() => _AppleSignInButtonState();
}

class _AppleSignInButtonState extends ConsumerState<AppleSignInButton> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  String? _message;
  bool _busy = false;

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    AuthResult result;
    try {
      result = await _cloud.auth.signInWithApple(FlutterUiHost.instance);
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
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color background = dark ? Colors.white : Colors.black;
    final Color foreground = dark ? Colors.black : Colors.white;
    final String text = _busy ? 'Signing in…' : continueWithApple;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          button: true,
          label: continueWithApple,
          excludeSemantics: true,
          child: FilledButton(
            onPressed: _busy ? null : () => unawaited(_signIn()),
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll<Size>(Size(58, 48)),
              padding:
                  const WidgetStatePropertyAll<EdgeInsetsGeometry>(EdgeInsets.symmetric(horizontal: 24, vertical: 8)),
              shape: const WidgetStatePropertyAll<OutlinedBorder>(StadiumBorder()),
              textStyle: WidgetStatePropertyAll<TextStyle?>(Theme.of(context).textTheme.labelLarge),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: WidgetStateProperty.resolveWith(
                (Set<WidgetState> s) => s.contains(WidgetState.disabled) ? background.withValues(alpha: 0.6) : background,
              ),
              foregroundColor: WidgetStatePropertyAll<Color>(foreground),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.apple, size: 20),
                const SizedBox(width: 6),
                Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
        ),
        if (_message != null) ...<Widget>[
          const SizedBox(height: Spacing.sm),
          NoteCard(icon: Icons.info_rounded, bold: '', text: _message!, tone: NoteTone.warn),
        ],
      ],
    );
  }
}
