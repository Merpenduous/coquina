// Port of ui/groups/GroupDetailScreen.kt: one group: Cook Together (host starts, cooks join), invite code + share,
// members (owner removes), rename (owner), leave / delete.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/family/family.dart' show FamilyMember;
import '../../domain/groups/groups.dart';
import '../../domain/model/models.dart';
import '../../domain/safety/content_filter.dart';
import '../../services/cloud_services.dart';
import '../common/platform_actions.dart';
import '../common/state_flow_builder.dart';
import '../cooktogether/cook_together_parts.dart';
import '../shell/providers.dart';
import 'group_parts.dart';

class GroupDetailScreen extends ConsumerStatefulWidget {
  const GroupDetailScreen({
    super.key,
    required this.groupId,
    required this.onBack,
    this.onOpenCookHost,
    this.onJoinCooking,
  });

  final String groupId;
  final VoidCallback onBack;

  /// Cook Together: the host opens their session's progress view (also right after starting one).
  final void Function(String groupId, String sessionId)? onOpenCookHost;

  /// Cook Together: a cook joins the running session (Cook mode on its recipe).
  final void Function(String groupId, String sessionId)? onJoinCooking;

  @override
  ConsumerState<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends ConsumerState<GroupDetailScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  String? _message;
  bool _renaming = false;
  String? _renameError;

  Future<void> _run(Future<GroupResult> Function() action, {void Function(GroupResultOk ok)? after}) async {
    final GroupResult r = await action();
    if (!mounted) return;
    switch (r) {
      case GroupResultOk(:final String? message):
        if (message != null) setState(() => _message = message);
        after?.call(r);
      case GroupResultFailed(:final String message):
        setState(() => _message = message);
      case GroupResultNeedsSignIn():
        setState(() => _message = GroupResult.signInMessage);
    }
  }

  /// Feedback syz3YiYaQNFzoDTlE0xQ ("no button which allowed for sharing within the app"): share several of your
  /// recipes from the group's own page. Recipes already in the group are left out of the list.
  Future<void> _shareMany(Group g) async {
    final Set<String> inGroup = <String>{
      for (final GroupRecipe r in await _cloud.groups
          .recipes(widget.groupId)
          .first
          .timeout(const Duration(seconds: 3), onTimeout: () => const <GroupRecipe>[])) r.id,
    };
    final List<Recipe> mine = <Recipe>[
      for (final Recipe r in await _cloud.data.recipes.all())
        if (!inGroup.contains(r.id)) r,
    ]..sort((Recipe a, Recipe b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    if (!mounted) return;
    final List<Recipe>? picked = await showDialog<List<Recipe>>(
      context: context,
      builder: (BuildContext context) => ShareRecipesDialog(groupName: g.name, recipes: mine),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    for (final Recipe r in picked) {
      final GroupResult res = await _cloud.groups.shareRecipe(widget.groupId, r);
      if (res is! GroupResultOk) {
        await _run(() async => res);
        return;
      }
    }
    if (mounted) {
      setState(() => _message = 'Shared ${picked.length} recipe${picked.length == 1 ? '' : 's'} with "${g.name}".');
    }
  }

  /// App 1.0.43: pick someone you share another group or a family with; they get the invite in their Groups tab.
  Future<void> _inviteKnown(Group g) async {
    final List<(String, String)> family = <(String, String)>[
      for (final FamilyMember m in _cloud.family?.family.value?.members ?? const <FamilyMember>[]) (m.uid, m.name),
    ];
    final List<(String, String)> people = _cloud.groups.invitable(widget.groupId, family: family);
    final (String, String)? who = await showDialog<(String, String)>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('Invite to ${g.name}'),
        content: SizedBox(
          width: double.maxFinite,
          child: people.isEmpty
              ? const Text('People you share another group or a family with show here. To invite someone else, '
                  'use Share invite to send them the link.')
              : ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    for (final (String u, String name) in people)
                      ListTile(
                        key: ValueKey<String>('invite-$u'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.person_rounded),
                        title: Text(name),
                        onTap: () => Navigator.of(context).pop((u, name)),
                      ),
                  ],
                ),
        ),
        actions: <Widget>[TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
      ),
    );
    if (who == null || !mounted) return;
    await _run(() => _cloud.groups.inviteFriend(widget.groupId, who.$1, who.$2));
  }

  Future<void> _rename(String name) async {
    // 1.0.13 (UGC): every member sees the name.
    if (ContentFilter.flags(name)) {
      setState(() => _renameError = ContentFilter.message);
      return;
    }
    final GroupResult r = await _cloud.groups.rename(widget.groupId, name);
    if (!mounted) return;
    setState(() {
      switch (r) {
        case GroupResultOk():
          _renaming = false;
        case GroupResultFailed(:final String message):
          _renameError = message;
        case GroupResultNeedsSignIn():
          _renameError = GroupResult.signInMessage;
      }
    });
  }

