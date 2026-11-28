// Todd's change (1.0.10): "Snap a recipe": a handwritten card or a cookbook page. Up to three photos (front and back,
// two pages), each can be turned and cropped. A cookbook page is read on the phone first (free) and, when the text is
// clean, laid out here with no advanced feature used; a handwritten card, or messy text, goes to advanced features
// (counts as 2 uses). Always ends on the check screen before anything is saved; the first photo becomes the recipe's
// own photo, the original.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/components.dart';
import '../../../design/spacing.dart';
import '../../../domain/cloud_contracts.dart';
import '../../../domain/misc.dart';
import '../../../domain/model/models.dart';
import '../../../domain/snap/snap.dart';
import '../../../services/cloud_services.dart';
import '../../../domain/advanced_feature.dart';
import '../../common/advanced_features.dart';
import '../../common/platform_actions.dart';
import '../../shell/providers.dart';
import '../drafts.dart';
import 'snap_photos.dart';

/// Todd's change (1.0.15): with Advanced features off there is no handwritten card (it needs them), only the cookbook
/// page read on the phone, and a page the phone can't lay out is not sent anywhere.
const String snapOfflineHint = 'Read on your phone, free. Up to 3 photos: two pages is fine.';
const String snapOfflineUnclear = "Couldn't read that clearly on your phone. Try a closer, brighter photo, or type it "
    'in with Write my own.';

class SnapScreen extends ConsumerStatefulWidget {
  const SnapScreen({super.key, required this.mode, required this.onBack, required this.onDraft});

  final SnapMode mode;
  final VoidCallback onBack;

  /// The check screen's draft key.
  final ValueChanged<String> onDraft;

  @override
  ConsumerState<SnapScreen> createState() => _SnapScreenState();
}

class _SnapScreenState extends ConsumerState<SnapScreen> {
  static const int maxPhotos = 3;
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final PlatformActions _platform = ref.read(platformActionsProvider);
  late final TextReader _reader = ref.read(textReaderProvider);
  late SnapMode _mode = widget.mode;
  final List<SnapPhoto> _photos = <SnapPhoto>[];
  bool _busy = false;
  String? _message;

  Future<void> _add({required bool camera}) async {
    final String? path = camera ? await _platform.takePhoto() : await _platform.pickPhoto();
    if (path == null || !mounted) return;
    setState(() {
      if (_photos.length < maxPhotos) _photos.add(SnapPhoto(path));
      _message = null;
    });
  }

  Future<void> _crop(int i) async {
    final List<double>? c = await showDialog<List<double>>(
      context: context,
      builder: (BuildContext ctx) => _CropDialog(photo: _photos[i]),
    );
    if (c != null && mounted) setState(() => _photos[i] = _photos[i].cropped(c));
  }

  Directory get _work {
    final Directory base = ref.read(appCacheDirProvider) ?? Directory.systemTemp;
    return Directory('${base.path}${Platform.pathSeparator}snap');
  }

