// Todd's change (1.0.37, "Print a cookbook as a PDF"): Settings > Print a cookbook. A sheet (title, which recipes,
// photos or not), then a dialog while the PDF is made in another isolate, then the share sheet: print it, save it to
// Files / Drive, or send it. The PDF itself is services/export/cookbook_pdf.dart.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../../domain/model/models.dart';
import '../../services/export/cookbook_pdf.dart';
import '../../services/firebase/firebase_provider.dart';
import '../shell/providers.dart';

const String cookbookLabel = 'Print a cookbook';
const String cookbookBody = 'A PDF of your recipes, one to a page with photos, to print or share.';

/// Reads the app's own fonts for the PDF (Anton titles, Nunito Sans text).
typedef CookbookFontLoader = Future<CookbookFonts> Function();

Future<CookbookFonts> loadCookbookFonts() async {
  Future<Uint8List> read(String a) async {
    final ByteData d = await rootBundle.load(a);
    return d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes);
  }

  return CookbookFonts(
    title: await read('assets/fonts/anton_regular.ttf'),
    body: await read('assets/fonts/nunito_sans_regular.ttf'),
    bold: await read('assets/fonts/nunito_sans_bold.ttf'),
  );
}

final Provider<CookbookFontLoader> cookbookFontsProvider = Provider<CookbookFontLoader>((Ref ref) => loadCookbookFonts);

/// The sheet, then the PDF. Nothing is made when the sheet is closed.
Future<void> startCookbook(BuildContext context, WidgetRef ref) async {
  final List<Recipe> box = <Recipe>[
    for (final Recipe r in await ref.read(cloudServicesProvider).data.recipes.all())
      if (r.boxId == myBox) r,
  ];
  if (!context.mounted) return;
  final CookbookOptions? options = await showModalBottomSheet<CookbookOptions>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (BuildContext ctx) => CookbookSheet(box: box),
  );
  if (options == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (BuildContext ctx) => CookbookDialog(box: box, options: options),
  );
}

class CookbookSheet extends StatefulWidget {
  const CookbookSheet({super.key, required this.box});

  final List<Recipe> box;

  @override
  State<CookbookSheet> createState() => _CookbookSheetState();
}

class _CookbookSheetState extends State<CookbookSheet> {
  final TextEditingController _title = TextEditingController(text: 'Our cookbook');
  CookbookPick _pick = CookbookPick.all;
  String? _tag;
  bool _photos = true;

  late final List<String> _tags = () {
    final Map<String, String> byKey = <String, String>{};
    for (final Recipe r in widget.box) {
      for (final String t in r.tags) {
        final String k = t.trim().toLowerCase();
        if (k.isNotEmpty) byKey.putIfAbsent(k, () => t.trim());
      }
    }
    return byKey.values.toList()..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }();

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  CookbookOptions get _options => CookbookOptions(title: _title.text, pick: _pick, tag: _tag, photos: _photos);

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final int count = CookbookPdf.pick(widget.box, _options).length;
    Widget choice(CookbookPick pick, String label, String key) => RadioListTile<CookbookPick>(
          key: ValueKey<String>(key),
          contentPadding: EdgeInsets.zero,
          title: Text(label, style: text.bodyLarge),
          value: pick,
        );
    void picked(CookbookPick? v) => setState(() {
          _pick = v ?? CookbookPick.all;
          if (_pick == CookbookPick.tag) _tag ??= _tags.isEmpty ? null : _tags.first;
        });
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            Spacing.lg, 0, Spacing.lg, Spacing.lg + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(header: true, child: Text(cookbookLabel, style: text.headlineSmall)),
            const SizedBox(height: Spacing.sm),
            Text('A title page, a contents page, then each recipe on its own page.',
                style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: Spacing.md),
            TextField(
              key: const ValueKey<String>('cookbook-title'),
              controller: _title,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Title on the cover'),
              onChanged: (_) => setState(() {}),
            ),
            RadioGroup<CookbookPick>(
              groupValue: _pick,
              onChanged: picked,
              child: Column(children: <Widget>[
                choice(CookbookPick.all, 'All my recipes', 'cookbook-all'),
                choice(CookbookPick.favorites, 'Favorites', 'cookbook-favorites'),
                if (_tags.isNotEmpty) choice(CookbookPick.tag, 'Recipes with a tag', 'cookbook-tag'),
              ]),
            ),
            if (_pick == CookbookPick.tag && _tags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: Spacing.xl),
                child: DropdownButton<String>(
                  key: const ValueKey<String>('cookbook-tag-pick'),
                  isExpanded: true,
                  value: _tag,
                  items: <DropdownMenuItem<String>>[
                    for (final String t in _tags) DropdownMenuItem<String>(value: t, child: Text(t)),
                  ],
                  onChanged: (String? t) => setState(() => _tag = t),
                ),
              ),
            SwitchListTile(
              key: const ValueKey<String>('cookbook-photos'),
              contentPadding: EdgeInsets.zero,
              title: Text('Photos', style: text.bodyLarge),
              subtitle: const Text('The photos saved on this phone'),
              value: _photos,
              onChanged: (bool v) => setState(() => _photos = v),
            ),
            const SizedBox(height: Spacing.md),
            FilledButton(
              key: const ValueKey<String>('cookbook-go'),
              onPressed: count == 0 ? null : () => Navigator.of(context).pop(_options),
              child: Text(count == 0 ? 'No recipes to print' : count == 1 ? 'Make the PDF (1 recipe)' : 'Make the PDF ($count recipes)'),
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }
}

