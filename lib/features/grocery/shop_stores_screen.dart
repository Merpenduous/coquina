// Todd's change (1.0.13): "Shop the list goes away. Keep button but show store list view." This replaces the one item
// at a time Shop the list screen (shop_mode_screen.dart, removed). The button on the List tab opens this: your stores,
// each with how many things are still to buy there, as big rows. Tapping one closes this and shows that store's list
// on the List tab, where the checkbox marks things bought (in the order you walk the store, learned from check-offs).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../shell/providers.dart';
import 'grocery_controller.dart';
import 'grocery_screen.dart' show shopTheList;

class ShopStoresScreen extends ConsumerStatefulWidget {
  const ShopStoresScreen({super.key, required this.onBack, required this.onOpen});

  final VoidCallback onBack;

  /// The store picked: its list should show.
  final ValueChanged<String> onOpen;

  @override
  ConsumerState<ShopStoresScreen> createState() => _ShopStoresScreenState();
}

class _ShopStoresScreenState extends ConsumerState<ShopStoresScreen> {
  // The same controller as the List tab, so the counts are exactly the ones on its store chips.
  late final GroceryController _vm =
      GroceryController(ref.read(cloudServicesProvider), ref.read(storeBookProvider), now: () => ref.read(clockProvider)().millisecondsSinceEpoch);

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Column(
        children: <Widget>[
          SubTopBar(title: shopTheList, onNav: widget.onBack),
          Expanded(
            child: ValueListenableBuilder<GroceryUiState>(
              valueListenable: _vm.state,
              builder: (BuildContext context, GroceryUiState state, _) => _body(context, state),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, GroceryUiState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    if (!state.loaded) return const SizedBox.expand();
    if (state.stores.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.xxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.storefront_rounded, color: scheme.primary, size: 44),
              ),
            ),
            const SizedBox(height: Spacing.md),
            Text(upper('No stores yet'), style: text.headlineSmall!.copyWith(color: scheme.onSurface), textAlign: TextAlign.center),
            const SizedBox(height: Spacing.md),
            Text(
              'On the list, check the things you want and tap Add to store.',
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Spacing.md),
            PrimaryPillButton('Back to the list', onPressed: widget.onBack),
          ],
        ),
      );
    }
    final int unpushed = state.unpushed;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
      children: <Widget>[
        Text('Pick a store to shop', style: text.labelLarge!.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: Spacing.sm),
        for (final String s in state.stores)
          _StoreRow(
            key: ValueKey<String>('shop-store-$s'),
            name: s,
            left: state.counts[s] ?? 0,
            onTap: () => widget.onOpen(s),
          ),
        if (unpushed > 0)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Text(
              '$unpushed thing${unpushed == 1 ? '' : 's'} on All ${unpushed == 1 ? 'is' : 'are'} not in a store yet.',
              style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

/// One store, big enough to hit with a thumb in the aisle (Shop the list's large targets carried over).
class _StoreRow extends StatelessWidget {
  const _StoreRow({super.key, required this.name, required this.left, required this.onTap});

  final String name;
  final int left;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Semantics(
        button: true,
        child: Material(
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                child: Row(
                  children: <Widget>[
                    Icon(left == 0 ? Icons.check_circle_rounded : Icons.storefront_rounded, color: scheme.primary),
                    const SizedBox(width: Spacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(name, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
                          Text(
                            left == 0 ? 'Nothing left to buy' : '$left to buy',
                            style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
