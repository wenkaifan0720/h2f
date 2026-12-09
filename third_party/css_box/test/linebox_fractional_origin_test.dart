import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a fractional line origin uses the painted paragraph baseline', (
    tester,
  ) async {
    const face = FaceMetrics(unitsPerEm: 16, ascent: 13, descent: 3);
    const style = TextStyle(
      fontSize: 16,
      height: 17.25 / 16,
      leadingDistribution: TextLeadingDistribution.even,
    );
    const label = Text('X', style: style);
    final painter = TextPainter(
      text: const TextSpan(text: 'X', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final native = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final shift = face.baselineIn(17.25, 16) - native.round();
    painter.dispose();
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: DefaultTextStyle(
          style: style,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 48,
                height: 102,
                child: Stack(
                  children: [
                    for (var i = 0; i < 4; i++) ...[
                      Positioned(
                        left: 0,
                        top: 4 + i * 24 + i * .25,
                        child: const LineBox(
                          face: face,
                          lineHeight: 17.25,
                          child: label,
                        ),
                      ),
                      Positioned(
                        left: 24,
                        top: 4 + i * 24 + i * .25 + shift,
                        child: label,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final frame =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final counts = await tester.runAsync(() async {
      final image = await frame.toImage();
      final data = (await image.toByteData())!;
      var mismatches = 0, ink = 0;
      for (var y = 0; y < image.height; y++) {
        // Compare a vertical slice through the square test glyph. Its
        // horizontal antialiasing is independent of the line baseline.
        final left = (y * image.width + 8) * 4 + 3;
        if (data.getUint8(left) > 0) ink++;
        if (data.getUint8(left) != data.getUint8(left + 24 * 4)) mismatches++;
      }
      image.dispose();
      return (ink, mismatches);
    });
    expect(counts!.$1, greaterThan(0));
    expect(counts.$2, 0);
  });
}
