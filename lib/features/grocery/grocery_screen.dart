// Port of ui/grocery/GroceryScreen.kt, reworked by Todd's changes (1.0.8): "let people add stores and put items in those
// carts... Everything goes to a master list and then you push to a store", "Make grocery list more intuitive", and
// aisle learning per store.
//
// One screen, two views. "All" is the master list: one add box at the top (amounts read: "2 lb chicken"; earlier items
// offered as you type), items by aisle under collapsible headings, each with a store chip; tap = check off, swipe right =
// check off, swipe left = push to a store (its usual one first), hold = more, with Undo for each. A store chip in the
// row of stores shows that store's checklist, in the order you usually walk it (learned from what you check off there;
// drag to correct it). Checked items sit at the bottom, collapsible, with "Clear checked".
//
// Todd's change (1.0.13): "Checkbox to multi select and add to store. Checkbox in store to mark bought. Shop the list
// goes away. Keep button but show store list view." On All the checkbox selects (never buys): pick several, then
// "Add N to store". In a store's list the checkbox marks the item bought, which also takes it off All and teaches that
// store's path. Swipe on All: right removes, left puts in a store; in a store: right marks bought, left moves it.
// The Shop the list button opens the list of stores (shop_stores_screen.dart); picking one shows its list here.
import 'scan_fab.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/family/family_service.dart';
import '../family/family_screen.dart' show FamilySwitcher;
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/grocery/store_book.dart';
import '../../domain/model/models.dart';
import '../add/form_fields.dart';
import '../common/feature_flags.dart';
import '../common/messages.dart';
import '../common/platform_actions.dart';
import '../shell/providers.dart';
import '../../services/kroger/kroger_api.dart';
import 'grocery_controller.dart';
import 'kroger_cart_screen.dart';

const String instacartUrl = 'https://www.instacart.com/store/meijer/storefront';

/// Kotlin `SHOP_THE_LIST`.
const String shopTheList = 'Shop the list';

/// The master list's name in the row of stores.
const String allStores = 'All';

class GroceryScreen extends ConsumerStatefulWidget {
  const GroceryScreen({super.key, this.onShopMode, this.krogerEnabled = kKrogerEnabled, this.onScan});

  /// 1.0.35: scan a package's barcode to add it (null hides the button).
  final VoidCallback? onScan;

  /// Todd's change (1.0.13): opens the list of stores; completes with the store picked there (null = none).
  final Future<String?> Function()? onShopMode;

  /// Todd's feedback (1.0.9): a Kroger store's list offers "Send to Kroger cart" (tests turn it on; see the flag).
  final bool krogerEnabled;

  @override
  ConsumerState<GroceryScreen> createState() => _GroceryScreenState();
}

class _GroceryScreenState extends ConsumerState<GroceryScreen> {
  late final GroceryController _vm =
      GroceryController(ref.read(cloudServicesProvider), ref.read(storeBookProvider), now: () => ref.read(clockProvider)().millisecondsSinceEpoch);
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();

  /// App 1.0.45: whether this account sees Kroger is the server's call; ask again whenever the list opens.
  late final KrogerApi? _kroger = ref.read(krogerApiProvider);

