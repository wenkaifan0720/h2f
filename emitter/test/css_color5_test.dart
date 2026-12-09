/// Unit tests for CSS Color 5 §4 relative color syntax across rgb/hsl/oklab/oklch.
library;

import 'package:h2f/src/css/color.dart';
import 'package:h2f/src/css/named.dart';
import 'package:test/test.dart';

void main() {
  test('rgb(from <origin> r g b / alpha) preserves channels and overrides alpha', () {
    final c = cssColor('rgb(from #3b82f6 r g b / 0.5)');
    expect(c, isNotNull);
    expect((c! >> 24) & 0xFF, 128);
    expect((c >> 16) & 0xFF, 0x3b);
    expect((c >> 8) & 0xFF, 0x82);
    expect(c & 0xFF, 0xf6);

    final named = cssColor('rgb(from red r g b / 50%)');
    expect(named, 0x80FF0000);
  });

  test('hsl(from ...) and oklch(from ...) support channel calc() arithmetic', () {
    final lighter = cssColor('oklch(from #3b82f6 calc(l + 0.15) c h)');
    final orig = cssColor('#3b82f6')!;
    expect(lighter, isNotNull);
    // Lightening increases overall luminance (higher RGB channels than origin).
    final origSum = ((orig >> 16) & 0xFF) + ((orig >> 8) & 0xFF) + (orig & 0xFF);
    final lightSum = ((lighter! >> 16) & 0xFF) + ((lighter >> 8) & 0xFF) + (lighter & 0xFF);
    expect(lightSum, greaterThan(origSum));

    final halfAlpha = parseCssColor('rgb(from rgb(100, 150, 200) r g b / calc(alpha * 0.5))');
    expect(halfAlpha, 0x806496C8);

    final hslFlip = cssColor('hsl(from #ff0000 calc(h + 120) s l)');
    expect(hslFlip, isNotNull);
    expect((hslFlip! >> 8) & 0xFF, greaterThan(240)); // green channel near 255
    expect((hslFlip >> 16) & 0xFF, lessThan(15)); // red channel near 0
  });
}
