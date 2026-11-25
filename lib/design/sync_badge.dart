// Port of core/designsystem/SyncBadge.kt.
import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/cloud_contracts.dart';
import 'spacing.dart';

const String syncPendingText = 'Saved on this phone · will sync';
const String syncDoneText = 'Synced';

/// What the quiet sync line says for a status; null = show nothing. "Synced" is only shown briefly (see [SyncBadge]).
String? syncBadgeText(SyncStatus status, {required bool justSynced}) => switch (status) {
      SyncStatusSignedOut() => null,
      SyncStatusPending() || SyncStatusOffline() || SyncStatusError() || SyncStatusSyncing() => syncPendingText,
      SyncStatusIdle() => justSynced ? syncDoneText : null,
    };

/// A small, quiet sync indicator. Nothing when signed out or settled; "Saved on this phone · will sync" while changes
/// wait (pending, offline, syncing or a retryable error); "Synced" for a couple of seconds once they get through.
class SyncBadge extends StatefulWidget {
  const SyncBadge(this.status, {super.key, this.syncedFor = const Duration(milliseconds: 2500)});

  final SyncStatus status;
  final Duration syncedFor;

  @override
  State<SyncBadge> createState() => _SyncBadgeState();
}

class _SyncBadgeState extends State<SyncBadge> {
  late SyncStatus _previous;
  bool _justSynced = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _previous = widget.status;
  }

  @override
  void didUpdateWidget(SyncBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status == widget.status) return;
    final SyncStatus status = widget.status;
    _timer?.cancel();
    if (status is SyncStatusIdle && _previous is! SyncStatusIdle && _previous is! SyncStatusSignedOut) {
      _justSynced = true;
      _timer = Timer(widget.syncedFor, () {
        if (mounted) setState(() => _justSynced = false);
      });
    } else {
      _justSynced = false;
    }
    _previous = status;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? text = syncBadgeText(widget.status, justSynced: _justSynced);
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      child: text == null
          ? const SizedBox.shrink(key: ValueKey<String>('none'))
          : Semantics(
              key: ValueKey<String>(text),
              label: text,
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(text == syncDoneText ? Icons.cloud_done_rounded : Icons.cloud_queue_rounded,
                      color: muted, size: 14),
                  const SizedBox(width: Spacing.xs),
                  Flexible(
                    child: Text(text, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: muted)),
                  ),
                ],
              ),
            ),
    );
  }
}
