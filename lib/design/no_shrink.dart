// Todd's change (1.0.38, "Fix shaky Settings scrolling"): Settings is one long scrolling column, and some of its rows
// change height on their own while you scroll: the sync badge comes and goes ("Syncing", "Synced" for 2.5 s, then
// nothing), the photo backup line gains and loses a sentence as uploads wait and run. A row above the visible part
// that shrinks or grows moves everything below it, so the page jumps under your finger. [NoShrink] keeps the tallest
// height its child has had while it is on screen: a row may grow (once), but it never shrinks back, so the page holds
// still. Leaving and coming back starts fresh.
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class NoShrink extends SingleChildRenderObjectWidget {
  const NoShrink({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => RenderNoShrink();
}

class RenderNoShrink extends RenderProxyBox {
  double _tallest = 0;

  /// The height it holds now (for tests).
  double get tallest => _tallest;

  @override
  void performLayout() {
    final RenderBox? c = child;
    if (c == null) {
      size = constraints.constrain(Size(0, _tallest));
      return;
    }
    c.layout(constraints, parentUsesSize: true);
    _tallest = math.max(_tallest, c.size.height);
    size = constraints.constrain(Size(c.size.width, _tallest));
  }

  @override
  double computeMinIntrinsicHeight(double width) => math.max(super.computeMinIntrinsicHeight(width), _tallest);

  @override
  double computeMaxIntrinsicHeight(double width) => math.max(super.computeMaxIntrinsicHeight(width), _tallest);
}
