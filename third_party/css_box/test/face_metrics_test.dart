import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// h2f patch 4 (PATCHES.md): a face's metrics stated once, the pixels worked
// out at the text's size as Blink rounds them.
void main() {
  // SF Pro's hhea and OS/2 numbers.
  const sf = FaceMetrics(unitsPerEm: 2048, ascent: 1984, descent: 494, xHeight: 1118);
  const courier = FaceMetrics(unitsPerEm: 2048, ascent: 1705, descent: 615, macTaller: true);

  test('the pixels at a size round as Blink rounds them', () {
    expect(sf.ascentAt(22), 21);
    expect(sf.descentAt(22), 5);
    expect(sf.xHeightAt(16), 8.734);
    // Courier at 13px: 11 and 4 by its own metrics, Blink raises it to 12 + 15% of 15.
    expect(courier.ascentAt(13), 11 + ((11 + 4) * 0.15 + 0.5).floorToDouble());
    // A 30.8px line at 22px: 4.8 of leading, 2 of it over the baseline.
    expect(sf.baselineIn(30.8, 22), 23);
  });

  test('an InlineFont with a face is the one with the numbers', () {
    const byFace = InlineFont(size: 16, lineHeight: 22.4, face: sf);
    const byNumbers = InlineFont(size: 16, ascent: 16, descent: 4, lineHeight: 22.4, xHeight: 8.734);
    expect(byFace.ascent, 16);
    expect(byFace.descent, 4);
    expect(byFace, byNumbers);
  });

  Future<Size> pump(WidgetTester tester, Widget box) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 200, child: box)),
      ),
    );
    return tester.getSize(find.byType(LineBox));
  }

  double? baseline(WidgetTester tester) {
    final box = tester.renderObject<RenderBox>(find.byType(LineBox));
    return box.getDryBaseline(box.constraints, TextBaseline.alphabetic);
  }

  testWidgets('a LineBox with a face lays out as the one with its ascent', (tester) async {
    const style = TextStyle(fontSize: 22, height: 1.4, leadingDistribution: TextLeadingDistribution.even);
    const text = 'Hover colour transition over two lines at least';
    final a = await pump(tester, const LineBox(lineHeight: 30.8, face: sf, child: Text(text, style: style)));
    final aBaseline = baseline(tester);
    final b = await pump(tester, const LineBox(lineHeight: 30.8, ascent: 23, child: Text(text, style: style)));
    final bBaseline = baseline(tester);
    expect(a, b);
    expect(aBaseline, bBaseline);
  });
}
