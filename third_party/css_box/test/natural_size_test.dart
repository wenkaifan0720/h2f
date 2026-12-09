import 'package:css_box/css_box.dart';
import 'package:css_box/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// h2f patch 7 (PATCHES.md): a picture of a known natural size, sized as it
// will be once it has arrived.
void main() {
  Future<Size> sizeIn(WidgetTester tester, Widget parent) async {
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: Center(child: parent)));
    return tester.getSize(find.byKey(const Key('pic')));
  }

  const pic = NaturalSize(key: Key('pic'), width: 100, height: 50);

  testWidgets('nothing else sizing it, it is its natural size', (tester) async {
    expect(await sizeIn(tester, const SizedBox(width: 400, height: 400, child: Align(child: pic))), const Size(100, 50));
  });

  testWidgets('given its height, its width follows the ratio', (tester) async {
    // A 1x1 picture in a flex row of a 180 cross size: Chrome draws 180x180.
    const one = NaturalSize(key: Key('pic'), width: 1, height: 1);
    final size = await sizeIn(
      tester,
      const SizedBox(width: 380, height: 180, child: FlexLine(children: [FlexCell(child: one)])),
    );
    expect(size, const Size(180, 180));
  });

  testWidgets('given its width, its height follows the ratio', (tester) async {
    expect(await sizeIn(tester, const SizedBox(width: 200, child: pic)), const Size(200, 100));
  });

  testWidgets('NEGATIVE: a SizedBox of the natural size stays 1 wide in the row', (tester) async {
    const one = SizedBox(key: Key('pic'), width: 1, height: 1);
    final size = await sizeIn(
      tester,
      const SizedBox(width: 380, height: 180, child: FlexLine(children: [FlexCell(child: one)])),
    );
    expect(size.width, 1);
  });

  test('its min-content width is its natural width', () {
    final box = RenderNaturalSize(const Size(100, 50));
    expect(box.getMinIntrinsicWidth(double.infinity), 100);
    expect(box.getMinIntrinsicWidth(20), 40);
    expect(box.getMaxIntrinsicHeight(300), 150);
  });
}
