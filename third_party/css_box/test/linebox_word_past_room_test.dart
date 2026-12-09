// A WORD WIDER THAN ITS LINE STANDS ALONE ON IT, AND THE WORDS AFTER IT
// START THE NEXT ONE. A line box lays a paragraph out at its least width so
// that a word too wide for the room overflows whole (`linebox.dart`,
// `_room`), and Skia then broke every line at that width: short words round
// the long one shared lines CSS gives one each (css-text-3 5, 5.5). A print
// sheet's state table has 13.8px columns, and `Selected + focus (keyboard
// only)` -- five lines in Chrome, a word on each -- came out four, `+ focus`
// on one (fixtures/states print-x-0 e11). This pins the line count laid out,
// asked dry and asked as an intrinsic height, and that each word is painted
// on its own line. NEGATIVE: a room every word fits, and a room where the
// widened lines are already CSS's -- both the paragraph as laid out.
import 'dart:io';
import 'dart:typed_data';

import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _style = TextStyle(fontFamily: 'Fx', fontSize: 11, height: 13.2 / 11, leadingDistribution: TextLeadingDistribution.even);

Widget _box(double width, String words, {TextAlign align = TextAlign.center}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: width,
      child: LineBox(
        key: const ValueKey('box'),
        lineHeight: 13.2,
        child: Text(words, style: _style, textAlign: align),
      ),
    ),
  ),
);

const _words = 'Selected + focus (keyboard only)';

/// 13.2 on Blink's 1/64 grid (`LineBox.lineHeight`).
const _line = 845 / 64;

void main() {
  setUpAll(() async {
    final bytes = Uint8List.fromList(File('test/fonts/Inter.ttf').readAsBytesSync());
    await (FontLoader('Fx')..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  });

  testWidgets('a word too wide for its line is a line of its own', (tester) async {
    await tester.pumpWidget(_box(13.8, _words));
    final box = tester.renderObject<RenderBox>(find.byKey(const ValueKey('box')));
    // Five words, each wider than 13.8 but `+`, which the next word does
    // not fit beside: five lines.
    expect(box.size.height, closeTo(5 * _line, 0.01));
    expect(box.size.width, 13.8);
    expect(box.getMinIntrinsicHeight(13.8), closeTo(5 * _line, 0.01));
    expect(box.getDryLayout(const BoxConstraints(maxWidth: 13.8)).height, closeTo(5 * _line, 0.01));
  });

  testWidgets('short words after a long one fill the room', (tester) async {
    // `a b` fits 20px; `incomprehensible` does not, and stands alone.
    await tester.pumpWidget(_box(20, 'incomprehensible a b', align: TextAlign.left));
    final box = tester.renderObject<RenderBox>(find.byKey(const ValueKey('box')));
    expect(box.size.height, closeTo(2 * _line, 0.01));
  });

  testWidgets('NEGATIVE: every word fits', (tester) async {
    await tester.pumpWidget(_box(400, _words));
    final box = tester.renderObject<RenderBox>(find.byKey(const ValueKey('box')));
    expect(box.size.height, closeTo(_line, 0.01));
  });

  testWidgets('NEGATIVE: the widened lines are CSS\'s already', (tester) async {
    // Each word wider than the room, none short enough to share a line.
    await tester.pumpWidget(_box(10, 'Selected keyboard'));
    final box = tester.renderObject<RenderBox>(find.byKey(const ValueKey('box')));
    expect(box.size.height, closeTo(2 * _line, 0.01));
  });
}