  Future<void> _read() async {
    if (_photos.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _work.create(recursive: true);
      final String stamp = Ids.newId();
      final List<String> ready = <String>[];
      final List<String> texts = <String>[];
      for (int i = 0; i < _photos.length; i++) {
        final String out = '${_work.path}${Platform.pathSeparator}$stamp-$i.jpg';
        if (!await writeForReading(_photos[i], out)) continue;
        ready.add(out);
        final String? t = await _reader.read(out);
        if (t != null && t.trim().isNotEmpty) texts.add(t.trim());
      }
      if (ready.isEmpty) return _fail("Couldn't open those photos. Try taking them again.");
      final String text = texts.join('\n\n');
      // Todd's change (1.0.15): Advanced features off = the phone's reading only (a cookbook page); nothing is sent.
      final bool advanced = await _cloud.data.settings.advancedFeaturesEnabled.first;
      final SnapMode mode = advanced ? _mode : SnapMode.cookbook;
      SnapResult? result = mode == SnapMode.cookbook ? SnapText.local(text) : null;
      String? answer;
      if (result == null && !advanced) return _fail(snapOfflineUnclear);
      if (result == null) {
        // Handwriting, or text too messy to lay out here: advanced features read the photos (2 uses).
        final List<String> images = <String>[];
        if (mode == SnapMode.handwritten || text.isEmpty) {
          for (final SnapPhoto p in _photos) {
            final String? b = await base64ForScan(p);
            if (b != null) images.add(b);
          }
        }
        final AiResult r = await _cloud.aiGateway.ask(AiKind.scan, SnapText.payload(mode, text, images));
        switch (r) {
          case AiResultOk(:final String text):
            answer = text;
            try {
              result = SnapText.fromAnswer(text);
            } on Object {
              return _fail("Couldn't make a recipe from that. Try a clearer photo.");
            }
          case AiResultLimitReached(:final String message):
            return _fail(message);
          case AiResultError(:final String message):
            return _fail(message);
        }
      }
      final SnapResult got = result;
      if (got.draft.ingredients.isEmpty && got.draft.steps.isEmpty) {
        return _fail('No recipe found in the photo. Try a closer, brighter photo.');
      }
      final Directory? files = ref.read(appFilesDirProvider);
      final Directory photos =
          Directory('${(files ?? Directory.systemTemp).path}${Platform.pathSeparator}snap-photos');
      final String? original = await copyPhotoInto(photos, ready.first, '$stamp.jpg');
      final Recipe recipe = draftToRecipe(got.draft).copyWith(photo: original, notes: got.notes);
      if (!mounted) return;
      widget.onDraft(DraftStore.put(PendingRecipe(recipe, DraftOrigin.written, aiAnswer: answer)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fail(String m) {
    if (mounted) setState(() => _message = m);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    // Todd's change (1.0.39): Snap's own switch counts too.
    final bool advanced = featureOn(ref, AdvancedFeature.snap);
    return Scaffold(
      backgroundColor: scheme.surface,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: PrimaryPillButton(
            _busy ? 'Reading…' : 'Read it',
            onPressed: () => unawaited(_read()),
            enabled: _photos.isNotEmpty && !_busy,
            icon: Icons.document_scanner_rounded,
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          SubTopBar(title: 'Snap a recipe', onNav: widget.onBack),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
              children: <Widget>[
                if (advanced) ...<Widget>[
                  Segmented(
                    options: <String>[for (final SnapMode m in SnapMode.values) m.label],
                    selected: SnapMode.values.indexOf(_mode),
                    onSelect: (int i) => setState(() => _mode = SnapMode.values[i]),
                  ),
                  const SizedBox(height: Spacing.sm),
                ],
                Text(
                  !advanced
                      ? snapOfflineHint
                      : _mode == SnapMode.handwritten
                          ? 'Advanced features read the handwriting (counts as 2 uses). Up to 3 photos: front and back.'
                          : 'Read on your phone first, free. If the print is hard to read, advanced features tidy it '
                              '(counts as 2 uses). Up to 3 photos: two pages is fine.',
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: Spacing.md),
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.sm,
                  children: <Widget>[
                    for (int i = 0; i < _photos.length; i++)
                      _PhotoTile(
                        key: ValueKey<String>('snap-photo-$i'),
                        photo: _photos[i],
                        number: i + 1,
                        onTurn: () => setState(() => _photos[i] = _photos[i].turned()),
                        onCrop: () => unawaited(_crop(i)),
                        onRemove: () => setState(() => _photos.removeAt(i)),
                      ),
                  ],
                ),
                if (_photos.length < maxPhotos) ...<Widget>[
                  const SizedBox(height: Spacing.md),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: OutlinePillButton('Take a photo',
                            onPressed: () => unawaited(_add(camera: true)), icon: Icons.photo_camera_rounded, enabled: !_busy),
                      ),
                      const SizedBox(width: Spacing.sm),
                      Expanded(
                        child: OutlinePillButton('From photos',
                            onPressed: () => unawaited(_add(camera: false)), icon: Icons.photo_library_rounded, enabled: !_busy),
                      ),
                    ],
                  ),
                ],
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.md),
                    child: NoteCard(icon: Icons.info_outline_rounded, bold: '', text: _message!, tone: NoteTone.warn),
                  ),
                const SizedBox(height: Spacing.md),
                Text(
                  "You check everything before it's saved. Amounts are never guessed: hard-to-read lines are marked [?].",
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({super.key, required this.photo, required this.number, required this.onTurn, required this.onCrop, required this.onRemove});

  final SnapPhoto photo;
  final int number;
  final VoidCallback onTurn;
  final VoidCallback onCrop;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      width: 150,
      decoration: BoxDecoration(borderRadius: Radii.card, border: Border.all(color: scheme.outlineVariant)),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 96,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
              child: RotatedBox(
                quarterTurns: photo.quarterTurns,
                child: Image.file(File(photo.path), fit: BoxFit.cover, width: 150, errorBuilder: (_, _, _) => const Icon(Icons.image_rounded)),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: <Widget>[
              IconButton(visualDensity: VisualDensity.compact, onPressed: onTurn, icon: Icon(Icons.rotate_right_rounded, semanticLabel: 'Turn photo $number')),
              IconButton(visualDensity: VisualDensity.compact, onPressed: onCrop, icon: Icon(Icons.crop_rounded, semanticLabel: 'Crop photo $number')),
              IconButton(visualDensity: VisualDensity.compact, onPressed: onRemove, icon: Icon(Icons.close_rounded, semanticLabel: 'Remove photo $number')),
            ],
          ),
        ],
      ),
    );
  }
}

