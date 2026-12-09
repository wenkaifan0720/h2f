// A BOX THAT HOLDS NOTHING ON A LINE BUT A SPACE HUNG OFF ITS END HAS NO
// FRAGMENT THERE. Blink takes a collapsible space at the end of a line off
// it (css-text-3 4.1.3), and an inline box opened just before that space,
// with no margin, border or padding on its start side, is left with nothing
// on the line: `getClientRects` has no rectangle for it there. A price's
// ` /mo` span wraps at its own leading space, and Chrome reports it on the
// second line alone; the flow made it a fragment on the first line too, the
// span two lines tall and as wide as the column (fixtures/states
// pricing-visualizer e149). NEGATIVE: a box with a start padding keeps its
// fragment (its edge is on the line); a box with a word on the line.
import 'package:css_box/css_box.dart';
import 'package:css_box/rendering.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

InlineFont font(double size, double lineHeight) => InlineFont(
  size: size,
  ascent: (size * 0.8).roundToDouble(),
  descent: (size * 0.2).roundToDouble(),
  lineHeight: lineHeight,
  xHeight: size * 0.8,
);

Future<RenderInlineFlow> lay(WidgetTester tester, double width, List<InlineNode> kids) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: InlineFlow(
            font: font(16, 20),
            style: const TextStyle(fontSize: 16, color: Color(0xFF000000)),
            children: kids,
          ),
        ),
      ),
    ),
  );
  return tester.renderObject<RenderInlineFlow>(find.byType(InlineFlow));
}

void main() {
  const span = ValueKey('span');

  testWidgets('a span that wraps at its leading space is on the next line alone', (tester) async {
    // `aaaaaaaa` is 128 of the 140; the space and `/mo` do not fit after it.
    final r = await lay(tester, 140, [
      const InlineText('aaaaaaaa'),
      const InlineBox(key: span, children: [InlineText(' /mo')]),
    ]);
    // The second line's content area alone: `/mo` from its start.
    expect(r.boxRects[span], const Rect.fromLTRB(0, 22, 48, 38));
  });

  testWidgets('NEGATIVE: a span with a start padding keeps its edge on the line', (tester) async {
    final r = await lay(tester, 140, [
      const InlineText('aaaaaaa'),
      const InlineBox(key: span, padding: EdgeInsets.only(left: 4), children: [InlineText(' /mo')]),
    ]);
    expect(r.boxRects[span]!.top, lessThan(20));
  });

  testWidgets('NEGATIVE: a span with a word on the line', (tester) async {
    final r = await lay(tester, 140, [
      const InlineText('aaaaaa'),
      const InlineBox(key: span, children: [InlineText(' b /mo')]),
    ]);
    expect(r.boxRects[span]!.top, lessThan(20));
  });
}
