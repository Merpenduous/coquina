// Port of GroupVoteRow from ui/groups/GroupParts.kt (the Library's group box cards and the group recipe page use it).
//
// Fable-pass fix (Todd: "fix all leftovers"): Kotlin filled the stars from the group's average when you had not voted,
// so the average looked like your own vote, and its 16dp stars sat right under a tappable card. Here the stars are
// only ever YOUR vote (outlined until you vote), the average is its own line with a grey star ("Group 4.5 · 3 votes
// · you 5"), and each star is a 48dp-high touch target as wide as the card allows (up to 48dp), set apart from the
// card above it.
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/groups/groups.dart';

class GroupVoteRow extends StatelessWidget {
  const GroupVoteRow({
    super.key,
    required this.recipe,
    required this.myUid,
    required this.onVote,
    this.onClear,
    this.starSize = 18,
  });

  final GroupRecipe recipe;
  final String? myUid;
  final ValueChanged<int> onVote;

  /// Todd's change (1.0.3): tapping the star you already gave takes your vote back (null: it votes again).
  final VoidCallback? onClear;
  final double starSize;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle line = Theme.of(context).textTheme.labelSmall!.copyWith(color: scheme.onSurfaceVariant);
    final int? mine = recipe.myVote(myUid);
    final double? avg = recipe.average;
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          YourVoteStars(vote: mine, onVote: onVote, onClear: onClear, size: starSize),
          Semantics(
            label: avg == null ? null : 'Group average ${Ratings.format(avg)}',
            child: Row(
              children: <Widget>[
                if (avg != null) ...<Widget>[
                  Icon(ratingFaceFor(avg), size: 12, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 2),
                ],
                Flexible(child: Text(avg == null ? Ratings.summary(recipe, myUid) : 'Group ${Ratings.summary(recipe, myUid)}', style: line)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Five faces showing [vote] only (never an average), each a 48dp-high target labelled "1 of 5, did not like it", ...
/// and as wide as the row allows, up to 48dp. Todd's change (1.0.29): faces, not stars (the vote is the same 1..5).
/// The face you gave is in its colour, the others grey; all are in colour until you vote.
class YourVoteStars extends StatelessWidget {
  const YourVoteStars({super.key, required this.vote, required this.onVote, this.onClear, this.size = 18});

  final int? vote;
  final ValueChanged<int> onVote;

  /// Todd's change (1.0.3): see [GroupVoteRow.onClear].
  final VoidCallback? onClear;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Color off = Theme.of(context).colorScheme.outlineVariant;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double each = c.hasBoundedWidth ? (c.maxWidth / 5).clamp(size + 8, 48.0) : 48.0;
        return Semantics(
          explicitChildNodes: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 1; i <= 5; i++)
                Semantics(
                  label: ratingFaceLabel(i),
                  button: true,
                  selected: vote == i,
                  onTapHint: vote == i && onClear != null ? 'Clear your vote' : null,
                  excludeSemantics: true,
                  child: SizedBox(
                    width: each,
                    height: 48,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => vote == i && onClear != null ? onClear!() : onVote(i),
                        child: Center(
                          child: Icon(
                            ratingFaces[i - 1],
                            key: ValueKey<String>('vote-face-$i'),
                            color: vote == null || vote == i ? ratingFaceColors[i - 1] : off,
                            size: size,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
