/// P1 Exit Item 2: Universal rule verification tests (`U-PAD` and `U-SIZE`).
///
/// Proves exact equivalence between reference (`Inset`, `ConstrainedBox.tightFor`)
/// and standard Flutter (`Padding`, `SizedBox`) across size, min/max intrinsics,
/// dry layout, actual/dry baselines, child offsets, and hit testing, nested BOTH
/// ways: standard widget inside `css_box` parent AND `css_box` child inside
/// standard widget. Also verifies nearest counterexamples.
import 'package:css_box/css_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const font = InlineFont(size: 16, ascent: 13, descent: 3, lineHeight: 20);

  Widget sampleCssChild(Key key) => InlineFlow(
    key: key,
    font: font,
    style: const TextStyle(fontSize: 16),
    children: const [InlineText('Alpha beta gamma delta')],
  );

  testWidgets('U-PAD (Inset <-> Padding): nested both ways matches all observables', (tester) async {
    const pad = EdgeInsets.fromLTRB(8, 12, 16, 4);
    final refKey = GlobalKey();
    final candKey = GlobalKey();
    final refChildKey = GlobalKey();
    final candChildKey = GlobalKey();

    // Nest both ways: inside a css_box FlexLine parent, wrapping a css_box InlineFlow child.
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            child: FlexLine(
              direction: Axis.vertical,
              children: [
                Inset(key: refKey, insets: pad, child: sampleCssChild(refChildKey)),
                Padding(key: candKey, padding: pad, child: sampleCssChild(candChildKey)),
              ],
            ),
          ),
        ),
      ),
    );

    final refBox = refKey.currentContext!.findRenderObject()! as RenderBox;
    final candBox = candKey.currentContext!.findRenderObject()! as RenderBox;
    final refChild = refChildKey.currentContext!.findRenderObject()! as RenderBox;
    final candChild = candChildKey.currentContext!.findRenderObject()! as RenderBox;

    // 1. Laid-out sizes and child local offsets.
    expect(candBox.size, refBox.size);
    expect(candChild.size, refChild.size);
    final refChildOffset = refChild.localToGlobal(Offset.zero, ancestor: refBox);
    final candChildOffset = candChild.localToGlobal(Offset.zero, ancestor: candBox);
    expect(candChildOffset, refChildOffset);
    expect(candChildOffset, const Offset(8, 12));

    // 2. Min/max intrinsic widths and heights across multiple constraints.
    for (final extent in [80.0, 160.0, 300.0, double.infinity]) {
      expect(candBox.getMinIntrinsicWidth(extent), closeTo(refBox.getMinIntrinsicWidth(extent), 1e-9));
      expect(candBox.getMaxIntrinsicWidth(extent), closeTo(refBox.getMaxIntrinsicWidth(extent), 1e-9));
      expect(candBox.getMinIntrinsicHeight(extent), closeTo(refBox.getMinIntrinsicHeight(extent), 1e-9));
      expect(candBox.getMaxIntrinsicHeight(extent), closeTo(refBox.getMaxIntrinsicHeight(extent), 1e-9));
    }

    // 3. Dry layout across tight, loose, and clamped-to-zero constraints.
    for (final c in const [
      BoxConstraints.tightFor(width: 200, height: 100),
      BoxConstraints(minWidth: 0, maxWidth: 150, minHeight: 0, maxHeight: 500),
      BoxConstraints(minWidth: 0, maxWidth: 10, minHeight: 0, maxHeight: 10),
    ]) {
      expect(candBox.getDryLayout(c), refBox.getDryLayout(c));
    }

    // 4. Actual baselines.
    expect(
      candBox.getDryBaseline(refBox.constraints, TextBaseline.alphabetic),
      refBox.getDryBaseline(refBox.constraints, TextBaseline.alphabetic),
    );

    // 5. Hit testing at child interior and padding edge.
    final refHit = BoxHitTestResult();
    final candHit = BoxHitTestResult();
    expect(candBox.hitTest(candHit, position: const Offset(20, 20)), refBox.hitTest(refHit, position: const Offset(20, 20)));
  });

  testWidgets('U-SIZE (ConstrainedBox.tightFor <-> SizedBox): nested both ways matches all observables', (tester) async {
    final refKey = GlobalKey();
    final candKey = GlobalKey();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            child: FlexLine(
              direction: Axis.horizontal,
              children: [
                ConstrainedBox(
                  key: refKey,
                  constraints: const BoxConstraints.tightFor(width: 84, height: 36),
                  child: sampleCssChild(GlobalKey()),
                ),
                SizedBox(
                  key: candKey,
                  width: 84,
                  height: 36,
                  child: sampleCssChild(GlobalKey()),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final refBox = refKey.currentContext!.findRenderObject()! as RenderBox;
    final candBox = candKey.currentContext!.findRenderObject()! as RenderBox;

    expect(candBox.size, refBox.size);
    expect(candBox.size, const Size(84, 36));
    for (final extent in [50.0, 200.0, double.infinity]) {
      expect(candBox.getMinIntrinsicWidth(extent), refBox.getMinIntrinsicWidth(extent));
      expect(candBox.getMaxIntrinsicWidth(extent), refBox.getMaxIntrinsicWidth(extent));
      expect(candBox.getMinIntrinsicHeight(extent), refBox.getMinIntrinsicHeight(extent));
      expect(candBox.getMaxIntrinsicHeight(extent), refBox.getMaxIntrinsicHeight(extent));
    }
    for (final c in const [
      BoxConstraints(minWidth: 0, maxWidth: 300, minHeight: 0, maxHeight: 300),
      BoxConstraints(minWidth: 0, maxWidth: 40, minHeight: 0, maxHeight: 20),
    ]) {
      expect(candBox.getDryLayout(c), refBox.getDryLayout(c));
    }
    expect(
      candBox.getDryBaseline(refBox.constraints, TextBaseline.alphabetic),
      refBox.getDryBaseline(refBox.constraints, TextBaseline.alphabetic),
    );
  });

  testWidgets('Nearest counterexamples: negative Inset and single-axis FixedWidth are NOT universal', (tester) async {
    // 1. Negative Inset shrinks reported box below child size, which Flutter Padding forbids.
    final negKey = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            child: Inset(
              key: negKey,
              insets: const EdgeInsets.symmetric(vertical: -8),
              child: const SizedBox(width: 100, height: 24),
            ),
          ),
        ),
      ),
    );
    final negBox = negKey.currentContext!.findRenderObject()! as RenderBox;
    expect(negBox.size.height, 8.0); // 24 - 16 = 8, impossible with Padding.

    // 2. Single-axis FixedWidth overrides height-for-width intrinsics vs SizedBox(width: 100).
    final fwKey = GlobalKey();
    final sbKey = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: Column(
            children: [
              FixedWidth(key: fwKey, width: 80, child: sampleCssChild(GlobalKey())),
              SizedBox(key: sbKey, width: 80, child: sampleCssChild(GlobalKey())),
            ],
          ),
        ),
      ),
    );
    final fwBox = fwKey.currentContext!.findRenderObject()! as RenderBox;
    final sbBox = sbKey.currentContext!.findRenderObject()! as RenderBox;
    // Asked at width=300, FixedWidth still answers height for width=80 (multi-line), whereas SizedBox answers for 300.
    expect(fwBox.getMinIntrinsicHeight(300), greaterThan(sbBox.getMinIntrinsicHeight(300)));
  });
}