  Future<void> _confirmLeave(Group g, bool deleting) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(deleting ? 'Delete ${g.name}?' : 'Leave ${g.name}?', style: t.headlineSmall),
        content: Text(
          deleting
              ? 'The group and its shared box go away. Your own recipes stay in My box.'
              : "You'll stop seeing its shared box. Your own recipes stay in My box.",
          style: t.bodyMedium,
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(deleting ? 'Delete' : 'Leave')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
        ],
      ),
    );
    if (yes ?? false) await _run(() => _cloud.groups.leave(widget.groupId), after: (_) => widget.onBack());
  }

  Future<void> _confirmRemove(Group g, String uid) async {
    final TextTheme t = Theme.of(context).textTheme;
    final String name = g.member(uid)?.name ?? 'them';
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Remove $name?', style: t.headlineSmall),
        content: Text("They'll stop seeing the group's box. They can rejoin only with a new invite code.", style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Remove')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
        ],
      ),
    );
    if (yes ?? false) await _run(() => _cloud.groups.removeMember(widget.groupId, uid));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return StateFlowBuilder<AuthUser?>(
      flow: _cloud.auth.signedInUser,
      builder: (BuildContext context, AuthUser? user) => StreamValue<Group?>(
        stream: () => _cloud.groups.observeGroup(widget.groupId),
        initial: _cloud.groups.group(widget.groupId),
        builder: (BuildContext context, Group? g) => Material(
          color: scheme.surface,
          child: Column(
            children: <Widget>[
              SubTopBar(
                title: g?.name ?? 'Group',
                onNav: widget.onBack,
                actions: <Widget>[
                  if (g != null && g.isOwner(user?.uid))
                    IconButton(
                      onPressed: () => setState(() {
                        _renameError = null;
                        _renaming = true;
                      }),
                      icon: const Icon(Icons.edit_rounded, semanticLabel: 'Rename group'),
                    ),
                ],
              ),
              Expanded(child: g == null ? _gone(context) : _content(context, g, user)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _gone(BuildContext context) => Padding(
        padding: const EdgeInsets.all(Spacing.xl),
        child: Column(
          children: <Widget>[
            Text(
              _message ?? "This group isn't on this phone any more.",
              style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Theme.of(context).colorScheme.onSurface),
            ),
            const SizedBox(height: Spacing.lg),
            OutlinePillButton('Back', onPressed: widget.onBack),
          ],
        ),
      );

  Widget _content(BuildContext context, Group g, AuthUser? user) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final TextStyle small = text.bodySmall!.copyWith(color: scheme.onSurfaceVariant);
    final bool isOwner = g.isOwner(user?.uid);
    final String? code = g.inviteCode;
    final bool alone = !g.members.any((GroupMember it) => it.uid != user?.uid);
    final List<Widget> items = <Widget>[
      if (_message != null) NoteCard(icon: Icons.info_rounded, bold: '', text: _message!),
      if (_renaming)
        TextFieldForm(
          title: 'Rename group',
          label: 'Group name',
          confirm: 'Save',
          initial: g.name,
          error: _renameError,
          onConfirm: (String name) => unawaited(_rename(name)),
          onDismiss: () => setState(() => _renaming = false),
        ),
      // Group > Cook Together > recipe: near the top, before invites and members.
      CookTogetherGroupSection(
        cloud: _cloud,
        group: g,
        myUid: user?.uid,
        onOpenHost: widget.onOpenCookHost ?? (String _, String _) {},
        onJoin: widget.onJoinCooking ?? (String _, String _) {},
      ),
      Padding(
        padding: const EdgeInsets.only(top: Spacing.md),
        child: Semantics(header: true, child: const CategoryHeading('Invite people')),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (code != null && g.inviteValid(_cloud.data.clock())) ...<Widget>[
            Text('Invite code', style: small),
            const SizedBox(height: Spacing.sm),
            Text(InviteCodes.display(code), style: text.headlineMedium!.copyWith(color: scheme.onSurface)),
            const SizedBox(height: Spacing.sm),
            Text(
              'Send the link, or have them open Coquina > Groups > Join with a code. Codes work for '
              '${InviteCodes.expiryDays} days.',
              style: small,
            ),
            const SizedBox(height: Spacing.sm),
            PrimaryPillButton('Share invite', onPressed: () => shareInvite(_platform, g), icon: Icons.share_rounded),
            const SizedBox(height: Spacing.sm),
            // Feedback rn6tEHKwllnbVmHG5yrd: invite someone already in Coquina, inside the app.
            OutlinePillButton(
              'Invite someone you know',
              key: const ValueKey<String>('group-invite-known'),
              onPressed: () => unawaited(_inviteKnown(g)),
              icon: Icons.person_add_rounded,
            ),
          ] else
            NoteCard(
              icon: Icons.info_rounded,
              bold: 'No working code.',
              text: isOwner ? 'Make a new one to invite people.' : 'Ask the owner for a new code.',
              tone: NoteTone.warn,
            ),
          if (isOwner) ...<Widget>[
            const SizedBox(height: Spacing.sm),
            OutlinePillButton(
              'New code',
              onPressed: () => unawaited(_run(() => _cloud.groups.regenerateInvite(widget.groupId))),
              icon: Icons.refresh_rounded,
            ),
          ],
        ],
      ),
      Padding(
        padding: const EdgeInsets.only(top: Spacing.md),
        child: Semantics(header: true, child: const CategoryHeading('Members')),
      ),
      for (final GroupMember m in g.sortedMembers)
        _MemberRow(
          key: ValueKey<String>('member-${m.uid}'),
          member: m,
          isMe: m.uid == user?.uid,
          canRemove: isOwner && m.uid != user?.uid,
          onRemove: () => unawaited(_confirmRemove(g, m.uid)),
        ),
      StreamValue<int>(
        stream: () => _cloud.groups.recipes(widget.groupId).map((List<GroupRecipe> l) => l.length),
        initial: 0,
        builder: (BuildContext context, int n) => Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Text(
            switch (n) {
              0 => 'No recipes shared yet. Tap Share recipes to add some of yours.',
              1 => '1 recipe in the group box (Recipes tab > ${g.name}).',
              _ => '$n recipes in the group box (Recipes tab > ${g.name}).',
            },
            style: small,
          ),
        ),
      ),
      PrimaryPillButton(
        'Share recipes',
        key: const ValueKey<String>('group-share-recipes'),
        onPressed: () => unawaited(_shareMany(g)),
        icon: Icons.library_add_rounded,
      ),
      Padding(
        padding: const EdgeInsets.only(top: Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            OutlinePillButton(
              isOwner && alone ? 'Delete group' : 'Leave group',
              onPressed: () => unawaited(_confirmLeave(g, isOwner)),
              icon: Icons.exit_to_app_rounded,
              enabled: !isOwner || alone,
            ),
            if (isOwner && !alone)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text('You own this group. Remove the other members before deleting it.', style: small),
              ),
          ],
        ),
      ),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xl),
      children: <Widget>[
        for (int i = 0; i < items.length; i++) ...<Widget>[if (i > 0) const SizedBox(height: Spacing.sm), items[i]],
      ],
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({super.key, required this.member, required this.isMe, required this.canRemove, required this.onRemove});

  final GroupMember member;
  final bool isMe;
  final bool canRemove;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: <Widget>[
          GroupTile(member.name),
          const SizedBox(width: Spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  isMe ? '${member.name} (you)' : member.name,
                  style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
                ),
                Text(
                  member.role == GroupRole.owner ? 'Owner' : 'Member',
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (canRemove) ...<Widget>[
            const SizedBox(width: Spacing.md),
            TextButton(onPressed: onRemove, child: const Text('Remove')),
          ],
        ],
      ),
    );
  }
}

