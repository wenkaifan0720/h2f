import 'dart:io';
import 'dart:typed_data';

import 'package:css_box/css_box.dart';
import 'package:css_box/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const face = FaceMetrics(unitsPerEm: 2048, ascent: 1984, descent: 494);

Future<List<String>> lines(
  WidgetTester tester,
  String text,
  TextWrapStyle wrap, {
  required double width,
  required double size,
  required double line,
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: InlineFlow(
            font: InlineFont(size: size, lineHeight: line, face: face),
            style: TextStyle(fontFamily: 'Probe Inter', fontSize: size),
            textWrap: wrap,
            children: [InlineText(text)],
          ),
        ),
      ),
    ),
  );
  final flow = tester.renderObject<RenderInlineFlow>(find.byType(InlineFlow));
  final byLine = <double, String>{};
  for (final p in flow.pieces) {
    byLine.update(p.baseline, (s) => s + p.text, ifAbsent: () => p.text);
  }
  return [for (final s in byLine.values) s.trim()];
}

void main() {
  setUpAll(() async {
    final bytes = await File('test/fonts/Inter.ttf').readAsBytes();
    await (FontLoader('Probe Inter')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  testWidgets('a simple balanced heading at three phone widths', (tester) async {
    // Word ranges in Chromium 156, emitter/test/fixtures/text/balance.html.
    const heading = 'A field guide to the trees along the northern river trail';
    for (final width in [375.0, 390.0, 430.0]) {
      expect(await lines(tester, heading, TextWrapStyle.balance, width: width, size: 23, line: 30), [
        'A field guide to the trees',
        'along the northern river trail',
      ]);
    }
  });

  testWidgets('pretty rebreaks a short last word and leaves wider endings alone', (tester) async {
    // Word ranges in Chromium 156, emitter/test/fixtures/text/pretty.html.
    const first = 'The autumn survey follows the river north until the path reaches the bay.';
    const second = 'Low clouds travel inland before the first spring tides arrive.';
    for (final width in [375.0, 390.0, 430.0]) {
      expect(
        await lines(tester, first, TextWrapStyle.pretty, width: width, size: 14, line: 19),
        width == 430
            ? ['The autumn survey follows the river north until the path reaches', 'the bay.']
            : ['The autumn survey follows the river north until the path', 'reaches the bay.'],
      );
      expect(
        await lines(tester, second, TextWrapStyle.pretty, width: width, size: 14, line: 19),
        width == 375 ? ['Low clouds travel inland before the first spring', 'tides arrive.'] : [second],
      );
    }
  });
}
