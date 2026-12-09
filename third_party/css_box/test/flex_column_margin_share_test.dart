// A PERCENTAGE MARGIN DOWN A COLUMN (CSS 2.1 8.3, 10.6.3): a block's vertical
// margins are shares of its containing block's WIDTH, and the item holds them
// inside itself ([FlexCell.marginFraction], an [Inset] of shares of the room).
// A stated height is the border box's, so the item takes the height and the
// margins together along the column: its margin box. Taffy's
// block_block_margin_y_simple_negative_percentage_other: in a 50px column,
// `height: 10px; margin: -10% 0` is a margin box 0 long; the box is at -5
// and the next one at 0. css_box made the item 10 long and its box 20.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:css_box/css_box.dart';

// As the emitter stands a block: a box of the column's width, an Inset that
// is the room its children's shares are of, and the column.
Widget _column(List<Widget> cells, {Axis direction = Axis.vertical}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: 50,
      child: Inset(
        insets: EdgeInsets.zero,
        room: true,
        child: FlexLine(key: const ValueKey('line'), direction: direction, children: cells),
      ),
    ),
  ),
);

Widget _box(String key, {double? width, double? height}) => SizedBox(key: ValueKey(key), width: width, height: height);

// A cell with vertical margins of [share] of the width on both sides.
FlexCell _shared(String key, double share, {double? mainSize, double? max, Widget? child}) {
  final s = EdgeInsets.fromLTRB(0, share, 0, share);
  return FlexCell(
    shrink: 0,
    mainSize: mainSize,
    max: max,
    frameFraction: s,
    marginFraction: s,
    child: Inset(insets: EdgeInsets.zero, shares: s, ofRoom: true, child: child ?? _box(key)),
  );
}

Rect _rect(WidgetTester t, String key) {
  final box = t.renderObject<RenderBox>(find.byKey(ValueKey(key)));
  return box.localToGlobal(Offset.zero) & box.size;
}

void main() {
  testWidgets('a negative share takes the stated height down: 10 - 5 - 5 is 0 long', (tester) async {
    await tester.pumpWidget(
      _column([_shared('a', -0.1, mainSize: 10), FlexCell(shrink: 0, mainSize: 10, child: _box('b'))]),
    );
    expect(_rect(tester, 'a'), const Rect.fromLTWH(0, -5, 50, 10));
    expect(_rect(tester, 'b'), const Rect.fromLTWH(0, 0, 50, 10));
    expect(tester.getSize(find.byKey(const ValueKey('line'))).height, 10);
  });

  testWidgets('a positive share adds to it: 5 + 10 + 5', (tester) async {
    await tester.pumpWidget(
      _column([_shared('a', 0.1, mainSize: 10), FlexCell(shrink: 0, mainSize: 10, child: _box('b'))]),
    );
    expect(_rect(tester, 'a'), const Rect.fromLTWH(0, 5, 50, 10));
    expect(_rect(tester, 'b'), const Rect.fromLTWH(0, 20, 50, 10));
  });

  testWidgets('a cap is the border box\'s too', (tester) async {
    await tester.pumpWidget(_column([_shared('a', 0.1, mainSize: 30, max: 10)]));
    expect(_rect(tester, 'a'), const Rect.fromLTWH(0, 5, 50, 10));
    expect(tester.getSize(find.byKey(const ValueKey('line'))).height, 20);
  });

  testWidgets('NEGATIVE: of no stated height, the item is its content and the margins', (tester) async {
    await tester.pumpWidget(
      _column([_shared('a', 0.1, child: _box('a', height: 10)), FlexCell(shrink: 0, mainSize: 10, child: _box('b'))]),
    );
    expect(_rect(tester, 'a'), const Rect.fromLTWH(0, 5, 50, 10));
    expect(_rect(tester, 'b'), const Rect.fromLTWH(0, 20, 50, 10));
  });

  testWidgets('NEGATIVE: along a row a vertical share is no part of the width', (tester) async {
    await tester.pumpWidget(
      _column([
        _shared('a', 0.1, mainSize: 20),
        FlexCell(shrink: 0, mainSize: 10, child: _box('b')),
      ], direction: Axis.horizontal),
    );
    expect(_rect(tester, 'a').width, 20);
    expect(_rect(tester, 'b').left, 20);
  });
}
