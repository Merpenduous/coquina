// The tab half of ui/Nav.kt's RecipeNavHost: the five tabs, the bottom bar, Back to the recipe box, and the invite
// hand-off to Groups.
import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../design/colors.dart';
import '../../design/type.dart';
import '../account/photo_backup_section.dart';
import '../common/advanced_features.dart';
import '../cooking/rate_later_prompt.dart';
import '../importfile/import_file_screen.dart';
import '../tidy/tidy_runs.dart';
import '../tidy/tidy_up_screen.dart' show TidyTool, TidyToolWire;
import 'app_router.dart';
import 'providers.dart';
import 'routes.dart';

/// Kotlin `Tab`: label and the outlined / filled icon pair.
class _Tab {
  const _Tab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const List<_Tab> _tabs = <_Tab>[
  _Tab('Recipes', Icons.menu_book_outlined, Icons.menu_book_rounded),
  _Tab('Plan', Icons.calendar_month_outlined, Icons.calendar_month_rounded),
  _Tab('Pantry', Icons.kitchen_outlined, Icons.kitchen_rounded),
  _Tab('List', Icons.shopping_basket_outlined, Icons.shopping_basket_rounded),
  _Tab('Groups', Icons.group_outlined, Icons.group_rounded),
];

/// Branch index of the Groups tab.
const int groupsTab = 4;

class TabScaffold extends ConsumerStatefulWidget {
  const TabScaffold({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  ConsumerState<TabScaffold> createState() => _TabScaffoldState();
}

class _TabScaffoldState extends ConsumerState<TabScaffold> {
  StreamSubscription<String?>? _joins;
  String? _pendingJoin;
  String? _handledJoin;

  @override
  void initState() {
    super.initState();
    // M2-groups: an invite link opened the app -> go to Groups (which offers the join) once past first run. Once per
    // code: a signed-out user must still be able to leave Groups (it shows "Sign in to join" + Dismiss).
    _joins = ref.read(cloudServicesProvider).groups.pendingJoinCode.stream.listen((String? code) {
      _pendingJoin = code;
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleJoin());
    });
  }

  void _handleJoin() {
    if (!mounted) return;
    final String? code = _pendingJoin;
    // Kotlin waits for a tab to be the current destination (currentTab != null).
    if (code == null || code == _handledJoin || ModalRoute.of(context)?.isCurrent == false) return;
    _handledJoin = code;
    if (widget.shell.currentIndex != groupsTab) widget.shell.goBranch(groupsTab);
  }

  @override
  void dispose() {
    _joins?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final int index = widget.shell.currentIndex;
    // Becoming the top screen again re-checks an invite that arrived while a sub-screen was open.
    if (ModalRoute.of(context)?.isCurrent ?? true) WidgetsBinding.instance.addPostFrameCallback((_) => _handleJoin());
    return PopScope<Object?>(
      // Back on another tab returns to the recipe box (Kotlin: every tab sits on Library in the back stack).
      canPop: index == 0,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) widget.shell.goBranch(0);
      },
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Column(
          children: <Widget>[
            Expanded(child: widget.shell),
            // Todd's change (1.0.5): "How was it?" half an hour after a cook (draws nothing itself).
            const RateLaterPrompt(),
            // Phase 5e: on the Recipes tab, the once-per-phone photo backup notice (a dialog; draws nothing itself).
            if (index == 0) const PhotoBackupNotice(),
            if (index == 0) ImportRunStrip(onOpen: () => pushSingleTop(context, Routes.importFile())),
            // 1.0.12: Clean up / Organize going on (or waiting for review) after their screen was left.
            // Todd's change (1.0.15): not shown while Advanced features are off.
            AdvancedOnly(child: TidyRunStrip(onOpen: (TidyTool t) => context.push(Routes.tidyUpTool(t.wire)))),
            RecipeBottomBar(current: index, onSelect: (int i) => widget.shell.goBranch(i)),
          ],
        ),
      ),
    );
  }
}

/// Five tabs; the selected pill is tomato red with a white icon (mockup `.nav .on i`). Drawn by hand to Compose's
/// NavigationBar measures (80 high, items 8 apart, a 56 x 32 indicator 12 from the top, the label 4 under it):
/// Flutter's NavigationBar fixes its indicator at 64 wide and spreads the items edge to edge.
class RecipeBottomBar extends StatelessWidget {
  const RecipeBottomBar({super.key, required this.current, required this.onSelect});

  final int current;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final CoquinaColors colors = CoquinaColors.of(context);
    final TextStyle label = sized(Theme.of(context).textTheme.labelMedium!, scaledSize(11));
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 80,
          child: Row(
            children: <Widget>[
              for (int i = 0; i < _tabs.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _TabItem(
                    tab: _tabs[i],
                    selected: i == current,
                    onTap: () => onSelect(i),
                    indicator: colors.brand,
                    selectedIcon: colors.onBrand,
                    icon: scheme.onSurfaceVariant,
                    label: i == current
                        ? label.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface)
                        : label.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.tab,
    required this.selected,
    required this.onTap,
    required this.indicator,
    required this.selectedIcon,
    required this.icon,
    required this.label,
  });

  final _Tab tab;
  final bool selected;
  final VoidCallback onTap;
  final Color indicator;
  final Color selectedIcon;
  final Color icon;
  final TextStyle label;

  @override
  Widget build(BuildContext context) => Semantics(
    role: SemanticsRole.tab,
    selected: selected,
    button: true,
    child: InkResponse(
      onTap: onTap,
      highlightShape: BoxShape.rectangle,
      containedInkWell: true,
      // Compose keeps the bar 80 high at any text size and lets a huge label run off the bottom.
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          maxHeight: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(height: 12),
              Container(
                width: 56,
                height: 32,
                decoration: BoxDecoration(
                  color: selected ? indicator : Colors.transparent,
                  borderRadius: const BorderRadius.all(Radius.circular(16)),
                ),
                child: Icon(selected ? tab.selectedIcon : tab.icon, color: selected ? selectedIcon : icon, size: 24),
              ),
              const SizedBox(height: 4),
              Text(tab.label, style: label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    ),
  );
}
