// A FLOOR WITH NO CEILING IS THE WIDTH A TABLE WAS GIVEN, AT LEAST. A
// `width: 100%` table whose columns need more than its box has is as wide
// as they need (CSS 2.1 17.5.2), its box reported that wide, the room it was
// given kept by a Spill round it. Measured in Chrome (h2f fixtures/states
// study3-try-na-0 e60): a 274 column's `width: 100%` table of six
// unbreakable headings is 405.5 wide. NEGATIVE: a table whose columns fit is
// the room's width; a tight width is still the table's width, as before.
import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget cell(int column, double width) => TableSlot(row: 0, column: column, child: SizedBox(width: width, height: 10));

Future<Size> lay(WidgetTester tester, double room, {required bool spill, double a = 150, double b = 150}) async {
  const key = ValueKey('table');
  final table = TableBox(key: key, children: [cell(0, a), cell(1, b)]);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: room,
          child: spill ? Spill(axis: Axis.horizontal, fill: true, child: table) : table,
        ),
      ),
    ),
  );
  return tester.getSize(find.byKey(key));
}

void main() {
  testWidgets('a share table wider than its room is as wide as its columns', (tester) async {
    expect((await lay(tester, 200, spill: true)).width, 300);
    // The room is the Spill's: the box round it is still 200.
    expect(tester.getSize(find.byType(Spill)).width, 200);
  });

  testWidgets('NEGATIVE: a share table whose columns can wrap is the room, not their widest', (tester) async {
    // Ten words of 40 in a cell: 40 at its narrowest, 490 at its widest.
    const key = ValueKey('table');
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            child: Spill(
              axis: Axis.horizontal,
              fill: true,
              child: TableBox(
                key: key,
                children: [
                  TableSlot(
                    row: 0,
                    column: 0,
                    child: Text('aaaa aaaa aaaa aaaa aaaa aaaa aaaa aaaa aaaa aaaa', style: TextStyle(fontSize: 10)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byKey(key)).width, 200);
  });

  testWidgets('NEGATIVE: a tight width is the width', (tester) async {
    expect((await lay(tester, 200, spill: false)).width, 200);
  });
}
