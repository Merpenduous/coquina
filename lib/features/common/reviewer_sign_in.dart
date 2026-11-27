// Todd's change (1.0.23): "Reviewer sign-in", for App Store and Google Play reviewers, who cannot use a family Google
// or Apple account. A small muted text link at the bottom of the sign-in screens (first run and the signed-out
// Account card) opens a plain email + password form. It only signs in (Firebase signInWithEmailAndPassword): there
// is no sign-up, no password reset and no "create account" here, on purpose.
//
// After a success the account is an ordinary one: the auth stream starts sync and Settings shows it, and Sign out
// works as for Google. Errors are the fixed EmailSignInMessages; the email and password are never logged or shown.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../shell/providers.dart';

const String reviewerSignInLabel = 'Reviewer sign-in';

/// The low-key link. [onSignedIn] runs after a successful sign-in, once the form has closed.
class ReviewerSignInLink extends ConsumerWidget {
  const ReviewerSignInLink({super.key, this.onSignedIn});

  final VoidCallback? onSignedIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle style = Theme.of(context).textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant);
    return Center(
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurfaceVariant,
          textStyle: style,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
        ),
        onPressed: () async {
          final AuthService auth = ref.read(cloudServicesProvider).auth;
          final bool? ok = await showDialog<bool>(
            context: context,
            builder: (BuildContext ctx) => ReviewerSignInDialog(auth: auth),
          );
          if (ok ?? false) onSignedIn?.call();
        },
        child: Text(reviewerSignInLabel, style: style),
      ),
    );
  }
}

/// The email + password form. Pops `true` after a successful sign-in.
class ReviewerSignInDialog extends StatefulWidget {
  const ReviewerSignInDialog({super.key, required this.auth});

  final AuthService auth;

  @override
  State<ReviewerSignInDialog> createState() => _ReviewerSignInDialogState();
}

class _ReviewerSignInDialogState extends State<ReviewerSignInDialog> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _email.addListener(_changed);
    _password.addListener(_changed);
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _canSubmit => !_busy && _email.text.trim().isNotEmpty && _password.text.isNotEmpty;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    AuthResult result;
    try {
      result = await widget.auth.signInWithEmailAndPassword(_email.text.trim(), _password.text);
    } on Object {
      // The service never throws; a fake or a future change that does still gets a plain message.
      result = const AuthResultError(EmailSignInMessages.generic);
    }
    if (!mounted) return;
    if (result is AuthResultSuccess) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _message = switch (result) {
        AuthResultSuccess() || AuthResultCancelled() => null,
        AuthResultNotConfigured(:final String message) => message,
        AuthResultError(:final String message) => message,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme t = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(reviewerSignInLabel, style: t.headlineSmall),
      content: SingleChildScrollView(
        child: AutofillGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('For app review. Use the email and password you were given.',
                  style: t.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
              const SizedBox(height: Spacing.md),
              TextField(
                key: const ValueKey<String>('reviewer-email'),
                controller: _email,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                autofillHints: const <String>[AutofillHints.email],
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              const SizedBox(height: Spacing.sm),
              TextField(
                key: const ValueKey<String>('reviewer-password'),
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                autofillHints: const <String>[AutofillHints.password],
                onSubmitted: (_) => unawaited(_submit()),
                decoration: const InputDecoration(labelText: 'Password'),
              ),
              if (_message != null) ...<Widget>[
                const SizedBox(height: Spacing.md),
                NoteCard(icon: Icons.info_rounded, bold: '', text: _message!, tone: NoteTone.warn),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        TextButton(
          onPressed: _canSubmit ? () => unawaited(_submit()) : null,
          child: Text(_busy ? 'Signing in…' : 'Sign in'),
        ),
      ],
    );
  }
}
