// Todd's change (1.0.10): the ideas board. Top (most votes) and Newest; post an idea; one vote each, tap again to take
// it back; first names only. Todd can set a status or hide an idea. A note says votes help, but Todd decides.
// Todd's change (1.0.22): up and down arrows with the net score between them; one vote each (the same arrow again
// clears it, the other switches it); Top sorts by score. Hidden ideas (Todd sees them) take no votes.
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
  /// Todd's change (1.0.22): idea id -> my vote (1 up, -1 down); no entry = no vote.
  Map<String, int> _mine = const <String, int>{};
  final Set<String> _busy = <String>{};
  StreamSubscription<List<Idea>>? _sub;
  StreamSubscription<List<Idea>>? _mineSub;
  List<Idea>? _list;

  /// Todd's change (moderation): my own ideas that wait for review (hidden from everyone else).
  List<Idea> _waiting = const <Idea>[];

  /// Todd's Review ideas filter: only the ideas waiting for (or held for) review, and the rejected ones.
  bool _review = false;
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
    unawaited(_mineSub?.cancel());
    super.dispose();
  }

  void _follow(AuthUser? user) {
    if (user?.uid == _forUid && _sub != null) return;
    _forUid = user?.uid;
    unawaited(_sub?.cancel());
    unawaited(_mineSub?.cancel());
    _sub = null;
    _mineSub = null;
    _list = null;
    _waiting = const <Idea>[];
    if (user == null) return;
    if (!isIdeaAdmin(user)) {
      _mineSub = _ideas.watchMine(user.uid).listen((List<Idea> l) {
        if (mounted) setState(() => _waiting = <Idea>[for (final Idea i in l) if (i.hidden && i.awaitingReview) i]);
      }, onError: (Object _) {});
    }
    _sub = _ideas.watch(all: isIdeaAdmin(user)).listen((List<Idea> l) async {
      final Map<String, int> mine = await _ideas.myVotes(user.uid, l.map((Idea i) => i.id));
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

  /// Todd's change (1.0.22): [tapped] is the arrow (1 up, -1 down).
  Future<void> _vote(AuthUser user, Idea idea, int tapped) async {
    if (_busy.contains(idea.id)) return;
    final int from = _mine[idea.id] ?? IdeaVote.none;
    final int to = IdeaVote.next(from, tapped);
    Map<String, int> withVote(int v) =>
        v == IdeaVote.none ? (Map<String, int>.of(_mine)..remove(idea.id)) : <String, int>{..._mine, idea.id: v};
    setState(() {
      _busy.add(idea.id);
      _mine = withVote(to);
    });
    try {
      await _ideas.vote(user.uid, idea, from: from, to: to);
    } on IdeaProblem catch (e) {
      if (mounted) {
        setState(() => _mine = withVote(from));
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
      // Todd's change (moderation): every new idea is checked before others see it.
      if (mounted) showToast(context, 'Thanks for the idea! Others see it once it has been reviewed (usually within a day).');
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
              // Todd's change (moderation): approve or reject an idea waiting for (or held for) review.
              if (idea.awaitingReview || idea.rejected) ...<Widget>[
                ListTile(
                  key: const ValueKey<String>('idea-approve'),
                  leading: const Icon(Icons.check_circle_outline_rounded),
                  title: const Text('Approve: show it to everyone'),
                  onTap: () => Navigator.of(ctx).pop('approve'),
                ),
                if (!idea.rejected)
                  ListTile(
                    key: const ValueKey<String>('idea-reject'),
                    leading: const Icon(Icons.cancel_outlined),
                    title: const Text('Reject: keep it hidden'),
                    onTap: () => Navigator.of(ctx).pop('reject'),
                  ),
              ],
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
      if (pick == 'approve' || pick == 'reject') await _ideas.moderate(idea.id, approve: pick == 'approve');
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
        final bool admin = isIdeaAdmin(user);
        final Set<String> listed = <String>{for (final Idea i in _list ?? const <Idea>[]) i.id};
        final List<Idea> shown = IdeaLimits.sorted(
            <Idea>[
              ...(_list ?? const <Idea>[]).where((Idea i) =>
                  (admin || !blocked.containsKey(i.uid)) && (!admin || !_review || i.awaitingReview || i.rejected)),
              // my own ideas waiting for review (not on the board yet)
              if (!admin) ..._waiting.where((Idea i) => !listed.contains(i.id)),
            ],
            newest: _newest || _review);
        final int toReview = admin ? (_list ?? const <Idea>[]).where((Idea i) => i.awaitingReview).length : 0;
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
                      // Todd's change (1.0.22): up and down votes.
                      bold: "Vote up what you want, down what you don't.",
                      // Todd's change (1.0.28): "Votes help us decide what gets built. Don't say Todd".
                      text: 'Votes help us decide what gets built.',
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
                      // Todd's change (moderation): Todd's Review ideas list.
                      if (admin)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilterChip(
                            key: const ValueKey<String>('ideas-review'),
                            label: Text('Review ideas ($toReview)'),
                            selected: _review,
                            onSelected: (bool on) => setState(() => _review = on),
                          ),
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
                          vote: _mine[i.id] ?? IdeaVote.none,
                          busy: _busy.contains(i.id),
                          // Todd's change (1.0.22): a hidden idea takes no votes (the rules refuse them).
                          onVote: i.hidden ? null : (int tapped) => unawaited(_vote(user, i, tapped)),
                          admin: admin,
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
  const _IdeaRow({
    super.key,
    required this.idea,
    required this.vote,
    required this.busy,
    required this.onVote,
    this.onAdmin,
    this.onMore,
    this.admin = false,
  });

  final Idea idea;

  /// Todd sees why an idea is hidden (waiting, held, rejected); its author sees "Waiting for review".
  final bool admin;

  /// Todd's change (1.0.22): my vote (1 up, -1 down, 0 none), and [onVote] gets the arrow tapped (null = no voting).
  final int vote;
  final bool busy;
  final void Function(int tapped)? onVote;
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
            // Todd's change (1.0.22): up arrow, net score, down arrow.
            Container(
              width: 56,
              decoration: BoxDecoration(
                color: vote == IdeaVote.none ? scheme.surfaceContainerLow : scheme.primaryContainer,
                borderRadius: Radii.card,
                border: Border.all(color: vote == IdeaVote.none ? scheme.outlineVariant : scheme.primary),
              ),
              child: Column(
                children: <Widget>[
                  _VoteArrow(idea: idea, arrow: IdeaVote.up, on: vote == IdeaVote.up, onTap: busy ? null : onVote),
                  Semantics(
                    label: 'Score ${idea.score}: ${idea.up} up, ${idea.down} down',
                    excludeSemantics: true,
                    child: Text(
                      '${idea.score}',
                      key: ValueKey<String>('score-${idea.id}'),
                      style: text.titleMedium!.copyWith(color: vote == IdeaVote.none ? scheme.onSurface : scheme.primary),
                    ),
                  ),
                  _VoteArrow(idea: idea, arrow: IdeaVote.down, on: vote == IdeaVote.down, onTap: busy ? null : onVote),
                ],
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
                      if (idea.hidden && idea.awaitingReview && !admin)
                        Text(ideaWaitingForReview,
                            key: ValueKey<String>('idea-waiting-${idea.id}'),
                            style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant))
                      else if (idea.hidden)
                        Text(
                          switch (idea.moderation) {
                            'pending' => 'Hidden: waiting for review',
                            'needs_human' => 'Hidden: needs your review',
                            'rejected' => 'Hidden: rejected',
                            _ => 'Hidden',
                          },
                          style: text.labelSmall!.copyWith(color: scheme.error),
                        ),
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

/// Todd's change (1.0.22): one arrow (up or down), a 56 x 48 tap area; coloured when it is my vote.
class _VoteArrow extends StatelessWidget {
  const _VoteArrow({required this.idea, required this.arrow, required this.on, required this.onTap});

  final Idea idea;
  final int arrow;
  final bool on;
  final void Function(int tapped)? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool up = arrow == IdeaVote.up;
    final String word = up ? 'up' : 'down';
    return Semantics(
      button: true,
      selected: on,
      enabled: onTap != null,
      label: on ? 'Take back your $word vote for ${idea.title}' : 'Vote $word ${idea.title}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey<String>('vote-$word-${idea.id}'),
        onTap: onTap == null ? null : () => onTap!(arrow),
        borderRadius: Radii.card,
        child: SizedBox(
          width: 56,
          height: 48,
          child: Icon(
            up ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
            size: 28,
            color: on ? scheme.primary : scheme.onSurfaceVariant,
          ),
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
