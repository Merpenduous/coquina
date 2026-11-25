// Port of ui/cooktogether/CookTogetherHostScreen.kt: the host's view of a session: one row per cook (name, "Step X of
// N" bar, a stuck highlight after 5 quiet minutes, a check when done), "Cook along" and "End session". Live listeners
// only.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cooktogether/cook_together.dart';
import '../../services/cloud_services.dart';
import '../../services/cooktogether/cook_together_repository.dart';
import '../shell/providers.dart';
import 'cook_together_parts.dart';

class CookTogetherHostScreen extends ConsumerStatefulWidget {
  const CookTogetherHostScreen({
    super.key,
    required this.groupId,
    required this.sessionId,
    required this.onBack,
    required this.onCookAlong,
  });

  final String groupId;
  final String sessionId;
  final VoidCallback onBack;
  final void Function(String groupId, String sessionId) onCookAlong;

  @override
  ConsumerState<CookTogetherHostScreen> createState() => _CookTogetherHostScreenState();
}

class _CookTogetherHostScreenState extends ConsumerState<CookTogetherHostScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  StreamSubscription<CookSession?>? _sessionSub;
  StreamSubscription<List<CookProgress>>? _progressSub;

  /// Loading vs. loaded-but-gone, for the session listener.
  bool _loaded = false;
  CookSession? _session;
  List<CookProgress> _progress = const <CookProgress>[];
  String? _message;

  @override
  void initState() {
    super.initState();
    _sessionSub = _cloud.cookTogether.session(widget.groupId, widget.sessionId).listen((CookSession? s) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _session = s;
        });
      }
    });
    _progressSub = _cloud.cookTogether.progress(widget.groupId, widget.sessionId).listen((List<CookProgress> p) {
      if (mounted) setState(() => _progress = p);
    });
  }

  @override
  void dispose() {
    _sessionSub?.cancel();
    _progressSub?.cancel();
    super.dispose();
  }

  Future<void> _confirmEnd() async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? end = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(CookTogetherText.endConfirm, style: t.headlineSmall),
        content: Text(CookTogetherText.endHelp, style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text(CookTogetherText.endForEveryone)),
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep cooking')),
        ],
      ),
    );
    if (!(end ?? false) || !mounted) return;
    final CookTogetherResult r = await _cloud.cookTogether.end(widget.groupId, widget.sessionId);
    if (!mounted) return;
    setState(() => _message = r is CookTogetherResultFailed ? r.message : null);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: Column(
        children: <Widget>[
          SubTopBar(title: CookTogetherText.start, onNav: widget.onBack),
          Expanded(
            child: NowTicker(
              clock: _cloud.data.clock,
              builder: (BuildContext context, int now) => ListView(
                padding: const EdgeInsets.all(Spacing.lg),
                children: _rows(context, now),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _rows(BuildContext context, int now) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final TextStyle body = text.bodyLarge!.copyWith(color: scheme.onSurface);
    final CookSession? session = _session;
    final String? myUid = _cloud.cookTogether.uid;
    if (!_loaded) return <Widget>[Text('Loading…', style: body)];
    if (session == null) return <Widget>[Text(CookTogetherText.ended, style: body)];
    if (!session.isHost(myUid)) return <Widget>[Text(CookTogetherText.hostOnlyView, style: body)];
    final bool open = session.isOpen(now);
    final List<Widget> out = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(session.recipe.title, style: text.headlineSmall!.copyWith(color: scheme.onSurface)),
          ),
          const SizedBox(height: Spacing.xs),
          Text(
            open ? 'Open until ${shortTime(session.closesAt)} · ${session.totalSteps} steps' : CookTogetherText.ended,
            style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (_message != null) ...<Widget>[
            const SizedBox(height: Spacing.xs),
            Text(_message!, style: text.bodySmall!.copyWith(color: scheme.error)),
          ],
          const SizedBox(height: Spacing.xs * 2),
          Row(
            children: <Widget>[
              Expanded(
                child: PrimaryPillButton(
                  CookTogetherText.cookAlong,
                  onPressed: () => widget.onCookAlong(widget.groupId, widget.sessionId),
                  icon: Icons.restaurant_rounded,
                ),
              ),
              if (open) ...<Widget>[
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: OutlinePillButton(
                    CookTogetherText.end,
                    onPressed: () => unawaited(_confirmEnd()),
                    icon: Icons.stop_rounded,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
      Semantics(header: true, child: CategoryHeading('Cooks (${_progress.length})')),
      if (_progress.isEmpty) Text(CookTogetherText.nobodyYet, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
      for (final CookProgress p in _progress)
        CookProgressRow(
          key: ValueKey<String>('cook-${p.uid}'),
          progress: p,
          stuck: open && Stuck.isStuck(p, now),
          isMe: p.uid == myUid,
        ),
    ];
    return <Widget>[
      for (int i = 0; i < out.length; i++) ...<Widget>[if (i > 0) const SizedBox(height: Spacing.sm), out[i]],
    ];
  }
}

/// Kotlin `DateFormat.getTimeInstance(SHORT)` in English: "3:45 PM".
String shortTime(int millis) {
  final DateTime t = DateTime.fromMillisecondsSinceEpoch(millis);
  final int h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// One cook: name, a "Step X of N" bar, amber when stuck, a check when done.
class CookProgressRow extends StatelessWidget {
  const CookProgressRow({super.key, required this.progress, required this.stuck, required this.isMe});

  final CookProgress progress;
  final bool stuck;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final CoquinaColors extra = CoquinaColors.of(context);
    final TextTheme text = Theme.of(context).textTheme;
    final String description = <String>[
      '${progress.name}${isMe ? ' (you)' : ''}',
      progress.label,
      if (stuck) CookTogetherText.stuck,
    ].join(', ');
    return Semantics(
      container: true,
      label: description,
      explicitChildNodes: true,
      child: Container(
        decoration: BoxDecoration(
          color: stuck ? extra.amberContainer : scheme.surfaceContainerLowest,
          borderRadius: Radii.card,
          border: Border.all(color: scheme.outlineVariant),
        ),
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    progress.name + (isMe ? ' (you)' : ''),
                    style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: progress.fraction),
                  const SizedBox(height: 4),
                  Text(progress.label, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  if (stuck) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(CookTogetherText.stuck, style: text.labelMedium!.copyWith(color: extra.amber)),
                  ],
                ],
              ),
            ),
            if (progress.done) ...<Widget>[
              const SizedBox(width: Spacing.md),
              Icon(Icons.check_circle_rounded, semanticLabel: 'Done', color: scheme.primary, size: 28),
            ],
          ],
        ),
      ),
    );
  }
}
