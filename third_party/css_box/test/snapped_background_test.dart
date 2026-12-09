import 'dart:ui' as ui;

import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('rounded overflow snaps its straight edges and preserves antialiasing on the curve', (tester) async {
    final key = GlobalKey();
    const clipped = ValueKey('clip');
    for (final top in [3.51, 3.49]) {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox.square(
              dimension: 24,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    Positioned(
                      left: 3.51, top: top, width: 16, height: 16,
                      child: const SnappedClipRRect(
                        key: clipped,
                        borderRadius: BorderRadius.all(Radius.circular(4)),
                        child: OverflowBox(
                          minWidth: 30, maxWidth: 30, minHeight: 30, maxHeight: 30,
                          child: ColoredBox(color: Color(0xff000000)),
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
      expect(tester.getTopLeft(find.byKey(clipped)).dy, top);
      await tester.runAsync(() async {
        final repaint = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await repaint.toImage();
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          int red(int x, int y) => data.getUint8((y * image.width + x) * 4);
          final y = top.round();
          expect([red(12, y - 1), red(12, y), red(4, y)], [255, 0, 255]);
          final corner = [for (var i = 0; i < 4; i++) for (var j = 0; j < 4; j++) red(4 + i, y + j)];
          expect(corner.any((value) => value > 0 && value < 255), isTrue);
        } finally {
          image.dispose();
        }
      });
    }
  });

  testWidgets('a scaled fill snaps in its local paint space before the scale is applied', (tester) async {
    final key = GlobalKey();
    const stripe = ValueKey('stripe');
    for (final beforeScale in [false, true]) {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox.square(
              dimension: 24,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    Positioned(
                      left: 3.51, top: 3.51, width: 20, height: 20,
                      child: Transform.scale(
                        scale: 0.5,
                        alignment: Alignment.topLeft,
                        child: Stack(
                          alignment: Alignment.topLeft,
                          children: [
                            Positioned(
                              left: 0, top: 2.6, width: 16, height: 2,
                              child: SnappedBackground(
                                key: stripe,
                                beforeScale: beforeScale,
                                decoration: const BoxDecoration(color: Color(0xff000000)),
                              ),
                            ),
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
      expect(tester.getTopLeft(find.byKey(stripe)).dy, closeTo(4.81, 0.001));
      await tester.runAsync(() async {
        final repaint = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await repaint.toImage(pixelRatio: 2);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          int red(int y) => data.getUint8((y * image.width + 14) * 4);
          if (beforeScale) {
            expect([red(10), red(11), red(12), red(13)], [255, 0, 0, 255]);
          } else {
            expect(red(12), 255);
          }
        } finally {
          image.dispose();
        }
      });
    }
  });

  testWidgets('coincident fills snap both edges while content keeps its fractional position', (tester) async {
    final boundaryKey = GlobalKey();
    const child = ValueKey('content');
    const burgundy = Color(0xff760d36);
    const blue = Color(0xff2db4ee);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> check(double top, Color color) async {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 30,
              height: 30,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    Positioned(
                      left: 2.25,
                      top: top,
                      width: 20.5,
                      height: 8,
                      child: SnappedBackground(
                        decoration: const BoxDecoration(color: Color(0xff16101a)),
                        child: SnappedBackground(
                          decoration: BoxDecoration(gradient: LinearGradient(colors: [color, color])),
                          child: const SizedBox.expand(key: child),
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
      expect(tester.getTopLeft(find.byKey(child)), Offset(2.25, top));
      expect(tester.getSize(find.byKey(child)), const Size(20.5, 8));
      final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          int red(int x, int y) => data.getUint8((y * image.width + x) * 4);
          final first = top.round() * 2, after = first + 16;
          expect(red(8, first - 1), 255);
          expect(red(8, first), (color.toARGB32() >> 16) & 255);
          expect(red(45, after - 1), (color.toARGB32() >> 16) & 255);
          expect(red(46, first), 255);
          expect(red(8, after), 255);
        } finally {
          image.dispose();
        }
      });
    }

    await check(10.375, burgundy);
    await check(10.625, blue);
  });

  testWidgets('two half borders cover one whole pixel at the shared table edge', (tester) async {
    final key = GlobalKey();
    const half = BorderSide(color: Color(0x800000ff), width: 0.5);
    for (final boundary in [10.25, 10.5]) {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 20,
              height: 20,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: boundary,
                      child: const SnappedBackground(
                        decoration: BoxDecoration(border: Border(bottom: half)),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: boundary,
                      bottom: 0,
                      child: const SnappedBackground(
                        decoration: BoxDecoration(border: Border(top: half)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final repaint = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await repaint.toImage();
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          int red(int y) => data.getUint8((y * image.width + 8) * 4);
          expect([red(9), red(10), red(11)], [255, 127, 255]);
        } finally {
          image.dispose();
        }
      });
    }
  });

  testWidgets('a fill thinner than a pixel keeps one whole pixel where its edges round together', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 8,
            height: 24,
            child: ColoredBox(
              color: const Color(0xffffffff),
              child: Stack(
                alignment: Alignment.topLeft,
                children: [
                  for (final (top, height) in const [(3.5, 0.5), (8.75, 0.5), (14.0, 0.5), (19.25, 0.03)])
                    Positioned(
                      left: 0, top: top, width: 8, height: height,
                      child: const SnappedBackground(decoration: BoxDecoration(color: Color(0xff000000))),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      final repaint = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await repaint.toImage();
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        int red(int y) => data.getUint8((y * image.width + 4) * 4);
        // 3.5 + 0.5 and 8.75 + 0.5 round to one edge; 14 + 0.5 does not.
        expect([red(3), red(4), red(5)], [255, 0, 255]);
        expect([red(8), red(9), red(10)], [255, 0, 255]);
        expect([red(13), red(14), red(15)], [255, 0, 255]);
        // Under four LayoutUnits a box paints nothing, as in Blink.
        expect([red(18), red(19), red(20)], [255, 255, 255]);
      } finally {
        image.dispose();
      }
    });
  });
}
