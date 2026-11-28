// Todd's change (1.0.40): "scanner button bottom right on both List and Pantry". One round button with a label, so it
// is found at a glance (the old top-bar icon was easy to miss).
import 'package:flutter/material.dart';

class ScanFab extends StatelessWidget {
  const ScanFab({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FloatingActionButton.extended(
        heroTag: null,
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        tooltip: 'Scan a barcode',
        onPressed: onPressed,
        icon: const Icon(Icons.qr_code_scanner_rounded),
        label: const Text('Scan'),
      );
}
