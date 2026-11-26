// Todd's change (1.0.10): the ideas board. Top (most votes) and Newest; post an idea; one vote each, tap again to take
// it back; first names only. Todd can set a status or hide an idea. A note says votes help, but Todd decides.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../services/cloud_services.dart';
import '../../services/ideas/ideas.dart';
import '../../services/safety/safety.dart';
import '../add/form_fields.dart';
import '../common/messages.dart';
import '../common/safety_ui.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';

/// Todd decides on the board (his verified Google account; the rules check the same).
bool isIdeaAdmin(AuthUser? u) => u?.email == 'todd@bluegrass.digital';

class IdeasScreen extends ConsumerStatefulWidget {
  const IdeasScreen({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  ConsumerState<IdeasScreen> createState() => _IdeasScreenState();
}

class _IdeasScreenState extends ConsumerState<IdeasScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final IdeasRemote _ideas = ref.read(ideasRemoteProvider);
  bool _newest = false;
  Set<String> _mine = const <String>{};
  final Set<String> _busy = <String>{};
  StreamSubscription<List<Idea>>? _sub;
  List<Idea>? _list;
  String? _forUid;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _follow(_cloud.auth.signedInUser.value);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _follow(AuthUser? user) {
    if (user?.uid == _forUid && _sub != null) return;
    _forUid = user?.uid;
    unawaited(_sub?.cancel());
    _sub = null;
    _list = null;
    if (user == null) return;
    _sub = _ideas.watch(all: isIdeaAdmin(user)).listen((List<Idea> l) async {
      final Set<String> mine = await _ideas.votedFor(user.uid, l.map((Idea i) => i.id));
      if (!mounted) return;
      setState(() {
        _list = l;
        _mine = mine;
        _problem = null;
      });
    }, onError: (Object _) {
      if (mounted) setState(() => _problem = "Couldn't load the ideas just now.");
    });
  }

  Future<void> _vote(AuthUser user, Idea idea) async {
    if (_busy.contains(idea.id)) return;
    final bool on = !_mine.contains(idea.id);
    setState(() {
      _busy.add(idea.id);
      _mine = on ? <String>{..._mine, idea.id} : (Set<String>.of(_mine)..remove(idea.id));
    });
    try {
      await _ideas.vote(user.uid, idea.id, on: on);
    } on IdeaProblem catch (e) {
      if (mounted) {
        setState(() => _mine = on ? (Set<String>.of(_mine)..remove(idea.id)) : <String>{..._mine, idea.id});
        showToast(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _busy.remove(idea.id));
    }
  }

  Future<void> _post(AuthUser user) async {
    // 1.0.13 (UGC): the Terms of Use once, before the first post.
    if (!await ensureTermsAccepted(context, _cloud) || !mounted) return;
    final (String, String)? got = await showDialog<(String, String)>(context: context, builder: (_) => const _PostDialog());
    if (got == null || !mounted) return;
    try {
      await _ideas.post(uid: user.uid, firstName: IdeaLimits.firstName(user.displayName), title: got.$1, detail: got.$2);
      if (mounted) showToast(context, 'Posted. Thanks for the idea!');
    } on IdeaProblem catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  /// 1.0.13 (UGC): Report or Block, on someone else's idea.
  Future<void> _more(Idea idea) async {
    final String? pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              key: const ValueKey<String>('idea-report'),
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Report this idea'),
              onTap: () => Navigator.of(ctx).pop('report'),
            ),
            ListTile(
              key: const ValueKey<String>('idea-block'),
              leading: const Icon(Icons.block_rounded),
              title: Text('Block ${idea.firstName}'),
              onTap: () => Navigator.of(ctx).pop('block'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (pick == 'report') {
      await showReportSheet(context, _cloud.safety,
          ContentReport(target: ReportTarget.idea, targetPath: 'ideas/${idea.id}', targetOwnerUid: idea.uid,
              excerpt: '${idea.title}\n${idea.detail}'),
          title: 'Report this idea');
    } else if (pick == 'block') {
      await confirmBlock(context, _cloud.safety, idea.uid, idea.firstName);
    }
  }

  Future<void> _admin(Idea idea) async {
    final Object? pick = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(title: Text(idea.title, style: Theme.of(ctx).textTheme.titleMedium)),
              for (final IdeaStatus s in IdeaStatus.values)
                ListTile(
                  leading: Icon(s == idea.status ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded),
                  title: Text(s.label),
                  onTap: () => Navigator.of(ctx).pop(s),
                ),
              ListTile(
                leading: Icon(idea.hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                title: Text(idea.hidden ? 'Show on the board' : 'Hide from the board'),
                onTap: () => Navigator.of(ctx).pop(!idea.hidden),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      if (pick is IdeaStatus) await _ideas.setStatus(idea.id, pick);
      if (pick is bool) await _ideas.setHidden(idea.id, pick);
    } on Object {
      if (mounted) showToast(context, "Couldn't change that just now.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return StateFlowBuilder<Map<String, String>>(
      flow: _cloud.safety.blocked,
      builder: (BuildContext context, Map<String, String> blocked) => StateFlowBuilder<AuthUser?>(
      flow: _cloud.auth.signedInUser,
      builder: (BuildContext context, AuthUser? user) {
        _follow(user);
        // 1.0.13 (UGC): a blocked person's ideas are hidden (Todd still sees everything, to moderate).
        final List<Idea> shown = IdeaLimits.sorted(
            (_list ?? const <Idea>[]).where((Idea i) => isIdeaAdmin(user) || !blocked.containsKey(i.uid)),
            newest: _newest);
        final bool admin = isIdeaAdmin(user);
        return Scaffold(
          backgroundColor: scheme.surface,
          floatingActionButton: user == null
              ? null
              : FloatingActionButton.extended(
                  heroTag: null,
                  onPressed: () => unawaited(_post(user)),
                  icon: const Icon(Icons.lightbulb_outline_rounded),
                  label: const Text('Share an idea'),
                ),
          body: Column(
            children: <Widget>[
              SubTopBar(title: 'Ideas', onNav: widget.onBack),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.fabClearance),
                  children: <Widget>[
                    const NoteCard(
                      icon: Icons.how_to_vote_rounded,
                      bold: 'Vote for what you want most.',
                      text: "Votes help Todd see what matters to you, but they don't decide what gets built: he does.",
                    ),
                    const SizedBox(height: Spacing.sm),
                    if (user == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
                        child: Text('Sign in (Settings) to see the ideas, vote and share your own.',
                            textAlign: TextAlign.center, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                      )
                    else ...<Widget>[
                      Segmented(
                        options: const <String>['Top', 'Newest'],
                        selected: _newest ? 1 : 0,
                        onSelect: (int i) => setState(() => _newest = i == 1),
                      ),
                      if (_problem != null)
                        Padding(padding: const EdgeInsets.only(top: Spacing.md), child: Text(_problem!, style: text.bodyMedium)),
                      if (_list != null && shown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: Spacing.xl),
                          child: Text('No ideas yet. Be the first: tap Share an idea.',
                              textAlign: TextAlign.center, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                        ),
                      for (final Idea i in shown)
                        _IdeaRow(
                          key: ValueKey<String>('idea-${i.id}'),
                          idea: i,
                          voted: _mine.contains(i.id),
                          busy: _busy.contains(i.id),
                          onVote: () => unawaited(_vote(user, i)),
                          onAdmin: admin ? () => unawaited(_admin(i)) : null,
                          onMore: i.uid == user.uid ? null : () => unawaited(_more(i)),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
      ),
    );
  }
}

class _IdeaRow extends StatelessWidget {
  const _IdeaRow(
      {super.key, required this.idea, required this.voted, required this.busy, required this.onVote, this.onAdmin, this.onMore});

  final Idea idea;
  final bool voted;
  final bool busy;
  final VoidCallback onVote;
  final VoidCallback? onAdmin;

  /// 1.0.13: Report / Block (someone else's idea).
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return InkWell(
      onLongPress: onAdmin,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Semantics(
              button: true,
              selected: voted,
              label: voted ? 'Take back your vote for ${idea.title}' : 'Vote for ${idea.title}',
              excludeSemantics: true,
              child: InkWell(
                key: ValueKey<String>('vote-${idea.id}'),
                onTap: busy ? null : onVote,
                borderRadius: Radii.card,
                child: Container(
                  width: 56,
                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                  decoration: BoxDecoration(
                    color: voted ? scheme.primaryContainer : scheme.surfaceContainerLow,
                    borderRadius: Radii.card,
                    border: Border.all(color: voted ? scheme.primary : scheme.outlineVariant),
                  ),
                  child: Column(
                    children: <Widget>[
                      Icon(Icons.keyboard_arrow_up_rounded, color: voted ? scheme.primary : scheme.onSurfaceVariant),
                      Text('${idea.votes}', style: text.titleMedium!.copyWith(color: voted ? scheme.primary : scheme.onSurface)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: Spacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(idea.title, style: text.bodyLarge!.copyWith(fontWeight: FontWeight.w600)),
                  if (idea.detail.isNotEmpty)
                    Text(idea.detail, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: Spacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(idea.firstName, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      if (idea.status != IdeaStatus.fresh)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(99)),
                          child: Text(idea.status.label, style: text.labelSmall!.copyWith(color: scheme.onSecondaryContainer)),
                        ),
                      if (idea.hidden) Text('Hidden', style: text.labelSmall!.copyWith(color: scheme.error)),
                    ],
                  ),
                ],
              ),
            ),
            if (onMore != null)
              IconButton(
                key: ValueKey<String>('idea-more-${idea.id}'),
                tooltip: 'Report or block',
                onPressed: onMore,
                icon: Icon(Icons.more_vert_rounded, color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

class _PostDialog extends StatefulWidget {
  const _PostDialog();

  @override
  State<_PostDialog> createState() => _PostDialogState();
}

class _PostDialogState extends State<_PostDialog> {
  String _title = '';
  String _detail = '';

  @override
  Widget build(BuildContext context) {
    final String? problem = _title.trim().isEmpty ? null : IdeaLimits.problem(_title, _detail);
    final bool ok = _title.trim().length >= IdeaLimits.titleMin && problem == null;
    return AlertDialog(
      title: Text('Share an idea', style: Theme.of(context).textTheme.headlineSmall),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SyncedTextField(
              value: _title,
              onChanged: (String t) => setState(() => _title = t),
              label: 'Your idea',
              placeholder: 'Dark mode for Cook mode',
              autofocus: true,
            ),
            const SizedBox(height: Spacing.sm),
            SyncedTextField(
              value: _detail,
              onChanged: (String t) => setState(() => _detail = t),
              label: 'More detail (optional)',
              singleLine: false,
              minLines: 2,
            ),
            if (problem != null)
              Padding(padding: const EdgeInsets.only(top: Spacing.xs), child: Text(problem, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: Spacing.xs),
            Text('Everyone signed in sees it, with your first name.', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: ok ? () => Navigator.of(context).pop((_title, _detail)) : null, child: const Text('Post')),
      ],
    );
  }
}
