import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Compose `Modifier.onSizeChanged`: calls [onSize] after layout whenever [child]'s size changes (after the frame, so
/// the callback may setState).
class SizeReporter extends SingleChildRenderObjectWidget {
  const SizeReporter({super.key, required this.onSize, super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderSizeReporter).onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);

  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final Size now = size;
    if (now == _last) return;
    _last = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(now);
    });
  }
}
