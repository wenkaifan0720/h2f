// A SPAN BACK FROM THE END in `Tracks` (css-grid-1 8.3): `grid-column:
// span N / <line>` covers N tracks ending at that line, and a span that
// reaches past the explicit grid's start makes implicit tracks in front of
// it. Taffy's grid_grid_overlarge_span_to_negative_end: `repeat(3, 10px)`
// and `span 10000 / -1` -- Chrome draws the item over all three columns,
// 30 wide at the grid's left edge; the end alone put it in the last.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:css_box/css_box.dart';

Widget _grid({int? column, int? columnEnd, int columnSpan = 1}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: Tracks(
      key: const ValueKey('grid'),
      columns: [TrackSize.repeat(3, [TrackSize.fixed(10)])],
      children: [
        TrackCell(
          column: column,
          columnEnd: columnEnd,
          columnSpan: columnSpan,
          height: 20,
          child: const SizedBox(key: ValueKey('item')),
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('span 10000 / -1 covers the three columns, from the left edge', (tester) async {
    await tester.pumpWidget(_grid(columnEnd: -1, columnSpan: 10000));
    final item = tester.getRect(find.byKey(const ValueKey('item')));
    expect(item.left, 0);
    expect(item.width, 30);
    expect(item.height, 20);
    expect(tester.getSize(find.byKey(const ValueKey('grid'))).width, 30);
  });

  testWidgets('span 2 / 4 covers the second and third columns', (tester) async {
    await tester.pumpWidget(_grid(columnEnd: 3, columnSpan: 2));
    final item = tester.getRect(find.byKey(const ValueKey('item')));
    expect(item.left, 10);
    expect(item.width, 20);
  });

  testWidgets('NEGATIVE: an end alone is one track, the one before it', (tester) async {
    await tester.pumpWidget(_grid(columnEnd: -1));
    final item = tester.getRect(find.byKey(const ValueKey('item')));
    expect(item.left, 20);
    expect(item.width, 10);
  });

  testWidgets('NEGATIVE: with both lines the span says nothing', (tester) async {
    await tester.pumpWidget(_grid(column: 0, columnEnd: 2, columnSpan: 5));
    final item = tester.getRect(find.byKey(const ValueKey('item')));
    expect(item.left, 0);
    expect(item.width, 20);
  });
}
