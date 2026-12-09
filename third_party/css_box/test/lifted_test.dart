import 'dart:ui' as ui;

import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stacking context in a static item paints over the next item pulled back
/// over it, where the item's own background stays under that item.
void main() {
  Future<List<int>> pixels(
    WidgetTester tester, {
    required bool lifted,
    required List<Offset> at,
    bool scope = true,
    bool nested = false,
  }) async {
    final boundaryKey = GlobalKey();
    const green = ColoredBox(color: Color(0xff00ff00), child: SizedBox(width: 20, height: 20));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 60,
              height: 40,
              child: ColoredBox(
                color: const Color(0xffffffff),
                child: FlexLine(
                  liftScope: scope,
                  children: [
                    FlexCell(
                      shrink: 0,
                      mainSize: 40,
                      crossSize: 40,
                      child: ColoredBox(
                        color: const Color(0xffff0000),
                        child: nested
                            ? FlexLine(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [FlexCell(child: lifted ? const Lifted(child: green) : green)],
                              )
                            : Center(child: lifted ? const Lifted(child: green) : green),
                      ),
                    ),
                    const FlexCell(
                      shrink: 0,
                      mainSize: 40,
                      crossSize: 40,
                      margin: EdgeInsets.only(left: -30),
                      child: ColoredBox(color: Color(0xff000000)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        return [for (final p in at) data.getUint32((p.dy.toInt() * image.width + p.dx.toInt()) * 4)];
      } finally {
        image.dispose();
      }
    }))!;
  }

  const red = 0xff0000ff, green = 0x00ff00ff, black = 0x000000ff;
  const inPhoto = Offset(20, 20), onBackground = Offset(35, 5), alone = Offset(5, 5);

  testWidgets('a lifted box paints over the next item, its item\'s background under it', (tester) async {
    expect(await pixels(tester, lifted: true, at: [inPhoto, onBackground, alone]), [green, black, red]);
  });

  testWidgets('a lifted box in a line that takes no lifts paints where it is', (tester) async {
    expect(await pixels(tester, lifted: true, scope: false, at: [inPhoto, onBackground, alone]), [black, black, red]);
  });

  testWidgets('a lifted box goes past a nearer line to the one that takes it', (tester) async {
    // The photo's own wrapper is a FlexLine that centres it.
    expect(await pixels(tester, lifted: true, nested: true, at: [inPhoto, onBackground, alone]), [green, black, red]);
  });

  testWidgets('unlifted, the next item covers it', (tester) async {
    expect(await pixels(tester, lifted: false, at: [inPhoto, onBackground, alone]), [black, black, red]);
  });

  testWidgets('a lifted box keeps its layout and hit testing', (tester) async {
    await pixels(tester, lifted: true, at: const []);
    expect(tester.getTopLeft(find.byType(Lifted)), const Offset(10, 10));
    expect(tester.getSize(find.byType(Lifted)), const Size(20, 20));
  });
}
