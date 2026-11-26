// 1.0.13 store readiness (Play UGC policy, App Store 1.2 and 5.1.2): the shared pieces every screen with other
// people's content (ideas, group recipes) or an advanced features answer uses:
//   * showReportSheet: a reason, an optional note, Send -> reports/{id} (services/safety/safety.dart).
//   * confirmBlock: "Block (name)?" -> users/{me}/blocked/{them}; their ideas and shared recipes are hidden.
//   * ensureTermsAccepted: the Terms of Use, once per account, before the first idea post and the first group
//     create / join.
//   * ReportAnswerButton: the small "Report this answer" under an advanced features result.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../../services/agreements/agreements.dart';
import '../../services/cloud_services.dart';
import '../../services/safety/safety.dart';
import '../shell/providers.dart';
import 'legal_links.dart';
import 'messages.dart';

const String reportSent = 'Thanks. Reports are looked at within 24 hours.';
const String reportTitle = 'Report this';
const String reportAnswerLabel = 'Report this answer';

/// Asks for a reason (and an optional note), then sends the report. Answers true when it was sent.
Future<bool> showReportSheet(BuildContext context, Safety safety, ContentReport base, {String? title}) async {
  final (ReportReason, String)? got = await showModalBottomSheet<(ReportReason, String)>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (BuildContext ctx) => _ReportSheet(target: base.target, title: title ?? reportTitle),
  );
  if (got == null || !context.mounted) return false;
  try {
    await safety.report(base.withReason(got.$1, got.$2));
    if (context.mounted) showToast(context, reportSent);
    return true;
  } on SafetyProblem catch (e) {
    if (context.mounted) showToast(context, e.message);
    return false;
  }
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.target, required this.title});

  final ReportTarget target;
  final String title;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  ReportReason? _reason;
  final TextEditingController _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Semantics(header: true, child: Text(widget.title, style: text.headlineSmall)),
              const SizedBox(height: Spacing.xs),
              Text("What's wrong with it?", style: text.bodyMedium),
              RadioGroup<ReportReason>(
                groupValue: _reason,
                onChanged: (ReportReason? r) => setState(() => _reason = r),
                child: Column(
                  children: <Widget>[
                    for (final ReportReason r in ReportReason.forTarget(widget.target))
                      RadioListTile<ReportReason>(
                        key: ValueKey<String>('report-${r.wire}'),
                        value: r,
                        title: Text(r.label, style: text.bodyLarge),
                        contentPadding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ),
              TextField(
                controller: _note,
                maxLength: ReportLimits.note,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Anything else? (optional)'),
              ),
              const SizedBox(height: Spacing.sm),
              // An OverflowBar, not a Row: on a narrow phone the two buttons stack instead of overflowing.
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: Spacing.sm,
                overflowAlignment: OverflowBarAlignment.end,
                children: <Widget>[
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                  FilledButton(
                    key: const ValueKey<String>('report-send'),
                    onPressed: _reason == null ? null : () => Navigator.of(context).pop((_reason!, _note.text)),
                    child: const Text('Send report'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Block (name)?" then blocks. Answers true when they were blocked.
Future<bool> confirmBlock(BuildContext context, Safety safety, String uid, String name) async {
  final String who = name.trim().isEmpty ? 'this person' : name.trim();
  final bool? go = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text('Block $who?', style: Theme.of(ctx).textTheme.headlineSmall),
      content: Text(
        "You won't see their ideas or the recipes they share in your groups. They aren't told. You can unblock them "
        'in Settings > Blocked people.',
        style: Theme.of(ctx).textTheme.bodyMedium,
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
        TextButton(
          key: const ValueKey<String>('block-confirm'),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Block'),
        ),
      ],
    ),
  );
  if (!(go ?? false) || !context.mounted) return false;
  try {
    await safety.block(uid, who);
    if (context.mounted) showToast(context, 'Blocked. You won\'t see their ideas or shared recipes.');
    return true;
  } on SafetyProblem catch (e) {
    if (context.mounted) showToast(context, e.message);
    return false;
  }
}

const String termsTitle = 'Terms of Use';
const String termsSummary =
    'Ideas and shared recipes are seen by other people, so a few rules apply. Be kind. No hateful, sexual, violent, '
    'bullying or illegal content, and no spam. There is zero tolerance for objectionable content or abusive '
    'people: reports are looked at within 24 hours, and content that breaks these rules is removed and the person '
    'who posted it can be blocked from Coquina.';

/// The Terms of Use, once per account (kept on the phone and on the account). True = agreed (or agreed before).
Future<bool> ensureTermsAccepted(BuildContext context, CloudServices cloud) async {
  final String? uid = cloud.auth.signedInUser.value?.uid;
  if (uid == null) return false;
  if (await cloud.agreements.has(uid, Agreement.terms)) return true;
  if (!context.mounted) return false;
  final bool? yes = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => Consumer(
      builder: (BuildContext ctx, WidgetRef ref, _) => AlertDialog(
        title: Text(termsTitle, style: Theme.of(ctx).textTheme.headlineSmall),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(termsSummary, style: Theme.of(ctx).textTheme.bodyMedium),
              TextButton(
                onPressed: () => ref.read(platformActionsProvider).openUrl(LegalLinks.terms),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                child: const Text('Read the full Terms of Use'),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(
            key: const ValueKey<String>('terms-agree'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('I agree'),
          ),
        ],
      ),
    ),
  );
  if (!(yes ?? false)) return false;
  await cloud.agreements.record(uid, Agreement.terms);
  return true;
}

/// "Report this answer" under an advanced features result ([kind] = the server kind, [answer] = what it said).
class ReportAnswerButton extends ConsumerWidget {
  const ReportAnswerButton({super.key, required this.kind, required this.answer});

  final String kind;
  final String Function() answer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CloudServices cloud = ref.read(cloudServicesProvider);
    if (cloud.auth.signedInUser.value == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const ValueKey<String>('report-answer'),
        onPressed: () => unawaited(showReportSheet(
          context,
          cloud.safety,
          ContentReport(target: ReportTarget.aiAnswer, targetPath: 'ai/$kind', kind: kind, excerpt: answer()),
          title: reportAnswerLabel,
        )),
        icon: const Icon(Icons.flag_outlined, size: 18),
        label: Text(reportAnswerLabel, style: Theme.of(context).textTheme.labelMedium),
      ),
    );
  }
}
