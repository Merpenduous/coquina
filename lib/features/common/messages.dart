// Snackbars and toasts as the Kotlin screens showed them.
import 'dart:async';

import 'package:flutter/material.dart';

/// A Compose-style snackbar. Phase 5 must-do 6: its action draws in `inversePrimary` (Coquina's inverse slots), never
/// in `primary`, which is 3.7:1 on the inverse surface in light. [showClose] = Compose `withDismissAction`.
SnackBar coquinaSnackBar(
  BuildContext context,
  String text, {
  String? actionLabel,
  VoidCallback? onAction,
  bool showClose = false,
  // Phase 5c: Compose SnackbarDuration (Short 4 s, Long 10 s). [persist] null = Flutter's default (an action keeps the
  // bar up until it is used); Compose times a bar with an action out like any other, so callers porting that pass
  // false.
  Duration duration = const Duration(milliseconds: 4000),
  bool? persist,
  // Todd's change (1.0.16): a second choice (a button) under the text, for a bar whose one action is taken by Undo.
  Widget? extra,
}) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  final Widget line = Text(text, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onInverseSurface));
  return SnackBar(
    duration: duration,
    persist: persist,
    content: extra == null
        ? line
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[line, Align(alignment: AlignmentDirectional.centerStart, child: extra)],
          ),
    backgroundColor: scheme.inverseSurface,
    behavior: SnackBarBehavior.floating,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
    showCloseIcon: showClose,
    closeIconColor: scheme.onInverseSurface,
    action: actionLabel == null
        ? null
        : SnackBarAction(label: actionLabel, textColor: scheme.inversePrimary, onPressed: onAction ?? () {}),
  );
}

/// Kotlin `Toast.makeText(context, text, LENGTH_SHORT)`: a short line near the bottom of the app that outlives the
/// screen that showed it (it sits in the root overlay). Taken down with the app; never blocks touches.
void showToast(BuildContext context, String text) {
  final OverlayState? overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(builder: (BuildContext c) => _Toast(text: text, onDone: () => entry.remove()));
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.text, required this.onDone});

  final String text;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Android LENGTH_SHORT.
    _timer = Timer(const Duration(milliseconds: 2000), () {
      _timer = null;
      widget.onDone();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: 24,
      right: 24,
      bottom: 64 + MediaQuery.paddingOf(context).bottom,
      child: IgnorePointer(
        child: Center(
          child: Material(
            color: scheme.inverseSurface,
            borderRadius: const BorderRadius.all(Radius.circular(20)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                widget.text,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onInverseSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
