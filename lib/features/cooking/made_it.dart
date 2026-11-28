// Port of ui/cooking/MadeItSheet.kt (MadeItContent; the bottom-sheet variant had no caller outside the pager and
// is not ported) and ui/cooking/PantryUsedSheet.kt.
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/search/library_filters.dart';
import '../add/form_fields.dart';
import 'cooking_controller.dart';

/// "How easy was this to make?" Todd's change (1.0.39): three levels, Takes effort / Medium / Easy, drawn as one, two
/// or three smiling faces; a pick writes 1, 3 or 5 (the stored 1..5 scale, which older apps and the web app read).
class EaseRow extends StatelessWidget {
  const EaseRow({super.key, required this.ease, required this.onPick});

  final int? ease;
  final ValueChanged<int> onPick;

  static const List<Color> _colors = <Color>[Color(0xFFEF6C00), Color(0xFFF9A825), Color(0xFF2E7D32)];

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final EaseLevel? picked = EaseLevel.of(ease);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        for (final EaseLevel l in EaseLevel.values)
          Semantics(
            label: 'How easy: ${l.label}',
            button: true,
            selected: picked == l,
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey<String>('ease-${l.stored}'),
              borderRadius: const BorderRadius.all(Radius.circular(24)),
              onTap: () => onPick(l.stored),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.xs, vertical: Spacing.xs),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        for (int i = 0; i < l.faces; i++)
                          Icon(
                            Icons.sentiment_very_satisfied_rounded,
                            size: picked == l ? 28 : 24,
                            color: picked == null || picked == l ? _colors[l.faces - 1] : scheme.outlineVariant,
                          ),
                      ],
                    ),
                    Text(l.label, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
          ),
      ],
    ));
  }
}

/// "You made it!": how easy it was (Todd's change 1.0.5; the stars for the meal are asked half an hour later, see
/// rate_later.dart), note to self, a photo, save. Hosted as the cooking pager's final page (swipe past the last step,
/// or the "I made this" button).
class MadeItContent extends StatelessWidget {
  const MadeItContent({
    super.key,
    required this.ease,
    required this.note,
    required this.photo,
    required this.saving,
    required this.photoBusy,
    required this.title,
    required this.onEase,
    required this.onNote,
    required this.onPickPhoto,
    required this.onRemovePhoto,
    required this.onSave,
    required this.secondaryLabel,
    required this.onSecondary,
    this.onFinishWithoutSaving,
  });

  final int? ease;
  final String note;
  final String? photo;
  final bool saving;
  final bool photoBusy;
  final String title;
  final ValueChanged<int> onEase;
  final ValueChanged<String> onNote;

  /// Null hides the photo row.
  final VoidCallback? onPickPhoto;
  final VoidCallback onRemovePhoto;
  final VoidCallback onSave;
  final String secondaryLabel;
  final VoidCallback onSecondary;
  final VoidCallback? onFinishWithoutSaving;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String? shown = photo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          label: 'You made it!',
          excludeSemantics: true,
          child: Text(
            upper('You made it!'),
            textAlign: TextAlign.center,
            style: theme.textTheme.displaySmall!.copyWith(color: scheme.primary),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.xs),
          child: Text(
            'How easy was $title to make?',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface),
          ),
        ),
        const SizedBox(height: Spacing.sm),
        EaseRow(ease: ease, onPick: onEase),
        Text(
          ease == null ? "We'll ask how it tasted in half an hour." : '${EaseLevel.of(ease)!.label} to make',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: Spacing.lg),
        SyncedTextField(
          value: note,
          onChanged: onNote,
          label: 'Note to self',
          placeholder: 'What would you change next time?',
          singleLine: false,
          minLines: 2,
        ),
        const SizedBox(height: Spacing.md),
        if (shown != null)
          Stack(
            children: <Widget>[
              AspectRatio(aspectRatio: 4 / 3, child: RecipeImage(photo: shown, title: 'Your photo')),
              Positioned(
                top: Spacing.sm,
                right: Spacing.sm,
                child: IconButton.filledTonal(
                  onPressed: onRemovePhoto,
                  icon: const Icon(Icons.close_rounded, semanticLabel: 'Remove photo'),
                ),
              ),
            ],
          )
        else if (onPickPhoto != null)
          OutlinePillButton(
            photoBusy ? 'Adding photo…' : 'Add a photo',
            onPressed: onPickPhoto!,
            icon: Icons.photo_camera_rounded,
            enabled: !photoBusy && !saving,
          ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Row(
            children: <Widget>[
              Expanded(child: OutlinePillButton(secondaryLabel, onPressed: onSecondary, enabled: !saving)),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: PrimaryPillButton(saving ? 'Saving…' : 'Save', onPressed: onSave, enabled: !saving && !photoBusy),
              ),
            ],
          ),
        ),
        if (onFinishWithoutSaving != null)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Center(
              child: TextButton(onPressed: saving ? null : onFinishWithoutSaving, child: const Text('Finish without saving')),
            ),
          ),
        const SizedBox(height: Spacing.lg),
      ],
    );
  }
}

/// "Used from your pantry: cumin, paprika, oregano" + Undo, then "Out of paprika" + "Add to grocery list" rows.
String pantryUsedLine(List<String> names) => 'Used from your pantry: ${names.join(', ')}';

/// Kotlin testTag "pantryUsedSheet".
const Key pantryUsedSheetKey = ValueKey<String>('pantryUsedSheet');

class PantryUsedContent extends StatelessWidget {
  const PantryUsedContent({
    super.key,
    required this.report,
    required this.onUndo,
    required this.onAddToList,
    required this.onDone,
  });

  final PantryUseReport report;
  final VoidCallback onUndo;
  final ValueChanged<PantryItem> onAddToList;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Column(
      key: pantryUsedSheetKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                report.undone
                    ? 'Put back in your pantry: ${report.usedNames.join(', ')}'
                    : pantryUsedLine(report.usedNames),
                style: theme.textTheme.bodyLarge!.copyWith(color: scheme.onSurface),
              ),
            ),
            if (!report.undone)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: TextButton(onPressed: onUndo, child: const Text('Undo')),
              ),
          ],
        ),
        for (final PantryItem item in report.nowOut)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Out of ${item.name.kotlinLowercase()}',
                    style: theme.textTheme.bodyMedium!.copyWith(color: scheme.error),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: TextButton(
                    onPressed: report.addedToList.contains(item.id) ? null : () => onAddToList(item),
                    child: Text(report.addedToList.contains(item.id) ? 'On your list' : 'Add to grocery list'),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: Spacing.md),
        PrimaryPillButton('Done', onPressed: onDone),
        const SizedBox(height: Spacing.lg),
      ],
    );
  }
}
