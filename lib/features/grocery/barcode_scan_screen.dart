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
import '../../domain/pantry/pantry_package.dart';
import '../pantry/pantry_controller.dart' show pantryDuplicateOf;
import '../shell/providers.dart';
import 'grocery_controller.dart' show StoreBookFile, itemFromText;

/// The lookup the app uses (tests override it).
final Provider<BarcodeLookup> barcodeLookupProvider = Provider<BarcodeLookup>((Ref ref) => OpenFoodFactsLookup());

/// Todd's change (1.0.40): where a scan goes.
enum ScanTarget { grocery, pantry }

/// Looks [code] up and adds the product to the grocery list. Returns the line added ("Item 0123..." when unknown).
Future<String> addScanned(CloudServices cloud, BarcodeLookup lookup, String code, {StoreBookFile? stores}) async {
  final String name = (await lookup.lookup(code))?.name ?? 'Item $code';
  GroceryItem item = itemFromText(name);
  // Todd's barcode pantry: straight to the store it was last pushed to (the switch keeps scans on the master list).
  String? store;
  if (stores != null) {
    await stores.load();
    if (!stores.scansToMaster.value) store = stores.book.value.suggest(item);
  }
  if (store != null) item = item.copyWith(store: store);
  await cloud.data.grocery.addItems(<GroceryItem>[item]);
  return store == null ? item.name : '${item.name} (to $store)';
}

/// Todd's change (1.0.40): a scan from the Pantry tab puts the product in the pantry, full; one already there (the
/// same thing by name, as Tidy pantry matches) is marked full again instead of added twice.
Future<String> addScannedToPantry(CloudServices cloud, BarcodeLookup lookup, String code) async =>
    (await scanIntoPantry(cloud, lookup, code)).line;

/// [addScannedToPantry], also giving the pantry item's id and name (the scan screen then asks how much is there).
Future<({String line, String id, String name})> scanIntoPantry(CloudServices cloud, BarcodeLookup lookup, String code) async {
  final BarcodeProduct? product = await lookup.lookup(code);
  final String name = product?.name ?? 'Item $code';
  // Todd's barcode pantry: the exact package amount goes first in the note ("500 g pack"); cooking takes from it.
  final PantryPackage? pack = product?.package;
  final PantryCategory category = SpiceStarter.categoryOf(name);
  final PantryItem? same = pantryDuplicateOf(await cloud.data.pantry.all(), name, category);
  if (same != null) {
    await cloud.data.pantry.upsert(<PantryItem>[
      same
          .withLevel(PantryLevel.full)
          .copyWith(usesSinceRestock: 0, note: pack == null ? same.note : pack.noteWith(same.note)),
    ]);
    return (line: '${same.name} (full again)', id: same.id, name: same.name);
  }
  final String id = Ids.newId();
  await cloud.data.pantry.upsert(<PantryItem>[
    PantryItem(id, name, category: category, level: PantryLevel.full, note: pack?.label),
  ]);
  return (line: pack == null ? name : '$name (${pack.label})', id: id, name: name);
}

