import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final spacing in [-4.0, 0.0, 6.0]) {
    testWidgets(
      'tracking $spacing follows the first glyph, including in a nested span',
      (tester) async {
        final frame = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: frame,
                child: ColoredBox(
                  color: const Color(0xffffffff),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: SizedBox(
                      width: 100,
                      child: InlineFlow(
                        font: const InlineFont(
                          size: 16,
                          ascent: 13,
                          descent: 3,
                          lineHeight: 16,
                          xHeight: 13,
                        ),
                        style: TextStyle(
                          fontSize: 16,
                          letterSpacing: spacing,
                          color: const Color(0xff000000),
                        ),
                        children: const [
                          InlineText('a'),
                          InlineBox(children: [InlineText('b')]),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final boundary =
            frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final ink = await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData())!;
          final columns = [
            for (var x = 0; x < image.width; x++)
              if (bytes.getUint8((16 * image.width + x) * 4) == 0) x,
          ];
          image.dispose();
          return columns;
        });
        // The test font has square 16px glyphs. Each glyph starts on its
        // cluster origin, and only the advance to the next origin is tracked.
        expect(ink, [
          for (var x = 0; x < 116; x++)
            if ((8 <= x && x < 24) || (24 + spacing <= x && x < 40 + spacing))
              x,
        ]);
      },
    );
  }
}
