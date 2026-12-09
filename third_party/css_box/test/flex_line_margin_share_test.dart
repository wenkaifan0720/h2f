import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('percentage margins stay outside a baseline-aligned border box', (tester) async {
    const a = ValueKey('a'), b = ValueKey('b');
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 100,
            height: 100,
            child: FlexLine(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              children: [
                FlexCell(
                  mainSize: 50,
                  crossSize: 50,
                  marginShare: EdgeInsets.all(0.05),
                  child: SizedBox(key: a),
                ),
                FlexCell(mainSize: 50, min: 50, crossSize: 20, child: SizedBox(key: b)),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.byKey(a)), const Rect.fromLTWH(5, 5, 40, 50));
    expect(tester.getRect(find.byKey(b)), const Rect.fromLTWH(50, 35, 50, 20));
  });
}
