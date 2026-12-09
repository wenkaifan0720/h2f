import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:css_box/css_box.dart';

// css-grid-1 7.2.3.2: with no size and no max-size of its own, a grid
// repeats an auto-fill as few times as meet its min-size, rounded up.
Future<double> _width(WidgetTester tester, Tracks tracks) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(alignment: Alignment.topLeft, child: IntrinsicWidth(child: tracks)),
    ),
  );
  return tester.getSize(find.byType(Tracks)).width;
}

void main() {
  const fill = [TrackSize.fill([TrackSize.fixed(50)])];

  testWidgets('a min-width of 60 repeats a 50px track twice: 100 wide', (tester) async {
    expect(await _width(tester, const Tracks(columns: fill, minWidth: 60)), 100);
  });

  testWidgets('a min-width the tracks meet exactly is that many: 100 of 50s is two', (tester) async {
    expect(await _width(tester, const Tracks(columns: fill, minWidth: 100)), 100);
  });

  testWidgets('one past it is one more: 101 is three, 150 wide', (tester) async {
    expect(await _width(tester, const Tracks(columns: fill, minWidth: 101)), 150);
  });

  testWidgets('the gap counts: 50px tracks 10 apart at a min of 120 are three', (tester) async {
    expect(await _width(tester, const Tracks(columns: fill, spacing: 10, minWidth: 120)), 170);
  });

  testWidgets('NEGATIVE: with no min-size an auto-fill repeats once', (tester) async {
    expect(await _width(tester, const Tracks(columns: fill)), 50);
  });

  testWidgets('NEGATIVE: tracks of a template with no auto-repeat are not added to', (tester) async {
    expect(await _width(tester, const Tracks(columns: [TrackSize.fixed(50)], minWidth: 120)), 120);
  });
}
