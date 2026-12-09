// An InlineFlow given the face of its strut and no font reads the strut's
// size and line height off its style, merged over the ambient
// DefaultTextStyle (PATCHES.md 10): the same lines as the font stated.
import 'package:css_box/css_box.dart';
import 'package:css_box/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const face = FaceMetrics(unitsPerEm: 1000, ascent: 800, descent: 200, lineGap: 100);

Future<Size> lay(WidgetTester tester, Widget flow, {TextStyle ambient = const TextStyle()}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: DefaultTextStyle(
        style: ambient,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 400, child: flow),
        ),
      ),
    ),
  );
  return tester.renderObject<RenderInlineFlow>(find.byType(InlineFlow)).size;
}

const kids = [InlineText('one two'), InlineBreak(), InlineText('three')];

void main() {
  testWidgets('Chrome 156 line heights and baselines at the bench font sizes', (tester) async {
    const dm = FaceMetrics(unitsPerEm: 1000, ascent: 992, descent: 310);
    const archivo = FaceMetrics(unitsPerEm: 1000, ascent: 878, descent: 210);
    const inter = FaceMetrics(unitsPerEm: 2048, ascent: 1984, descent: 494);
    // Baselines from an empty inline-block next to the text in
    // emitter/test/fixtures/text/baselines.html. A null height means normal.
    for (final (face, size, height, line, baseline) in <(FaceMetrics, double, double?, double, double)>[
      (dm, 12, 16, 16, 12),
      (dm, 14, null, 18, 14),
      (archivo, 23, null, 25, 20),
      (archivo, 17, null, 19, 15),
      (dm, 14, 19, 19, 14),
      (inter, 13, 18, 18, 14),
      (inter, 19, 24, 24, 18),
      (inter, 16, null, 20, 16),
      (dm, 15, 18.5, 18.5, 14),
    ]) {
      await lay(
        tester,
        InlineFlow(
          face: face,
          style: TextStyle(fontSize: size, height: height == null ? null : height / size),
          children: const [InlineText('Field notes')],
        ),
      );
      final flow = tester.renderObject<RenderInlineFlow>(find.byType(InlineFlow));
      expect(flow.lineBaselines.single, baseline);
      expect(flow.size.height, closeTo(line, 0.00001));
    }
  });

  testWidgets('the style\'s size and height make the strut the font would', (tester) async {
    final stated = await lay(
      tester,
      const InlineFlow(
        font: InlineFont(size: 16, lineHeight: 24, face: face),
        style: TextStyle(fontSize: 16, height: 1.5),
        children: kids,
      ),
    );
    final read = await lay(
      tester,
      const InlineFlow(face: face, style: TextStyle(fontSize: 16, height: 1.5), children: kids),
    );
    expect(stated, const Size(400, 48));
    expect(read, stated);
  });

  testWidgets('the size and height may come from the ambient style', (tester) async {
    final read = await lay(
      tester,
      const InlineFlow(face: face, children: kids),
      ambient: const TextStyle(fontSize: 20, height: 1.25),
    );
    expect(read.height, 50);
  });

  testWidgets('the flow\'s own style is over the ambient one', (tester) async {
    final read = await lay(
      tester,
      const InlineFlow(face: face, style: TextStyle(height: 2), children: kids),
      ambient: const TextStyle(fontSize: 10, height: 1),
    );
    expect(read.height, 40);
  });

  testWidgets('no height is the face\'s own line: ascent, descent and gap', (tester) async {
    final read = await lay(tester, const InlineFlow(face: face, style: TextStyle(fontSize: 20), children: kids));
    // 16 + 4 + 2 at 20px.
    expect(read.height, 44);
  });

  testWidgets('NEGATIVE: a stated font wins over the style', (tester) async {
    final read = await lay(
      tester,
      const InlineFlow(
        font: InlineFont(size: 16, lineHeight: 30, face: face),
        face: face,
        style: TextStyle(fontSize: 16, height: 1.5),
        children: kids,
      ),
    );
    expect(read.height, 60);
  });
}