/// Drag the corners to crop. Answers left, top, right, bottom as 0..1, or null for Cancel.
class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.photo});

  final SnapPhoto photo;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  late List<double> _c = List<double>.of(widget.photo.crop);

  void _drag(int corner, Offset d, Size size) {
    setState(() {
      final double dx = d.dx / size.width, dy = d.dy / size.height;
      final List<double> c = List<double>.of(_c);
      if (corner == 0 || corner == 2) c[0] = (c[0] + dx).clamp(0, c[2] - 0.1);
      if (corner == 1 || corner == 3) c[2] = (c[2] + dx).clamp(c[0] + 0.1, 1);
      if (corner == 0 || corner == 1) c[1] = (c[1] + dy).clamp(0, c[3] - 0.1);
      if (corner == 2 || corner == 3) c[3] = (c[3] + dy).clamp(c[1] + 0.1, 1);
      _c = c;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Crop'),
      contentPadding: const EdgeInsets.all(Spacing.md),
      content: AspectRatio(
        aspectRatio: 3 / 4,
        child: LayoutBuilder(
          builder: (BuildContext ctx, BoxConstraints box) {
            final Size size = Size(box.maxWidth, box.maxHeight);
            Widget handle(int corner, double x, double y) => Positioned(
                  left: x * size.width - 16,
                  top: y * size.height - 16,
                  child: GestureDetector(
                    key: ValueKey<String>('crop-corner-$corner'),
                    onPanUpdate: (DragUpdateDetails d) => _drag(corner, d.delta, size),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                    ),
                  ),
                );
            return Stack(
              children: <Widget>[
                Positioned.fill(
                  child: RotatedBox(
                    quarterTurns: widget.photo.quarterTurns,
                    child: Image.file(File(widget.photo.path), fit: BoxFit.fill, errorBuilder: (_, _, _) => const SizedBox()),
                  ),
                ),
                Positioned(
                  left: _c[0] * size.width,
                  top: _c[1] * size.height,
                  width: (_c[2] - _c[0]) * size.width,
                  height: (_c[3] - _c[1]) * size.height,
                  child: IgnorePointer(child: Container(decoration: BoxDecoration(border: Border.all(color: scheme.primary, width: 2)))),
                ),
                handle(0, _c[0], _c[1]),
                handle(1, _c[2], _c[1]),
                handle(2, _c[0], _c[3]),
                handle(3, _c[2], _c[3]),
              ],
            );
          },
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => setState(() => _c = <double>[0, 0, 1, 1]), child: const Text('Reset')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.of(context).pop(_c), child: const Text('Done')),
      ],
    );
  }
}
