// FLEXIBLE COLUMNS IN A GRID SIZED BY ITS CONTENT (css-grid-1 12.7.1): once
// the grid's width comes out of its content it is laid out at that width,
// and its fr is found in that definite space -- where the factors left to
// share the space sum under 1, the sum counts as 1 and the rest stays free.
// Taffy's grid_xgrid_fr_span_2_proportion_sub_1_sum_with_non_spanned_track
// (an absolutely positioned grid, so as wide as its content): columns
// `0.2fr 0.3fr 0.5fr`, a 60px item spanning the first two. Chrome: the grid
// is 78 wide and its columns 24, 36 and 9 -- the max-content pass's 18 for
// the last is what sizes the grid, and 9 is what it gets in it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:css_box/css_box.dart';

// The grid stands at the top left of a Stack, as the emitter stands an
// absolutely positioned box: with no width it is handed no maximum at all.
Widget _grid(List<TrackSize> columns, List<TrackCell> cells, {double? width}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Stack(
    children: [
      Positioned(
        left: 0,
        top: 0,
        width: width,
        child: Tracks(
          key: const ValueKey('grid'),
          columns: columns,
          rows: const [TrackSize.fixed(40), TrackSize.fixed(40)],
          children: cells,
        ),
      ),
    ],
  ),
);

TrackCell _cell(String key, {int span = 1, double? width}) => TrackCell(
  columnSpan: span,
  width: width,
  child: SizedBox(key: ValueKey(key)),
);

Rect _at(WidgetTester tester, String key) => tester.getRect(find.byKey(ValueKey(key)));

const _sub1 = [TrackSize.flex(0.2), TrackSize.flex(0.3), TrackSize.flex(0.5)];

void main() {
  testWidgets('0.2fr 0.3fr 0.5fr sized by a spanning item: 24, 36 and 9 in a 78px grid', (tester) async {
    await tester.pumpWidget(
      _grid(_sub1, [_cell('span', span: 2, width: 60), _cell('c3'), _cell('r1'), _cell('r2'), _cell('r3')]),
    );
    expect(tester.getSize(find.byKey(const ValueKey('grid'))).width, 78);
    expect(_at(tester, 'span'), const Rect.fromLTWH(0, 0, 60, 40));
    expect(_at(tester, 'c3'), const Rect.fromLTWH(60, 0, 9, 40));
    expect(_at(tester, 'r1'), const Rect.fromLTWH(0, 40, 24, 40));
    expect(_at(tester, 'r2'), const Rect.fromLTWH(24, 40, 36, 40));
    expect(_at(tester, 'r3'), const Rect.fromLTWH(60, 40, 9, 40));
  });

  testWidgets('NEGATIVE: factors that sum to 1 or more share the width as before', (tester) async {
    // `1fr 2fr` over a 30px item in the first: 30 and 60 either way.
    await tester.pumpWidget(_grid(const [TrackSize.flex(1), TrackSize.flex(2)], [_cell('a', width: 30), _cell('b')]));
    expect(tester.getSize(find.byKey(const ValueKey('grid'))).width, 90);
    expect(_at(tester, 'a').width, 30);
    expect(_at(tester, 'b'), const Rect.fromLTWH(30, 0, 60, 40));
  });

  testWidgets('NEGATIVE: a grid handed its width finds its fr there, as before', (tester) async {
    await tester.pumpWidget(_grid(_sub1, [_cell('span', span: 2, width: 60), _cell('c3')], width: 200));
    expect(_at(tester, 'c3'), const Rect.fromLTWH(100, 0, 100, 40));
  });
}
