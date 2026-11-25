// Port of ui/grocery/ShopModeScreen.kt: Shop the list, one unchecked item at a time, big. "Open in Kroger" / "Open in
// Meijer" (the store picked on the list) searches for it (Meijer app if installed, else the browser), "Got it" checks
// it off and moves on, "Skip" passes it for now. Reached from the List tab.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../common/messages.dart';
import '../common/platform_actions.dart';
import '../shell/providers.dart';
import 'grocery_screen.dart' show shopTheList;
import 'shop_mode_controller.dart';

class ShopModeScreen extends ConsumerStatefulWidget {
  const ShopModeScreen({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  ConsumerState<ShopModeScreen> createState() => _ShopModeScreenState();
}

class _ShopModeScreenState extends ConsumerState<ShopModeScreen> {
  late final ShopModeController _vm = ShopModeController(ref.read(cloudServicesProvider));
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  Future<void> _openInStore(String storeName) async {
    final String? url = _vm.currentUrl();
    if (url == null) return;
    if (!await _platform.openLink(url) && mounted) {
      _messenger.currentState?.showSnackBar(coquinaSnackBar(context, 'No app on this phone can open $storeName.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Column(
          children: <Widget>[
            SubTopBar(title: shopTheList, onNav: widget.onBack),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                child: ValueListenableBuilder<GroceryStorePreference>(
                  valueListenable: _vm.store,
                  builder: (BuildContext context, GroceryStorePreference store, _) =>
                      ValueListenableBuilder<ShopModeUiState>(
                    valueListenable: _vm.state,
                    builder: (BuildContext context, ShopModeUiState state, _) => _body(context, state, store),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ShopModeUiState state, GroceryStorePreference store) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    if (!state.loaded) return const SizedBox.expand();
    if (state.current != null) {
      final String storeName = store == GroceryStorePreference.kroger ? 'Kroger' : 'Meijer';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('${state.remaining} left to find', style: text.labelLarge!.copyWith(color: scheme.onSurfaceVariant)),
          const Spacer(),
          Semantics(
            liveRegion: true,
            child: Text(
              upper(state.currentName),
              style: text.displaySmall!.copyWith(color: scheme.onSurface),
              textAlign: TextAlign.center,
            ),
          ),
          if (state.currentAmount != null)
            Text(
              state.currentAmount!,
              style: text.headlineMedium!.copyWith(color: scheme.primary),
              textAlign: TextAlign.center,
            ),
          if (state.currentFrom != null)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Text(
                'For ${state.currentFrom}',
                style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ),
          const Spacer(),
          OutlinePillButton(
            'Open in $storeName',
            onPressed: () => unawaited(_openInStore(storeName)),
            icon: Icons.open_in_new_rounded,
          ),
          const SizedBox(height: Spacing.sm),
          Row(
            children: <Widget>[
              Expanded(flex: 10, child: OutlinePillButton('Skip', onPressed: _vm.skip, icon: Icons.skip_next_rounded)),
              const SizedBox(width: Spacing.sm),
              Expanded(flex: 13, child: PrimaryPillButton('Got it', onPressed: _vm.gotIt, icon: Icons.check_rounded)),
            ],
          ),
          const SizedBox(height: Spacing.md),
        ],
      );
    }
    if (state.onlySkippedLeft) {
      return _Finished(
        title: 'Just the skipped ones left',
        text: 'You skipped ${state.skipped} item${state.skipped == 1 ? '' : 's'}. Go through them again?',
        buttons: <Widget>[
          PrimaryPillButton('Go through skipped', onPressed: _vm.startOver),
          OutlinePillButton('Back to the list', onPressed: widget.onBack),
        ],
      );
    }
    return _Finished(
      title: state.gotIt > 0 ? 'All done' : 'Nothing to shop for',
      text: state.gotIt > 0 ? 'Everything on the list is checked off.' : 'Your grocery list has nothing left to buy.',
      buttons: <Widget>[PrimaryPillButton('Back to the list', onPressed: widget.onBack)],
    );
  }
}

class _Finished extends StatelessWidget {
  const _Finished({required this.title, required this.text, required this.buttons});

  final String title;
  final String text;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme t = Theme.of(context).textTheme;
    final List<Widget> items = <Widget>[
      Center(
        child: Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
          child: Icon(Icons.check_circle_rounded, color: scheme.primary, size: 44),
        ),
      ),
      Text(upper(title), style: t.headlineSmall!.copyWith(color: scheme.onSurface), textAlign: TextAlign.center),
      Text(text, style: t.bodyMedium!.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
      ...buttons,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.xxl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < items.length; i++) ...<Widget>[if (i > 0) const SizedBox(height: Spacing.md), items[i]],
        ],
      ),
    );
  }
}
