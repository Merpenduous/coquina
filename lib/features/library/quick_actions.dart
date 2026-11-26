// Todd's change (1.0.6): "Long press recipe from box to add to shopping list, or to a day." A recipe card in the box
// opens this menu on a long press (it had no long press before, so nothing else moved).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/spacing.dart';
import '../../domain/grocery/grocery.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';
import '../../domain/misc.dart';
import '../../services/cloud_services.dart';
import '../common/messages.dart';

enum QuickAction { list, day }

/// The long-press menu for [recipe]; runs what was picked.
Future<void> showRecipeQuickActions(BuildContext context, CloudServices cloud, Recipe recipe,
    {LocalDate Function()? today}) async {
  final QuickAction? picked = await showModalBottomSheet<QuickAction>(
    context: context,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (BuildContext ctx) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.sm),
            child: Text(recipe.title, style: Theme.of(ctx).textTheme.titleMedium, maxLines: 2),
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('Add to shopping list'),
            onTap: () => Navigator.of(ctx).pop(QuickAction.list),
          ),
          ListTile(
            leading: const Icon(Icons.event_rounded),
            title: const Text('Add to a day'),
            onTap: () => Navigator.of(ctx).pop(QuickAction.day),
          ),
          const SizedBox(height: Spacing.sm),
        ],
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  switch (picked) {
    case QuickAction.list:
      await _addToList(context, cloud, recipe);
    case QuickAction.day:
      await _addToDay(context, cloud, recipe, (today ?? () => LocalDate.fromDateTime(DateTime.now()))());
  }
}

/// The recipe's lines at its own servings, with what the pantry has already unticked.
Future<void> _addToList(BuildContext context, CloudServices cloud, Recipe recipe) async {
  final List<GroceryItem> lines = GroceryMerger.fromRecipe(recipe, 1.0, GroceryMerger.recipeSource(recipe.id));
  if (lines.isEmpty) {
    showToast(context, '${recipe.title} has no ingredients to add');
    return;
  }
  final List<PantryItem> pantry = await cloud.data.pantry.all();
  final Set<String> atHome = <String>{for (final GroceryItem g in GroceryMerger.skipPantry(lines, pantry).$2) g.id};
  if (!context.mounted) return;
  final List<GroceryItem>? chosen = await showDialog<List<GroceryItem>>(
    context: context,
    builder: (BuildContext ctx) => _PickLines(title: recipe.title, lines: lines, unticked: atHome),
  );
  if (chosen == null || chosen.isEmpty || !context.mounted) return;
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  final List<GroceryItem> before = await cloud.data.grocery.all();
  // Manual, so the list's own "you have this at home" skip doesn't hide what was ticked on purpose.
  await cloud.data.grocery.addItems(<GroceryItem>[for (final GroceryItem g in chosen) g.copyWith(manual: true)]);
  if (!context.mounted || messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(coquinaSnackBar(
    context,
    'Added ${chosen.length} item${chosen.length == 1 ? '' : 's'} to your list',
    actionLabel: 'Undo',
    onAction: () => unawaited(cloud.data.grocery.replaceAll(before)),
    showClose: true,
  ));
}

class _PickLines extends StatefulWidget {
  const _PickLines({required this.title, required this.lines, required this.unticked});

  final String title;
  final List<GroceryItem> lines;
  final Set<String> unticked;

  @override
  State<_PickLines> createState() => _PickLinesState();
}

class _PickLinesState extends State<_PickLines> {
  late final Set<String> _on = <String>{
    for (final GroceryItem g in widget.lines)
      if (!widget.unticked.contains(g.id)) g.id,
  };

  @override
  Widget build(BuildContext context) {
    final TextTheme t = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text('Add to your list', style: t.headlineSmall),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            if (widget.unticked.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.xs),
                child: Text('Unticked: you have these at home.', style: t.bodySmall),
              ),
            for (final GroceryItem g in widget.lines)
              CheckboxListTile(
                key: ValueKey<String>('pick-${g.id}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _on.contains(g.id),
                onChanged: (bool? v) => setState(() => v == true ? _on.add(g.id) : _on.remove(g.id)),
                title: Text(GroceryMerger.display(g), style: t.bodyMedium),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(
          onPressed: _on.isEmpty
              ? null
              : () => Navigator.of(context).pop(<GroceryItem>[
                    for (final GroceryItem g in widget.lines)
                      if (_on.contains(g.id)) g,
                  ]),
          child: Text('Add ${_on.length}'),
        ),
      ],
    );
  }
}

Future<void> _addToDay(BuildContext context, CloudServices cloud, Recipe recipe, LocalDate today) async {
  final DateTime first = DateTime(today.year, today.month, today.dayOfMonth);
  final DateTime? day = await showDatePicker(
    context: context,
    initialDate: first,
    firstDate: first.subtract(const Duration(days: 7)),
    lastDate: first.add(const Duration(days: 365)),
    helpText: 'Add ${recipe.title} to',
  );
  if (day == null || !context.mounted) return;
  final MealSlot? slot = await showDialog<MealSlot>(
    context: context,
    builder: (BuildContext ctx) => SimpleDialog(
      title: const Text('Which meal?'),
      children: <Widget>[
        for (final MealSlot s in MealSlot.values)
          SimpleDialogOption(onPressed: () => Navigator.of(ctx).pop(s), child: Text(s.label)),
      ],
    ),
  );
  if (slot == null || !context.mounted) return;
  final LocalDate date = LocalDate.of(day.year, day.month, day.day);
  final PlanEntry entry =
      PlanEntry(Ids.newId(), date.toEpochDay(), PlanKind.recipe, recipe.title, recipeId: recipe.id, course: slot);
  await cloud.data.plan.upsert(entry);
  if (!context.mounted) return;
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(coquinaSnackBar(
    context,
    'Added to ${slot.label.toLowerCase()} on ${_dayLabel(date, today)}',
    actionLabel: 'Undo',
    onAction: () => unawaited(cloud.data.plan.delete(entry.id)),
    showClose: true,
  ));
}

const List<String> _days = <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _dayLabel(LocalDate d, LocalDate today) {
  if (d == today) return 'today';
  if (d == today.plusDays(1)) return 'tomorrow';
  return '${_days[d.dayOfWeek.value - 1]} ${_months[d.month - 1]} ${d.dayOfMonth}';
}
