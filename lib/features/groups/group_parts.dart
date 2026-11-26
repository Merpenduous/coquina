// Port of ui/groups/GroupParts.kt (GroupVoteRow is in group_vote_row.dart).
//
// Fable-pass fixes (Todd: "fix all leftovers"):
//  * ShareToGroupButton: Kotlin's one tap shared straight into the only group, with no way back. Here every share is
//    confirmed in a dialog that names the group, and a recipe already in a group's box can be taken out again there
//    (GroupsRepository.unshareRecipe: allowed for its sharer and the group's owner, as the current rules allow).
//  * Copy uses the app's US spelling ("favorite", "Organize"), like the rest of the app.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../add/form_fields.dart';
import '../common/platform_actions.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';

/// A tappable group row: letter tile, name, "3 members · you own it".
class GroupRow extends StatelessWidget {
  const GroupRow({super.key, required this.group, required this.myUid, required this.onPressed, this.badge, this.trailing});

  final Group group;
  final String? myUid;
  final VoidCallback onPressed;

  /// Optional status line under the member count (the Groups tab puts "Cooking now" here).
  final Widget? badge;

  /// Phase 5d: an action at the end of the row (the share dialog's Share / Take out).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.sm),
      child: Semantics(
        button: true,
        onTapHint: 'Open group',
        child: Material(
          color: scheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(borderRadius: Radii.card, side: BorderSide(color: scheme.outlineVariant)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 10),
                child: Row(
                  children: <Widget>[
                    GroupTile(group.name),
                    const SizedBox(width: Spacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(group.name, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface)),
                          Text(memberLine(group, myUid), style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                          // The slot pads itself: an empty wrapper here would add a gap under every card.
                          ?badge,
                        ],
                      ),
                    ),
                    if (trailing != null) ...<Widget>[const SizedBox(width: Spacing.sm), trailing!],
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

class GroupTile extends StatelessWidget {
  const GroupTile(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) => Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: tileTintFor(context, name), borderRadius: Radii.thumb),
        child: Text(
          initialOf(name, 'G'),
          style: Theme.of(context).textTheme.titleLarge!.copyWith(color: Theme.of(context).colorScheme.onSurface),
        ),
      );
}

String memberLine(Group group, String? myUid) {
  final int n = group.members.length;
  final String people = '$n member${n == 1 ? '' : 's'}';
  return group.isOwner(myUid) ? '$people · you own it' : people;
}

/// A one-field form shown inline in the list (group name, invite code). Inline rather than a dialog: it keeps the
/// keyboard and the list together on small phones.
class TextFieldForm extends StatefulWidget {
  const TextFieldForm({
    super.key,
    required this.title,
    required this.label,
    required this.confirm,
    this.initial = '',
    this.help,
    this.error,
    this.busy = false,
    this.capitalization = TextCapitalization.sentences,
    required this.onConfirm,
    required this.onDismiss,
  });

  final String title;
  final String label;
  final String confirm;
  final String initial;
  final String? help;
  final String? error;
  final bool busy;
  final TextCapitalization capitalization;
  final ValueChanged<String> onConfirm;
  final VoidCallback onDismiss;

