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
import '../detail/detail_controller.dart';
import '../detail/detail_screen.dart' show confirmDeleteRecipe;
import '../plan/meal_day_picker.dart';

enum QuickAction { list, day, delete }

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
          // Todd's change (1.0.24): "Long press also give option to delete recipe". Destructive, so it is last and in the
          // error colour; it asks first, in the recipe page's words.
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(ctx).colorScheme.error),
            title: Text('Delete recipe', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            onTap: () => Navigator.of(ctx).pop(QuickAction.delete),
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
    case QuickAction.delete:
      // Todd's change (1.0.24): the recipe page's confirmation and delete path (no Undo there, so none here).
      if (await confirmDeleteRecipe(context, recipe.title)) await DetailController.deleteRecipe(cloud, recipe.id);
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

/// Todd's change (1.0.16): the date picker and the "Which meal?" dialog became one planner-aware sheet
/// (plan/meal_day_picker.dart): days show what is planned, the slot chips say what is taken, a taken slot asks
/// "Add alongside" / "Replace", and the default is the next empty slot. "After long press add to day, add to grocery
/// list as an option": the confirmation offers "Add ingredients to grocery list" (the same untick sheet as Add to
/// shopping list above), and the sheet's "Also add to grocery list" box (remembered) opens it straight away.
Future<void> _addToDay(BuildContext context, CloudServices cloud, Recipe recipe, LocalDate today) async {
  bool alsoList = false;
  try {
    alsoList = await cloud.data.settings.addToDayAlsoList.first;
  } on Object {
    // the box starts unticked
  }
  if (!context.mounted) return;
  final AddToDayChoice? choice = await showAddToDaySheet(
    context,
    title: recipe.title,
    preferred: PlanCourses.defaultSlot(recipe),
    today: today,
    watch: cloud.data.plan.observeRange,
    alsoList: alsoList,
  );
  if (choice == null || !context.mounted) return;
  if (choice.alsoList != alsoList) unawaited(cloud.data.settings.setAddToDayAlsoList(choice.alsoList));
  final LocalDate date = choice.date;
  final MealSlot slot = choice.slot;
  final PlanEntry entry =
      PlanEntry(Ids.newId(), date.toEpochDay(), PlanKind.recipe, recipe.title, recipeId: recipe.id, course: slot);
  for (final PlanEntry old in choice.replacing) {
    await cloud.data.plan.delete(old.id);
  }
  await cloud.data.plan.upsert(entry);
  if (!context.mounted) return;
  if (choice.alsoList) {
    await _addToList(context, cloud, recipe);
    return;
  }
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final ColorScheme scheme = Theme.of(context).colorScheme;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(coquinaSnackBar(
    context,
    'Added to ${slot.label.toLowerCase()} on ${planDayLabel(date, today)}',
    actionLabel: 'Undo',
    onAction: () => unawaited(() async {
      await cloud.data.plan.delete(entry.id);
      if (choice.replacing.isNotEmpty) await cloud.data.plan.upsertAll(choice.replacing);
    }()),
    showClose: true,
    // A snackbar has room for one action (Undo), so the list offer is a button under the text.
    extra: TextButton(
      onPressed: () {
        messenger.hideCurrentSnackBar();
        unawaited(_addToList(context, cloud, recipe));
      },
      style: TextButton.styleFrom(foregroundColor: scheme.inversePrimary, padding: EdgeInsets.zero),
      child: const Text('Add ingredients to grocery list'),
    ),
  ));
}
