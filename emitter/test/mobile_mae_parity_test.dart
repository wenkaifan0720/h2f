import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emit(
  Map<String, Object?> root, {
  String id = 'mobile_mae',
  List<Map<String, Object?>> fonts = const [],
  Options options = const Options(plain: true, states: true),
}) {
  final page = Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    if (fonts.isNotEmpty) 'fonts': fonts,
    'root': root,
  }, id: id);
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

/// Writes a minimal valid SFNT binary with `head` (upem) and `hhea` (ascent,
/// descent, lineGap) tables so `fontMetrics()` computes deterministic metrics.
File _writeMetricFont(
  Directory dir,
  String name, {
  int upem = 1000,
  int ascent = 920,
  int descent = -240,
  int lineGap = 0,
}) {
  const headOff = 44;
  const headLen = 54;
  const hheaOff = 100;
  const hheaLen = 36;
  final b = ByteData(hheaOff + hheaLen);
  // Offset table: sfntVersion=0x00010000, numTables=2.
  b.setUint32(0, 0x00010000);
  b.setUint16(4, 2);
  // Table record 0: 'head'
  b.setUint32(12, 0x68656164);
  b.setUint32(20, headOff);
  b.setUint32(24, headLen);
  // Table record 1: 'hhea'
  b.setUint32(28, 0x68686561);
  b.setUint32(36, hheaOff);
  b.setUint32(40, hheaLen);
  // head.unitsPerEm at offset +18
  b.setUint16(headOff + 18, upem);
  // hhea.ascent (+4), descent (+6), lineGap (+8)
  b.setInt16(hheaOff + 4, ascent);
  b.setInt16(hheaOff + 6, descent);
  b.setInt16(hheaOff + 8, lineGap);
  final file = File('${dir.path}/$name.ttf')..writeAsBytesSync(b.buffer.asUint8List());
  return file;
}

