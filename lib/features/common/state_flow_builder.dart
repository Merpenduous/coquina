import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../domain/kotlin_compat.dart';

/// Compose `flow.collectAsStateWithLifecycle()` for a [StateFlow]: builds with the current value, then every change.
class StateFlowBuilder<T> extends StatefulWidget {
  const StateFlowBuilder({super.key, required this.flow, required this.builder});

  final StateFlow<T> flow;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<StateFlowBuilder<T>> createState() => _StateFlowBuilderState<T>();
}

class _StateFlowBuilderState<T> extends State<StateFlowBuilder<T>> {
  late T _value = widget.flow.value;
  StreamSubscription<T>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(StateFlowBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.flow, widget.flow)) {
      _sub?.cancel();
      _value = widget.flow.value;
      _listen();
    }
  }

  void _listen() {
    _sub = widget.flow.stream.listen((T v) {
      if (mounted && v != _value) setState(() => _value = v);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}