class CookbookDialog extends ConsumerStatefulWidget {
  const CookbookDialog({super.key, required this.box, required this.options});

  final List<Recipe> box;
  final CookbookOptions options;

  @override
  ConsumerState<CookbookDialog> createState() => _CookbookDialogState();
}

class _CookbookDialogState extends ConsumerState<CookbookDialog> {
  String? _path;
  bool _failed = false;
  late final int _count = CookbookPdf.pick(widget.box, widget.options).length;

  @override
  void initState() {
    super.initState();
    unawaited(_go());
  }

  Future<void> _go() async {
    try {
      final CookbookFonts fonts = await ref.read(cookbookFontsProvider)();
      final Directory dir = ref.read(appCacheDirProvider) ?? Directory.systemTemp;
      final String path = await CookbookPdf.write(
        recipes: CookbookPdf.pick(widget.box, widget.options),
        options: widget.options,
        fonts: fonts,
        dir: dir,
        now: ref.read(clockProvider)(),
        inPlace: FirebaseProvider.isUnderTests,
      );
      if (mounted) setState(() => _path = path);
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _share() async {
    final String? path = _path;
    if (path == null) return;
    await ref.read(platformActionsProvider).shareFile(path: path, mimeType: 'application/pdf', subject: widget.options.title);
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final String title;
    final List<Widget> body;
    final List<Widget> actions;
    if (_failed) {
      title = "Couldn't make the cookbook";
      body = <Widget>[Text('Something went wrong, so no PDF was made. Try again.', style: text.bodyMedium)];
      actions = <Widget>[TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))];
    } else if (_path != null) {
      title = 'Cookbook ready';
      body = <Widget>[
        Text(_count == 1 ? '1 recipe.' : '$_count recipes.', style: text.bodyMedium),
        const SizedBox(height: Spacing.sm),
        Text('Share it to print it, save it to your files, or send it.', style: text.bodyMedium),
      ];
      actions = <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        FilledButton.icon(
          key: const ValueKey<String>('cookbook-share'),
          onPressed: () => unawaited(_share()),
          icon: const Icon(Icons.ios_share_rounded),
          label: const Text('Share or print'),
        ),
      ];
    } else {
      title = 'Making your cookbook';
      body = <Widget>[
        Text(_count == 1 ? '1 recipe' : '$_count recipes', style: text.bodyMedium),
        const SizedBox(height: Spacing.md),
        const LinearProgressIndicator(),
      ];
      actions = const <Widget>[];
    }
    return PopScope(
      canPop: _path != null || _failed,
      child: AlertDialog(
        title: Text(title, style: text.headlineSmall),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: body),
        actions: actions,
      ),
    );
  }
}
