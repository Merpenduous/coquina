// Port of ui/pantry/PantryScreen.kt: the pantry by category with level gauges (tap = one bar used, hold = more
// options), search, "You can make", "Probably low", the starter card, Undo on remove.
//
// Fable-pass fix (Todd: "fix all leftovers"): the hold menu also offers Rename and Change category (one edit dialog),
// and both the add and the edit dialog warn when the name is already in the pantry (PantryTidy's matching).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/model/models.dart';
import '../../domain/pantry/pantry_package.dart';
import '../add/form_fields.dart';
import '../common/menus.dart';
import '../common/messages.dart';
import '../shell/providers.dart';
import '../grocery/scan_fab.dart';
import 'pantry_controller.dart';

class PantryScreen extends ConsumerStatefulWidget {
  const PantryScreen({super.key, required this.onOpenStarter, this.onOpenCanMake, this.onScan});

  final VoidCallback onOpenStarter;

  /// Todd's change (1.0.40): scan a package's barcode into the pantry (null hides the button).
  final VoidCallback? onScan;

  /// Todd's change (1.0.4): the list behind "You can make".
  final VoidCallback? onOpenCanMake;

  @override
  ConsumerState<PantryScreen> createState() => _PantryScreenState();
}

class _PantryScreenState extends ConsumerState<PantryScreen> {
  late final PantryController _vm = PantryController(ref.read(cloudServicesProvider));
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<PantryMessage>? _messages;
  bool _searching = false;

  /// Todd's barcode pantry item (2026-11-28): sections start folded; tap a heading to open it. Kept while the tab
  /// is up; a search shows every match open.
  final Set<PantryCategory> _open = <PantryCategory>{};

  /// Where each item was when last drawn (null until the first full load). An item added, brought back by Undo or
  /// moved to another category opens its section, so what you just did is never folded out of sight.
  Map<String, PantryCategory>? _seenIn;

  void _openWhatChanged(PantryUiState state) {
    final Map<String, PantryCategory> now = <String, PantryCategory>{
      for (final (PantryCategory c, List<PantryItem> list) in state.groups)
        for (final PantryItem item in list) item.id: c,
    };
    final Map<String, PantryCategory>? before = _seenIn;
    if (state.query.trim().isNotEmpty) return; // a filtered list says nothing about what is new
    if (before != null) {
      now.forEach((String id, PantryCategory c) {
        if (before[id] != c) _open.add(c);
      });
    }
    _seenIn = now;
  }

  // The field's own text: what is typed shows at once and is never replaced by an older answer from the list.
  String _searchText = '';

  @override
  void initState() {
    super.initState();
    _messages = _vm.messages.listen((PantryMessage m) {
      final ScaffoldMessengerState? messenger = _messenger.currentState;
      if (!mounted || messenger == null) return;
      // A new line replaces the current one instead of queueing behind it.
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(coquinaSnackBar(
        context,
        m.text,
        actionLabel: m.actionLabel,
        onAction: m.action,
        showClose: m.actionLabel != null,
      ));
    });
  }