  @override
  State<TextFieldForm> createState() => _TextFieldFormState();
}

class _TextFieldFormState extends State<TextFieldForm> {
  late String _text = widget.initial;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: Radii.card,
          border: Border.all(color: scheme.outlineVariant),
        ),
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(widget.title, style: text.titleMedium!.copyWith(color: scheme.onSurface)),
            if (widget.help != null) ...<Widget>[
              const SizedBox(height: Spacing.sm),
              Text(widget.help!, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
            ],
            const SizedBox(height: Spacing.sm),
            SyncedTextField(
              value: _text,
              onChanged: (String t) => setState(() => _text = t),
              label: widget.label,
              isError: widget.error != null,
              capitalization: widget.capitalization,
              textInputAction: TextInputAction.done,
            ),
            if (widget.error != null) ...<Widget>[
              const SizedBox(height: Spacing.sm),
              Text(widget.error!, style: text.bodySmall!.copyWith(color: scheme.error)),
            ],
            const SizedBox(height: Spacing.sm),
            // An OverflowBar, not a Row: in the share pop-up (Todd's change 1.0.4) "Cancel" + "Create and share" is wider
            // than a dialog, and a Row painted the button outside it. Where both fit it lays out exactly as the Row did.
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              children: <Widget>[
                TextButton(onPressed: widget.onDismiss, child: const Text('Cancel')),
                TextButton(
                  onPressed: !widget.busy && _text.trim().isNotEmpty ? () => widget.onConfirm(_text) : null,
                  child: Text(widget.busy ? 'One moment…' : widget.confirm),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the share sheet with the invite link and the code to type.
void shareInvite(PlatformActions platform, Group group) {
  final String? code = group.inviteCode;
  if (code == null) return;
  unawaited(platform.shareText(subject: 'Join ${group.name} on Coquina', text: InviteCodes.shareText(group.name, code)));
}

/// Detail screen: "Share with a group". Nothing while signed out (milestone-1 look unchanged).
///
/// Fable-pass fix: one group or several, the tap opens a dialog naming the group(s) and each share is confirmed there;
/// a group whose box already has this recipe offers "Take out" instead (its sharer and the group's owner only).
///
/// Todd's change (1.0.4): "Share with friends pop-up should allow group create". Signed in with no group yet, the
/// button says "Share with friends" and its pop-up starts a group on the spot; with groups, the pop-up also offers
/// "New group". A group made there gets this recipe straight away and its invite can be sent from the message.
class ShareToGroupButton extends ConsumerStatefulWidget {
  const ShareToGroupButton({super.key, required this.recipe});

  final Recipe recipe;

  @override
  ConsumerState<ShareToGroupButton> createState() => _ShareToGroupButtonState();
}

class _ShareToGroupButtonState extends ConsumerState<ShareToGroupButton> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  String? _message;

  /// The group just made from the pop-up, for its "Send invite" button.
  Group? _madeGroup;

  Future<void> _pick(List<Group> groups, String? myUid) async {
    final _ShareChoice? choice = await showDialog<_ShareChoice>(
      context: context,
      builder: (BuildContext ctx) => _ShareDialog(cloud: _cloud, recipe: widget.recipe, groups: groups, myUid: myUid),
    );
    if (choice == null || !mounted) return;
    final Group? made = choice.made ? choice.group : null;
    final GroupResult r = choice.share
        ? await _cloud.groups.shareRecipe(choice.group.id, widget.recipe)
        : await _cloud.groups.unshareRecipe(choice.group.id, widget.recipe.id);
    if (!mounted) return;
    setState(() {
      _message = switch (r) {
        GroupResultOk(:final String? message) => made == null
            ? message
            : '${message ?? 'Shared with "${made.name}"'}. Invite people with the code '
                '${InviteCodes.display(made.inviteCode ?? '')}.',
        GroupResultFailed(:final String message) => message,
        GroupResultNeedsSignIn() => GroupResult.signInMessage,
      };
      _madeGroup = r is GroupResultOk ? made : null;
    });
  }

  @override
  Widget build(BuildContext context) => StateFlowBuilder<AuthUser?>(
        flow: _cloud.auth.signedInUser,
        builder: (BuildContext context, AuthUser? user) => StateFlowBuilder<List<Group>>(
          flow: _cloud.groups.groups,
          builder: (BuildContext context, List<Group> groups) {
            if (user == null) return const SizedBox.shrink();
            final ColorScheme scheme = Theme.of(context).colorScheme;
            final Group? made = _madeGroup;
            return Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                OutlinePillButton(
                  switch (groups.length) {
                    0 => 'Share with friends',
                    1 => 'Share with ${groups.first.name}',
                    _ => 'Share with a group',
                  },
                  onPressed: () => unawaited(_pick(groups, user.uid)),
                  icon: Icons.groups_rounded,
                ),
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.xs),
                    child: Text(_message!, style: Theme.of(context).textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                if (made != null && made.inviteCode != null)
                  TextButton.icon(
                    onPressed: () => shareInvite(ref.read(platformActionsProvider), made),
                    icon: const Icon(Icons.ios_share_rounded, size: 18),
                    label: const Text('Send invite'),
                  ),
              ],
              ),
            );
          },
        ),
      );
}