  @override
  void initState() {
    super.initState();
    if (widget.krogerEnabled) unawaited(_kroger?.refresh());
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  void _say(String text, {List<GroceryItem>? undo}) {
    if (!mounted) return;
    final ScaffoldMessengerState? m = _messenger.currentState;
    if (m == null) return;
    m.hideCurrentSnackBar();
    m.showSnackBar(coquinaSnackBar(
      context,
      text,
      actionLabel: undo == null ? null : 'Undo',
      onAction: undo == null ? null : () => unawaited(_vm.restore(undo)),
      showClose: undo != null,
    ));
  }

  Future<void> _open(String url, String failure) async {
    if (!await _platform.openLink(url)) _say(failure);
  }

  // ---- stores ------------------------------------------------------------------------------------------------------

  Future<String?> _askName({String title = 'New store', String initial = '', String confirm = 'Add'}) =>
      showDialog<String>(context: context, builder: (BuildContext ctx) => _NameDialog(title: title, initial: initial, confirm: confirm));

  Future<void> _newStore({List<GroceryItem>? thenPush}) async {
    final String? name = await _askName();
    if (name == null) return;
    if (!await _vm.addStore(name)) {
      _say(StoreBook.clean(name) == null ? 'Give the store a short name.' : 'You already have ${name.trim()}.');
      return;
    }
    if (thenPush != null && thenPush.isNotEmpty) await _pushTo(thenPush, StoreBook.clean(name));
  }

  Future<void> _storeMenu(String store) async {
    final String? pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(title: Text(store, style: Theme.of(ctx).textTheme.titleMedium)),
            ListTile(leading: const Icon(Icons.edit_rounded), title: const Text('Rename'), onTap: () => Navigator.of(ctx).pop('rename')),
            ListTile(leading: const Icon(Icons.arrow_back_rounded), title: const Text('Move left'), onTap: () => Navigator.of(ctx).pop('left')),
            ListTile(leading: const Icon(Icons.arrow_forward_rounded), title: const Text('Move right'), onTap: () => Navigator.of(ctx).pop('right')),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Delete store'),
              subtitle: const Text('Its items go back to All.'),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    switch (pick) {
      case 'rename':
        final String? to = await _askName(title: 'Rename $store', initial: store, confirm: 'Rename');
        if (to != null && !await _vm.renameStore(store, to)) _say("Couldn't rename it: pick another name.");
      case 'left':
        _vm.moveStore(store, -1);
      case 'right':
        _vm.moveStore(store, 1);
      case 'delete':
        await _vm.deleteStore(store);
        _say('Deleted $store. Its items are back on All.');
    }
  }

  /// Which store? Suggested one first, then every store, a new one, and (for items in a store) back to All.
  Future<void> _pickStore(List<GroceryItem> items) async {
    if (items.isEmpty) return;
    final StoreBook b = _vm.book;
    final String? suggested = items.length == 1 ? b.suggest(items.single) : null;
    final bool anyInStore = items.any((GroceryItem it) => it.store != null);
    final String? pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.sm),
                child: Text(
                  items.length == 1 ? 'Put ${items.single.name} in…' : 'Put ${items.length} items in…',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              if (suggested != null)
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: Text(suggested),
                  subtitle: const Text('Where it went last time'),
                  onTap: () => Navigator.of(ctx).pop('store:$suggested'),
                ),
              for (final String s in b.stores)
                if (s != suggested)
                  ListTile(leading: const Icon(Icons.storefront_rounded), title: Text(s), onTap: () => Navigator.of(ctx).pop('store:$s')),
              ListTile(leading: const Icon(Icons.add_rounded), title: const Text('New store…'), onTap: () => Navigator.of(ctx).pop('new')),
              if (anyInStore)
                ListTile(
                  leading: const Icon(Icons.undo_rounded),
                  title: const Text('Back to All'),
                  onTap: () => Navigator.of(ctx).pop('all'),
                ),
            ],
          ),
        ),
      ),
    );
    if (pick == null) return;
    if (pick == 'new') return _newStore(thenPush: items);
    await _pushTo(items, pick == 'all' ? null : pick.substring('store:'.length));
  }

  Future<void> _pushTo(List<GroceryItem> items, String? store) async {
    final List<GroceryItem> before = await _vm.snapshot();
    await _vm.push(items, store);
    final String what = items.length == 1 ? items.single.name : '${items.length} items';
    _say(store == null ? '$what back on All' : 'Put $what in $store', undo: before);
  }

  Future<void> _check(GroceryItem item, bool checked) async {
    final List<GroceryItem> before = await _vm.snapshot();
    _vm.setChecked(item, checked);
    if (checked) _say('Bought ${item.name}', undo: before);
  }

  /// Todd's change (1.0.14): "Remove N" in the select bar; Undo puts them all back.
  Future<void> _removeAll(List<GroceryItem> items) async {
    if (items.isEmpty) return;
    final List<GroceryItem> before = await _vm.snapshot();
    await _vm.removeAll(items);
    _say(items.length == 1 ? 'Removed ${items.single.name}' : 'Removed ${items.length} items', undo: before);
  }

  /// Todd's change (1.0.25): Clear all, after a confirmation with the count; the same remove path as Remove (so the
  /// removals sync), and Undo puts the list back exactly as it was.
  Future<void> _clearAll(String? view) async {
    final List<GroceryItem> items = _vm.clearAllTargets();
    if (items.isEmpty) {
      _say(view == null ? 'All is already empty.' : '$view is already empty.');
      return;
    }
    final String count = items.length == 1 ? '1 item' : '${items.length} items';
    final TextTheme t = Theme.of(context).textTheme;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(view == null ? 'Clear All?' : 'Clear $view?', style: t.headlineSmall),
        content: Text(
          view == null
              ? 'Takes $count off the list. Items in your stores stay.'
              : 'Takes $count off the $view list.',
          style: t.bodyMedium,
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(
            key: const ValueKey<String>('grocery-clear-all-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Clear $count'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final List<GroceryItem> before = await _vm.snapshot();
    await _vm.removeAll(items);
    _say('Cleared $count', undo: before);
  }

  Future<void> _remove(GroceryItem item) async {
    final List<GroceryItem> before = await _vm.snapshot();
    _vm.remove(item);
    _say('Removed ${item.name}', undo: before);
  }

  Future<void> _rowMenu(GroceryItem item) async {
    final String? store = _vm.book.find(item.store);
    final StoreChain chain = store == null ? StoreChain.other : StoreChain.of(store);
    final GroceryStorePreference pref = _vm.state.value.store;
    final bool kroger = chain == StoreChain.kroger || (chain == StoreChain.other && pref == GroceryStorePreference.kroger);
    final String searchName = kroger ? 'Kroger' : 'Meijer';
    final String? pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(title: Text(item.name, style: Theme.of(ctx).textTheme.titleMedium)),
            ListTile(leading: const Icon(Icons.storefront_rounded), title: const Text('Put in a store…'), onTap: () => Navigator.of(ctx).pop('push')),
            // Todd's change (1.0.13): on All a tap already selects; Select stays for moving several out of a store.
            if (_vm.state.value.view != null)
              ListTile(leading: const Icon(Icons.checklist_rounded), title: const Text('Select'), onTap: () => Navigator.of(ctx).pop('select')),
            ListTile(
              leading: const Icon(Icons.search_rounded),
              title: Text('Search at $searchName'),
              onTap: () => Navigator.of(ctx).pop('search'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Remove from the list'),
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
          ],
        ),
      ),
    );
    switch (pick) {
      case 'push':
        await _pickStore(<GroceryItem>[item]);
      case 'select':
        _vm.select(item);
      case 'search':
        await _open(kroger ? _vm.krogerUrl(item) : _vm.meijerUrl(item), 'No app on this phone can open $searchName.');
      case 'remove':
        await _remove(item);
    }
  }

  /// Todd's change (1.0.13): Shop the list opens the list of stores; the one picked there shows its list here.
  Future<void> _shop() async {
    final Future<String?> Function()? open = widget.onShopMode;
    if (open == null) return;
    final String? picked = await open();
    if (!mounted || picked == null) return;
    _vm.show(picked);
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
          // The buttons sit in the bottom bar so Undo snackbars float above them instead of covering them.
          bottomNavigationBar: state.loaded
              ? SafeArea(
                  top: false,
                  child: _kroger == null
                      ? _actions(state)
                      : ValueListenableBuilder<KrogerStatus>(
                          valueListenable: _kroger.state, builder: (BuildContext _, KrogerStatus _, Widget? _) => _actions(state)),
                )
              : null,
          // Todd's change (1.0.40): the barcode scanner, bottom right (it was a small icon in the top bar).
          floatingActionButton: widget.onScan == null ? null : ScanFab(key: const ValueKey<String>('grocery-scan'), onPressed: widget.onScan!),
          body: Column(
            children: <Widget>[
              BrandTopBar(
                'Grocery list',
                actions: <Widget>[
                  if (state.loaded && !state.isEmpty)
                    IconButton(
                      key: const ValueKey<String>('grocery-clear-all'),
                      onPressed: () => unawaited(_clearAll(state.view)),
                      icon: const Icon(Icons.delete_sweep_rounded, semanticLabel: 'Clear all'),
                    ),
                  IconButton(
                    onPressed: () {
                      if (state.toBuy.isEmpty) {
                        _say('Nothing left to send.');
                      } else {
                        unawaited(_platform.shareText(subject: 'Grocery list', text: _vm.shareText()));
                      }
                    },
                    icon: const Icon(Icons.ios_share_rounded, semanticLabel: 'Text the list'),
                  ),
                ],
              ),
              _StoreTabs(
                state: state,
                onShow: _vm.show,
                onAdd: () => unawaited(_newStore()),
                onHold: (String s) => unawaited(_storeMenu(s)),
              ),
              Expanded(child: state.view == null ? _master(context, state) : _store(context, state)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(GroceryRow row, GroceryUiState state, {bool muted = false, Widget? handle}) {
    // Todd's change (1.0.13): on All the checkbox picks the item for "Add N to store"; it never marks it bought.
    final bool onAll = state.view == null;
    return _GroceryRowItem(
      key: ValueKey<String>('grocery-${row.item.id}'),
      row: row,
      muted: muted,
      picking: onAll,
      selecting: state.selecting,
      selected: state.selected.contains(row.item.id),
      showChip: onAll,
      handle: handle,
      onChecked: (bool c) => onAll || state.selecting ? _vm.select(row.item) : unawaited(_check(row.item, c)),
      onChip: () => unawaited(_pickStore(<GroceryItem>[row.item])),
      onSwipeRight: () => unawaited(onAll ? _remove(row.item) : _check(row.item, true)),
      onSwipePush: () {
        final String? s = row.suggested;
        // Swipe left: straight to its usual store, else ask.
        unawaited(s != null && row.item.store == null ? _pushTo(<GroceryItem>[row.item], s) : _pickStore(<GroceryItem>[row.item]));
      },
      onHold: () => state.selecting && !onAll ? _vm.select(row.item) : unawaited(_rowMenu(row.item)),
    );
  }

  List<Widget> _checkedSection(GroceryUiState state) => <Widget>[
        if (state.checked.isNotEmpty) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  onTap: _vm.toggleChecked,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: <Widget>[
                        Flexible(child: Semantics(header: true, child: CategoryHeading('Checked · ${state.checked.length}'))),
                        Icon(state.showChecked ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
              TextButton(onPressed: _vm.clearChecked, child: const Text('Clear checked')),
            ],
          ),
          if (state.showChecked)
            for (final GroceryRow row in state.checked) _row(row, state, muted: true),
        ],
      ];

  Widget _master(BuildContext context, GroceryUiState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int skipped = state.skipped.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.fabClearance), // 1.0.40: room for Scan
      children: <Widget>[
        // Todd's change (1.0.41): whose list this is (each family, or Just me).
        if (ref.read(cloudServicesProvider).family case final FamilyService family) FamilySwitcher(family: family),
        _AddItemRow(onAdd: _vm.addManual, suggest: _vm.stores.suggestions),
        if (state.loaded && state.isEmpty) const _EmptyList(),
        // Todd's change (1.0.14): items added to a store leave All; say where they went.
        if (state.loaded && !state.isEmpty && state.groups.isEmpty)
          Padding(
            key: const ValueKey<String>('all-in-stores'),
            padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
            child: Text(
              'Everything is in a store. Tap a store above to see its list.',
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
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
        if (state.groups.isNotEmpty && state.stores.isEmpty && !state.selecting)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Text(
              'Tip: check items, then Add to store. Swipe left to put one in a store, right to remove it.',
              style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final (AisleCategory aisle, List<GroceryRow> rows) in state.groups) ...<Widget>[
          InkWell(
            key: ValueKey<String>('aisle-${aisle.wire}'),
            onTap: () => _vm.toggleAisle(aisle),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: <Widget>[
                  Expanded(child: Semantics(header: true, child: CategoryHeading('${aisle.label} · ${rows.length}'))),
                  Icon(
                    state.collapsed.contains(aisle) ? Icons.expand_more_rounded : Icons.expand_less_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                    semanticLabel: state.collapsed.contains(aisle) ? 'Show ${aisle.label}' : 'Hide ${aisle.label}',
                  ),
                ],
              ),
            ),
          ),
          if (!state.collapsed.contains(aisle))
            for (final GroceryRow row in rows) _row(row, state),
        ],
        ..._checkedSection(state),
        if (state.showSkipped && state.skipped.isNotEmpty) ...<Widget>[
          Semantics(header: true, child: const CategoryHeading('At home')),
          for (final GroceryRow row in state.skipped)
            _SkippedRow(key: ValueKey<String>('skipped-${row.item.id}'), row: row, onAddAnyway: () => _vm.addAnyway(row.item)),
        ],
      ],
    );
  }

  Widget _store(BuildContext context, GroceryUiState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String store = state.view!;
    final Widget header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _AddItemRow(onAdd: _vm.addManual, suggest: _vm.stores.suggestions, hint: 'Add to $store'),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                state.sort == StoreSort.path
                    ? (state.learned ? 'Sorted by your usual path · drag to fix' : 'Sorted by aisle until it learns your path')
                    : 'Sorted ${state.sort.label}',
                style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            PopupMenuButton<StoreSort>(
              tooltip: 'Sort',
              initialValue: state.sort,
              onSelected: _vm.sortBy,
              itemBuilder: (BuildContext ctx) => <PopupMenuEntry<StoreSort>>[
                for (final StoreSort s in StoreSort.values) PopupMenuItem<StoreSort>(value: s, child: Text(s.label)),
              ],
              child: Padding(
                padding: const EdgeInsets.all(Spacing.sm),
                child: Icon(Icons.sort_rounded, semanticLabel: 'Sort $store', color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        // Todd's change (1.0.13), from Shop the list: how many are left, and a plain "All done" once they are bought.
        if (state.storeRows.isNotEmpty)
          Text('${state.storeRows.length} left to buy', style: text.labelLarge!.copyWith(color: scheme.onSurfaceVariant)),
        if (state.storeRows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
            child: Text(
              state.checked.isNotEmpty
                  ? 'All done at $store. Everything here is bought.'
                  : 'Nothing in $store yet. On All, check items and tap Add to store.',
              textAlign: TextAlign.center,
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
    return ReorderableListView.builder(
      key: ValueKey<String>('store-list-$store'),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
      buildDefaultDragHandles: false,
      header: header,
      footer: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _checkedSection(state)),
      itemCount: state.storeRows.length,
      onReorderItem: _vm.reorder,
      itemBuilder: (BuildContext context, int i) {
        final GroceryRow row = state.storeRows[i];
        return KeyedSubtree(
          key: ValueKey<String>('store-row-${row.item.id}'),
          child: _row(
            row,
            state,
            handle: ReorderableDragStartListener(
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.all(Spacing.sm),
                      child: Icon(Icons.drag_handle_rounded,
                          color: scheme.onSurfaceVariant, semanticLabel: 'Move ${row.item.name}'),
                    ),
                  ),
          ),
        );
      },
    );
  }

  /// The Kroger API when the store shown is a Kroger and Kroger is switched on, else null.
  KrogerApi? _krogerCart(GroceryUiState state) {
    final String? view = state.view;
    if (!widget.krogerEnabled || view == null || StoreChain.of(view) != StoreChain.kroger) return null;
    final KrogerApi? api = _kroger;
    return api != null && api.state.value.enabled ? api : null;
  }

  Widget _actions(GroceryUiState state) {
    final List<Widget> buttons;
    if (state.selecting) {
      final List<GroceryItem> picked = <GroceryItem>[
        for (final GroceryItem it in state.toBuy)
          if (state.selected.contains(it.id)) it,
      ];
      // Todd's change (1.0.14): a Remove (trash) button beside Add / Put; Cancel became the close button to make room.
      buttons = <Widget>[
        IconButton(
          key: const ValueKey<String>('grocery-select-cancel'),
          onPressed: _vm.clearSelection,
          icon: const Icon(Icons.close_rounded, semanticLabel: 'Cancel'),
        ),
        // A trash can, not words: three labelled pills do not fit a 360dp phone. Tooltip + screen reader say Remove N.
        IconButton(
          key: const ValueKey<String>('grocery-select-remove'),
          tooltip: 'Remove ${picked.length}',
          onPressed: () => unawaited(_removeAll(picked)),
          icon: Icon(Icons.delete_outline_rounded, semanticLabel: 'Remove ${picked.length}'),
        ),
        const SizedBox(width: Spacing.sm),
        Expanded(
          // No icon (1.0.14): the words need the room on a 360dp phone.
          // Todd's change (1.0.13): "Add N to store" on All; in a store's list it moves them ("Put N in…").
          child: PrimaryPillButton(state.view == null ? 'Add ${picked.length} to store' : 'Put ${picked.length} in…',
              onPressed: () => unawaited(_pickStore(picked))),
        ),
      ];
    } else if (state.isEmpty) {
      return const SizedBox.shrink();
    } else if (state.view == null && state.unpushed > 0) {
      final List<GroceryItem> unpushed = state.onAll;
      buttons = <Widget>[
        Expanded(
          child: OutlinePillButton(
            state.stores.isEmpty ? 'Add store' : 'Put all in…',
            onPressed: () => unawaited(state.stores.isEmpty ? _newStore(thenPush: unpushed) : _pickStore(unpushed)),
          ),
        ),
        const SizedBox(width: Spacing.sm),
        // Two buttons side by side: no icons, so both labels fit on a 360dp phone.
        Expanded(child: PrimaryPillButton(shopTheList, onPressed: () => unawaited(_shop()))),
      ];
    } else if (_krogerCart(state) case final KrogerApi api) {
      final List<GroceryItem> items = <GroceryItem>[for (final GroceryRow r in state.storeRows) r.item];
      buttons = <Widget>[
        Expanded(child: OutlinePillButton(shopTheList, onPressed: () => unawaited(_shop()))),
        const SizedBox(width: Spacing.sm),
        Expanded(
          child: PrimaryPillButton(
            'Send to Kroger cart',
            enabled: items.isNotEmpty,
            onPressed: () => unawaited(Navigator.of(context).push<void>(MaterialPageRoute<void>(
              builder: (BuildContext ctx) => KrogerCartScreen(
                api: api,
                items: items,
                onBack: () => Navigator.of(ctx).pop(),
                // In the Kroger cart now: checked off here.
                onSent: (List<GroceryItem> sent) {
                  for (final GroceryItem g in sent) {
                    _vm.setChecked(g, true);
                  }
                },
              ),
            ))),
          ),
        ),
      ];
    } else {
      buttons = <Widget>[
        Expanded(child: PrimaryPillButton(shopTheList, onPressed: () => unawaited(_shop()), icon: Icons.shopping_cart_rounded)),
      ];
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
      child: Row(children: buttons),
    );
  }
}

/// All · Meijer 3 · Costco 1 · + Store. Hold a store for Rename / Move / Delete.
class _StoreTabs extends StatelessWidget {
  const _StoreTabs({required this.state, required this.onShow, required this.onAdd, required this.onHold});

  final GroceryUiState state;
  final ValueChanged<String?> onShow;
  final VoidCallback onAdd;
  final ValueChanged<String> onHold;

  @override
  Widget build(BuildContext context) {
    final int all = state.onAll.length;
    return SizedBox(
      height: 56,
      child: ListView(
        key: const ValueKey<String>('store-tabs'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
        children: <Widget>[
          _Tab(label: all == 0 ? allStores : '$allStores · $all', selected: state.view == null, onTap: () => onShow(null)),
          for (final String s in state.stores)
            _Tab(
              key: ValueKey<String>('tab-$s'),
              label: (state.counts[s] ?? 0) == 0 ? s : '$s · ${state.counts[s]}',
              selected: state.view == s,
              onTap: () => onShow(s),
              onHold: () => onHold(s),
            ),
          _Tab(label: '+ Store', selected: false, onTap: onAdd, outlined: true),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({super.key, required this.label, required this.selected, required this.onTap, this.onHold, this.outlined = false});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(right: Spacing.xs),
      child: Semantics(
        selected: selected,
        button: true,
        onLongPressHint: onHold == null ? null : 'Rename, move or delete',
        child: Material(
          color: selected ? scheme.primary : (outlined ? Colors.transparent : scheme.surfaceContainerHigh),
          shape: StadiumBorder(side: outlined ? BorderSide(color: scheme.outline) : BorderSide.none),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onHold,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
              child: Center(
                child: Text(label, style: text.labelLarge!.copyWith(color: selected ? scheme.onPrimary : scheme.onSurface)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial, required this.confirm});

  final String title;
  final String initial;
  final String confirm;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late String _text = widget.initial;

  @override
  Widget build(BuildContext context) {
    final bool ok = StoreBook.clean(_text) != null;
    return AlertDialog(
      title: Text(widget.title, style: Theme.of(context).textTheme.headlineSmall),
      content: SyncedTextField(
        value: _text,
        onChanged: (String t) => setState(() => _text = t),
        label: 'Store name',
        placeholder: 'Meijer, Costco, Aldi…',
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => ok ? Navigator.of(context).pop(_text) : null,
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: ok ? () => Navigator.of(context).pop(_text) : null, child: Text(widget.confirm)),
      ],
    );
  }
}

class _AddItemRow extends StatefulWidget {
  const _AddItemRow({required this.onAdd, required this.suggest, this.hint = 'Add an item'});

  final ValueChanged<String> onAdd;
  final List<String> Function(String typed) suggest;
  final String hint;

  @override
  State<_AddItemRow> createState() => _AddItemRowState();
}

class _AddItemRowState extends State<_AddItemRow> {
  String _text = '';
  int _serial = 0;

  void _submit([String? text]) {
    final String t = (text ?? _text).trim();
    if (t.isEmpty) return;
    widget.onAdd(t);
    setState(() {
      _text = '';
      _serial++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<String> offers = widget.suggest(_text);
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SyncedTextField(
            key: ValueKey<String>('add-$_serial'),
            value: _text,
            onChanged: (String t) => setState(() => _text = t),
            placeholder: widget.hint,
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
          if (offers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: <Widget>[
                  for (final String o in offers)
                    ActionChip(key: ValueKey<String>('offer-$o'), label: Text(o), onPressed: () => _submit(o)),
                ],
              ),
            ),
          if (_text.trim().isNotEmpty && offers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: Spacing.xs),
              child: Text('Amounts work too: "2 lb chicken"',
                  style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
  }
}

class _GroceryRowItem extends StatelessWidget {
  const _GroceryRowItem({
    super.key,
    required this.row,
    required this.muted,
    required this.onChecked,
    required this.onChip,
    required this.onSwipePush,
    required this.onSwipeRight,
    required this.onHold,
    this.picking = false,
    this.selecting = false,
    this.selected = false,
    this.showChip = true,
    this.handle,
  });

  final GroceryRow row;
  final bool muted;
  final ValueChanged<bool> onChecked;
  final VoidCallback onChip;
  final VoidCallback onSwipePush;

  /// Swipe right: marks it bought in a store's list, removes it on All (Undo either way).
  final VoidCallback onSwipeRight;
  final VoidCallback onHold;

  /// Todd's change (1.0.13): on All the checkbox shows "picked for Add to store", never bought.
  final bool picking;
  final bool selecting;
  final bool selected;
  final bool showChip;
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool checked = row.item.checked;
    final Color fg = muted ? scheme.onSurfaceVariant : scheme.onSurface;
    final String? detail = row.detail;
    final String? store = row.item.store;
    final Widget body = Semantics(
      checked: picking || selecting ? selected : checked,
      onLongPressHint: 'More for ${row.item.name}',
      child: InkWell(
        onTap: () => onChecked(!checked),
        onLongPress: onHold,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: <Widget>[
                if (picking)
                  CoquinaCheckbox(checked: selected)
                else if (selecting)
                  Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                      color: selected ? scheme.primary : scheme.onSurfaceVariant)
                else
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
                if (showChip && !muted && (picking || !selecting))
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: store == null
                        ? IconButton(
                            onPressed: onChip,
                            icon: Icon(Icons.add_shopping_cart_rounded,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                                semanticLabel: 'Put ${row.item.name} in a store'),
                          )
                        : ActionChip(
                            label: Text(store, style: text.labelSmall),
                            visualDensity: VisualDensity.compact,
                            onPressed: onChip,
                            tooltip: 'Move ${row.item.name}',
                          ),
                  ),
                ?handle,
              ],
            ),
          ),
        ),
      ),
    );
    if (muted || selecting) return body;
    return Dismissible(
      key: ValueKey<String>('swipe-${row.item.id}'),
      background: picking
          ? _SwipeBack(icon: Icons.delete_outline_rounded, label: 'Remove', start: true)
          : _SwipeBack(icon: Icons.check_rounded, label: 'Bought', start: true),
      secondaryBackground: _SwipeBack(icon: Icons.storefront_rounded, label: picking ? 'Put in a store' : 'Move', start: false),
      confirmDismiss: (DismissDirection d) async {
        if (d == DismissDirection.startToEnd) {
          onSwipeRight();
        } else {
          onSwipePush();
        }
        return false; // the list redraws itself; the row is never torn out under the finger
      },
      child: body,
    );
  }
}

class _SwipeBack extends StatelessWidget {
  const _SwipeBack({required this.icon, required this.label, required this.start});

  final IconData icon;
  final String label;
  final bool start;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      color: start ? scheme.primaryContainer : scheme.secondaryContainer,
      alignment: start ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, color: start ? scheme.onPrimaryContainer : scheme.onSecondaryContainer),
          const SizedBox(width: Spacing.xs),
          Text(label, style: Theme.of(context).textTheme.labelLarge),
        ],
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
            'Type above to add something, add a recipe from its page, or tap Make list on your plan.',
            style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
