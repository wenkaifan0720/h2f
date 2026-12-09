import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a shrink-to-fit column resolves widths after intrinsic sizing', (tester) async {
    const column = ValueKey('column'), whole = ValueKey('whole'), half = ValueKey('half');
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              left: 50,
              top: 40,
              child: FlexLine(
                key: column,
                direction: Axis.vertical,
                children: [
                  FlexCell(crossSize: 200, mainSize: 10, child: SizedBox()),
                  FlexCell(crossSizeFraction: 1, mainSize: 10, child: SizedBox(key: whole)),
                  FlexCell(crossSizeFraction: 0.5, mainSize: 10, child: SizedBox(key: half, width: 10)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    expect(tester.getSize(find.byKey(column)), const Size(200, 30));
    expect(tester.getSize(find.byKey(whole)), const Size(200, 10));
    expect(tester.getSize(find.byKey(half)), const Size(100, 10));
  });
}
