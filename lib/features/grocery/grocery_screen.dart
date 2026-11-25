// Port of ui/grocery/GroceryScreen.kt: the merged list by aisle, check-off, "Skipped N things you have at home", the
// store picker (Kroger search links, Meijer app or site, Instacart), text the list, Shop the list.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/model/models.dart';
import '../add/form_fields.dart';
import '../common/menus.dart';
import '../common/messages.dart';
import '../common/platform_actions.dart';
import '../shell/providers.dart';
import 'grocery_controller.dart';

const String instacartUrl = 'https://www.instacart.com/store/meijer/storefront';

/// Kotlin `SHOP_THE_LIST`.
const String shopTheList = 'Shop the list';

class GroceryScreen extends ConsumerStatefulWidget {
  const GroceryScreen({super.key, this.onShopMode});

  /// Opens Shop the list (one item at a time).
  final VoidCallback? onShopMode;

  @override
  ConsumerState<GroceryScreen> createState() => _GroceryScreenState();
}

class _GroceryScreenState extends ConsumerState<GroceryScreen> {
  late final GroceryController _vm = GroceryController(ref.read(cloudServicesProvider));
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    _messenger.currentState?.showSnackBar(coquinaSnackBar(context, text));
  }

  Future<void> _open(String url, String failure) async {
    if (!await _platform.openLink(url)) _say(failure);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: ValueListenableBuilder<GroceryUiState>(
        valueListenable: _vm.state,
        builder: (BuildContext context, GroceryUiState state, _) => Scaffold(
          backgroundColor: scheme.surface,
          body: Column(
            children: <Widget>[
              BrandTopBar(
                'Grocery list',
                actions: <Widget>[
                  IconButton(
                    onPressed: () {
                      if (state.toBuy.isEmpty) {
                        _say('Nothing left to send.');
                      } else {
                        unawaited(_platform.shareText(subject: 'Grocery list', text: _vm.shareText()));
                      }
                    },
                    icon: const Icon(Icons.sms_rounded, semanticLabel: 'Text the list'),
                  ),
                ],
              ),
              Expanded(child: _list(context, state)),
              if (!state.isEmpty) _actions(state),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(BuildContext context, GroceryUiState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool kroger = state.store == GroceryStorePreference.kroger;
    final int skipped = state.skipped.length;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
      children: <Widget>[
        _StoreCard(store: state.store, onPick: _vm.setStore),
        _AddItemRow(onAdd: _vm.addManual),
        if (state.loaded && state.isEmpty) const _EmptyList(),
        if (skipped > 0)
          Semantics(
            button: true,
            onTapHint: state.showSkipped ? 'Hide' : 'Show',
            child: InkWell(
              onTap: _vm.toggleSkipped,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.home_rounded, color: scheme.onSurfaceVariant, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Skipped $skipped thing${skipped == 1 ? '' : 's'} you have at home · '
                        '${state.showSkipped ? 'Hide' : 'Show'}',
                        style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        for (final (AisleCategory aisle, List<GroceryRow> rows) in state.groups) ...<Widget>[
          Semantics(header: true, child: CategoryHeading(aisle.label)),
          for (final GroceryRow row in rows)
            _GroceryRowItem(
              key: ValueKey<String>('grocery-${row.item.id}'),
              row: row,
              muted: false,
              searchStore: kroger ? 'Kroger' : 'Meijer',
              // Kroger is a plain search link (no cart API yet); Meijer prefers its app.
              onSearch: () => unawaited(_open(
                kroger ? _vm.krogerUrl(row.item) : _vm.meijerUrl(row.item),
                'No app on this phone can open ${kroger ? 'Kroger' : 'Meijer'}.',
              )),
              onRemove: () => _vm.remove(row.item),
              onChecked: (bool c) => _vm.setChecked(row.item, c),
            ),
        ],
        if (state.checked.isNotEmpty) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Semantics(header: true, child: const CategoryHeading('Checked'))),
              TextButton(onPressed: _vm.clearChecked, child: const Text('Clear checked')),
            ],
          ),
          for (final GroceryRow row in state.checked)
            _GroceryRowItem(
              key: ValueKey<String>('grocery-${row.item.id}'),
              row: row,
              muted: true,
              onRemove: () => _vm.remove(row.item),
              onChecked: (bool c) => _vm.setChecked(row.item, c),
            ),
        ],
        if (state.showSkipped && state.skipped.isNotEmpty) ...<Widget>[
          Semantics(header: true, child: const CategoryHeading('At home')),
          for (final GroceryRow row in state.skipped)
            _SkippedRow(key: ValueKey<String>('skipped-${row.item.id}'), row: row, onAddAnyway: () => _vm.addAnyway(row.item)),
        ],
      ],
    );
  }

  Widget _actions(GroceryUiState state) {
    final VoidCallback shop = widget.onShopMode ?? () {};
    void instacart() => unawaited(_open(instacartUrl, 'No app on this phone can open that.'));
    // Compose weights 1 : 1.3 = flex 10 : 13. "Shop the list" walks the items one at a time; its open-in-store
    // button follows the store picked here.
    final List<Widget> buttons = switch (state.store) {
      // Kroger is deferred: no "Send to Kroger cart"; each item has a "Search at Kroger" link instead.
      GroceryStorePreference.kroger => <Widget>[
          Expanded(child: PrimaryPillButton(shopTheList, onPressed: shop, icon: Icons.storefront_rounded)),
        ],
      GroceryStorePreference.meijer => <Widget>[
          Expanded(flex: 10, child: OutlinePillButton('Instacart', onPressed: instacart, icon: Icons.open_in_new_rounded)),
          const SizedBox(width: Spacing.sm),
          Expanded(flex: 13, child: PrimaryPillButton(shopTheList, onPressed: shop, icon: Icons.storefront_rounded)),
        ],
      GroceryStorePreference.instacart => <Widget>[
          Expanded(flex: 10, child: OutlinePillButton(shopTheList, onPressed: shop, icon: Icons.storefront_rounded)),
          const SizedBox(width: Spacing.sm),
          Expanded(
            flex: 13,
            child: PrimaryPillButton('Open Instacart', onPressed: instacart, icon: Icons.open_in_new_rounded),
          ),
        ],
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
      child: Row(children: buttons),
    );
  }
}

class _StoreCard extends StatelessWidget {
  const _StoreCard({required this.store, required this.onPick});

  final GroceryStorePreference store;
  final ValueChanged<GroceryStorePreference> onPick;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String name = store.label;
    final String hint = switch (store) {
      GroceryStorePreference.kroger => 'Search any item at Kroger from the list',
      GroceryStorePreference.meijer => 'Search any item at Meijer, or shop the list one item at a time',
      GroceryStorePreference.instacart => 'Opens Meijer on Instacart for delivery',
    };
    const List<GroceryStorePreference> stores = GroceryStorePreference.values;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: Radii.thumb),
                child: Text(
                  name.isEmpty ? 'K' : name[0].toUpperCase(),
                  style: text.titleLarge!.copyWith(color: scheme.onPrimaryContainer),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(name, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.bold, color: scheme.onSurface)),
                    Text(hint, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
          Semantics(
            label: 'Where you shop',
            child: Segmented(
              options: <String>[for (final GroceryStorePreference s in stores) s.label],
              selected: stores.indexOf(store),
              onSelect: (int i) => onPick(stores[i]),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddItemRow extends StatefulWidget {
  const _AddItemRow({required this.onAdd});

  final ValueChanged<String> onAdd;

  @override
  State<_AddItemRow> createState() => _AddItemRowState();
}

class _AddItemRowState extends State<_AddItemRow> {
  String _text = '';

  void _submit() {
    if (_text.trim().isEmpty) return;
    widget.onAdd(_text);
    setState(() => _text = '');
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Spacing.md),
        child: SyncedTextField(
          value: _text,
          onChanged: (String t) => setState(() => _text = t),
          placeholder: 'Add an item',
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          suffixIcon: IconButton(
            onPressed: _text.trim().isEmpty ? null : _submit,
            // The field's trailing-icon colour would win over the disabled look: set it as Compose draws it.
            icon: Icon(
              Icons.add_rounded,
              semanticLabel: 'Add to the list',
              color: _text.trim().isEmpty
                  ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.38)
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
}

class _GroceryRowItem extends StatelessWidget {
  const _GroceryRowItem({
    super.key,
    required this.row,
    required this.muted,
    required this.onChecked,
    this.searchStore = 'Meijer',
    this.onSearch,
    this.onRemove,
  });

  final GroceryRow row;
  final bool muted;
  final String searchStore;
  final VoidCallback? onSearch;
  final VoidCallback? onRemove;
  final ValueChanged<bool> onChecked;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool checked = row.item.checked;
    final Color fg = muted ? scheme.onSurfaceVariant : scheme.onSurface;
    final String? detail = row.detail;
    return Builder(
      builder: (BuildContext anchor) => Semantics(
        checked: checked,
        child: InkWell(
          onTap: () => onChecked(!checked),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  CoquinaCheckbox(checked: checked),
                  const SizedBox(width: Spacing.xs + 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          row.text,
                          // Must-do 4: the strike-through takes the muted text colour.
                          style: text.bodyMedium!.copyWith(
                            color: fg,
                            decoration: muted ? TextDecoration.lineThrough : null,
                            decorationColor: fg,
                          ),
                        ),
                        if (!muted && detail != null && detail.trim().isNotEmpty)
                          Text(detail, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  if (onSearch != null) ...<Widget>[
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: onSearch,
                      icon: Icon(
                        Icons.search_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                        semanticLabel: searchStore == 'Kroger'
                            ? 'Search at Kroger for ${row.item.name}'
                            : 'Search $searchStore for ${row.item.name}',
                      ),
                    ),
                  ],
                  if (onRemove != null) ...<Widget>[
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () async {
                        final VoidCallback? chosen = await showMenuUnder<VoidCallback>(anchor, <PopupMenuEntry<VoidCallback>>[
                          menuItem<VoidCallback>(anchor, onRemove!, 'Remove from the list'),
                        ]);
                        chosen?.call();
                      },
                      icon: Icon(
                        Icons.more_vert_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                        semanticLabel: 'More for ${row.item.name}',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkippedRow extends StatelessWidget {
  const _SkippedRow({super.key, required this.row, required this.onAddAnyway});

  final GroceryRow row;
  final VoidCallback onAddAnyway;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(row.text, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  Text('You have this at home', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            TextButton(onPressed: onAddAnyway, child: const Text('Add anyway')),
          ],
        ),
      ),
    );
  }
}

class _EmptyList extends StatelessWidget {
  const _EmptyList();

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.xxl),
      child: Column(
        children: <Widget>[
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
            child: Icon(Icons.shopping_basket_rounded, color: scheme.primary, size: 44),
          ),
          const SizedBox(height: Spacing.sm),
          Text(upper('Your list is empty'), style: text.headlineSmall!.copyWith(color: scheme.onSurface), textAlign: TextAlign.center),
          const SizedBox(height: Spacing.sm),
          Text(
            'Add a recipe from its page or tap Make list on your plan.',
            style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