void main() {
  group('Rank #1: letter-spacing half-advance polarity & threshold', () {
    String emitAlign(String textAlign, String ls, {String? direction}) => _emit({
      'id': 'e0',
      'tag': 'p',
      'style': {
        'display': 'block',
        'width': '300px',
        'text-align': textAlign,
        if (direction != null) 'direction': direction,
      },
      'text': {
        'font-family': 'sans-serif',
        'font-size': '14px',
        'line-height': '20px',
        'letter-spacing': ls,
        'text-align': textAlign,
      },
      'children': [
        {'text': 'TRACKING LABEL'},
      ],
    });

    test('centered text omits dx compensation even for wide tracking', () {
      expect(emitAlign('center', '2px'), isNot(contains('Transform.translate(')));
      expect(emitAlign('-webkit-center', '-1.2px'), isNot(contains('Transform.translate(')));
    });

    test('left/start in LTR shifts -tracking/2; right/end in LTR shifts +tracking/2', () {
      expect(emitAlign('left', '0.6px'), contains(RegExp(r'Offset\(-0\.3, 0,?\)' )));
      expect(emitAlign('start', '-0.8px'), contains(RegExp(r'Offset\(0\.4, 0,?\)' )));
      expect(emitAlign('right', '0.6px'), contains(RegExp(r'Offset\(0\.3, 0,?\)' )));
      expect(emitAlign('end', '-0.8px'), contains(RegExp(r'Offset\(-0\.4, 0,?\)' )));
    });

    test('RTL reverses start/end polarity while keeping physical left/right', () {
      expect(emitAlign('start', '0.8px', direction: 'rtl'), contains(RegExp(r'Offset\(0\.4, 0,?\)' )));
      expect(emitAlign('end', '0.8px', direction: 'rtl'), contains(RegExp(r'Offset\(-0\.4, 0,?\)' )));
      expect(emitAlign('left', '0.8px', direction: 'rtl'), contains(RegExp(r'Offset\(-0\.4, 0,?\)' )));
      expect(emitAlign('right', '0.8px', direction: 'rtl'), contains(RegExp(r'Offset\(0\.4, 0,?\)' )));
      expect(emitAlign('center', '1.2px', direction: 'rtl'), isNot(contains('Transform.translate(')));
    });

    test('threshold is 0.4px in production mode', () {
      expect(emitAlign('left', '0.39px'), isNot(contains('Transform.translate(')));
      expect(emitAlign('left', '0.4px'), contains(RegExp(r'Offset\(-0\.2, 0,?\)' )));
    });

    test('Apple-gated .SF NS trak >= 0.4px emits platform-guarded non-const Offset dx', () {
      if (!File('/System/Library/Fonts/SFNS.ttf').existsSync()) return;
      final code = _emit({
        'id': 'e0',
        'tag': 'h1',
        'style': {'display': 'block', 'width': '320px', 'text-align': 'left'},
        'text': {'font-family': 'system-ui, sans-serif', 'font-size': '32px', 'line-height': '38px'},
        'children': [
          {'text': 'Display Title'},
        ],
      });
      expect(code, contains('Transform.translate('));
      expect(code, contains('offset: Offset(!kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS) ?'));
      expect(code, isNot(contains('const Offset(!kIsWeb')));
    });
  });

  group('Rank #2: Blink vs Skia vertical baseline alignment (dy)', () {
    test('emits paint-only dy clamped to [-1.5, -0.5] and combines with dx in one Transform.translate', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_rank2_dy_');
      try {
        // Choose metrics where lh=14.4 rounds DOWN to 14 (so floorLineBoxLh == null)
        // and Blink's floored half-leading sits > 0.52px above Skia's baseline:
        // fs=12, upem=1000, ascent=920 -> pa0=11, descent=-240 -> pd0=3, pa0+pd0=14.
        // lh=14.4 -> blinkAscent = 11 + floor((14.4-14)/2) = 11.
        // metricDiff = (920 - 240)*12/1000 = 8.16; skiaBase = (14.4 + 8.16)/2 + (14 - 14.4) = 10.88 (delta=+0.12).
        // Now choose ascent=1080, descent=-120 -> pa0=round(12.96)=13, pd0=round(1.44)=1,
        // lh=14.4 -> blinkAscent = 13 + floor(0.2) = 13; wait we want delta < -0.52:
        // Pick asymmetric rounding: fs=14, lh=16.4 (lhRound=16 == lhFloor=16 -> floorLineBoxLh=null).
        // upem=1000, ascent=740 (10.36 -> pa0=10), descent=-320 (4.48 -> pd0=4), pa0+pd0=14.
        // Wait: blinkAscent = 10 + floor((16.4-14)/2) = 11.
        // metricDiff = (740 - 320)*14/1000 = 5.88.
        // skiaBase = (16.4 + 5.88)/2 + (16 - 16.4) = 10.74 -> still positive.
        // For delta < -0.52 with lhRound == lhFloor: need blinkAscent < skiaBase - 0.52!
        // e.g. lh = 16.6 (lhRound=17, lhFloor=16), estLines >= 16 (long text) OR floorBase also < -0.49!
        // With ascent=900, descent=-380, fs=14:
        // pa0=round(12.6)=13, pd0=round(5.32)=5 -> pa0+pd0=18.
        // lh=17.6 (lhFloor=17, lhRound=18):
        // blinkAscent = 13 + floor((17.6-18)/2) = 13 + (-1) = 12.
        // metricDiff = (900 - 380)*14/1000 = 7.28.
        // skiaBase = (17.6 + 7.28)/2 + (18 - 17.6) = 12.44 + 0.4 = 12.84 -> delta = -0.84 (< -0.52)!
        // floorBase = (17 + 7.28)/2 = 12.14 -> blinkAscent - floorBase = -0.14 (would floor).
        // Make lh = 11.6 (lhFloor=11 < 12 -> floorLineBoxLh stays null!):
        // fs=10, ascent=900 (pa0=9), descent=-360 (pd0=4) -> pa0+pd0=13.
        // lh=11.6 (lhFloor=11 < 12, lhRound=12):
        // blinkAscent = 9 + floor((11.6 - 13)/2) = 9 - 1 = 8.
        // metricDiff = (900 - 360)*10/1000 = 5.4.
        // skiaBase = (11.6 + 5.4)/2 + (12 - 11.6) = 8.5 + 0.4 = 8.9 -> delta = -0.9!
        final font = _writeMetricFont(tmp, 'MetricTest', upem: 1000, ascent: 900, descent: -360);
        final code = _emit(
          {
            'id': 'e0',
            'tag': 'p',
            'style': {'display': 'block', 'width': '200px', 'text-align': 'left'},
            'text': {
              'font-family': 'MetricTest',
              'font-size': '10px',
              'line-height': '11.6px',
              'letter-spacing': '1px',
            },
            'children': [
              {'text': 'Compact line with off-grid baseline and tracking'},
            ],
          },
          fonts: [
            {'family': 'MetricTest', 'file': font.path, 'weight': '400', 'style': 'normal'},
          ],
        );
        expect(code, contains('LineBox('));
        // Combined single Transform.translate with both dx=-0.5 and dy=-0.9!
        expect(RegExp(r'Transform\.translate\(').allMatches(code).length, 1);
        expect(code, contains(RegExp(r'Offset\(-0\.5, -0\.9,?\)' )));
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });
  });

  group('Rank #4: native <select> UA padding & RTL directionality', () {
    Map<String, Object?> selectNode({
      String appearance = 'auto',
      String? bgImage,
      String? height,
      String? direction,
    }) => {
      'id': 'sel',
      'tag': 'select',
      'attrs': <String, String>{},
      'control': {
        'kind': 'select',
        'value': 'Option A',
        'options': ['Option A', 'Option B'],
      },
      'style': {
        'display': 'inline-block',
        'appearance': appearance,
        if (bgImage != null) 'background-image': bgImage,
        if (height != null) 'height': height,
        if (direction != null) 'direction': direction,
      },
      'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '18px'},
      'children': [
        {
          'id': 'o1',
          'tag': 'option',
          'attrs': {'value': 'a', 'selected': ''},
          'style': {'display': 'block'},
          'children': [
            {'text': 'Option A'},
          ],
        },
        {
          'id': 'o2',
          'tag': 'option',
          'attrs': {'value': 'b'},
          'style': {'display': 'block'},
          'children': [
            {'text': 'Option B'},
          ],
        },
      ],
    };

    test('auto-height native select adds EdgeInsetsDirectional.fromSTEB(4, 1, 0, 1)', () {
      final code = _emit(selectNode());
      expect(code, contains(RegExp(r'EdgeInsetsDirectional\.fromSTEB\(4, 1, 0, 1,?\)' )));
      expect(code, contains('showChevron: true'));
    });

    test('explicit-height native select adds horizontal-only EdgeInsetsDirectional.fromSTEB(4, 0, 0, 0)', () {
      final code = _emit(selectNode(height: '36px'));
      expect(code, contains(RegExp(r'EdgeInsetsDirectional\.fromSTEB\(4, 0, 0, 0,?\)' )));
      expect(code, isNot(contains(RegExp(r'EdgeInsetsDirectional\.fromSTEB\(4, 1, 0, 1,?\)' ))));
    });

    test('RTL native select wraps padded HtmlSelectValue in Directionality(textDirection: rtl)', () {
      final code = _emit(selectNode(direction: 'rtl'));
      expect(code, contains('Directionality('));
      expect(code, contains('textDirection: .rtl'));
      expect(code, contains(RegExp(r'EdgeInsetsDirectional\.fromSTEB\(4, 1, 0, 1,?\)' )));
    });

    test('appearance: none or custom background-image skips native UA padding', () {
      expect(_emit(selectNode(appearance: 'none')), isNot(contains('EdgeInsetsDirectional.fromSTEB')));
      expect(
        _emit(selectNode(bgImage: 'linear-gradient(#fff, #eee)')),
        isNot(contains('EdgeInsetsDirectional.fromSTEB')),
      );
    });
  });

  group('Rank #5: Tailwind v4 / CSS Color 4 & paint fidelity', () {
    test('5a: background-clip: text + color: transparent emits opaque white text inside ShaderMask', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'h1',
            'tag': 'h1',
            'style': {
              'display': 'block',
              'background-image': 'linear-gradient(90deg, #6366f1, #22d3ee)',
              'background-clip': 'text',
              'color': 'rgba(0, 0, 0, 0)',
            },
            'text': {
              'font-family': 'sans-serif',
              'font-size': '32px',
              'line-height': '38px',
              'color': 'rgba(0, 0, 0, 0)',
            },
            'children': [
              {'text': 'Gradient Headline'},
            ],
          },
        ],
      });
      expect(code, contains('ShaderMask('));
      expect(code, contains(RegExp(r'blendMode: (?:BlendMode)?\.srcIn')));
      expect(code, contains("Text('Gradient Headline', style: TextStyle(color: Color(0xFFFFFFFF))"));
    });

    test('5b: opacity percentage syntax lowers to normalized [0, 1] double', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {'display': 'block', 'width': '100px', 'height': '20px', 'opacity': '60%'},
          },
          {
            'id': 'b',
            'tag': 'div',
            'style': {'display': 'block', 'width': '100px', 'height': '20px', 'opacity': '100%'},
          },
          {
            'id': 'c',
            'tag': 'p',
            'style': {'display': 'block'},
            'text': {'font-size': '14px', 'line-height': '20px'},
            'children': [
              {
                'id': 's',
                'tag': 'span',
                'style': {'display': 'inline', 'opacity': '45%'},
                'text': {'font-size': '14px', 'line-height': '20px'},
                'children': [
                  {'text': 'Faded'},
                ],
              },
            ],
          },
        ],
      });
      expect(code, contains('Opacity(opacity: 0.6,'));
      expect(code, isNot(contains('Opacity(opacity: 1')));
      expect(code, contains('opacity: 0.45'));
    });

    test('5c: background-color: currentcolor and color-mix with currentcolor resolve foreground ink', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px', 'color': '#2563eb'},
        'children': [
          {
            'id': 'dot',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '12px',
              'height': '12px',
              'background-color': 'currentcolor',
            },
          },
          {
            'id': 'mix',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '12px',
              'height': '12px',
              'color': '#ef4444',
              'background-color': 'color-mix(in srgb, currentcolor 50%, transparent)',
            },
          },
        ],
      });
      expect(code, contains('Color(0xFF2563EB)'));
      expect(code, contains('Color(0x80EF4444)'));
    });

    test('5d: filter: drop-shadow emits behind-child Stack and guards keys & stateful descendants', () {
      // 1. Static card with drop-shadow + keys enabled: emits Stack and strips Key from clone.
      final keyed = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '200px'},
          'children': [
            {
              'id': 'card',
              'tag': 'div',
              'style': {
                'display': 'block',
                'width': '120px',
                'height': '40px',
                'background-color': '#ffffff',
                'filter': 'drop-shadow(rgba(0, 0, 0, 0.25) 0px 4px 8px)',
              },
              'children': [
                {
                  'id': 'inner',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '20px', 'height': '20px', 'background-color': '#3b82f6'},
                },
              ],
            },
          ],
        },
        options: const Options(plain: true, keys: true),
      );
      expect(keyed, contains('Stack('));
      expect(keyed, contains('Positioned.fill('));
      expect(keyed, contains('IgnorePointer('));
      expect(keyed, contains(RegExp(r'Offset\(0, 4,?\)' )));
      expect(keyed, contains('ImageFilter.blur(sigmaX: 8, sigmaY: 8'));
      expect(keyed, contains(RegExp(r'(?:ColorFilter)?\.mode\(Color\(0x40000000\), (?:BlendMode)?\.srcIn,?\)' )));
      // Key('inner') must appear ONCE (only on the real child, stripped from the shadow clone!).
      expect(RegExp(r"Key\('inner'\)").allMatches(keyed).length, 1);

      // 2. Interactive descendant (<button>) skips cloning safely so stateful/clickable subtrees never duplicate.
      final interactive = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px', 'filter': 'drop-shadow(0px 4px 8px rgba(0, 0, 0, 0.25))'},
        'children': [
          {
            'id': 'btn',
            'tag': 'button',
            'attrs': <String, String>{},
            'callback': 'onSubmit',
            'style': {'display': 'inline-block', 'width': '80px', 'height': '32px'},
            'children': [
              {'text': 'Save'},
            ],
          },
        ],
      });
      expect(interactive, isNot(contains('ColorFiltered(')));
      expect(interactive, isNot(contains('ImageFilter.blur(')));
    });
  });

  group('Rank #6: SVG objectBoundingBox diagonal linearGradient normalization', () {
    String emitSvg(String svg) => _emit({
      'id': 'root',
      'tag': 'svg',
      'style': {'display': 'block', 'width': '200px', 'height': '50px'},
      'svg': svg,
    });

    double evalGradT(double x, double y, double x1, double y1, double x2, double y2) {
      final dx = x2 - x1, dy = y2 - y1;
      return ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy);
    }

    test('rewrites non-square rect diagonal objectBoundingBox gradient to exact userSpaceOnUse math', () {
      final code = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 50">'
        '<defs><linearGradient id="g1" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#f00"/><stop offset="100%" stop-color="#00f"/>'
        '</linearGradient></defs>'
        '<rect x="0" y="0" width="200" height="50" fill="url(#g1)"/>'
        '</svg>',
      );
      expect(code, contains('gradientUnits="userSpaceOnUse"'));
      final m = RegExp(r'x1="([^"]+)" y1="([^"]+)" x2="([^"]+)" y2="([^"]+)"').firstMatch(code);
      expect(m, isNotNull);
      final x1 = double.parse(m![1]!);
      final y1 = double.parse(m[2]!);
      final x2 = double.parse(m[3]!);
      final y2 = double.parse(m[4]!);
      // SVG 1.1 §13.2.2 identity check across all 4 corners of [0,200]x[0,50]:
      expect(evalGradT(0, 0, x1, y1, x2, y2), closeTo(0.0, 1e-3));
      expect(evalGradT(200, 0, x1, y1, x2, y2), closeTo(0.5, 1e-3));
      expect(evalGradT(0, 50, x1, y1, x2, y2), closeTo(0.5, 1e-3));
      expect(evalGradT(200, 50, x1, y1, x2, y2), closeTo(1.0, 1e-3));
    });

    test('computes exact tight extrema for <path> cubic/quadratic/arc (including glued flags), <ellipse>, <polygon>', () {
      // Path with cubic bulge reaching y=0 and arc with glued flags `01`:
      // Semicircle top from (0,40) to (160,40) with rx=80, ry=40 -> exact bbox [0, 160] x [0, 40] (4:1 aspect).
      final arcCode = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 160 40">'
        '<defs><linearGradient id="ag" x1="0" y1="0" x2="1" y2="1">'
        '<stop offset="0" stop-color="#0f0"/><stop offset="1" stop-color="#00f"/>'
        '</linearGradient></defs>'
        '<path d="M0 40 A80 40 0 01160 40 Z" fill="url(#ag)"/>'
        '</svg>',
      );
      expect(arcCode, contains('gradientUnits="userSpaceOnUse"'));
      final am = RegExp(r'x1="([^"]+)" y1="([^"]+)" x2="([^"]+)" y2="([^"]+)"').firstMatch(arcCode)!;
      final ax1 = double.parse(am[1]!), ay1 = double.parse(am[2]!), ax2 = double.parse(am[3]!), ay2 = double.parse(am[4]!);
      // Bbox is [0,160]x[0,40] -> top-right (160,0) and bottom-left (0,40) must evaluate to t=0.5!
      expect(evalGradT(160, 0, ax1, ay1, ax2, ay2), closeTo(0.5, 1e-3));
      expect(evalGradT(0, 40, ax1, ay1, ax2, ay2), closeTo(0.5, 1e-3));
      expect(evalGradT(160, 40, ax1, ay1, ax2, ay2), closeTo(1.0, 1e-3));

      // Cubic Bezier where control points overshoot endpoints:
      // M0 20 C0 -20 120 -20 120 20 Z -> y(0.5) = -10, so tight bbox is [0, 120] x [-10, 20] (W=120, H=30).
      final cubicCode = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 -10 120 30">'
        '<defs><linearGradient id="cg" x1="0" y1="0" x2="1" y2="1">'
        '<stop offset="0" stop-color="#f00"/><stop offset="1" stop-color="#ff0"/>'
        '</linearGradient></defs>'
        '<path d="M0 20 C0 -20 120 -20 120 20 Z" fill="url(#cg)"/>'
        '</svg>',
      );
      expect(cubicCode, contains('gradientUnits="userSpaceOnUse"'));
      final cm = RegExp(r'x1="([^"]+)" y1="([^"]+)" x2="([^"]+)" y2="([^"]+)"').firstMatch(cubicCode)!;
      expect(double.parse(cm[1]!), closeTo(0.0, 1e-2));
      expect(double.parse(cm[2]!), closeTo(-10.0, 1e-2));

      // Non-square ellipse + polygon:
      final ellCode = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 60">'
        '<defs><linearGradient id="eg" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#fff"/><stop offset="100%" stop-color="#000"/>'
        '</linearGradient></defs>'
        '<ellipse cx="100" cy="30" rx="80" ry="20" fill="url(#eg)"/>'
        '</svg>',
      );
      expect(ellCode, contains('gradientUnits="userSpaceOnUse"'));
      expect(ellCode, contains('x1="20" y1="10"'));
    });

    test('clones shared gradient per distinct non-square bbox and leaves square/axial/transformed gradients untouched', () {
      final sharedCode = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200">'
        '<defs><linearGradient id="sh" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#f00"/><stop offset="100%" stop-color="#00f"/>'
        '</linearGradient></defs>'
        '<rect x="0" y="0" width="200" height="40" fill="url(#sh)"/>'
        '<rect x="0" y="50" width="40" height="150" fill="url(#sh)"/>'
        '</svg>',
      );
      expect(sharedCode, contains('id="sh" gradientUnits="userSpaceOnUse"'));
      expect(sharedCode, contains('id="sh_u1" gradientUnits="userSpaceOnUse"'));
      expect(sharedCode, contains('fill="url(#sh_u1)"'));

      // Square rect, axial gradient, and gradientTransform stay untouched.
      final squareCode = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<defs>'
        '<linearGradient id="sq" x1="0%" y1="0%" x2="100%" y2="100%"><stop offset="0%" stop-color="#f00"/><stop offset="100%" stop-color="#00f"/></linearGradient>'
        '<linearGradient id="ax" x1="0%" y1="0%" x2="100%" y2="0%"><stop offset="0%" stop-color="#f00"/><stop offset="100%" stop-color="#00f"/></linearGradient>'
        '<linearGradient id="tr" x1="0%" y1="0%" x2="100%" y2="100%" gradientTransform="rotate(45)"><stop offset="0%" stop-color="#f00"/><stop offset="100%" stop-color="#00f"/></linearGradient>'
        '</defs>'
        '<rect x="0" y="0" width="100" height="100" fill="url(#sq)"/>'
        '<rect x="0" y="0" width="100" height="20" fill="url(#ax)"/>'
        '<rect x="0" y="20" width="100" height="20" fill="url(#tr)"/>'
        '</svg>',
      );
      expect(squareCode, isNot(contains('userSpaceOnUse')));
    });
  });

  group('Live Flutter analyze & widget test across all 6 fixes', () {
    test('generated modular package passes strict flutter analyze and runtime platform/widget checks', () async {
      if (!File('/System/Library/Fonts/SFNS.ttf').existsSync()) return;
      final tmp = Directory.systemTemp.createTempSync('h2f_mobile_mae_live_');
      try {
        final outDir = Directory('${tmp.path}/pkg');
        final page = Page.fromJson({
          'viewport': {'width': 390, 'height': 844},
          'root': {
            'id': 'root',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '12px',
              'width': '390px',
              'padding-top': '16px',
              'padding-right': '16px',
              'padding-bottom': '16px',
              'padding-left': '16px',
              'background-color': '#ffffff',
            },
            'children': [
              {
                'id': 'sf',
                'tag': 'p',
                'style': {'display': 'block'},
                'text': {'font-family': 'system-ui, sans-serif', 'font-size': '15px', 'line-height': '20px'},
                'children': [
                  {'text': 'Apple gated trak body'},
                ],
              },
              {
                'id': 'grad',
                'tag': 'h1',
                'style': {
                  'display': 'block',
                  'background-image': 'linear-gradient(90deg, #6366f1, #22d3ee)',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '28px',
                  'line-height': '34px',
                  'color': 'transparent',
                },
                'children': [
                  {'text': 'Gradient Title'},
                ],
              },
              {
                'id': 'cur',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '24px',
                  'height': '24px',
                  'color': '#2563eb',
                  'background-color': 'currentcolor',
                  'opacity': '60%',
                  'filter': 'drop-shadow(0px 4px 8px rgba(0, 0, 0, 0.25))',
                },
              },
              {
                'id': 'sel',
                'tag': 'select',
                'attrs': <String, String>{},
                'control': {
                  'kind': 'select',
                  'value': 'Daily',
                  'options': ['Daily', 'Weekly'],
                },
                'style': {'display': 'inline-block', 'appearance': 'auto', 'direction': 'rtl'},
                'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '18px'},
                'children': [
                  {
                    'id': 'o1',
                    'tag': 'option',
                    'attrs': {'value': 'daily', 'selected': ''},
                    'style': {'display': 'block'},
                    'children': [
                      {'text': 'Daily'},
                    ],
                  },
                ],
              },
              {
                'id': 'svg',
                'tag': 'svg',
                'style': {'display': 'block', 'width': '200px', 'height': '50px'},
                'svg':
                    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 50">'
                    '<defs><linearGradient id="bg" x1="0%" y1="0%" x2="100%" y2="100%">'
                    '<stop offset="0%" stop-color="#6366f1"/><stop offset="100%" stop-color="#22d3ee"/>'
                    '</linearGradient></defs>'
                    '<rect x="0" y="0" width="200" height="50" fill="url(#bg)"/>'
                    '</svg>',
              },
            ],
          },
        }, id: 'parity_screen');

        writePackage(
          [page],
          outDir.path,
          name: 'parity_pkg',
          options: const Options(
            plain: true,
            states: true,
            sourceShapeOnly: true,
            splitStyles: true,
            splitSections: true,
            layout: PackageLayout.modular,
          ),
        );

        var pubGet = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: outDir.path);
        if (pubGet.exitCode != 0) {
          pubGet = await Process.run('flutter', ['pub', 'get'], workingDirectory: outDir.path);
        }
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyze = await Process.run(
          'flutter',
          ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: outDir.path,
        );
        expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

        // Write a live Flutter widget test verifying runtime platform switching for Apple-gated trak
        // and clean rendering of ShaderMask, Opacity(0.6), currentcolor, drop-shadow, and RTL select.
        File('${outDir.path}/test/parity_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:parity_pkg/parity_pkg.dart';

void main() {
  testWidgets('Apple-gated trak activates on macOS/iOS and stays 0 on Android/Linux', (tester) async {
    Future<double?> measureLetterSpacing(TargetPlatform platform) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(390, 844)),
              child: ParityScreen(key: UniqueKey()),
            ),
          ),
        );
        final el = tester.element(find.text('Apple gated trak body'));
        final text = el.widget as Text;
        final merged = DefaultTextStyle.of(el).style.merge(text.style);
        return merged.letterSpacing;
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    expect(await measureLetterSpacing(TargetPlatform.macOS), closeTo(-0.2344, 1e-4));
    expect(await measureLetterSpacing(TargetPlatform.iOS), closeTo(-0.2344, 1e-4));
    expect(await measureLetterSpacing(TargetPlatform.android), 0.0);
    expect(await measureLetterSpacing(TargetPlatform.linux), 0.0);

    // Verify ShaderMask has opaque white text, Opacity is 0.6, and no exceptions occurred.
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: ParityScreen(),
        ),
      ),
    );
    expect(find.byType(ShaderMask), findsOneWidget);
    final gradText = tester.widget<Text>(find.text('Gradient Title'));
    expect(gradText.style?.color, const Color(0xFFFFFFFF));
    final op = tester.widget<Opacity>(find.byType(Opacity));
    expect(op.opacity, closeTo(0.6, 1e-4));
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = await Process.run(
          'flutter',
          ['test', 'test/parity_runtime_test.dart'],
          workingDirectory: outDir.path,
        );
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
