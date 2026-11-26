// Port of ui/plus/PlusScreen.kt. Coquina Plus: what it adds, the Play price when there is one, the family note, and
// the current status (Free / Plus via family / Plus via Google Play). Reached from Settings and from the AI quota line
// at the limit.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../services/auth/firebase_auth_service.dart' show FlutterUiHost;
import '../common/messages.dart';
import '../shell/providers.dart';
import 'plus_controller.dart';

const String plusNotOnSale = "Plus isn't on sale yet";
const String plusUnreachable = "Couldn't reach Google Play";

/// "P1M" -> "a month". Anything unusual falls back to the raw ISO period.
String periodText(String iso) => switch (iso.toUpperCase()) {
      'P1M' => 'a month',
      'P1Y' || 'P12M' => 'a year',
      'P1W' || 'P7D' => 'a week',
      'P3M' => 'every 3 months',
      'P6M' => 'every 6 months',
      _ => iso,
    };

class PlusScreen extends ConsumerStatefulWidget {
  const PlusScreen({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  ConsumerState<PlusScreen> createState() => _PlusScreenState();
}

class _PlusScreenState extends ConsumerState<PlusScreen> {
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  late final PlusController _vm = PlusController(ref.read(cloudServicesProvider), onMessage: _show);

  void _show(String message) {
    final ScaffoldMessengerState? m = _messenger.currentState;
    if (m == null || !mounted) return;
    // Must-do 6: Coquina's snackbar (action / close in the inverse slots).
    m.showSnackBar(coquinaSnackBar(context, message));
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Column(
          children: <Widget>[
            SubTopBar(title: 'Coquina Plus', onNav: widget.onBack),
            Expanded(
              child: ValueListenableBuilder<PlusUiState>(
                valueListenable: _vm.state,
                builder: (BuildContext context, PlusUiState s, _) => SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                      Spacing.lg, Spacing.md, Spacing.lg, Spacing.md + MediaQuery.paddingOf(context).bottom),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _gap(<Widget>[
                      Semantics(
                        header: true,
                        child: Text(upper('Coquina Plus'), style: text.displaySmall!.copyWith(color: scheme.primary)),
                      ),
                      _StatusCard(s.status),
                      Semantics(
                        header: true,
                        child: Text(upper('What Plus adds'), style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                      ),
                      const _Benefit(
                        icon: Icons.auto_awesome_rounded,
                        title: '$plusAiHelps advanced feature uses a month',
                        text: 'Free gets $freeAiHelps. Clean up imports, simplify steps and swap ingredients.',
                      ),
                      const _Benefit(
                        icon: Icons.star_rounded,
                        title: 'Everything else stays free',
                        text: 'Your recipes, plan, pantry and grocery list work the same on either plan, signed in or not.',
                      ),
                      const NoteCard(
                        icon: Icons.favorite_rounded,
                        bold: 'Family members get Plus free.',
                        text: 'Sign in with the Google account the family uses and Plus turns on by itself.',
                      ),
                      if (s.alsoPayingOnPlay)
                        const NoteCard(
                          icon: Icons.info_rounded,
                          bold: "You don't need to pay.",
                          text: 'Your family Plus is free. You can cancel the Google Play subscription in the Play Store.',
                          tone: NoteTone.warn,
                        ),
                      const SizedBox(height: Spacing.xs),
                      ..._offer(context, s),
                      OutlinePillButton(
                        s.checking ? 'Checking…' : 'Check again',
                        onPressed: _vm.refresh,
                        enabled: !s.checking,
                        icon: Icons.refresh_rounded,
                      ),
                      const SizedBox(height: Spacing.xl),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _offer(BuildContext context, PlusUiState s) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final PlusOffer? offer = s.offer;
    final String? unreachable = s.unreachable;
    if (s.status != PlusStatus.free) return const <Widget>[];
    if (offer != null) {
      return <Widget>[
        Text('${offer.priceText} ${periodText(offer.billingPeriod)}',
            style: text.headlineSmall!.copyWith(color: scheme.onSurface)),
        PrimaryPillButton('Get Plus', onPressed: () => _vm.buy(FlutterUiHost.instance), enabled: !s.busy),
      ];
    }
    if (unreachable != null) {
      return <Widget>[
        NoteCard(
          icon: Icons.cloud_off_rounded,
          bold: '$plusUnreachable.',
          text: unreachable.startsWith('$plusUnreachable. ')
              ? unreachable.substring('$plusUnreachable. '.length)
              : unreachable,
          tone: NoteTone.warn,
          trailing: TextButton(
            onPressed: s.checking ? null : _vm.refresh,
            child: Text(s.checking ? 'Trying…' : 'Try again'),
          ),
        ),
      ];
    }
    if (s.notOnSale) {
      return const <Widget>[
        NoteCard(
          icon: Icons.info_rounded,
          bold: '$plusNotOnSale.',
          text: "It isn't in the Play Store yet. Family members already have it free.",
          tone: NoteTone.warn,
        ),
      ];
    }
    return <Widget>[
      Text('Checking Google Play…', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
    ];
  }

  /// Kotlin `verticalArrangement = Arrangement.spacedBy(Spacing.md)`.
  static List<Widget> _gap(List<Widget> children) => <Widget>[
        for (int i = 0; i < children.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: Spacing.md),
          children[i],
        ],
      ];
}

class _StatusCard extends StatelessWidget {
  const _StatusCard(this.status);

  final PlusStatus status;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool on = status != PlusStatus.free;
    return Container(
      decoration: BoxDecoration(
        color: on ? scheme.primaryContainer : scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.md),
      child: Row(
        children: <Widget>[
          Icon(on ? Icons.check_circle_rounded : Icons.info_rounded,
              color: on ? scheme.primary : scheme.onSurfaceVariant, size: 28),
          const SizedBox(width: Spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Your plan', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                Text(
                  status.label,
                  style: text.bodyLarge!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: on ? scheme.onPrimaryContainer : scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Benefit extends StatelessWidget {
  const _Benefit({required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme t = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, color: scheme.primary, size: 20)),
        const SizedBox(width: Spacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: t.bodyLarge!.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface)),
              Text(text, style: t.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }
}
