// The composable half of core/ai/AiQuotaLine.kt (the words are in services/ai/ai_quota_line.dart): "18 of 30 AI helps
// left this month". Shows nothing while signed out or while the quota is unknown (offline).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../services/ai/ai_quota_line.dart';
import '../../services/ai/functions_ai_gateway.dart';

/// Kotlin `AiQuotaLine(gateway, auth, modifier, refreshKey, onOpenPlus)`. [refreshKey]: change it (e.g. when a
/// Simplify finishes) to read the count again.
class AiQuotaLine extends StatefulWidget {
  const AiQuotaLine({super.key, required this.gateway, required this.auth, this.refreshKey, this.onOpenPlus});

  final AiGateway gateway;
  final AuthService auth;
  final Object? refreshKey;
  final VoidCallback? onOpenPlus;

  @override
  State<AiQuotaLine> createState() => _AiQuotaLineState();
}

class _AiQuotaLineState extends State<AiQuotaLine> {
  StreamSubscription<AuthUser?>? _sub;
  String? _uid;
  AiQuota? _quota;
  bool _notReady = false;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _uid = widget.auth.signedInUser.value?.uid;
    _sub = widget.auth.signedInUser.stream.listen((AuthUser? u) {
      if (u?.uid != _uid && mounted) {
        setState(() => _uid = u?.uid);
        _read();
      }
    });
    _read();
  }

  @override
  void didUpdateWidget(AiQuotaLine old) {
    super.didUpdateWidget(old);
    if (old.refreshKey != widget.refreshKey || old.gateway != widget.gateway) _read();
  }

  Future<void> _read() async {
    final int run = ++_run;
    if (_uid == null) {
      setState(() {
        _quota = null;
        _notReady = false;
      });
      return;
    }
    AiQuota? q;
    try {
      q = await widget.gateway.remaining();
    } on Object {
      q = null;
    }
    if (!mounted || run != _run) return;
    final AiGateway g = widget.gateway;
    setState(() {
      _quota = q;
      _notReady = q == null && g is FunctionsAiGateway && g.serverMissing;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_uid == null) return const SizedBox.shrink();
    final AiQuota? q = _quota;
    if (q != null) return AiQuotaText(quota: q, onOpenPlus: widget.onOpenPlus);
    if (_notReady) return const AiNotReadyText();
    return const SizedBox.shrink();
  }
}

/// Shown while the Cloud Functions aren't deployed: AI help falls back to the offline rules, calmly.
class AiNotReadyText extends StatelessWidget {
  const AiNotReadyText({super.key});

  @override
  Widget build(BuildContext context) {
    final Color color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      children: <Widget>[
        Icon(Icons.auto_awesome_rounded, color: color, size: 16),
        const SizedBox(width: Spacing.xs),
        Expanded(
          child: Text(
            FunctionsAiGateway.notReadyMessage,
            style: Theme.of(context).textTheme.bodySmall!.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// Stateless line for a known quota. With [onOpenPlus], a free user who has used every AI help is offered "Get more
/// with Plus".
class AiQuotaText extends StatelessWidget {
  const AiQuotaText({super.key, required this.quota, this.onOpenPlus});

  final AiQuota quota;
  final VoidCallback? onOpenPlus;

  @override
  Widget build(BuildContext context) {
    final Color color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      children: <Widget>[
        Icon(Icons.auto_awesome_rounded, color: color, size: 16),
        const SizedBox(width: Spacing.xs),
        Flexible(
          child: Text(aiQuotaLabel(quota), style: Theme.of(context).textTheme.bodySmall!.copyWith(color: color)),
        ),
        if (onOpenPlus != null && showsPlusOffer(quota)) ...<Widget>[
          const SizedBox(width: Spacing.xs),
          TextButton(
            onPressed: onOpenPlus,
            child: Text(plusOfferLabel, style: Theme.of(context).textTheme.labelLarge),
          ),
        ],
      ],
    );
  }
}