  @override
  void dispose() {
    _messages?.cancel();
    _vm.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      if (_searching) {
        _searchText = '';
        _vm.setQuery('');
      }
      _searching = !_searching;
    });
  }

  Future<void> _add() async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => PantryItemDialog(
        duplicateOf: (String name, PantryCategory c) => _vm.duplicateOf(name, c),
        onSave: (String name, PantryCategory c, PantryLevel level, PantryPackage? pack) =>
            _vm.add(name, c, level, pack: pack),
      ),
    );
  }

  Future<void> _edit(PantryItem item) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => PantryItemDialog(
        editing: item,
        duplicateOf: (String name, PantryCategory c) => _vm.duplicateOf(name, c, exceptId: item.id),
        onSave: (String name, PantryCategory c, PantryLevel _, PantryPackage? pack) =>
            _vm.edit(item, name, c, pack: pack),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: scheme.surface,
        // Todd's change (1.0.40): the barcode scanner, bottom right, as on the List tab.
        floatingActionButton: widget.onScan == null ? null : ScanFab(key: const ValueKey<String>('pantry-scan'), onPressed: widget.onScan!),
        body: Column(
          children: <Widget>[
            BrandTopBar(
              'Pantry',
              actions: <Widget>[
                IconButton(
                  onPressed: _toggleSearch,
                  icon: Icon(
                    _searching ? Icons.close_rounded : Icons.search_rounded,
                    semanticLabel: _searching ? 'Close search' : 'Search the pantry',
                  ),
                ),
                IconButton(
                  onPressed: widget.onOpenStarter,
                  icon: const Icon(Icons.kitchen_rounded, semanticLabel: 'Quick-add staples'),
                ),
                IconButton(
                  onPressed: () => unawaited(_add()),
                  icon: const Icon(Icons.add_rounded, semanticLabel: 'Add to the pantry'),
                ),
              ],
            ),
            // Above the list, not in it: a row added on top of a scrolled list stays out of sight.
            if (_searching)
              Padding(
                padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.md),
                child: SyncedTextField(
                  value: _searchText,
                  onChanged: (String t) {
                    _searchText = t;
                    _vm.setQuery(t);
                  },
                  placeholder: 'Search the pantry',
                  prefixIcon: const Icon(Icons.search_rounded),
                  // Created by the search button: focus comes once, with it.
                  autofocus: true,
                ),
              ),
            Expanded(
              child: ValueListenableBuilder<PantryUiState>(
                valueListenable: _vm.state,
                builder: (BuildContext context, PantryUiState state, _) => _list(context, state),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(BuildContext context, PantryUiState state) {
    if (state.loaded) _openWhatChanged(state);
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final TextStyle muted = text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);
    final List<Widget> children = <Widget>[];
    if (!state.loaded) {
      // nothing yet
    } else if (state.problem != null) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
        child: Column(
          children: <Widget>[
            Text(state.problem!, style: muted, textAlign: TextAlign.center),
            TextButton(onPressed: _vm.retry, child: const Text('Try again')),
          ],
        ),
      ));
    } else if (state.showWelcome) {
      children.add(_WelcomeCard(
        onStart: widget.onOpenStarter,
        onSelf: () {
          _vm.skipStarter();
          unawaited(_add());
        },
      ));
    } else if (state.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
        child: Text("Your pantry is empty. Add what's in your kitchen with +.", style: muted, textAlign: TextAlign.center),
      ));
    } else {
      // Always there (a hairline when empty): it fills in after the list.
      children.add(const SizedBox(height: 1));
      final VoidCallback? openCanMake = widget.onOpenCanMake;
      if (state.canMake.isNotEmpty && state.query.trim().isEmpty) {
        final int n = state.canMake.length;
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: NoteCard(
            icon: Icons.auto_awesome_rounded,
            bold: 'You can make $n recipe${n == 1 ? '' : 's'}',
            text: "with what's home, like ${state.canMake.first.title}.",
            trailing: openCanMake == null ? null : TextButton(onPressed: openCanMake, child: const Text('See them')),
          ),
        ));
      } else if (openCanMake != null && state.query.trim().isEmpty) {
        // Nothing fully covered: still offer the recipes a thing or two short.
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: NoteCard(
            icon: Icons.auto_awesome_rounded,
            bold: 'What can I make?',
            text: 'See the recipes your pantry almost covers.',
            trailing: TextButton(onPressed: openCanMake, child: const Text('See')),
          ),
        ));
      }
      if (state.probablyLow.isNotEmpty && state.query.trim().isEmpty) {
        final List<PantryItem> low = state.probablyLow;
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: NoteCard(
            icon: Icons.trending_down_rounded,
            bold: 'Probably low:',
            text: '${low.map((PantryItem it) => it.name.toLowerCase()).join(', ')}. Add to list?',
            tone: NoteTone.warn,
            trailing: TextButton(onPressed: () => _vm.addLowToList(low), child: const Text('Add')),
          ),
        ));
      }
      children.add(Text(
        // Todd's change (1.0.28): "Mention pantry empties a bit each time you make a meal".
        'Each time you make a meal, the pantry empties a bit of what it used. Tap an item as you use it up: each tap '
        'empties a bar. Hold it for more options.',
        style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
      ));
      if (state.groups.isEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
          child: Text('Nothing in the pantry matches "${state.query}".', style: muted),
        ));
      }
      final bool searching = state.query.trim().isNotEmpty;
      for (final (PantryCategory category, List<PantryItem> list) in state.groups) {
        final bool open = searching || _open.contains(category);
        children.add(InkWell(
          key: ValueKey<String>('pantry-section-${category.name}'),
          onTap: searching
              ? null
              : () => setState(() => open ? _open.remove(category) : _open.add(category)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: <Widget>[
                Expanded(child: Semantics(header: true, child: CategoryHeading('${category.label} · ${list.length}'))),
                if (!searching)
                  Icon(
                    open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                    semanticLabel: open ? 'Hide ${category.label}' : 'Show ${category.label}',
                  ),
              ],
            ),
          ),
        ));
        if (!open) continue;
        for (final PantryItem item in list) {
          children.add(_PantryRow(
            key: ValueKey<String>('pantry-${item.id}'),
            item: item,
            onCycle: () => _vm.cycle(item),
            onSetLevel: (PantryLevel level) => _vm.setLevel(item, level),
            onEdit: () => unawaited(_edit(item)),
            onRemove: () => _vm.remove(item),
          ));
        }
      }
    }
    return ListView(
      // 1.0.40: room at the end so the Scan button never covers the last item.
      padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.md, bottom: Spacing.fabClearance),
      children: children,
    );
  }
}

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({required this.onStart, required this.onSelf});

  final VoidCallback onStart;
  final VoidCallback onSelf;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.xl),
      child: Column(
        children: <Widget>[
          Icon(Icons.kitchen_rounded, color: scheme.primary, size: 40),
          const SizedBox(height: Spacing.md),
          Semantics(
            header: true,
            child: Text(
              upper('Stock your spice rack in a minute'),
              style: text.headlineSmall!.copyWith(color: scheme.onSurface),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: Spacing.md),
          Text(
            "Tap what's already in your kitchen from a ready-made list. Recipes can then tell you what you have.",
            style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Spacing.md),
          SizedBox(width: double.infinity, child: PrimaryPillButton('Start', onPressed: onStart)),
          const SizedBox(height: Spacing.md),
          TextButton(onPressed: onSelf, child: const Text('Add things myself')),
        ],
      ),
    );
  }
}

