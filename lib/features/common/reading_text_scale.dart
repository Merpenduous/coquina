// Todd's change (1.0.25): "Pinch and zoom font size". Two fingers pinched on the recipe page or in Cook mode make the
// ingredients and steps bigger or smaller (80%..200% of normal, on top of the phone's own text size), and the size is
// kept on this phone for both screens (SettingsStore.readingTextPercent).
//
// [PinchTextScale] wraps the scrolling body. It uses a raw Listener, which never joins the gesture arena, so one-finger
// scrolling, taps, long presses and the photo behave exactly as before; it only watches for a second finger.
// [ReadingText] goes around the text that should follow the size (an ingredient line, a step), so headings, buttons
// and the photo keep their size.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/settings/settings_store.dart';
import '../shell/providers.dart';

/// The size a pinch gives: [startPercent] times how far the fingers spread ([ratio] = now / at the start), clamped.
int pinchPercent(int startPercent, double ratio) {
  if (!ratio.isFinite || ratio <= 0) return startPercent.clamp(readingTextMin, readingTextMax);
  return (startPercent * ratio).round().clamp(readingTextMin, readingTextMax);
}

/// The reading size in force below this point, as a factor of normal (1.0 when nothing set one).
class ReadingScale extends InheritedWidget {
  const ReadingScale({super.key, required this.factor, required super.child});

  final double factor;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ReadingScale>()?.factor ?? 1.0;

  @override
  bool updateShouldNotify(ReadingScale oldWidget) => oldWidget.factor != factor;
}

/// [child]'s text at the reading size: the phone's own text scaler, times [ReadingScale].
class ReadingText extends StatelessWidget {
  const ReadingText({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double factor = ReadingScale.of(context);
    if (factor == 1.0) return child;
    final MediaQueryData mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: _TimesScaler(mq.textScaler, factor)),
      child: child,
    );
  }
}

class _TimesScaler extends TextScaler {
  const _TimesScaler(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => base.scale(14) / 14 * factor;

  @override
  bool operator ==(Object other) => other is _TimesScaler && other.base == base && other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}

/// Watches for a two-finger pinch over [child] and sets the reading size; provides [ReadingScale] to [child].
class PinchTextScale extends ConsumerStatefulWidget {
  const PinchTextScale({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PinchTextScale> createState() => _PinchTextScaleState();
}

class _PinchTextScaleState extends ConsumerState<PinchTextScale> {
  final Map<int, Offset> _pointers = <int, Offset>{};
  StreamSubscription<int>? _sub;
  int _saved = 100;
  int? _live; // while pinching
  double? _startSpan;
  int _startPercent = 100;

  @override
  void initState() {
    super.initState();
    _sub = ref.read(cloudServicesProvider).data.settings.readingTextPercent.listen((int p) {
      if (mounted && p != _saved) setState(() => _saved = p);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  double? _span() {
    if (_pointers.length < 2) return null;
    final List<Offset> p = _pointers.values.take(2).toList();
    return (p[0] - p[1]).distance;
  }

  void _down(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2) {
      _startSpan = _span();
      _startPercent = _live ?? _saved;
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    final double? start = _startSpan;
    final double? now = _span();
    if (start == null || now == null || start < 8) return;
    final int next = pinchPercent(_startPercent, now / start);
    if (next != (_live ?? _saved)) setState(() => _live = next);
  }

  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2 && _startSpan != null) {
      _startSpan = null;
      final int? live = _live;
      if (live != null && live != _saved) {
        _saved = live;
        unawaited(ref.read(cloudServicesProvider).data.settings.setReadingTextPercent(live));
      }
      setState(() => _live = null);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: ReadingScale(factor: math.max(0.5, (_live ?? _saved) / 100), child: widget.child),
  );
}
