import 'dart:ui' as ui;

import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A picture whose box has fractional edges paints on whole pixels, as
/// Blink paints a replaced element's image.
void main() {
  Future<List<int>> reds(WidgetTester tester, {required bool snapped, double dpr = 1}) async {
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundaryKey = GlobalKey();
    const picture = ColoredBox(key: ValueKey('picture'), color: Color(0xff000000), child: SizedBox.expand());
    await tester.pumpWidget(
      Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: boundaryKey,
          child: SizedBox(
            width: 30,
            height: 10,
            child: ColoredBox(
              color: const Color(0xffffffff),
              child: Stack(
                alignment: Alignment.topLeft,
                children: [
                  Positioned(
                    left: 2.25,
                    top: 0,
                    width: 20.5,
                    height: 10,
                    child: snapped ? const SnappedPicture(child: picture) : picture,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.getTopLeft(find.byKey(const ValueKey('picture'))), const Offset(2.25, 0));
    expect(tester.getSize(find.byKey(const ValueKey('picture'))), const Size(20.5, 10));
    final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        return [
          for (final x in (dpr == 1 ? [1, 2, 22, 23] : [3, 4, 45, 46])) data.getUint8((5 * image.width + x) * 4),
        ];
      } finally {
        image.dispose();
      }
    }))!;
  }

  testWidgets('the edges land on whole pixels, the layout keeps its fractions', (tester) async {
    // 2.25 -> 2 and 22.75 -> 23: pixels 2 to 22 are wholly the picture.
    expect(await reds(tester, snapped: true), [255, 0, 0, 255]);
  });

  testWidgets('scales the snapped logical edges at 2x density', (tester) async {
    expect(await reds(tester, snapped: true, dpr: 2), [255, 0, 0, 255]);
  });

  testWidgets('unsnapped, the edge pixels blend', (tester) async {
    final r = await reds(tester, snapped: false);
    expect(r[1], inExclusiveRange(0, 255));
    expect(r[2], inExclusiveRange(0, 255));
  });

  for (final dpr in [1.0, 2.0]) {
    testWidgets('a cover picture uses the Chrome crop and clip at ${dpr}x', (tester) async {
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundaryKey = GlobalKey();
      // A 40x10 picture, black then green, covering a 20.5x10 box at x=2.25:
      // its rect runs from -7.5 to 32.5, the seam at 12.5. Snapped, it runs
      // from -7 to 33 with the seam at 13, clipped to 2..23.
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 30,
              height: 10,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    Positioned(
                      left: 2.25,
                      top: 0,
                      width: 20.5,
                      height: 10,
                      child: SnappedPicture(
                        natural: const Size(40, 10),
                        fit: BoxFit.cover,
                        child: Row(
                          key: const ValueKey('picture'),
                          textDirection: TextDirection.ltr,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: const [
                            Expanded(child: ColoredBox(color: Color(0xff000000))),
                            Expanded(child: ColoredBox(color: Color(0xff00ff00))),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.getTopLeft(find.byKey(const ValueKey('picture'))), const Offset(-7.5, 0));
      expect(tester.getSize(find.byKey(const ValueKey('picture'))), const Size(40, 10));
      final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final got = (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: dpr);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          return [
            for (final x in (dpr == 1 ? [1, 2, 12, 13, 22, 23] : [3, 4, 25, 26, 45, 46]))
              data.getUint32((5 * image.width + x) * 4),
          ];
        } finally {
          image.dispose();
        }
      }))!;
      const white = 0xffffffff, black = 0x000000ff, green = 0x00ff00ff;
      expect(got, [white, black, black, green, green, white]);
    });
  }
}