class _PantryRow extends StatelessWidget {
  const _PantryRow({
    super.key,
    required this.item,
    required this.onCycle,
    required this.onSetLevel,
    required this.onEdit,
    required this.onRemove,
  });

  final PantryItem item;
  final VoidCallback onCycle;
  final ValueChanged<PantryLevel> onSetLevel;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  Future<void> _menu(BuildContext context) async {
    final VoidCallback? chosen = await showMenuUnder<VoidCallback>(context, <PopupMenuEntry<VoidCallback>>[
      for (final PantryLevel level in PantryLevel.values)
        menuItem<VoidCallback>(context, () => onSetLevel(level), level.label, leading: LevelGauge(level)),
      const PopupMenuDivider(),
      // Fable-pass fix: rename and re-categorise.
      menuItem<VoidCallback>(context, onEdit, 'Rename'),
      menuItem<VoidCallback>(context, onEdit, 'Change category'),
      menuItem<VoidCallback>(context, onRemove, 'Remove'),
    ]);
    chosen?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String? note = item.note;
    return Builder(
      builder: (BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Semantics(
            onTapHint: 'Change level',
            onLongPressHint: 'More options',
            child: InkWell(
              onTap: onCycle,
              onLongPress: () => unawaited(_menu(context)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(item.name, style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                            if (note != null && note.trim().isNotEmpty)
                              Text(note, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      LevelGauge(item.level),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
        ],
      ),
    );
  }
}

/// Kotlin AddPantryItemDialog, also the Fable-pass edit dialog ([editing] set: name and category only, "Save").
/// Both warn when the name is already in the pantry (Fable-pass fix: Kotlin had no duplicate check).
class PantryItemDialog extends StatefulWidget {
  const PantryItemDialog({super.key, this.editing, required this.duplicateOf, required this.onSave});

  final PantryItem? editing;
  final PantryItem? Function(String name, PantryCategory category) duplicateOf;
  final void Function(String name, PantryCategory category, PantryLevel level, PantryPackage? pack) onSave;

  @override
  State<PantryItemDialog> createState() => _PantryItemDialogState();
}

class _PantryItemDialogState extends State<PantryItemDialog> {
  late String _name = widget.editing?.name ?? '';
  late PantryCategory _category = widget.editing?.category ?? PantryCategory.other;
  PantryLevel _level = PantryLevel.full;

  /// Todd's inventory idea (feedback gwbbr4MyZfvJ1C9PIdz1): how much a full package holds. Cooking then takes exactly
  /// what each recipe used, whatever the category. Kept first in the note, as a scan writes it.
  late String _pack = PantryPackage.inNote(widget.editing?.note)?.amountText ?? '';

  bool get _editing => widget.editing != null;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final PantryItem? dup = widget.duplicateOf(_name, _category);
    final PantryPackage? pack = PantryPackage.typed(_pack);
    final bool packBad = _pack.trim().isNotEmpty && pack == null;
    final bool changed = !_editing ||
        _name.trim() != widget.editing!.name ||
        _category != widget.editing!.category ||
        pack != PantryPackage.inNote(widget.editing!.note);
    final bool ok = _name.trim().isNotEmpty && changed && !packBad;
    final String confirm = _editing ? (dup == null ? 'Save' : 'Save anyway') : (dup == null ? 'Add' : 'Add anyway');
    return AlertDialog(
      title: Text(_editing ? 'Edit ${widget.editing!.name}' : 'Add to the pantry', style: text.headlineSmall),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SyncedTextField(
              value: _name,
              onChanged: (String v) => setState(() => _name = v),
              label: 'Name',
              placeholder: 'Brown sugar',
            ),
            if (dup != null)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(
                  'You already have ${dup.name} in ${dup.category.label}.',
                  style: text.bodySmall!.copyWith(color: CoquinaColors.of(context).amber),
                ),
              ),
            const SizedBox(height: Spacing.md),
            Builder(
              builder: (BuildContext ctx) => OutlinedButton(
                onPressed: () async {
                  final PantryCategory? c = await showMenuUnder<PantryCategory>(ctx, <PopupMenuEntry<PantryCategory>>[
                    for (final PantryCategory c in PantryCategory.values) menuItem<PantryCategory>(ctx, c, c.label),
                  ]);
                  if (c != null) setState(() => _category = c);
                },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  shape: const RoundedRectangleBorder(borderRadius: Radii.field),
                  side: BorderSide(color: scheme.outline),
                  foregroundColor: scheme.primary,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(child: Text('Category: ${_category.label}', style: text.labelLarge!.copyWith(color: scheme.primary))),
                    const Icon(Icons.arrow_drop_down_rounded),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Spacing.md),
            SyncedTextField(
              key: const ValueKey<String>('pantry-pack'),
              value: _pack,
              onChanged: (String v) => setState(() => _pack = v),
              label: 'Package size (optional)',
              placeholder: '500 g',
              supporting: packBad ? null : 'Cooking takes what each recipe uses from it.',
              errorText: packBad ? 'Like 500 g, 1 l or 16 oz' : null,
              isError: packBad,
              capitalization: TextCapitalization.none,
              autocorrect: false,
            ),
            if (!_editing) ...<Widget>[
              const SizedBox(height: Spacing.md),
              Segmented(
                options: <String>[for (final PantryLevel l in PantryLevel.values) l.label],
                selected: PantryLevel.values.indexOf(_level),
                onSelect: (int i) => setState(() => _level = PantryLevel.values[i]),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(
          onPressed: ok
              ? () {
                  widget.onSave(_name, _category, _level, pack);
                  Navigator.of(context).pop();
                }
              : null,
          child: Text(confirm),
        ),
      ],
    );
  }
}
