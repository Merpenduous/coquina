// Port of ui/cooking/MadeItSheet.kt (MadeItContent; the bottom-sheet variant had no caller outside the pager and
// is not ported) and ui/cooking/PantryUsedSheet.kt.
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../add/form_fields.dart';
import 'cooking_controller.dart';

/// "You made it! How was it?": rate, note to self, a photo, save. Hosted as the cooking pager's final page (swipe
/// past the last step, or the "I made this" button).
class MadeItContent extends StatelessWidget {
  const MadeItContent({
    super.key,
    required this.rating,
    required this.note,
    required this.photo,
    required this.saving,
    required this.photoBusy,
    required this.title,
    required this.onRate,
    required this.onNote,
    required this.onPickPhoto,
    required this.onRemovePhoto,
    required this.onSave,
    required this.secondaryLabel,
    required this.onSecondary,
    this.onFinishWithoutSaving,
  });

  final int? rating;
  final String note;
  final String? photo;
  final bool saving;
  final bool photoBusy;
  final String title;
  final ValueChanged<int> onRate;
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
            'How was $title?',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium!.copyWith(color: scheme.onSurface),
          ),
        ),
        const SizedBox(height: Spacing.md),
        Center(child: StarRow(rating: rating, size: 36, onRate: onRate)),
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
