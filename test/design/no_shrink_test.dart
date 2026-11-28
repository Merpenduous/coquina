// Todd's change (1.0.38, "Fix shaky Settings scrolling"): a row that changes height by itself never shrinks back while
// it is on screen, so what is below it doesn't move.
import 'package:coquina/design/no_shrink.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a row may grow but never shrinks back, so the row below stays put', (WidgetTester tester) async {
    final ValueNotifier<double> h = ValueNotifier<double>(20);
    await tester.pumpWidget(MaterialApp(
      home: Column(children: <Widget>[
        NoShrink(child: ValueListenableBuilder<double>(
          valueListenable: h,
          builder: (BuildContext context, double v, Widget? _) => SizedBox(height: v, width: 10),
        )),
        const Text('below'),
      ]),
    ));
    double below() => tester.getTopLeft(find.text('below')).dy;
    expect(below(), 20);
    h.value = 40;
    await tester.pump();
    expect(below(), 40);
    h.value = 0; // the badge goes away
    await tester.pump();
    expect(below(), 40);
    h.value = 30;
    await tester.pump();
    expect(below(), 40);
  });

  testWidgets('starting fresh takes the first height as it is', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Column(children: <Widget>[NoShrink(child: SizedBox(height: 0, width: 10)), Text('below')]),
    ));
    expect(tester.getTopLeft(find.text('below')).dy, 0);
  });
}