/// Pick recipes of yours to share with a group (Select all, then Share N).
class ShareRecipesDialog extends StatefulWidget {
  const ShareRecipesDialog({super.key, required this.groupName, required this.recipes});

  final String groupName;
  final List<Recipe> recipes;

  @override
  State<ShareRecipesDialog> createState() => _ShareRecipesDialogState();
}

class _ShareRecipesDialogState extends State<ShareRecipesDialog> {
  final Set<String> _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final bool all = widget.recipes.isNotEmpty && _picked.length == widget.recipes.length;
    final int n = _picked.length;
    return AlertDialog(
      title: Text('Share with ${widget.groupName}'),
      content: SizedBox(
        width: double.maxFinite,
        child: widget.recipes.isEmpty
            ? const Text('Every recipe of yours is already in this group.')
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  CheckboxListTile(
                    key: const ValueKey<String>('share-all'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Select all'),
                    value: all,
                    onChanged: (bool? on) => setState(() {
                      _picked.clear();
                      if (on ?? false) _picked.addAll(widget.recipes.map((Recipe r) => r.id));
                    }),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final Recipe r in widget.recipes)
                          CheckboxListTile(
                            key: ValueKey<String>('share-${r.id}'),
                            contentPadding: EdgeInsets.zero,
                            title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                            value: _picked.contains(r.id),
                            onChanged: (bool? on) =>
                                setState(() => (on ?? false) ? _picked.add(r.id) : _picked.remove(r.id)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(
          key: const ValueKey<String>('share-picked'),
          onPressed: n == 0
              ? null
              : () => Navigator.of(context).pop(<Recipe>[for (final Recipe r in widget.recipes) if (_picked.contains(r.id)) r]),
          child: Text(n == 0 ? 'Share' : 'Share $n'),
        ),
      ],
    );
  }
}
