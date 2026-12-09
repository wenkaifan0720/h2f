import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('InlineFlow maxLines clamps height and dry layout to N lines', (tester) async {
    const font = InlineFont(size: 12, ascent: 10, descent: 2, lineHeight: 19.5);
    const text =
        'One two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen';

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 140,
            child: InlineFlow(
              key: ValueKey('clamped'),
              font: font,
              style: TextStyle(fontSize: 12),
              maxLines: 2,
              children: [InlineText(text)],
            ),
          ),
        ),
      ),
    );
    final clampedSize = tester.getSize(find.byKey(const ValueKey('clamped')));
    expect(clampedSize.height, closeTo(39.0, 0.01));

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 140,
            child: InlineFlow(
              key: ValueKey('unclamped'),
              font: font,
              style: TextStyle(fontSize: 12),
              children: [InlineText(text)],
            ),
          ),
        ),
      ),
    );
    final unclampedSize = tester.getSize(find.byKey(const ValueKey('unclamped')));
    expect(unclampedSize.height, greaterThan(39.0));
  });
}
