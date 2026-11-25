// Port of ui/mealtrain/ClaimSheet.kt: "Bring a meal on Tue Mar 3": pick a Coquina recipe or type a dish (or takeout /
// gift card when allowed), see duplicate warnings live, optionally add the recipe's ingredients to the grocery list.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../../domain/model/models.dart';
import '../add/form_fields.dart';
import '../shell/providers.dart';

typedef ClaimCallback = void Function(String dish, ClaimKind kind, String? recipeId, String? note, bool addToList);

class ClaimSheet extends ConsumerStatefulWidget {
  const ClaimSheet({
    super.key,
    required this.train,
    required this.slots,
    required this.day,
    required this.onClaim,
    this.message,
  });

  final MealTrain train;
  final List<MealTrainSlot> slots;
  final LocalDate day;
  final ClaimCallback onClaim;

  /// A refusal that keeps the sheet open (Kotlin set the screen's message without closing the sheet).
  final ValueListenable<String?>? message;

  @override
  ConsumerState<ClaimSheet> createState() => _ClaimSheetState();
}

class _ClaimSheetState extends ConsumerState<ClaimSheet> {
  late final Stream<List<Recipe>> _recipes = ref.read(dataProvider).recipes.observeAll();
  int _mode = 0;
  String _dish = '';
  String? _recipeId;
  String _note = '';
  bool _addToList = true;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final MealTrain train = widget.train;
    final ClaimKind kind = _mode == 1 && train.takeoutOk ? ClaimKind.takeout : ClaimKind.meal;
    return StreamBuilder<List<Recipe>>(
      stream: _recipes,
      initialData: const <Recipe>[],
      builder: (BuildContext context, AsyncSnapshot<List<Recipe>> snap) {
        final List<Recipe> recipes = snap.data ?? const <Recipe>[];
        final List<DuplicateWarning> warnings = kind == ClaimKind.meal
            ? MealTrainLogic.duplicateWarnings(widget.slots, _dish, ignoreDay: widget.day)
            : const <DuplicateWarning>[];
        final String query = _dish.trim().toLowerCase();
        final List<Recipe> matching = <Recipe>[
          for (final Recipe r in recipes)
            if (query.isEmpty || r.title.toLowerCase().contains(query) || r.id == _recipeId) r,
        ];
        // Kotlin sortedByDescending { favorite } (stable): favorites first, each half in its own order.
        final List<Recipe> suggestions = <Recipe>[
          ...matching.where((Recipe r) => r.favorite),
          ...matching.where((Recipe r) => !r.favorite),
        ].take(8).toList();
        final List<Widget> children = <Widget>[
          Text('Bring a meal on ${MealTrainLogic.longDay(widget.day)}',
              style: text.headlineSmall!.copyWith(color: scheme.onSurface)),
          if (train.allergies != null)
            NoteCard(icon: Icons.warning_rounded, bold: 'Allergies / dislikes:', text: train.allergies!, tone: NoteTone.warn),
          if (train.takeoutOk)
            Segmented(
              options: const <String>['Cook a meal', 'Takeout / gift card'],
              selected: _mode,
              onSelect: (int i) => setState(() => _mode = i),
            ),
          if (kind == ClaimKind.meal) ...<Widget>[
            OneLineField(
              label: 'What are you bringing?',
              value: _dish,
              onChanged: (String it) => setState(() {
                _dish = it;
                if (_recipeId != null && !recipes.any((Recipe r) => r.id == _recipeId && r.title == it)) _recipeId = null;
              }),
            ),
            if (suggestions.isNotEmpty) ...<Widget>[
              Text('From your recipes', style: text.labelLarge!.copyWith(color: scheme.onSurface)),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: <Widget>[
                  for (final Recipe r in suggestions)
                    TagChip(
                      text: r.title,
                      selected: r.id == _recipeId,
                      icon: Icons.menu_book_rounded,
                      onPressed: () => setState(() {
                        if (_recipeId == r.id) {
                          _recipeId = null;
                        } else {
                          _recipeId = r.id;
                          _dish = r.title;
                        }
                      }),
                    ),
                ],
              ),
            ],
            for (final DuplicateWarning w in warnings)
              NoteCard(
                icon: Icons.warning_rounded,
                bold: 'Heads up:',
                text: '${w.message}. Maybe something different?',
                tone: NoteTone.warn,
              ),
            if (_recipeId != null)
              Semantics(
                checked: _addToList,
                child: InkWell(
                  onTap: () => setState(() => _addToList = !_addToList),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: <Widget>[
                        CoquinaCheckbox(checked: _addToList),
                        Expanded(
                          child: Text('Add ingredients to my grocery list',
                              style: text.bodyMedium!.copyWith(color: scheme.onSurface)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ] else
            OneLineField(
              label: 'Gift card or restaurant (optional)',
              value: _dish,
              onChanged: (String it) => setState(() => _dish = it),
            ),
          OneLineField(label: 'Note for the organiser (optional)', value: _note, onChanged: (String it) => setState(() => _note = it)),
          if (widget.message != null)
            ValueListenableBuilder<String?>(
              valueListenable: widget.message!,
              builder: (BuildContext context, String? m, _) => m == null
                  ? const SizedBox.shrink()
                  : NoteCard(icon: Icons.info_rounded, bold: '', text: m, tone: NoteTone.warn),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.lg),
            child: PrimaryPillButton(
              'Sign me up',
              enabled: kind == ClaimKind.takeout || _dish.trim().isNotEmpty,
              onPressed: () => widget.onClaim(
                _dish.trim(),
                kind,
                kind == ClaimKind.meal ? _recipeId : null,
                _note.trim().isEmpty ? null : _note,
                _addToList,
              ),
            ),
          ),
        ];
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(Spacing.xl, 0, Spacing.xl,
              MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = 0; i < children.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: Spacing.md),
                children[i],
              ],
            ],
          ),
        );
      },
    );
  }
}
