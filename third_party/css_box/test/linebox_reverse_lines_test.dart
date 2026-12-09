import 'dart:ui' as ui;

import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('vertical-lr paints the first sideways line in the leftmost column', (tester) async {
    const key = ValueKey('paragraph');
    Widget paragraph(bool reverse) => Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: key,
          child: RotatedBox(
            quarterTurns: 1,
            child: LineBox(
              lineHeight: 10,
              reverseLines: reverse,
              child: const Text('AAA\nA', style: TextStyle(fontFamily: 'Ahem', fontSize: 10, height: 1)),
            ),
          ),
        ),
      ),
    );

    Future<(bool, bool)> tails() async {
      final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      return (await tester.runAsync(() async {
        final image = await box.toImage();
        final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        bool ink(int x) => pixels.getUint8(4 * (20 * image.width + x) + 3) != 0;
        final result = (ink(5), ink(15));
        image.dispose();
        return result;
      }))!;
    }

    await tester.pumpWidget(paragraph(false));
    expect(tester.getSize(find.byKey(key)), const Size(20, 30));
    expect(await tails(), (false, true));
    await tester.pumpWidget(paragraph(true));
    expect(tester.getSize(find.byKey(key)), const Size(20, 30));
    expect(await tails(), (true, false));
  });
}
