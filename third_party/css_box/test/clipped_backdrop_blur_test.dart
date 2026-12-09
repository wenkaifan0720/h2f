import 'dart:ui' as ui;

import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('an ancestor clip crops the blur output but keeps the source up to the border', (tester) async {
    final key = GlobalKey();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<List<int>> capture(double clipWidth) async {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 100,
              height: 40,
              child: Stack(
                alignment: Alignment.topLeft,
                children: [
                  const Positioned.fill(child: ColoredBox(color: Color(0xffffffff))),
                  const Positioned(left: 0, top: 0, width: 40, height: 40, child: ColoredBox(color: Color(0xff000000))),
                  Positioned(
                    left: 0,
                    top: 0,
                    width: clipWidth,
                    height: 40,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: 100,
                        maxWidth: 100,
                        child: const RepaintBoundary(
                          child: Stack(
                            alignment: Alignment.topLeft,
                            children: [
                              Positioned(
                                left: 24,
                                top: 0,
                                width: 46,
                                height: 40,
                                child: ClipRect(child: ClippedBackdropBlur(sigma: 8, child: SizedBox.expand())),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          return [for (var x = 0; x < image.width; x++) pixels!.getUint8((20 * image.width + x) * 4)];
        } finally {
          image.dispose();
        }
      }))!;
    }

    final full = await capture(100);
    final cropped = await capture(40);
    expect(full[37], inInclusiveRange(70, 120));
    for (var x = 25; x < 40; x++) {
      expect(cropped[x], closeTo(full[x], 12), reason: 'same blurred backdrop at x=$x with a narrower clip');
    }
    expect(cropped[40], 255, reason: 'the output ends at the clip');
    expect(await capture(100), full, reason: 'widening the ancestor restores the whole blur');
  });
}
