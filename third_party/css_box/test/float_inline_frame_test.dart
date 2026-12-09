import 'dart:ui' as ui;

import 'package:css_box/css_box.dart';
import 'package:css_box/rendering.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _green = Color(0xFF00FF00);
const _red = Color(0xFFFF0000);
const _blue = Color(0xFF0000FF);
const _white = Color(0xFFFFFFFF);
const _type = TextStyle(fontFamily: 'FlutterTest', fontSize: 10, height: 1, color: Color(0xFF000000));

const _sides = BoxDecoration(
  color: _green,
  border: Border(
    left: BorderSide(color: _red, width: 2),
    right: BorderSide(color: _blue, width: 2),
  ),
);

Future<Color Function(int, int)> _shot(WidgetTester tester) async {
  final ro = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
  final data = (await tester.runAsync(() async {
    final img = await ro.toImage();
    return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  }))!;
  final w = ro.size.width.round();
  return (int x, int y) {
    final i = (y * w + x) * 4;
    return Color.fromARGB(data.getUint8(i + 3), data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2));
  };
}

void main() {
  testWidgets('InlineFrameSpan paints sliced fragments across lines beside a float without inflating line height', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(200, 100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Float 60x30 left -> lines 1 and 2 have 140px room starting at x=60;
    // line 3 clears the float and starts at x=0.
    // lineHeight=20, ascent=14 -> baseline on line 1 is y=14, line 2 is y=34.
    // Frame ascent=8, descent=2, insets vertical 1 -> line 1 box y=5..17, line 2 y=25..37.
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: const Key('shot'),
          child: ColoredBox(
            color: _white,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                child: FloatFlow(
                  children: [
                    const FloatSlot(
                      float: FloatSide.left,
                      width: 60,
                      height: 30,
                      child: SizedBox(width: 60, height: 30),
                    ),
                    FloatSlot(
                      child: FloatText(
                        TextSpan(
                          children: [
                            const TextSpan(text: 'AA '),
                            InlineFrameSpan(
                              decoration: _sides,
                              insets: const EdgeInsets.symmetric(vertical: 1),
                              ascent: 8,
                              descent: 2,
                              children: [
                                edgeSpan(4),
                                const TextSpan(text: 'BBBBBBBB CCCCCCCC'),
                                edgeSpan(4),
                              ],
                            ),
                            const TextSpan(text: ' DDDD'),
                          ],
                        ),
                        style: _type,
                        lineHeight: 20,
                        ascent: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final ft = tester.renderObject<RenderFloatText>(find.byType(FloatText));
    // edgeSpan (fontSize 0.01) must not inflate the 20px line height.
    expect(ft.debugLines.map((l) => l.y).toList(), [0.0, 20.0]);
    expect(ft.debugLines.map((l) => l.x).toList(), [60.0, 60.0]);

    final px = await _shot(tester);
    // Line 1: `AA ` is 30px (x=60..90). Left border of frame at x=90..92, y=5..17; green inside; NO right border.
    expect(px(88, 10), _white);
    expect(px(90, 5), _red);
    expect(px(90, 4), _white);
    expect(px(90, 17), _white);
    // Line 2: `CCCCCCCC` + 4px trailing edge starts at x=60 (80 + 4 = 84px -> x=60..144).
    // NO left red border on line 2; blue right border at x=142..144, y=25..37.
    expect(px(60, 25), _green);
    expect(px(143, 25), _blue);
    expect(px(143, 24), _white);
    expect(px(143, 37), _white);
  });
}
