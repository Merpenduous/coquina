// Port of ui/DiscardGuard.kt (rememberDiscardGuard).
import 'package:flutter/material.dart';

/// Guards a form that holds typed text only in memory. While [dirty], system Back and the close action given to
/// [builder] ask "Discard what you typed?" before calling [onLeave]; when clean they call it straight away.
class DiscardGuard extends StatelessWidget {
  const DiscardGuard({
    super.key,
    required this.dirty,
    required this.onLeave,
    required this.builder,
    this.title = 'Discard what you typed?',
    this.text = "It hasn't been saved, so it can't be brought back.",
  });

  final bool dirty;
  final VoidCallback onLeave;
  final String title;
  final String text;

  /// Gets the action to wire to the screen's X / back arrow.
  final Widget Function(BuildContext context, VoidCallback close) builder;

  Future<void> _ask(BuildContext context) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(title, style: t.headlineSmall),
        content: Text(text, style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Discard')),
        ],
      ),
    );
    if (discard ?? false) onLeave();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: !dirty,
        onPopInvokedWithResult: (bool didPop, Object? result) {
          if (!didPop) _ask(context);
        },
        child: Builder(
          builder: (BuildContext inner) => builder(inner, () => dirty ? _ask(inner) : onLeave()),
        ),
      );
}
