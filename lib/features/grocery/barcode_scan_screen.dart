// A tester's idea (2026-11-27, built 1.0.35): "scan the barcode on a current item so that specific item gets added to
// the list". Point the camera at a package; the first product barcode is looked up (BarcodeLookup) and the product goes
// on the grocery list as a typed item would. The camera part is the mobile_scanner package; [addScanned] is the tested
// part.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../../services/grocery/barcode_lookup.dart';
import '../../domain/misc.dart';
import '../../domain/pantry/pantry.dart';
import '../pantry/pantry_controller.dart' show pantryDuplicateOf;
import '../shell/providers.dart';
import 'grocery_controller.dart' show itemFromText;

/// The lookup the app uses (tests override it).
final Provider<BarcodeLookup> barcodeLookupProvider = Provider<BarcodeLookup>((Ref ref) => OpenFoodFactsLookup());

/// Todd's change (1.0.40): where a scan goes.
enum ScanTarget { grocery, pantry }

/// Looks [code] up and adds the product to the grocery list. Returns the line added ("Item 0123..." when unknown).
Future<String> addScanned(CloudServices cloud, BarcodeLookup lookup, String code) async {
  final String name = await lookup.nameOf(code) ?? 'Item $code';
  final GroceryItem item = itemFromText(name);
  await cloud.data.grocery.addItems(<GroceryItem>[item]);
  return item.name;
}

/// Todd's change (1.0.40): a scan from the Pantry tab puts the product in the pantry, full; one already there (the
/// same thing by name, as Tidy pantry matches) is marked full again instead of added twice.
Future<String> addScannedToPantry(CloudServices cloud, BarcodeLookup lookup, String code) async {
  final String name = await lookup.nameOf(code) ?? 'Item $code';
  final PantryCategory category = SpiceStarter.categoryOf(name);
  final PantryItem? same = pantryDuplicateOf(await cloud.data.pantry.all(), name, category);
  if (same != null) {
    await cloud.data.pantry.upsert(<PantryItem>[same.copyWith(level: PantryLevel.full)]);
    return '${same.name} (full again)';
  }
  await cloud.data.pantry.upsert(<PantryItem>[PantryItem(Ids.newId(), name, category: category, level: PantryLevel.full)]);
  return name;
}

class BarcodeScanScreen extends ConsumerStatefulWidget {
  const BarcodeScanScreen({super.key, required this.onBack, this.target = ScanTarget.grocery});

  final VoidCallback onBack;
  final ScanTarget target;

  @override
  ConsumerState<BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

class _BarcodeScanScreenState extends ConsumerState<BarcodeScanScreen> {
  final MobileScannerController _camera = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const <BarcodeFormat>[BarcodeFormat.ean13, BarcodeFormat.ean8, BarcodeFormat.upcA, BarcodeFormat.upcE],
  );
  bool _busy = false;
  final List<String> _added = <String>[];

  @override
  void dispose() {
    unawaited(_camera.dispose());
    super.dispose();
  }

  Future<void> _onCode(String? raw) async {
    final String code = (raw ?? '').trim();
    if (_busy || !isProductBarcode(code)) return;
    setState(() => _busy = true);
    final String line = await (widget.target == ScanTarget.pantry ? addScannedToPantry : addScanned)(
        ref.read(cloudServicesProvider), ref.read(barcodeLookupProvider), code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _added.insert(0, line);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surface,
      child: Column(
        children: <Widget>[
          SubTopBar(title: widget.target == ScanTarget.pantry ? 'Scan into the pantry' : 'Scan a barcode', onNav: widget.onBack),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                MobileScanner(
                  controller: _camera,
                  onDetect: (BarcodeCapture c) => unawaited(_onCode(c.barcodes.isEmpty ? null : c.barcodes.first.rawValue)),
                  errorBuilder: (BuildContext context, MobileScannerException e) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Spacing.xl),
                      child: Text("Can't use the camera. Allow it for Coquina in your phone's settings.",
                          textAlign: TextAlign.center, style: text.bodyLarge),
                    ),
                  ),
                ),
                if (_busy) const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(Spacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  _added.isEmpty ? 'Point the camera at the barcode on a package.' : 'Added: ${_added.join(', ')}',
                  key: const ValueKey<String>('scan-added'),
                  style: text.bodyMedium,
                ),
                const SizedBox(height: Spacing.sm),
                PrimaryPillButton('Done', onPressed: widget.onBack),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
