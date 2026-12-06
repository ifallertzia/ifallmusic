import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifallmusic/ui/player/thin_seek_bar.dart';

void main() {
  testWidgets('tap and drag report positions, ends commit the last one',
      (WidgetTester tester) async {
    double value = 0.25;
    double? ended;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: ThinSeekBar(
                value: value,
                onChanged: (double v) => value = v,
                onChangeEnd: (double v) => ended = v,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final Rect rect = tester.getRect(find.byType(ThinSeekBar));
    await tester.tapAt(Offset(rect.left + 150, rect.center.dy));
    await tester.pump();
    expect(value, closeTo(0.5, 0.02));
    expect(ended, closeTo(0.5, 0.02));

    await tester.dragFrom(
      Offset(rect.left + 60, rect.center.dy),
      const Offset(180, 0),
    );
    await tester.pump();
    expect(value, greaterThan(0.7));
    expect(ended, greaterThan(0.7));
  });

  testWidgets('the bar thickens while a finger is on it',
      (WidgetTester tester) async {
    double value = 0.1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: ThinSeekBar(
              value: value,
              idleHeight: 4,
              activeHeight: 10,
              onChanged: (double v) => value = v,
            ),
          ),
        ),
      ),
    );
    double heightOf() {
      final Finder bar = find.descendant(
        of: find.byType(ThinSeekBar),
        matching: find.byType(AnimatedContainer),
      );
      return tester.getSize(bar).height;
    }

    await tester.pumpAndSettle();
    expect(heightOf(), 4);
    final Rect rect = tester.getRect(find.byType(ThinSeekBar));
    final TestGesture gesture =
        await tester.startGesture(Offset(rect.left + 90, rect.center.dy));
    await tester.pumpAndSettle();
    // A press alone is enough: the bar thickens under the finger, it does not
    // wait for the slop a drag recognizer would have needed.
    expect(heightOf(), 10);
    await gesture.moveBy(const Offset(6, 0));
    await tester.pumpAndSettle();
    expect(heightOf(), 10);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(heightOf(), 4);
  });
}