/// Todd's change (1.0.44, feedback vAIRXAvOdDjO73spu2f5): "After scanning a barcode, ask how much you have with 5
/// bars". [bars] 1..5 = a fifth of the package each (5 = full).
Future<void> setScannedAmount(CloudServices cloud, String id, int bars) async {
  final PantryItem? item = (await cloud.data.pantry.all()).where((PantryItem p) => p.id == id).firstOrNull;
  if (item == null) return;
  await cloud.data.pantry.upsert(<PantryItem>[item.withFraction(bars.clamp(1, 5) / 5)]);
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

  /// Todd's change (1.0.44): the pantry item just scanned, for "How much is there?" (5 bars; null = none yet).
  ({String id, String name})? _last;
  int _bars = 5;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(storeBookProvider).load()); // the switch shows what is saved
  }

  @override
  void dispose() {
    unawaited(_camera.dispose());
    super.dispose();
  }

  Future<void> _onCode(String? raw) async {
    final String code = (raw ?? '').trim();
    if (_busy || !isProductBarcode(code)) return;
    setState(() => _busy = true);
    String line;
    ({String id, String name})? last;
    if (widget.target == ScanTarget.pantry) {
      final ({String line, String id, String name}) r =
          await scanIntoPantry(ref.read(cloudServicesProvider), ref.read(barcodeLookupProvider), code);
      line = r.line;
      last = (id: r.id, name: r.name);
    } else {
      line = await addScanned(
            ref.read(cloudServicesProvider),
            ref.read(barcodeLookupProvider),
            code,
            stores: ref.read(storeBookProvider),
          );
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _added.insert(0, line);
      if (last != null) {
        _last = last;
        _bars = 5;
      }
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
          SubTopBar(
            title: widget.target == ScanTarget.pantry ? 'Scan into the pantry' : 'Scan a barcode',
            onNav: widget.onBack,
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                MobileScanner(
                  controller: _camera,
                  onDetect: (BarcodeCapture c) =>
                      unawaited(_onCode(c.barcodes.isEmpty ? null : c.barcodes.first.rawValue)),
                  errorBuilder: (BuildContext context, MobileScannerException e) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Spacing.xl),
                      child: Text(
                        "Can't use the camera. Allow it for Coquina in your phone's settings.",
                        textAlign: TextAlign.center,
                        style: text.bodyLarge,
                      ),
                    ),
                  ),
                ),
                if (_busy) const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
          // Feedback ocoxDtU095Yq52vsdGI0 (2026-11-28): Done sat under Android's three-button bar. SafeArea keeps it above
          // the system buttons and the iPhone home bar.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    _added.isEmpty ? 'Point the camera at the barcode on a package.' : 'Added: ${_added.join(', ')}',
                    key: const ValueKey<String>('scan-added'),
                    style: text.bodyMedium,
                  ),
                  if (_last case final ({String id, String name}) last) ...<Widget>[
                    const SizedBox(height: Spacing.sm),
                    Text('How much ${last.name} is there?', style: text.labelLarge),
                    const SizedBox(height: Spacing.xs),
                    _AmountBars(
                      bars: _bars,
                      onPick: (int n) {
                        setState(() => _bars = n);
                        unawaited(setScannedAmount(ref.read(cloudServicesProvider), last.id, n));
                      },
                    ),
                  ],
                  if (widget.target == ScanTarget.grocery)
                    ValueListenableBuilder<bool>(
                      valueListenable: ref.read(storeBookProvider).scansToMaster,
                      builder: (BuildContext context, bool toMaster, Widget? _) => SwitchListTile(
                        key: const ValueKey<String>('scan-to-master'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Put scans on the master list'),
                        subtitle: Text(
                          toMaster
                              ? 'Everything you scan goes on the master list.'
                              : 'Off: an item goes to the store you last moved it to.',
                        ),
                        value: toMaster,
                        onChanged: (bool on) => unawaited(ref.read(storeBookProvider).setScansToMaster(on)),
                      ),
                    ),
                  const SizedBox(height: Spacing.sm),
                  PrimaryPillButton('Done', onPressed: widget.onBack),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Five bars to tap: how much of the package is left (5 = full). Todd's change (1.0.44).
class _AmountBars extends StatelessWidget {
  const _AmountBars({required this.bars, required this.onPick});

  final int bars;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Row(
      key: const ValueKey<String>('scan-amount'),
      children: <Widget>[
        for (int n = 1; n <= 5; n++) ...<Widget>[
          if (n > 1) const SizedBox(width: Spacing.xs),
          Expanded(
            child: Semantics(
              button: true,
              selected: n == bars,
              label: n == 5 ? 'Full' : '$n of 5',
              child: InkWell(
                key: ValueKey<String>('scan-amount-$n'),
                borderRadius: BorderRadius.circular(999),
                onTap: () => onPick(n),
                child: Container(
                  height: 36,
                  alignment: Alignment.center,
                  child: Container(
                    height: 14,
                    decoration: BoxDecoration(
                      color: n <= bars ? scheme.primary : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