class _ShareChoice {
  const _ShareChoice(this.group, {required this.share, this.made = false});

  final Group group;
  final bool share;

  /// Made in the pop-up just now (Todd's change 1.0.4).
  final bool made;
}

class _ShareDialog extends StatefulWidget {
  const _ShareDialog({required this.cloud, required this.recipe, required this.groups, required this.myUid});

  final CloudServices cloud;
  final Recipe recipe;
  final List<Group> groups;
  final String? myUid;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  /// No group yet: the pop-up opens on the new-group form.
  late bool _creating = widget.groups.isEmpty;
  bool _busy = false;
  String? _error;

  Future<void> _create(String name) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final GroupResult r = await widget.cloud.groups.create(name);
    if (!mounted) return;
    switch (r) {
      case GroupResultOk(:final Group? group) when group != null:
        Navigator.of(context).pop(_ShareChoice(group, share: true, made: true));
        return;
      case GroupResultOk():
        _error = "Couldn't make the group. Please try again.";
      case GroupResultFailed(:final String message):
        _error = message;
      case GroupResultNeedsSignIn():
        _error = GroupResult.signInMessage;
    }
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final List<Group> groups = widget.groups;
    final CloudServices cloud = widget.cloud;
    final Recipe recipe = widget.recipe;
    final String? myUid = widget.myUid;
    return AlertDialog(
      title: Text(
        switch (groups.length) {
          0 => 'Share with friends',
          1 => 'Share with ${groups.first.name}?',
          _ => 'Share with which group?',
        },
        style: text.headlineSmall,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              groups.isEmpty
                  ? 'Start a group for family or friends. It gets a copy of this recipe, and you can invite people '
                      'with a code. Your favorite, notes and rating stay yours.'
                  : 'The group gets a copy. Your favorite, notes and rating stay yours.',
              style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
            ),
            for (final Group g in groups)
              StreamBuilder<List<GroupRecipe>>(
                stream: cloud.groups.recipes(g.id),
                builder: (BuildContext context, AsyncSnapshot<List<GroupRecipe>> snap) {
                  final GroupRecipe? there =
                      (snap.data ?? const <GroupRecipe>[]).where((GroupRecipe it) => it.id == recipe.id).firstOrNull;
                  final bool canTakeOut = there != null && (there.ownerUid == myUid || g.isOwner(myUid));
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      GroupRow(
                        group: g,
                        myUid: myUid,
                        onPressed: () => Navigator.of(context).pop(_ShareChoice(g, share: true)),
                        trailing: there == null
                            ? TextButton(
                                onPressed: () => Navigator.of(context).pop(_ShareChoice(g, share: true)),
                                child: const Text('Share'),
                              )
                            : (canTakeOut
                                ? TextButton(
                                    onPressed: () => Navigator.of(context).pop(_ShareChoice(g, share: false)),
                                    child: const Text('Take out'),
                                  )
                                : null),
                      ),
                      if (there != null)
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.xxs, left: Spacing.xs),
                          child: Text(
                            canTakeOut
                                ? 'Already in ${g.name}. Share again to update its copy.'
                                : 'Already in ${g.name}, shared by ${there.ownerName ?? 'a member'}.',
                            style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                    ],
                  );
                },
              ),
            const SizedBox(height: Spacing.sm),
            if (_creating)
              TextFieldForm(
                title: 'New group',
                label: 'Group name',
                confirm: 'Create and share',
                help: 'Like "Family" or "Supper Club". You can rename it later.',
                error: _error,
                busy: _busy,
                onConfirm: (String name) => unawaited(_create(name)),
                onDismiss: () => groups.isEmpty ? Navigator.of(context).pop() : setState(() => _creating = false),
              )
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _error = null;
                    _creating = true;
                  }),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('New group'),
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      ],
    );
  }
}

/// Kotlin `cleanNameError`.
String? cleanNameError(String name) => GroupNames.clean(name) == null ? 'Give the group a name.' : null;

/// Kotlin `name.firstOrNull()?.uppercase()` for a tile initial.
String initialOf(String name, String fallback) => name.isEmpty ? fallback : name.substring(0, 1).kotlinUppercase();
