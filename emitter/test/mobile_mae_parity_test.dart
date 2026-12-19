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

    test('RTL reverses start/end polarity while keeping physical left/right and emits consistent TextAlign + TextDirection.rtl', () {
      final rtlStart = emitAlign('start', '0.8px', direction: 'rtl');
      expect(rtlStart, contains('textDirection: .rtl'));
      expect(rtlStart, contains('textAlign: .right'));
      expect(rtlStart, contains(RegExp(r'Offset\(0\.4, 0,?\)' )));

      final rtlEnd = emitAlign('end', '0.8px', direction: 'rtl');
      expect(rtlEnd, contains('textDirection: .rtl'));
      expect(rtlEnd, contains('textAlign: .left'));
      expect(rtlEnd, contains(RegExp(r'Offset\(-0\.4, 0,?\)' )));

      final rtlLeft = emitAlign('left', '0.8px', direction: 'rtl');
      expect(rtlLeft, contains('textDirection: .rtl'));
      expect(rtlLeft, contains('textAlign: .left'));
      expect(rtlLeft, contains(RegExp(r'Offset\(-0\.4, 0,?\)' )));

      final rtlRight = emitAlign('right', '0.8px', direction: 'rtl');
      expect(rtlRight, contains('textDirection: .rtl'));
      expect(rtlRight, contains('textAlign: .right'));
      expect(rtlRight, contains(RegExp(r'Offset\(0\.4, 0,?\)' )));

      final rtlCenter = emitAlign('center', '1.2px', direction: 'rtl');
      expect(rtlCenter, contains('textDirection: .rtl'));
      expect(rtlCenter, contains('textAlign: .center'));
      // RTL InlineFlow (e.g. Hebrew text with an opacity span) emits textDirection: .rtl too!
      final rtlInlineFlow = _emit({
        'id': 'p_rtl',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'direction': 'rtl', 'text-align': 'start'},
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'text-align': 'start'},
        'children': [
          {'text': 'שלום '},
          {
            'id': 'op',
            'tag': 'span',
            'style': {'display': 'inline', 'opacity': '0.5'},
            'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px'},
            'children': [
              {'text': 'עולם'},
            ],
          },
        ],
      });
      expect(rtlInlineFlow, contains('InlineFlow('));
      expect(rtlInlineFlow, contains('textDirection: .rtl'));
      expect(rtlInlineFlow, contains('textAlign: .right'));
    });

    test('fluid tracking applies 0.4px compensation threshold at runtime when min clamp is below threshold', () {
      // clamp(36px, 4.6vw, 62px) with -0.01em: tracking is -0.36px (< 0.4) at w=700, -0.62px (>= 0.4) at w=1440.
      final page = Page.fromJson({
        'viewport': {'width': 1024, 'height': 900},
        'root': {
          'id': 'e0',
          'tag': 'div',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'e1',
              'tag': 'h1',
              'style': {
                'display': 'block',
                'font-size': 'clamp(36px, 4.6vw, 62px)',
                'line-height': '1.2',
                'letter-spacing': '-0.471px',
              },
              'text': {
                'font-size': '47.104px',
                'line-height': '56.5248px',
                'letter-spacing': '-0.471px',
                'color': 'rgb(26, 22, 19)',
              },
              'ranges': [
                {
                  'min': 0,
                  'max': 639,
                  'style': {'font-size': '36px', 'letter-spacing': '-0.36px'},
                  'text': {'font-size': '36px', 'line-height': '43.2px', 'letter-spacing': '-0.36px'},
                },
                {
                  'min': 1181,
                  'max': null,
                  'style': {'letter-spacing': '-0.62px'},
                  'text': {'font-size': '62px', 'line-height': '74.4px', 'letter-spacing': '-0.62px'},
                },
              ],
              'children': [
                {'text': 'Sub-threshold fluid heading'},
              ],
            },
          ],
        },
      }, id: 'fluid_thresh');
      final code = (Emitter(page, Tokens(), options: const Options(plain: true, states: true))..lower()).render();
      // Runtime guard: fs >= 40 ? (fs * 0.005) : 0.0 (so w=700 -> fs=36 -> 0.0, w=1440 -> fs=62 -> 0.31!).
      expect(code, contains('fs >= 40 ? (fs * 0.005) : 0.0'));

      // clamp(36px, 4.6vw, 62px) with -0.008em sampled ONLY at 390px (-0.288px) and 1024px (-0.3768px):
      // clamp upper bound 62px reaches -0.496px (>= 0.4), so runtime guard fs >= 50 ? (fs * 0.004) : 0.0
      // MUST still emit (0.0 at w=700/1024, +0.248 at w=1440 where fs=62)!
      final unsampledMaxPage = Page.fromJson({
        'viewport': {'width': 1024, 'height': 900},
        'root': {
          'id': 'e0',
          'tag': 'div',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'e1',
              'tag': 'h1',
              'style': {
                'display': 'block',
                'font-size': 'clamp(36px, 4.6vw, 62px)',
                'line-height': '1.2',
                'letter-spacing': '-0.3768px',
              },
              'text': {
                'font-size': '47.104px',
                'line-height': '56.5248px',
                'letter-spacing': '-0.3768px',
                'color': 'rgb(26, 22, 19)',
              },
              'ranges': [
                {
                  'min': 0,
                  'max': 639,
                  'style': {'font-size': '36px', 'letter-spacing': '-0.288px'},
                  'text': {'font-size': '36px', 'line-height': '43.2px', 'letter-spacing': '-0.288px'},
                },
              ],
              'children': [
                {'text': 'Clamp max reaches 0.4px above 1348px'},
              ],
            },
          ],
        },
      }, id: 'fluid_max_bound');
      final maxCode = (Emitter(unsampledMaxPage, Tokens(), options: const Options(plain: true, states: true))..lower()).render();
      expect(maxCode, contains('fs >= 50 ? (fs * 0.004) : 0.0'));

      // Compound fluid calc(clamp(16px, 4vw, 36px) + 20px) with -0.008em sampled at 36px (-0.288px)
      // and 44px (-0.352px): inner clamp(16, 36) MUST NOT be mistaken for outer upper bound 36px
      // (outer range reaches 56px -> -0.448px >= 0.4px -> dx = +0.224px)!
      final compoundClampPage = Page.fromJson({
        'viewport': {'width': 600, 'height': 900},
        'root': {
          'id': 'e0',
          'tag': 'div',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'e1',
              'tag': 'h1',
              'style': {
                'display': 'block',
                'font-size': 'calc(clamp(16px, 4vw, 36px) + 20px)',
                'line-height': '1.2',
                'letter-spacing': '-0.352px',
              },
              'text': {
                'font-size': '44px',
                'line-height': '52.8px',
                'letter-spacing': '-0.352px',
                'color': 'rgb(26, 22, 19)',
              },
              'ranges': [
                {
                  'min': 0,
                  'max': 450,
                  'style': {'font-size': '36px', 'letter-spacing': '-0.288px'},
                  'text': {'font-size': '36px', 'line-height': '43.2px', 'letter-spacing': '-0.288px'},
                },
              ],
              'children': [
                {'text': 'Compound clamp heading'},
              ],
            },
          ],
        },
      }, id: 'fluid_compound_clamp');
      final compoundCode =
          (Emitter(compoundClampPage, Tokens(), options: const Options(plain: true, states: true))..lower()).render();
      expect(compoundCode, contains('fs >= 50 ? (fs * 0.004) : 0.0'));
    });

    test('R5 fluid clamp() font-size and em letter-spacing emit continuous dx and continuous per-width dy', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_r5_fluid_');
      try {
        // 1. Without loaded font metrics: continuous fluid dx, zero sampled dy.
        final pageNoMetrics = Page.fromJson({
          'viewport': {'width': 1024, 'height': 900},
          'root': {
            'id': 'e0',
            'tag': 'div',
            'style': {'display': 'block'},
            'children': [
              {
                'id': 'e1',
                'tag': 'h1',
                'style': {
                  'display': 'block',
                  'font-size': 'clamp(36px, 4.6vw, 62px)',
                  'line-height': '1.02',
                  'letter-spacing': '-1.1776px',
                },
                'text': {
                  'font-size': '47.104px',
                  'line-height': '48.0461px',
                  'letter-spacing': '-1.1776px',
                  'color': 'rgb(26, 22, 19)',
                },
                'ranges': [
                  {
                    'min': 0,
                    'max': 639,
                    'style': {'font-size': '36px', 'letter-spacing': '-0.9px'},
                    'text': {'font-size': '36px', 'line-height': '36.72px', 'letter-spacing': '-0.9px'},
                  },
                  {
                    'min': 1181,
                    'max': null,
                    'style': {'letter-spacing': '-1.55px'},
                    'text': {'font-size': '62px', 'line-height': '63.24px', 'letter-spacing': '-1.55px'},
                  },
                ],
                'children': [
                  {'text': 'Houses that hold the quiet of a place.'},
                ],
              },
            ],
          },
        }, id: 'r5_fluid');
        final code = (Emitter(pageNoMetrics, Tokens(), options: const Options(plain: true, states: true))..lower()).render();
        // Continuous fluid dx expression ((width * 0.046).clamp(36, 62).toDouble() * 0.0125), never fixed sampled 0.5888!
        expect(code, contains('* 0.0125'));
        expect(code, isNot(contains('0.5888')));
        expect(code, contains(RegExp(r'Offset\([^\n]*\* 0\.0125[^\n]*,\s*0,?\s*\)')));

        // 2. With loaded font metrics: dy is computed continuously from runtime fluid fs (not frozen sampled metrics).
        final font = _writeMetricFont(tmp, 'FluidSerif', upem: 2048, ascent: 1878, descent: -449);
        final pageWithMetrics = Page.fromJson({
          'viewport': {'width': 1024, 'height': 900},
          'fonts': [
            {'family': 'FluidSerif', 'file': font.path, 'weight': '400', 'style': 'normal'},
          ],
          'root': {
            'id': 'e0',
            'tag': 'div',
            'style': {'display': 'block'},
            'children': [
              {
                'id': 'e1',
                'tag': 'h1',
                'style': {
                  'display': 'block',
                  'font-size': 'clamp(36px, 4.6vw, 62px)',
                  'line-height': '1.02',
                  'letter-spacing': '-1.1776px',
                },
                'text': {
                  'font-family': 'FluidSerif',
                  'font-size': '47.104px',
                  'line-height': '48.0461px',
                  'letter-spacing': '-1.1776px',
                  'color': 'rgb(26, 22, 19)',
                },
                'ranges': [
                  {
                    'min': 0,
                    'max': 639,
                    'style': {'font-size': '36px', 'letter-spacing': '-0.9px'},
                    'text': {
                      'font-family': 'FluidSerif',
                      'font-size': '36px',
                      'line-height': '36.72px',
                      'letter-spacing': '-0.9px',
                    },
                  },
                  {
                    'min': 1181,
                    'max': null,
                    'style': {'letter-spacing': '-1.55px'},
                    'text': {
                      'font-family': 'FluidSerif',
                      'font-size': '62px',
                      'line-height': '63.24px',
                      'letter-spacing': '-1.55px',
                    },
                  },
                ],
                'children': [
                  {'text': 'Houses that hold the quiet of a place.'},
                ],
              },
            ],
          },
        }, id: 'r5_fluid_metrics');
        final mCode = (Emitter(pageWithMetrics, Tokens(), options: const Options(plain: true, states: true))..lower()).render();
        expect(mCode, contains('* 0.0125'));
        expect(mCode, isNot(contains('0.5888')));
        // Fluid branch computes continuous per-width dy from ((width * 0.046).clamp(36, 62).toDouble()).
        expect(mCode, contains('((double fs) {'));
        expect(mCode, contains('((width * 0.046).clamp(36, 62).toDouble())'));
      } finally {
        tmp.deleteSync(recursive: true);
      }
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

    test('5a-ext: background-clip: text honors -webkit-text-fill-color precedence & preserves opaque descendants', () {
      // 1. Opaque -webkit-text-fill-color overrides color: transparent (must NOT be invisible or ShaderMask'd).
      final overridden = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '300px',
          'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
          'background-clip': 'text',
          'color': 'transparent',
          '-webkit-text-fill-color': '#111111',
        },
        'text': {
          'font-family': 'sans-serif',
          'font-size': '20px',
          'line-height': '24px',
          'color': 'transparent',
          '-webkit-text-fill-color': '#111111',
        },
        'children': [
          {'text': 'Visible Dark Text'},
        ],
      });
      expect(overridden, isNot(contains('ShaderMask(')));
      expect(overridden, contains('Color(0xFF111111)'));

      // 2. Mixed opaque child span + opaque child box inside bg-clip-text:
      // yellow box must NOT sit under ShaderMask, and opaque red span keeps red outside mask!
      final mixed = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '320px',
          'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
          'background-clip': 'text',
          'color': 'rgba(0, 0, 0, 0)',
        },
        'text': {
          'font-family': 'sans-serif',
          'font-size': '20px',
          'line-height': '26px',
          'color': 'rgba(0, 0, 0, 0)',
        },
        'children': [
          {'text': 'Grad '},
          {
            'id': 'red',
            'tag': 'span',
            'style': {'display': 'inline', 'color': '#ff0000'},
            'text': {'font-family': 'sans-serif', 'font-size': '20px', 'line-height': '26px', 'color': '#ff0000'},
            'children': [
              {'text': 'Red'},
            ],
          },
          {
            'id': 'box',
            'tag': 'div',
            'style': {'display': 'block', 'width': '80px', 'height': '24px', 'background-color': '#ffff00'},
          },
        ],
      });
      expect(mixed, contains('ShaderMask('));
      expect(mixed, contains('ExcludeSemantics('));
      expect(mixed, contains('Color(0xFFFF0000)'));
      expect(mixed, contains('Color(0xFFFFFF00)'));
      // Yellow child box is emitted outside the ShaderMask (Column sibling of the text Stack, not wrapped by ShaderMask).
      expect(mixed.indexOf('Color(0xFFFFFF00)'), greaterThan(mixed.indexOf('ShaderMask(')));

      // 3. Inline <span> with bg-clip-text stays in Text.rich via GlyphBackgrounds + GlyphBackgroundSpan:
      // exact owner-local bounds, zero InlineAtom/WidgetSpan/mid-word ZWSP, and O(k) size!
      final inlineSpan = _emit({
        'id': 'p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'foo'},
          {
            'id': 'g1',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'rgba(0, 0, 0, 0)',
            },
            'text': {
              'font-family': 'sans-serif',
              'font-size': '16px',
              'line-height': '22px',
              'color': 'rgba(0, 0, 0, 0)',
            },
            'children': [
              {'text': 'bar multi word'},
            ],
          },
        ],
      });
      expect(inlineSpan, contains('GlyphBackgrounds('));
      expect(inlineSpan, contains('GlyphBackgroundSpan('));
      expect(inlineSpan, contains('Text.rich('));
      expect(inlineSpan, isNot(contains('InlineAtom')));
      expect(inlineSpan, isNot(contains('InlineFlow')));
      expect(inlineSpan, isNot(contains('WidgetSpan')));
      expect(inlineSpan, isNot(contains(r'\u200B')));

      // 4. 64 adjacent inline gradient spans emit O(k) linear Dart (1 Text.rich + 64 GlyphBackgroundSpans, < 16 KB).
      final manyInline = _emit({
        'id': 'p64',
        'tag': 'p',
        'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#111111'},
        'children': [
          for (var i = 0; i < 64; i++)
            {
              'id': 's$i',
              'tag': 'span',
              'style': {
                'display': 'inline',
                'background-image': 'linear-gradient(90deg, #${(i * 3).toRadixString(16).padLeft(2, '0')}00ff, #00ff00)',
                'background-clip': 'text',
                'color': 'transparent',
              },
              'text': {
                'font-family': 'sans-serif',
                'font-size': '14px',
                'line-height': '20px',
                'color': 'transparent',
              },
              'children': [
                {'text': 'w$i '},
              ],
            },
        ],
      });
      expect(manyInline.length, lessThan(16384));
      expect(RegExp(r'Text\.rich\(').allMatches(manyInline).length, 1);
      expect(RegExp(r'GlyphBackgroundSpan\(').allMatches(manyInline).length, 64);

      // 5. -webkit-text-fill-color: initial stops ancestor walk (child reverts to its own red color).
      final initialReset = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '300px',
          'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
          'background-clip': 'text',
          '-webkit-text-fill-color': 'transparent',
        },
        'text': {
          'font-family': 'sans-serif',
          'font-size': '20px',
          'line-height': '26px',
          '-webkit-text-fill-color': 'transparent',
        },
        'children': [
          {'text': 'Grad '},
          {
            'id': 'reset_red',
            'tag': 'span',
            'style': {'display': 'inline', 'color': '#ff0000', '-webkit-text-fill-color': 'initial'},
            'text': {
              'font-family': 'sans-serif',
              'font-size': '20px',
              'line-height': '26px',
              'color': '#ff0000',
              '-webkit-text-fill-color': 'initial',
            },
            'children': [
              {'text': 'Red'},
            ],
          },
        ],
      });
      expect(initialReset, contains('ShaderMask('));
      expect(initialReset, contains('Color(0xFFFF0000)'));

      // 6. Emoji inside or after bg-clip-text preserves BOTH gradient mask AND visible emoji!
      final inlineEmoji = _emit({
        'id': 'p_em',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {
            'id': 'ge',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {
              'font-family': 'sans-serif',
              'font-size': '18px',
              'line-height': '24px',
              'color': 'transparent',
            },
            'children': [
              {'text': 'Hello'},
            ],
          },
          {'text': ' 👋'},
        ],
      });
      expect(inlineEmoji, contains('GlyphBackgrounds('));
      expect(inlineEmoji, contains('GlyphBackgroundSpan('));
      expect(inlineEmoji, contains('👋'));

      final blockEmoji = _emit({
        'id': 'd_em',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'Hello 👋'},
        ],
      });
      expect(blockEmoji, contains('ShaderMask('));
      expect(blockEmoji, contains('Color(0xFFFFFFFF)'));
      expect(blockEmoji, contains('👋'));

      // 7. InlineFlow path (opacity on gradient span, padding on gradient span, opacity on sibling span)
      // must mask the gradient text instead of dropping it to transparent!
      final flowOpacitySelf = _emit({
        'id': 'p_op1',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'gs1',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'opacity': '0.5',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Grad'},
            ],
          },
        ],
      });
      expect(flowOpacitySelf, contains('InlineFlow('));
      expect(flowOpacitySelf, contains('ShaderMask('));
      expect(flowOpacitySelf, contains('Color(0xFFFFFFFF)'));
      expect(flowOpacitySelf, contains('opacity: 0.5'));

      final flowPaddingSelf = _emit({
        'id': 'p_pad',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'gs2',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '3px',
              'padding-right': '3px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Padded'},
            ],
          },
        ],
      });
      expect(flowPaddingSelf, contains('InlineFlow('));
      expect(flowPaddingSelf, contains('ShaderMask('));
      expect(flowPaddingSelf, contains('Color(0xFFFFFFFF)'));

      final flowOpacitySibling = _emit({
        'id': 'p_sib',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 'gs3',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Grad'},
            ],
          },
          {'text': ' '},
          {
            'id': 'sib',
            'tag': 'span',
            'style': {'display': 'inline', 'opacity': '0.5'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
            'children': [
              {'text': 'Sibling'},
            ],
          },
        ],
      });
      expect(flowOpacitySibling, contains('InlineFlow('));
      expect(flowOpacitySibling, contains('ShaderMask('));
      expect(flowOpacitySibling, contains('Color(0xFFFFFFFF)'));

      // 8. Depth-10 nested opacity gradient + inline-block atoms stays strictly O(d) (never 2^10 = 1024!).
      Map<String, Object?> deepAtom = {
        'id': 'leaf_a',
        'tag': 'span',
        'style': {'display': 'inline-block', 'width': '20px', 'height': '16px'},
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#111111'},
        'children': [
          {'text': 'Leaf'},
        ],
      };
      for (var d = 9; d >= 0; d--) {
        deepAtom = {
          'id': 'ib$d',
          'tag': 'span',
          'style': {'display': 'inline-block'},
          'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#111111'},
          'children': [
            {
              'id': 'og$d',
              'tag': 'span',
              'style': {
                'display': 'inline',
                'opacity': '0.9',
                'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                'background-clip': 'text',
                'color': 'transparent',
              },
              'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'transparent'},
              'children': [
                {'text': 'L$d '},
                deepAtom,
              ],
            },
          ],
        };
      }
      final deepCode = _emit({
        'id': 'root_deep',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [deepAtom],
      });
      expect(deepCode.length, lessThan(24000));
      expect(RegExp(r'InlineFlow\(').allMatches(deepCode).length, lessThanOrEqualTo(12));
      for (var d = 0; d < 10; d++) {
        expect(deepCode, contains('L$d'));
      }

      // 9. Callback sibling (<button onclick=...>) next to gradient span in BOTH InlineFlow (padded)
      // and plain Text.rich (inline callback chip) NEVER drops the gradient mask or clones GestureDetector!
      final flowWithCallback = _emit({
        'id': 'p_cb_flow',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 'g_cb1',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '2px',
              'padding-right': '2px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Masked'},
            ],
          },
          {'text': ' '},
          {
            'id': 'btn_cb1',
            'tag': 'button',
            'attrs': <String, String>{},
            'callback': 'onAction',
            'style': {'display': 'inline-block', 'width': '60px', 'height': '24px'},
            'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#111111'},
            'children': [
              {'text': 'Click'},
            ],
          },
        ],
      });
      expect(flowWithCallback, contains('ShaderMask('));
      expect(flowWithCallback, contains('Color(0xFFFFFFFF)'));
      expect(RegExp(r'GestureDetector\(').allMatches(flowWithCallback).length, 1);

      final richWithCallback = _emit({
        'id': 'p_cb_rich',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 'g_cb2',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '2px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MaskedMargin'},
            ],
          },
          {'text': ' '},
          {
            'id': 'link_cb2',
            'tag': 'span',
            'callback': 'onGo',
            'style': {'display': 'inline', 'padding-left': '4px', 'padding-right': '4px', 'color': '#2563eb'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#2563eb'},
            'children': [
              {'text': 'Go'},
            ],
          },
        ],
      });
      expect(richWithCallback, contains('ShaderMask('));
      expect(richWithCallback, contains('Color(0xFFFFFFFF)'));
      expect(richWithCallback, contains('MaskedMargin'));
      expect(RegExp(r'GestureDetector\(').allMatches(richWithCallback).length, 1);

      // 9b. Two separate margin-left spans sharing the SAME gradient keep distinct owner-local ShaderMasks!
      final sameGradDistinct = _emit({
        'id': 'p_same_grad',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 'sg1',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '2px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'First'},
            ],
          },
          {
            'id': 'sg2',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '2px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Second'},
            ],
          },
        ],
      });
      expect(RegExp(r'ShaderMask\(').allMatches(sameGradDistinct).length, 2);

      // 9c. Transparent inline chip (<a> with border) inside a mixed block bg-clip-text keeps its own ShaderMask!
      final mixedBlockChip = _emit({
        'id': 'p_mbc',
        'tag': 'p',
        'style': {
          'display': 'block',
          'width': '300px',
          'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
        'children': [
          {'text': 'Hello '},
          {
            'id': 'a_mbc',
            'tag': 'a',
            'attrs': {'href': '#go'},
            'style': {
              'display': 'inline',
              'border-left-width': '1px',
              'border-left-style': 'solid',
              'border-left-color': '#ef4444',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Chip'},
            ],
          },
        ],
      });
      expect(RegExp(r'ShaderMask\(').allMatches(mixedBlockChip).length, 2);
      expect(mixedBlockChip, contains(RegExp(r"Text\('Hello', style: TextStyle\([^)]*color: Color\(0xFFFFFFFF\)")));
      expect(mixedBlockChip, contains(RegExp(r"Text\('Chip', style: TextStyle\([^)]*color: Color\(0xFFFFFFFF\)")));
      expect(mixedBlockChip, contains('Color(0xFFEF4444)'));

      // 10. 10 distinct gradients with padding-left: 2px AND with margin-left: 2px (NO .take(8) cap!).
      String tenGradients(String prop) => _emit({
        'id': 'p10',
        'tag': 'p',
        'style': {'display': 'block', 'width': '360px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#111111'},
        'children': [
          for (var i = 0; i < 10; i++)
            {
              'id': 't$i',
              'tag': 'span',
              'style': {
                'display': 'inline',
                prop: '2px',
                'background-image': 'linear-gradient(90deg, #${((i + 1) * 20).toRadixString(16).padLeft(2, '0')}00ff, #00ff00)',
                'background-clip': 'text',
                'color': 'transparent',
              },
              'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': 'transparent'},
              'children': [
                {'text': 'G$i '},
              ],
            },
        ],
      });
      final tenPadded = tenGradients('padding-left');
      final tenMargin = tenGradients('margin-left');
      expect(RegExp(r'ShaderMask\(').allMatches(tenPadded).length, 10);
      expect(RegExp(r'ShaderMask\(').allMatches(tenMargin).length, 10);
      for (var i = 0; i < 10; i++) {
        final hex = ((i + 1) * 20).toRadixString(16).padLeft(2, '0').toUpperCase();
        expect(tenPadded, contains('Color(0xFF${hex}00FF)'));
        expect(tenMargin, contains('Color(0xFF${hex}00FF)'));
      }

      // 11. Opaque fallback background-color: red alongside background-clip: text must NOT paint uncut red box!
      final bgFallbackInline = _emit({
        'id': 'p_bgf',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 's_bgf',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '4px',
              'padding-right': '4px',
              'background-color': '#ff0000',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'NoRedBox'},
            ],
          },
        ],
      });
      expect(bgFallbackInline, contains('ShaderMask('));
      expect(bgFallbackInline, isNot(contains('Color(0xFFFF0000)')));

      // 12. `A 👋 B` spans ONE continuous GlyphBackgroundSpan (NOT two restarted gradients!),
      // and `margin-left: 2px` still splits emoji cleanly!
      final emojiMidSpan = _emit({
        'id': 'p_ab',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {
            'id': 's_ab',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'A 👋 B'},
            ],
          },
        ],
      });
      expect(RegExp(r'GlyphBackgroundSpan\(').allMatches(emojiMidSpan).length, 1);
      expect(emojiMidSpan, contains('👋'));
      expect(emojiMidSpan, contains('Color(0xFF000000)'));

      final marginEmoji = _emit({
        'id': 'p_mab',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_mab',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '2px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'A 👋 B'},
            ],
          },
        ],
      });
      // Wrappable `A 👋 B` with margin-left splits cleanly at spaces with continuous gradient slices
      // and opaque emoji (never restarts twice or drops emoji color!).
      expect(marginEmoji, contains('Rect.fromLTWH('));
      expect(marginEmoji, contains('👋'));
      expect(marginEmoji, contains('Color(0xFF000000)'));

      // Unbreakable `A👋B` with margin-left uses ONE continuous GlyphBackgroundSpan!
      final marginEmojiUnbreakable = _emit({
        'id': 'p_mabu',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_mabu',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '2px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'A👋B'},
            ],
          },
        ],
      });
      expect(marginEmojiUnbreakable, contains('GlyphBackgrounds('));
      expect(RegExp(r'GlyphBackgroundSpan\(').allMatches(marginEmojiUnbreakable).length, 1);
      expect(marginEmojiUnbreakable, contains('👋'));
      expect(marginEmojiUnbreakable, contains('Color(0xFF000000)'));

      // 13. Emoji-only margin-left span inside bg-clip-text MUST normalize emoji color to opaque #000000 (NOT alpha 0)!
      final marginEmojiOnly = _emit({
        'id': 'p_meo',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Wave '},
          {
            'id': 's_meo',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '8px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': '👋'},
            ],
          },
        ],
      });
      expect(marginEmojiOnly, contains('👋'));
      expect(marginEmojiOnly, contains('Color(0xFF000000)'));
      expect(marginEmojiOnly, isNot(contains('Color(0x00000000)')));

      // 14. CSS Backgrounds 4 layer indexing: 1 gradient + `background-clip: text, border-box` + `background-color: red`
      // clips background-color to `clips[(1 - 1) % 2] == 'text'` (NO unclipped red box!).
      final bgClipListIndex = _emit({
        'id': 'p_bcli',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-color': '#ff0000',
          'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
          'background-clip': 'text, border-box',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'ClipIndexed'},
        ],
      });
      expect(bgClipListIndex, contains('ShaderMask('));
      expect(bgClipListIndex, isNot(contains('Color(0xFFFF0000)')));

      // 15. Background-color under transparent gradient (`linear-gradient(transparent, transparent)`) + `background-clip: text`
      // AND solid `background-color: red; background-clip: text` (no background-image) both composite red into glyphs!
      final bgColorUnderTransparentGrad = _emit({
        'id': 'p_bcut',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-color': '#ff0000',
          'background-image': 'linear-gradient(transparent, transparent)',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'RedUnderTrans'},
        ],
      });
      expect(bgColorUnderTransparentGrad, contains('ShaderMask('));
      expect(bgColorUnderTransparentGrad, contains('Color(0xFFFF0000)'));
      expect(bgColorUnderTransparentGrad, isNot(contains('BoxDecoration(')));

      final solidBgColorTextClip = _emit({
        'id': 'p_sbtc',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-color': '#ff0000',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'SolidRedText'},
        ],
      });
      expect(solidBgColorTextClip, contains('ShaderMask('));
      expect(solidBgColorTextClip, contains('Color(0xFFFF0000)'));
      expect(solidBgColorTextClip, isNot(contains('BoxDecoration(')));

      // 16. Wrapping multi-word inline gradient spans with `padding: 20px 4px` OR `margin-left: 4px`:
      // NEVER turned into a single indivisible atom, and vertical padding stays on InlineBox (zero line inflation)!
      final wrapPaddedSpan = _emit({
        'id': 'p_wps',
        'tag': 'p',
        'style': {'display': 'block', 'width': '240px', 'color': '#111111'},
        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '20px', 'color': '#111111'},
        'children': [
          {'text': '1234567890 '},
          {
            'id': 's_wps',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-top': '20px',
              'padding-bottom': '20px',
              'padding-left': '4px',
              'padding-right': '4px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '20px', 'color': 'transparent'},
            'children': [
              {'text': 'ABCDEF GHIJKL MNOPQR'},
            ],
          },
        ],
      });
      expect(wrapPaddedSpan, contains('InlineBox('));
      expect(wrapPaddedSpan, isNot(contains('Padding(')));
      expect(RegExp(r'ShaderMask\(').allMatches(wrapPaddedSpan).length, 3);
      expect(wrapPaddedSpan, contains("InlineText(' ')"));

      final wrapMarginSpan = _emit({
        'id': 'p_wms',
        'tag': 'p',
        'style': {'display': 'block', 'width': '240px', 'color': '#111111'},
        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '20px', 'color': '#111111'},
        'children': [
          {'text': '1234567890 '},
          {
            'id': 's_wms',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'margin-left': '4px',
              'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '20px', 'color': 'transparent'},
            'children': [
              {'text': 'ABCDEF GHIJKL MNOPQR'},
            ],
          },
        ],
      });
      expect(RegExp(r'ShaderMask\(').allMatches(wrapMarginSpan).length, 3);
      expect(wrapMarginSpan, contains("TextSpan(text: ' '"));

      // 17. Re-Audit #5 P1: inline `<span style="background-color: red; background-clip: text; color: transparent">Red</span>`
      // (both unpadded and padded) must NEVER paint an opaque solid red BoxDecoration box!
      final inlineSolidClip = _emit({
        'id': 'p_isc',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_isc',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-color': '#ff0000',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'Red'},
            ],
          },
        ],
      });
      expect(inlineSolidClip, contains('GlyphBackgroundSpan('));
      expect(inlineSolidClip, contains('Color(0xFFFF0000)'));
      expect(inlineSolidClip, isNot(contains('BoxDecoration(')));

      final inlineSolidPaddedClip = _emit({
        'id': 'p_ispc',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_ispc',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-top': '2px',
              'padding-bottom': '2px',
              'padding-left': '2px',
              'padding-right': '2px',
              'background-color': '#ff0000',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'Red'},
            ],
          },
        ],
      });
      expect(inlineSolidPaddedClip, contains('ShaderMask('));
      expect(inlineSolidPaddedClip, contains('Color(0xFFFF0000)'));
      expect(inlineSolidPaddedClip, isNot(contains('BoxDecoration(')));

      // 18. Re-Audit #5 P1 + P2: multi-layer text-clip stack:
      // (a) `linear-gradient(transparent, transparent), none` with `background-clip: border-box, text` + `background-color: red`
      //     MUST paint red glyphs (not drop them because of the unrelated border-box layer!).
      final borderBoxPlusTextNoneRed = _emit({
        'id': 'd_bbtn',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-image': 'linear-gradient(transparent, transparent), none',
          'background-clip': 'border-box, text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'StillRed'},
        ],
      });
      expect(borderBoxPlusTextNoneRed, contains('ShaderMask('));
      expect(borderBoxPlusTextNoneRed, contains('Color(0xFFFF0000)'));
      expect(borderBoxPlusTextNoneRed, isNot(contains('BoxDecoration(color: Color(0xFFFF0000)')));

      // (b) `linear-gradient(transparent, transparent), linear-gradient(#0000ff, #0000ff)` with `background-clip: text`
      //     and `background-color: #ff0000` MUST skip transparent top layer and paint opaque BLUE (occluding red!).
      final transOverBlue = _emit({
        'id': 'd_tob',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-image': 'linear-gradient(transparent, transparent), linear-gradient(#0000ff, #0000ff)',
          'background-clip': 'text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'BlueWins'},
        ],
      });
      expect(transOverBlue, contains('ShaderMask('));
      expect(transOverBlue, contains('Color(0xFF0000FF)'));
      expect(transOverBlue, isNot(contains('Color(0xFFFF0000)')));

      // (c) Translucent top gradient (`rgba(255, 0, 0, 0.5)`) over lower opaque blue gradient stacks cleanly
      //     with ExcludeSemantics on lower layer (zero duplicate semantics).
      final translucentOverBlue = _emit({
        'id': 'd_trob',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-image':
              'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff)',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'StackedGrad'},
        ],
      });
      expect(RegExp(r'ShaderMask\(').allMatches(translucentOverBlue).length, 2);
      expect(translucentOverBlue, contains('ExcludeSemantics('));
      expect(translucentOverBlue, contains('Color(0xFF0000FF)'));
      expect(translucentOverBlue, contains('Color(0x80FF0000)'));

      // 19. Re-Audit #5 P2: parent whole-box mask MUST NOT overwrite nested solid-clipped span > 28 chars!
      final nestedLongSolidSpan = _emit({
        'id': 'd_nlss',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '340px',
          'background-image': 'linear-gradient(#ff0000, #0000ff)',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
        'children': [
          {'text': 'Parent '},
          {
            'id': 's_nlss',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-color': '#00ff00',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'a very long nested solid clipped span over 28 chars'},
            ],
          },
        ],
      });
      expect(nestedLongSolidSpan, contains('GlyphBackgroundSpan('));
      expect(nestedLongSolidSpan, contains('Color(0xFF00FF00)'));
      expect(nestedLongSolidSpan, contains('Color(0xFFFF0000)'));
      expect(nestedLongSolidSpan, contains('Color(0xFF0000FF)'));

      // 20. Re-Audit #5 P2 #5a: padded `foo <span>bar</span> baz` under bg-clip-text gets continuous
      //     monotonically advancing slices [0/11..3/11], [4/11..7/11], [8/11..1.0] (never restarts!).
      final nestedPaddedSlices = _emit({
        'id': 'p_nps',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 's_nps_outer',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '2px',
              'padding-right': '2px',
              'background-image': 'linear-gradient(to right, #ff0000, #0000ff)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'foo '},
              {
                'id': 's_nps_inner',
                'tag': 'span',
                'style': {'display': 'inline', 'font-weight': '700'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '16px',
                  'font-weight': '700',
                  'line-height': '22px',
                  'color': 'transparent',
                },
                'children': [
                  {'text': 'bar'},
                ],
              },
              {'text': ' baz'},
            ],
          },
        ],
      });
      // Advance-weighted slices: 'foo' starts at 0, bold 'bar' shifts left, 'baz' shifts further left.
      expect(nestedPaddedSlices, contains(RegExp(r'Rect\.fromLTWH\(rect\.left, rect\.top, rect\.width \* 3\.\d+, rect\.height\)')));
      final shiftMatches = RegExp(r'rect\.left - rect\.width \* (\d+\.\d+)').allMatches(nestedPaddedSlices).toList();
      expect(shiftMatches.length, 2);
      final barShift = double.parse(shiftMatches[0].group(1)!);
      final bazShift = double.parse(shiftMatches[1].group(1)!);
      expect(barShift, greaterThan(0.8));
      expect(bazShift, greaterThan(barShift + 0.7));

      // 21. Re-Audit #5 P2 #5b: emoji-containing word `A👋B` in `A👋B CCCCC` honors slice via
      //     `GlyphBackgroundSpan(widthFactor: 2.5)` in BOTH padded InlineFlow and margin Text.rich!
      String emojiWordSlice(String prop) => _emit({
        'id': 'p_ews',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {
            'id': 's_ews',
            'tag': 'span',
            'style': {
              'display': 'inline',
              prop: '2px',
              'background-image': 'linear-gradient(to right, #ff0000, #0000ff)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'A👋B CCCCC'},
            ],
          },
        ],
      });
      final emojiWordMargin = emojiWordSlice('margin-left');
      final emojiWordPadded = emojiWordSlice('padding-left');
      for (final code in [emojiWordMargin, emojiWordPadded]) {
        expect(code, contains('GlyphBackgroundSpan('));
        final wfMatch = RegExp(r'widthFactor: (\d+(?:\.\d+)?)').firstMatch(code);
        expect(wfMatch, isNotNull);
        expect(double.parse(wfMatch!.group(1)!), greaterThan(2.0));
        expect(code, contains(RegExp(r'Rect\.fromLTWH\(rect\.left - rect\.width \* \d+(?:\.\d+)?, rect\.top, rect\.width \* \d+(?:\.\d+)?, rect\.height\)')));
      }

      // 22. Re-Audit #6 P1: nested `<a href="#go" style="background-color:#f00;background-clip:text;color:transparent"><span>Red</span></a>`
      // (without padding, with padding-left:2px, AND with vertical padding forcing InlineFlow) MUST preserve
      // exactly ONE HtmlLink(uri: '#go') and emit ZERO solid red BoxDecoration!
      String nestedClippedLink(Map<String, String> extraStyle) => _emit({
        'id': 'p_ncl',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'a_ncl',
            'tag': 'a',
            'attrs': {'href': '#go'},
            'style': {
              'display': 'inline',
              'background-color': '#ff0000',
              'background-clip': 'text',
              'color': 'transparent',
              ...extraStyle,
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {
                'id': 's_ncl',
                'tag': 'span',
                'style': {'display': 'inline'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '24px', 'color': 'transparent'},
                'children': [
                  {'text': 'Red'},
                ],
              },
            ],
          },
        ],
      });
      final linkPlain = nestedClippedLink(const {});
      final linkPadLeft = nestedClippedLink(const {'padding-left': '2px'});
      final linkPadTall = nestedClippedLink(const {'padding-top': '20px', 'padding-bottom': '20px', 'padding-left': '2px'});
      for (final code in [linkPlain, linkPadLeft, linkPadTall]) {
        expect(RegExp(r'HtmlLink\(').allMatches(code).length, 1);
        expect(code, contains("uri: '#go'"));
        expect(code, contains('ShaderMask('));
        expect(code, contains('Color(0xFFFF0000)'));
        expect(code, isNot(contains('BoxDecoration(')));
      }
      expect(linkPadLeft, contains('left: 2'));

      // 23. Re-Audit #6 P1 + P2 #6: background layer z-order across differing `background-clip` values & `background-size: 0px 0px`:
      // (a) Opaque upper border-box blue layer occludes lower text-clipped red -> NO red ShaderMask!
      final opaqueBorderBoxOverTextRed = _emit({
        'id': 'd_obbotr',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
          'background-clip': 'border-box, text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'HiddenByBlue'},
        ],
      });
      expect(opaqueBorderBoxOverTextRed, contains('Color(0xFF0000FF)'));
      expect(opaqueBorderBoxOverTextRed, isNot(contains('ShaderMask(')));
      expect(opaqueBorderBoxOverTextRed, isNot(contains('Color(0xFFFF0000)')));

      // (b) Translucent 50% blue border-box layer over text-clipped red -> single-pass foreground
      // blue DecoratedBox painted ONCE over red ShaderMask (composites purple without double alpha!).
      final translucentBorderBoxOverTextRed = _emit({
        'id': 'd_tbbotr',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
          'background-clip': 'border-box, text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'PurpleGlyphs'},
        ],
      });
      expect(translucentBorderBoxOverTextRed, contains('ShaderMask('));
      expect(translucentBorderBoxOverTextRed, contains('Color(0xFFFF0000)'));
      expect(translucentBorderBoxOverTextRed, contains('Color(0x800000FF)'));
      expect(translucentBorderBoxOverTextRed, contains(RegExp(r'position:\s*(?:DecorationPosition)?\.foreground')));
      expect(RegExp(r'Color\(0x800000FF\)').allMatches(translucentBorderBoxOverTextRed).length, 2);

      // (c) `background-size: 0px 0px` blue gradient paints nothing and MUST NOT hide text-clipped red!
      final zeroSizeBlueOverRed = _emit({
        'id': 'd_zsbor',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-image': 'linear-gradient(#0000ff, #0000ff)',
          'background-size': '0px 0px',
          'background-color': '#ff0000',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'ZeroSizeRed'},
        ],
      });
      expect(zeroSizeBlueOverRed, contains('ShaderMask('));
      expect(zeroSizeBlueOverRed, contains('Color(0xFFFF0000)'));
      expect(zeroSizeBlueOverRed, isNot(contains('Color(0xFF0000FF)')));

      // 24. Re-Audit #6 P1: float paragraph path (`_floatParagraph`) with text-clipped background-color,
      // padding-left:2px, AND stacked gradients -> ZERO solid red BoxDecoration, visible ShaderMask glyphs!
      String floatClipped(Map<String, String> spanStyle) => _emit({
        'id': 'd_fl',
        'tag': 'div',
        'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
        'children': [
          {
            'id': 'p_fl',
            'tag': 'p',
            'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
            'children': [
              {
                'id': 'fl_box',
                'tag': 'span',
                'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
              },
              {'text': 'Hi '},
              {
                'id': 'fl_span',
                'tag': 'span',
                'style': {'display': 'inline', ...spanStyle},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'Red'},
                ],
              },
              {'text': ' after'},
            ],
          },
        ],
      });
      final floatSolid = floatClipped(const {
        'background-color': '#ff0000',
        'background-clip': 'text',
        'color': 'transparent',
      });
      expect(floatSolid, contains('FloatText('));
      expect(floatSolid, contains('ShaderMask('));
      expect(floatSolid, contains('Color(0xFFFF0000)'));
      expect(floatSolid, isNot(contains('InlineFrameSpan(')));
      expect(floatSolid, isNot(contains('BoxDecoration(')));

      final floatSolidPad = floatClipped(const {
        'padding-left': '2px',
        'background-color': '#ff0000',
        'background-clip': 'text',
        'color': 'transparent',
      });
      expect(floatSolidPad, contains('FloatText('));
      expect(floatSolidPad, contains('ShaderMask('));
      expect(floatSolidPad, contains('edgeSpan(2)'));
      expect(floatSolidPad, isNot(contains('BoxDecoration(')));

      final floatStacked = floatClipped(const {
        'background-image':
            'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff)',
        'background-clip': 'text',
        'color': 'transparent',
      });
      expect(floatStacked, contains('FloatText('));
      expect(RegExp(r'ShaderMask\(').allMatches(floatStacked).length, 2);
      expect(floatStacked, contains('ExcludeSemantics('));
      expect(floatStacked, contains('Color(0xFF0000FF)'));
      expect(floatStacked, contains('Color(0x80FF0000)'));

      // 25. Re-Audit #6 P2: emoji-only stacked span (no margin-left) MUST preserve opaque #000000 emoji style!
      final emojiOnlyStacked = _emit({
        'id': 'p_eos',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_eos',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image':
                  'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': '👋'},
            ],
          },
        ],
      });
      expect(emojiOnlyStacked, contains('👋'));
      expect(emojiOnlyStacked, contains('Color(0xFF000000)'));
      expect(emojiOnlyStacked, isNot(contains('Color(0x00000000)')));

      // 26. Re-Audit #6 P2: nested clipped span `foo <span bg:#0f0 bg-clip:text>bar</span> baz` preserves
      // 'bar' width (11 chars) in the outer red->blue gradient across ALL 3 paths (plain, padded, margin)!
      String nestedClippedOuter(Map<String, String> outerExtra) => _emit({
        'id': 'p_nco',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {
            'id': 's_nco_outer',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(to right, #ff0000, #0000ff)',
              'background-clip': 'text',
              'color': 'transparent',
              ...outerExtra,
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'foo '},
              {
                'id': 's_nco_inner',
                'tag': 'span',
                'style': {
                  'display': 'inline',
                  'background-color': '#00ff00',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'bar'},
                ],
              },
              {'text': ' baz'},
            ],
          },
        ],
      });
      final ncoPlain = nestedClippedOuter(const {});
      // Plain Text.rich uses GlyphBackgroundSpan slices (`widthFactor: 2.75` for 4/11 on 'foo ' and ' baz' with `x: 1`)!
      expect(RegExp(r'widthFactor: 2\.75').allMatches(ncoPlain).length, 2);
      expect(ncoPlain, contains('x: 1'));
      expect(ncoPlain, contains('Color(0xFF00FF00)'));

      final ncoPadded = nestedClippedOuter(const {'padding-left': '2px'});
      final ncoMargin = nestedClippedOuter(const {'margin-left': '2px'});
      for (final code in [ncoPadded, ncoMargin]) {
        // Outer 'foo' starts at rect.left (advance-weighted scale > 3.0), outer 'baz' shifts left > 1.8!
        expect(code, contains(RegExp(r'Rect\.fromLTWH\(rect\.left, rect\.top, rect\.width \* 3\.\d+, rect\.height\)')));
        final bazShiftMatch = RegExp(r'Rect\.fromLTWH\(rect\.left - rect\.width \* (\d+\.\d+), rect\.top, rect\.width \* 3\.\d+, rect\.height\)').firstMatch(code);
        expect(bazShiftMatch, isNotNull);
        expect(double.parse(bazShiftMatch!.group(1)!), greaterThan(1.8));
        expect(code, contains('Color(0xFF00FF00)'));
      }

      // 27. Re-Audit #7 P1: ordinary decorated nested `<a href="#go" style="background-color:yellow"><span>Go</span></a>`
      // keeps HtmlLink navigation AND yellow BoxDecoration!
      final decoratedNestedLink = _emit({
        'id': 'p_dnl',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'a_dnl',
            'tag': 'a',
            'attrs': {'href': '#go'},
            'style': {'display': 'inline', 'color': '#000000', 'background-color': '#ffff00'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {
                'id': 's_dnl',
                'tag': 'span',
                'style': {'display': 'inline'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                'children': [
                  {'text': 'Go'},
                ],
              },
            ],
          },
        ],
      });
      expect(RegExp(r'HtmlLink\(').allMatches(decoratedNestedLink).length, 1);
      expect(decoratedNestedLink, contains("uri: '#go'"));
      expect(decoratedNestedLink, contains('Color(0xFFFFFF00)'));

      // 28. Re-Audit #7 P1: wrapping links inside `InlineFlow` (both text-clipped & ordinary decorated with
      // `padding-top: 20px`) preserve `HtmlLink` navigation on EVERY word!
      final wrapClippedLink = _emit({
        'id': 'p_wcl',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'a_wcl',
            'tag': 'a',
            'attrs': {'href': '#go'},
            'style': {
              'display': 'inline',
              'padding-top': '20px',
              'background-color': '#ff0000',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {
                'id': 's_wcl',
                'tag': 'span',
                'style': {'display': 'inline'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'Red text'},
                ],
              },
            ],
          },
        ],
      });
      expect(wrapClippedLink, contains('InlineFlow('));
      expect(RegExp(r'HtmlLink\(').allMatches(wrapClippedLink).length, 2);
      expect(wrapClippedLink, contains("uri: '#go'"));
      expect(wrapClippedLink, contains('ShaderMask('));
      expect(wrapClippedLink, isNot(contains('BoxDecoration(')));

      final wrapDecoratedLink = _emit({
        'id': 'p_wdl',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'a_wdl',
            'tag': 'a',
            'attrs': {'href': '#go'},
            'style': {'display': 'inline', 'padding-top': '20px', 'color': '#000000', 'background-color': '#ffff00'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {
                'id': 's_wdl',
                'tag': 'span',
                'style': {'display': 'inline'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                'children': [
                  {'text': 'Go now'},
                ],
              },
            ],
          },
        ],
      });
      expect(wrapDecoratedLink, contains('InlineFlow('));
      expect(RegExp(r'HtmlLink\(').allMatches(wrapDecoratedLink).length, 2);
      expect(wrapDecoratedLink, contains("uri: '#go'"));
      expect(wrapDecoratedLink, contains('Color(0xFFFFFF00)'));

      // 29. Re-Audit #7 P1: opaque `border-box` gradient occluding lower `text` color paints its blue
      // `BoxDecoration(gradient: ...)` on BOTH inline (`InlineBox`) and float (`InlineFrameSpan`) paths!
      final inlineMixedOpaque = _emit({
        'id': 'p_imo',
        'tag': 'p',
        'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_imo',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
              'background-clip': 'border-box, text',
              'background-color': '#ff0000',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello'},
            ],
          },
          {'text': ' after'},
        ],
      });
      expect(inlineMixedOpaque, contains('BoxDecoration('));
      expect(inlineMixedOpaque, contains('Color(0xFF0000FF)'));
      expect(inlineMixedOpaque, isNot(contains('ShaderMask(')));
      expect(inlineMixedOpaque, isNot(contains('Color(0xFFFF0000)')));

      final floatMixedOpaque = floatClipped(const {
        'background-image': 'linear-gradient(#0000ff, #0000ff), none',
        'background-clip': 'border-box, text',
        'background-color': '#ff0000',
        'color': 'transparent',
      });
      expect(floatMixedOpaque, contains('FloatText('));
      expect(floatMixedOpaque, contains('InlineFrameSpan('));
      expect(floatMixedOpaque, contains('Color(0xFF0000FF)'));
      expect(floatMixedOpaque, isNot(contains('ShaderMask(')));
      expect(floatMixedOpaque, isNot(contains('Color(0xFFFF0000)')));

      // 30. Re-Audit #7 P2: `background-size: contain` occludes lower text clip, opaque full-box inner
      // gradient stops outer ancestor text-clip walk, and non-repeating partial tile does NOT falsely occlude!
      final containOccludes = _emit({
        'id': 'd_co',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
          'background-size': 'contain',
          'background-clip': 'border-box, text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'Hello'},
        ],
      });
      expect(containOccludes, contains('Color(0xFF0000FF)'));
      expect(containOccludes, isNot(contains('ShaderMask(')));
      expect(containOccludes, isNot(contains('Color(0xFFFF0000)')));

      final innerOpaqueBlocksOuter = _emit({
        'id': 'd_iobo_outer',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-color': '#ff0000',
          'background-clip': 'text',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {
            'id': 'd_iobo_inner',
            'tag': 'div',
            'style': {
              'display': 'block',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
              'background-clip': 'border-box, text',
              'background-color': '#00ff00',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
            'children': [
              {'text': 'Hidden'},
            ],
          },
        ],
      });
      expect(innerOpaqueBlocksOuter, contains('Color(0xFF0000FF)'));
      expect(innerOpaqueBlocksOuter, isNot(contains('ShaderMask(')));
      expect(innerOpaqueBlocksOuter, isNot(contains('Color(0xFFFF0000)')));
      expect(innerOpaqueBlocksOuter, isNot(contains('Color(0xFF00FF00)')));

      final partialNoRepeatKeepsClip = _emit({
        'id': 'd_pnr',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
          'background-size': '20px 20px',
          'background-repeat': 'no-repeat',
          'background-clip': 'border-box, text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'Visible'},
        ],
      });
      expect(partialNoRepeatKeepsClip, contains('ShaderMask('));
      expect(partialNoRepeatKeepsClip, contains('Color(0xFFFF0000)'));
      expect(partialNoRepeatKeepsClip, contains('GradientBand('));
      expect(partialNoRepeatKeepsClip, contains(RegExp(r'position:\s*(?:DecorationPosition)?\.foreground')));

      // 31. Re-Audit #7 P2: translucent 50% blue border-box over translucent 50% red text-clipped color
      // paints blue ONCE on foreground (75% combined alpha, NEVER double-applied to 87.5%!)!
      final singlePassAlpha = _emit({
        'id': 'd_spa',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '200px',
          'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
          'background-clip': 'border-box, text',
          'background-color': 'rgba(255, 0, 0, 0.5)',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'Hello'},
        ],
      });
      expect(singlePassAlpha, contains('ShaderMask('));
      expect(singlePassAlpha, contains('Color(0x80FF0000)'));
      expect(singlePassAlpha, contains('Color(0x800000FF)'));
      expect(singlePassAlpha, contains(RegExp(r'position:\s*(?:DecorationPosition)?\.foreground')));
      expect(singlePassAlpha, isNot(contains('Color(0xC0')));

      // 32. Re-Audit #8 P1 #1A: partial `4px 4px no-repeat` blue border-box over red text-clip emits
      // `GradientBand(width: 4, height: 4)` (NOT full-box BoxDecoration!) on inline AND float paths!
      final inlinePartial4x4 = _emit({
        'id': 'p_p4i',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_p4i',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
              'background-clip': 'border-box, text',
              'background-size': '4px 4px',
              'background-repeat': 'no-repeat',
              'background-color': '#ff0000',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello'},
            ],
          },
        ],
      });
      expect(inlinePartial4x4, contains('GradientBand('));
      expect(inlinePartial4x4, contains('width: 4'));
      expect(inlinePartial4x4, contains('height: 4'));
      expect(inlinePartial4x4, contains('ShaderMask('));
      expect(inlinePartial4x4, contains('Color(0xFFFF0000)'));
      expect(inlinePartial4x4, isNot(contains('BoxDecoration(')));

      final floatPartial4x4 = floatClipped(const {
        'background-image': 'linear-gradient(#0000ff, #0000ff), none',
        'background-clip': 'border-box, text',
        'background-size': '4px 4px',
        'background-repeat': 'no-repeat',
        'background-color': '#ff0000',
        'color': 'transparent',
      });
      expect(floatPartial4x4, contains('FloatText('));
      expect(floatPartial4x4, contains('GradientBand('));
      expect(floatPartial4x4, contains('width: 4'));
      expect(floatPartial4x4, contains('height: 4'));
      expect(floatPartial4x4, contains('ShaderMask('));
      expect(floatPartial4x4, contains('Color(0xFFFF0000)'));
      expect(floatPartial4x4, isNot(contains('BoxDecoration(')));

      // 33. Re-Audit #8 P1 #1B: block `background-size: contain; background-position: 100px 0; no-repeat`
      // emits shifted `GradientBand(dx: 100)` instead of full-box BoxDecoration, leaving 0..100px red!
      final blockShiftedContain = _emit({
        'id': 'd_bsc',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '260px',
          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
          'background-size': 'contain',
          'background-position-x': '100px',
          'background-position-y': '0px',
          'background-repeat': 'no-repeat',
          'background-clip': 'border-box, text',
          'background-color': '#ff0000',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'Hello'},
        ],
      });
      expect(blockShiftedContain, contains('GradientBand('));
      expect(blockShiftedContain, contains('dx: 100'));
      expect(blockShiftedContain, contains('ShaderMask('));
      expect(blockShiftedContain, contains('Color(0xFFFF0000)'));
      expect(blockShiftedContain, contains(RegExp(r'position:\s*(?:DecorationPosition)?\.foreground')));

      // 34. Re-Audit #8 P1 #2: single-word InlineAtom Text inside 16px/22px InlineFlow strips positive
      // leading (`height: 1.375`) down to normal so InlineFlow's 22px line box does NOT inflate!
      expect(wrapClippedLink, contains(RegExp(r"Text\('Red', style: TextStyle\([^)]*color: Color\(0xFFFFFFFF\)")));
      expect(wrapDecoratedLink, contains("Text('Go'"));
      expect(wrapClippedLink, isNot(contains(RegExp(r"Text\('Red', style: TextStyle\([^)]*height: 1\.375"))));
      expect(wrapDecoratedLink, isNot(contains(RegExp(r"Text\('Go', style: TextStyle\([^)]*height: 1\.375"))));

      // 35. Re-Audit #8 P2 #3: nested `<span bg:red bg-clip:text><span bg-image:linear-gradient(blue,blue)>Hello</span></span>`
      // does NOT flatten away the inner blue gradient!
      final innerBlueNotFlattened = _emit({
        'id': 'p_ibnf',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_ibnf_outer',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'color': 'transparent',
              'background-color': '#ff0000',
              'background-clip': 'text',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {
                'id': 's_ibnf_inner',
                'tag': 'span',
                'style': {'display': 'inline', 'background-image': 'linear-gradient(#0000ff, #0000ff)'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'Hello'},
                ],
              },
            ],
          },
        ],
      });
      expect(innerBlueNotFlattened, contains('Color(0xFF0000FF)'));
      expect(innerBlueNotFlattened, isNot(contains('ShaderMask(')));
      expect(innerBlueNotFlattened, isNot(contains('Color(0xFFFF0000)')));

      // 36. Re-Audit #8 P2 #4: Porter-Duff upper-overlay compensation (`0x807F0080`) preserves exact CSS
      // `#7F3FBF` compositing on wrapping InlineFlow, padded InlineFlow, FloatText, and non-whole-box blocks!
      final wrapTranslucent = _emit({
        'id': 'p_wt',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_wt',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
              'background-clip': 'border-box, text',
              'background-color': 'rgba(255, 0, 0, 0.5)',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello world'},
            ],
          },
          {'text': ' after'},
        ],
      });
      expect(wrapTranslucent, contains('Color(0x800000FF)'));
      expect(wrapTranslucent, contains('Color(0x807F0080)'));
      expect(wrapTranslucent, isNot(contains('Color(0x80FF0000)')));

      final paddedTranslucent = _emit({
        'id': 'p_pt',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_pt',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
              'background-clip': 'border-box, text',
              'background-color': 'rgba(255, 0, 0, 0.5)',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello'},
            ],
          },
        ],
      });
      // Horizontal-only `padding-left: 1px` single-word & single-word float now lift upper overlay
      // directly onto foreground DecoratedBox (exact single-pass alpha!), while vertical-padded &
      // wrapping spans use Porter-Duff compensation (`Color(0x807F0080)`)!
      expect(paddedTranslucent, contains('Color(0x800000FF)'));
      expect(paddedTranslucent, contains('Color(0x80FF0000)'));
      expect(paddedTranslucent, contains(RegExp(r'position:\s*(?:DecorationPosition)?\.foreground')));

      final vertPaddedTranslucent = _emit({
        'id': 'p_vpt',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_vpt',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-top': '2px',
              'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
              'background-clip': 'border-box, text',
              'background-color': 'rgba(255, 0, 0, 0.5)',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello'},
            ],
          },
        ],
      });
      expect(vertPaddedTranslucent, contains('Color(0x800000FF)'));
      expect(vertPaddedTranslucent, contains('Color(0x807F0080)'));
      expect(vertPaddedTranslucent, isNot(contains('Color(0x80FF0000)')));

      final floatTranslucent = floatClipped(const {
        'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
        'background-clip': 'border-box, text',
        'background-color': 'rgba(255, 0, 0, 0.5)',
        'color': 'transparent',
      });
      expect(floatTranslucent, contains('FloatText('));
      expect(floatTranslucent, contains('Color(0x800000FF)'));
      expect(floatTranslucent, contains('Color(0x80FF0000)'));
      expect(floatTranslucent, contains(RegExp(r'position:\s*(?:DecorationPosition)?\.foreground')));

      // 38. Re-Audit #9 P1 #1a/1b: multi-layer `_inlineBoxDecorations` keeps BOTH GradientBand + border
      // AND 100% 100% blue over yellow on BOTH InlineFlow and FloatText!
      final r1aInline = _emit({
        'id': 'p_r1a',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r1a',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'color': 'transparent',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
              'background-color': '#ff0000',
              'background-clip': 'border-box, text',
              'border-left-width': '2px',
              'border-left-style': 'solid',
              'border-left-color': '#000000',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello'},
            ],
          },
        ],
      });
      expect(r1aInline, contains('GradientBand('));
      expect(r1aInline, contains('Color(0xFF0000FF)'));
      expect(r1aInline, contains('Border(left:'));
      expect(r1aInline, isNot(contains('ShaderMask(')));
      expect(r1aInline, isNot(contains('Color(0xFFFF0000)')));

      final r1bInline = _emit({
        'id': 'p_r1b',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r1b',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'color': '#000000',
              'background-color': '#ffff00',
              'background-image': 'linear-gradient(#0000ff, #0000ff)',
              'background-size': '100% 100%',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'text': 'Hello'},
            ],
          },
        ],
      });
      expect(r1bInline, contains('Color(0xFF0000FF)'));
      expect(r1bInline, isNot(contains('Color(0xFFFFFF00)')));

      // 39. Re-Audit #9 P2 #2: interleaved `text, border-box, text` (`red50, blue50, none` + `lime`)
      // compensates ONLY lime (below blue50 -> 0xFF007F80), NOT red50 (above blue50 -> 0x80FF0000)!
      final r2Interleaved = _emit({
        'id': 'p_r2',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r2',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-image':
                  'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
              'background-clip': 'text, border-box, text',
              'background-color': '#00ff00',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMMMMMM'},
            ],
          },
        ],
      });
      expect(r2Interleaved, contains('Color(0xFF007F80)'));
      expect(r2Interleaved, contains('Color(0x80FF0000)'));
      expect(r2Interleaved, isNot(contains('Color(0x807F0080)')));

      // 40. Re-Audit #9 P2 #4: non-uniform translucent upper gradient over uniform translucent text gradient
      // on wrapping multi-word `"MMMM MMMM"` compensates upper stops against `0x80FF0000` -> `Color(0x807F0080)`!
      final r4NonUniformWrap = _emit({
        'id': 'p_r4w',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r4w',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-image':
                  'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 80%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5))',
              'background-clip': 'border-box, text',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMM MMMM'},
            ],
          },
        ],
      });
      expect(r4NonUniformWrap, contains('Color(0x807F0080)'));
      expect(r4NonUniformWrap, isNot(contains('Color(0x80FF0000)')));

      // 41. Re-Audit #9 P2 #5: two `#0000ff80` border-box layers over `#ff000080` text emit BOTH blue50
      // decorations (nested InlineBox/InlineFrameSpan on wrapping spans) AND exact combined compensation `0x804000BF`!
      final r5WrapDoubleBlue = _emit({
        'id': 'p_r5w',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r5w',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-image':
                  'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
              'background-clip': 'border-box, border-box, text',
              'background-color': 'rgba(255, 0, 0, 0.5)',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'Hello world'},
            ],
          },
        ],
      });
      expect(RegExp(r'InlineBox\(').allMatches(r5WrapDoubleBlue).length, 2);
      expect(r5WrapDoubleBlue, contains('Color(0x803F00C0)'));

      // 42. Re-Audit #10 P1 #1: `background-origin: content-box` + `no-repeat` MUST NOT drop lower yellow `background-color`!
      final r10OriginYellow = _emit({
        'id': 'p_r10_1',
        'tag': 'p',
        'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r10_1',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'color': '#000000',
              'padding-left': '25px',
              'background-color': '#ffff00',
              'background-image': 'linear-gradient(#0000ff, #0000ff)',
              'background-origin': 'content-box',
              'background-repeat': 'no-repeat',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'text': 'MMMMMMMM'},
            ],
          },
        ],
      });
      expect(r10OriginYellow, contains('Color(0xFFFFFF00)'));
      expect(r10OriginYellow, contains('Color(0xFF0000FF)'));
      expect(r10OriginYellow, contains('GradientBand('));
      expect(RegExp(r'InlineBox\(').allMatches(r10OriginYellow).length, 2);

      // 43. Re-Audit #10 P1 #2: nested `InlineBox` emits `verticalAlign` ONLY ONCE (on outermost box)!
      final r10NestedVa = _emit({
        'id': 'p_r10_2',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r10_2',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'color': '#000000',
              'vertical-align': '8px',
              'border-left-width': '2px',
              'border-left-style': 'solid',
              'border-left-color': '#000000',
              'background-image': 'linear-gradient(#0000ff, #0000ff)',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'text': 'MMMMMMMM'},
            ],
          },
        ],
      });
      expect(RegExp(r'InlineBox\(').allMatches(r10NestedVa).length, 2);
      expect(RegExp(r'verticalAlign:').allMatches(r10NestedVa).length, 1);

      // 44. Re-Audit #10 P2 #3a/3b/3c: partial box tile over opaque text emits isolated `Blend(srcOver)` + `Blend(dstIn)`!
      final r10PartialInterleaved = _emit({
        'id': 'p_r10_3c',
        'tag': 'p',
        'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r10_3c',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-image':
                  'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff), none',
              'background-size': 'auto, 50% 100%, auto',
              'background-repeat': 'no-repeat',
              'background-clip': 'text, border-box, text',
              'background-color': '#00ff00',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMMMMMM'},
            ],
          },
        ],
      });
      expect(r10PartialInterleaved, contains('Blend('));
      expect(r10PartialInterleaved, contains('.dstIn'));
      expect(r10PartialInterleaved, contains('.srcOver'));

      // 45. Re-Audit #10 P2 #4a/4b: co-axial non-uniform translucent linear-gradient stacks compensate stops algebraically!
      final r10NonUniformStack = _emit({
        'id': 'p_r10_4a',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r10_4a',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-image':
                  'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(to right, rgba(255, 0, 0, 0.5) 0%, rgba(255, 0, 0, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%)',
              'background-clip': 'border-box, text',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMM MMMM'},
            ],
          },
        ],
      });
      expect(r10NonUniformStack, contains('Color(0x807F0080)'));
      expect(r10NonUniformStack, isNot(contains('Color(0x80FF0000)')));

      final r10DoubleNonUniform = _emit({
        'id': 'p_r10_4b',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 's_r10_4b',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '4px',
              'color': 'transparent',
              'background-image':
                  'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
              'background-clip': 'border-box, border-box, text',
              'background-color': 'rgba(255, 0, 0, 0.5)',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMM MMMM'},
            ],
          },
        ],
      });
      expect(r10DoubleNonUniform, contains('Color(0x803F00C0)'));
      expect(r10DoubleNonUniform, isNot(contains('Color(0x80FF0000)')));

      final nonWholeBlockTranslucent = _emit({
        'id': 'd_nwbt',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '240px',
          'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
          'background-clip': 'border-box, text',
          'background-color': 'rgba(255, 0, 0, 0.5)',
          'color': 'transparent',
        },
        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
        'children': [
          {'text': 'WWWW '},
          {
            'id': 's_nwbt_blk',
            'tag': 'span',
            'style': {'display': 'inline', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#000000'},
            'children': [
              {'text': 'X'},
            ],
          },
        ],
      });
      expect(nonWholeBlockTranslucent, contains('Color(0x800000FF)'));
      expect(nonWholeBlockTranslucent, contains('Color(0x807F0080)'));
      expect(nonWholeBlockTranslucent, contains('Color(0xFF000000)'));
      expect(nonWholeBlockTranslucent, isNot(contains('Color(0x80FF0000)')));

      // 37. Re-Audit #8 Bonus Gaps A & B: short gradient-clipped `<a href>` and float-adjacent `<a href>`
      // (both clipped and decorated) preserve `HtmlLink(uri: '#go')`!
      final gradClipLink = _emit({
        'id': 'p_gcl',
        'tag': 'p',
        'style': {'display': 'block', 'width': '240px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'a_gcl',
            'tag': 'a',
            'attrs': {'href': '#go'},
            'style': {
              'display': 'inline',
              'background-image': 'linear-gradient(#0000ff, #0000ff)',
              'background-clip': 'text',
              'color': 'transparent',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {
                'id': 's_gcl',
                'tag': 'span',
                'style': {'display': 'inline'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'Go'},
                ],
              },
            ],
          },
        ],
      });
      expect(RegExp(r'HtmlLink\(').allMatches(gradClipLink).length, 1);
      expect(gradClipLink, contains("uri: '#go'"));
      expect(gradClipLink, contains('ShaderMask('));
      expect(gradClipLink, contains('Color(0xFF0000FF)'));

      final floatLinks = _emit({
        'id': 'd_flnk',
        'tag': 'div',
        'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
        'children': [
          {
            'id': 'p_flnk',
            'tag': 'p',
            'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
            'children': [
              {
                'id': 'flnk_box',
                'tag': 'span',
                'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
              },
              {'text': 'Hi '},
              {
                'id': 'a_flnk_clip',
                'tag': 'a',
                'attrs': {'href': '#clip'},
                'style': {
                  'display': 'inline',
                  'background-color': '#ff0000',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'Red'},
                ],
              },
              {'text': ' '},
              {
                'id': 'a_flnk_yel',
                'tag': 'a',
                'attrs': {'href': '#yel'},
                'style': {'display': 'inline', 'color': '#000000', 'background-color': '#ffff00'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                'children': [
                  {'text': 'Go now'},
                ],
              },
            ],
          },
        ],
      });
      expect(floatLinks, contains('FloatText('));
      expect(floatLinks, contains("uri: '#clip'"));
      expect(floatLinks, contains("uri: '#yel'"));
      expect(RegExp(r'HtmlLink\(').allMatches(floatLinks).length, 3);

      // 46. Re-Audit #11 P1 #1: FloatText honors `vertical-align: 8px` on inline spans via TopBaseline!
      for (final origin in ['padding-box', 'border-box']) {
        final vaFloat = _emit({
          'id': 'fva_wrap',
          'tag': 'div',
          'style': {'display': 'block', 'width': '260px'},
          'children': [
            {
              'id': 'fva_p',
              'tag': 'p',
              'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
              'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
              'children': [
                {
                  'id': 'fva_fl',
                  'tag': 'span',
                  'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                },
                {'text': 'Hi '},
                {
                  'id': 'fva_s',
                  'tag': 'span',
                  'style': {
                    'display': 'inline',
                    'color': '#000000',
                    'vertical-align': '8px',
                    'border-left-width': '2px',
                    'border-left-style': 'solid',
                    'border-left-color': '#000000',
                    'background-image': 'linear-gradient(#0000ff, #0000ff)',
                    'background-origin': origin,
                  },
                  'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                  'children': [
                    {'text': 'MMMMMMMM'},
                  ],
                },
              ],
            },
          ],
        });
        expect(vaFloat, contains('FloatText('));
        expect(vaFloat, contains('InlineFrameSpan('));
        expect(vaFloat, contains('ascent: 22'));
        expect(vaFloat, contains('descent: -4'));
        expect(vaFloat, contains("OffsetSpan(dy: -8, text: 'MMMMMMMM'"));
        expect(vaFloat, contains('TopBaseline(at: 24'));
      }

      // 47. Re-Audit #11 P2 #2: hard transition (coincident stops at 50%) preserves BOTH stops!
      final hardStop = _emit({
        'id': 'hs_p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'hs_s',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-color': '#ff0000',
              'background-clip': 'border-box, text',
              'background-image':
                  'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 50%, rgba(0, 255, 0, 0.5) 50%, rgba(0, 255, 0, 0.5) 100%), none',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMM MMMM'},
            ],
          },
        ],
      });
      expect(hardStop, contains('Color(0xFF7F0080)'));
      expect(hardStop, contains('Color(0xFF7F8000)'));
      expect(hardStop, contains(RegExp(r'stops: \[0, 0\.5, 0\.5, 1,?\]')));

      // 48. Re-Audit #11 P2 #3 & #4: universal owner-to-word GradientBand transform!
      // (a) Fixed-width `60px 100% no-repeat` shifts Word 2 out of [0..60] instead of restarting!
      final fixedWord2 = _emit({
        'id': 'fw_p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'fw_s',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-color': '#ff0000',
              'background-clip': 'border-box, text',
              'background-repeat': 'no-repeat',
              'background-size': '60px 100%, auto',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
            },
            'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMM MMMM'},
            ],
          },
        ],
      });
      expect(fixedWord2, contains('x: -1.25'));
      expect(fixedWord2, contains('dx: -76'));

      // (b) Right-aligned `50% 100% no-repeat` with `padding-left: 40px; padding-top: 1px` aligns to border-box (dx: 0, width: 20)!
      final rightAlignPad = _emit({
        'id': 'ra_p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'ra_s',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '40px',
              'padding-top': '1px',
              'color': 'transparent',
              'background-color': '#ff0000',
              'background-clip': 'border-box, text',
              'background-repeat': 'no-repeat',
              'background-size': '50% 100%, auto',
              'background-position-x': '100%',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
            },
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMMMM'},
            ],
          },
        ],
      });
      expect(rightAlignPad, contains('width: 20'));
      expect(rightAlignPad, contains('widthFactor: 0.5'));
      expect(rightAlignPad, contains('x: 1'));
      expect(rightAlignPad, isNot(contains('dx: -40')));

      // 49. Re-Audit #12 P1 #1: nested decoration & cumulative vertical-align in FloatText!
      final nestedDecFloat = _emit({
        'id': 'r12_nd_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '260px'},
        'children': [
          {
            'id': 'r12_nd_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {
                'id': 'r12_nd_fl',
                'tag': 'span',
                'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
              },
              {'text': 'Hi '},
              {
                'id': 'r12_nd_outer',
                'tag': 'span',
                'style': {'display': 'inline', 'vertical-align': '8px'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_nd_inner',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'color': 'transparent',
                      'background-image': 'linear-gradient(#0000ff, #0000ff)',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(nestedDecFloat, contains('TopBaseline(at: 24'));
      expect(nestedDecFloat, contains('Color(0xFF0000FF)'));
      expect(nestedDecFloat, contains('InlineFrameSpan('));
      expect(nestedDecFloat, contains('ascent: 22'));
      expect(nestedDecFloat, contains('descent: -4'));

      final nestedOuterDecFloat = _emit({
        'id': 'r12_nod_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '260px'},
        'children': [
          {
            'id': 'r12_nod_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {
                'id': 'r12_nod_fl',
                'tag': 'span',
                'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
              },
              {'text': 'Hi '},
              {
                'id': 'r12_nod_outer',
                'tag': 'span',
                'style': {'display': 'inline', 'vertical-align': '8px', 'background-color': '#ffff00'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_nod_inner',
                    'tag': 'span',
                    'style': {'display': 'inline', 'background-color': '#0000ff'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'Hi'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      // Native nested InlineFrameSpans (both shifted to ascent: 22, descent: -4) without WidgetSpan lifting!
      expect(RegExp(r'InlineFrameSpan\(').allMatches(nestedOuterDecFloat).length, 2);
      expect(nestedOuterDecFloat, contains('Color(0xFFFFFF00)'));
      expect(nestedOuterDecFloat, contains('Color(0xFF0000FF)'));

      final doubleShiftFloat = _emit({
        'id': 'r12_ds_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '260px'},
        'children': [
          {
            'id': 'r12_ds_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {
                'id': 'r12_ds_fl',
                'tag': 'span',
                'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
              },
              {'text': 'Hi '},
              {
                'id': 'r12_ds_o',
                'tag': 'span',
                'style': {'display': 'inline', 'vertical-align': '8px'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_ds_i',
                    'tag': 'span',
                    'style': {'display': 'inline', 'vertical-align': '8px'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(doubleShiftFloat, contains('TopBaseline(at: 32'));
      expect(doubleShiftFloat, contains("OffsetSpan(dy: -16, text: 'MMMM'"));

      // 50. Re-Audit #12/#13 P1 #1/#2: shifted multi-word span in FloatText stays ONE native InlineFrameSpan with leaf OffsetSpans!
      final shiftWrapFloat = _emit({
        'id': 'r12_sw_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '180px'},
        'children': [
          {
            'id': 'r12_sw_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {
                'id': 'r12_sw_fl',
                'tag': 'span',
                'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
              },
              {'text': 'Hi '},
              {
                'id': 'r12_sw_s',
                'tag': 'span',
                'style': {
                  'display': 'inline',
                  'color': 'transparent',
                  'vertical-align': '8px',
                  'border-left-width': '2px',
                  'border-left-style': 'solid',
                  'border-left-color': '#000000',
                  'background-image': 'linear-gradient(#0000ff, #0000ff)',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                'children': [
                  {'text': 'MMMM MMMM'},
                ],
              },
            ],
          },
        ],
      });
      expect(RegExp(r'TopBaseline\(at: 24').allMatches(shiftWrapFloat).length, 2);
      expect(shiftWrapFloat, contains("TextSpan(text: ' ')"));
      expect(RegExp(r'Border\(').allMatches(shiftWrapFloat).length, 1);
      expect(RegExp(r'OffsetSpan\(dy: -8').allMatches(shiftWrapFloat).length, 2);

      // 51. Re-Audit #12/#13 P2 #3 & #4: equal-width (`sliceW == wf`) tile with centered x0=50% AND pixel dx0=130px!
      final eqWidthTile = _emit({
        'id': 'r12_eq_p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'r12_eq_s',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-color': '#ff0000',
              'background-clip': 'border-box, text',
              'background-repeat': 'no-repeat',
              'background-size': '40% 100%, auto',
              'background-position-x': '50%',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
            },
            'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMMM MMMM'},
            ],
          },
        ],
      });
      expect(eqWidthTile, contains('widthFactor: 0.999'));
      expect(eqWidthTile, contains('x: -750'));
      expect(eqWidthTile, contains('dx: -300.7'));

      final eqWidthDxTile = _emit({
        'id': 'r13_eqdx_p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
        'children': [
          {'text': 'Hi '},
          {
            'id': 'r13_eqdx_s',
            'tag': 'span',
            'style': {
              'display': 'inline',
              'padding-left': '1px',
              'color': 'transparent',
              'background-color': '#ff0000',
              'background-clip': 'border-box, text',
              'background-repeat': 'no-repeat',
              'background-size': '40% 100%, auto',
              'background-position-x': '130px',
              'background-image': 'linear-gradient(#0000ff, #0000ff), none',
            },
            'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
            'children': [
              {'text': 'MMMMM MMMM'},
            ],
          },
        ],
      });
      expect(eqWidthDxTile, contains('widthFactor: 0.999'));
      expect(eqWidthDxTile, contains('x: -1500'));
      expect(eqWidthDxTile, contains('dx: -471'));

      // 52. Re-Audit #12 P2 #4: `vertical-align: top` and `bottom` in FloatText never emit PlaceholderAlignment.top/bottom!
      for (final va in ['top', 'bottom']) {
        final tbFloat = _emit({
          'id': 'r12_tb_wrap',
          'tag': 'div',
          'style': {'display': 'block', 'width': '260px'},
          'children': [
            {
              'id': 'r12_tb_p',
              'tag': 'p',
              'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
              'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
              'children': [
                {
                  'id': 'r12_tb_fl',
                  'tag': 'span',
                  'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                },
                {'text': 'Hi '},
                {
                  'id': 'r12_tb_s',
                  'tag': 'span',
                  'style': {'display': 'inline', 'vertical-align': va},
                  'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                  'children': [
                    {'text': 'MMMM'},
                  ],
                },
              ],
            },
          ],
        });
        expect(tbFloat, isNot(contains('PlaceholderAlignment.top')));
        expect(tbFloat, isNot(contains('PlaceholderAlignment.bottom')));
      }

      // 53. Re-Audit #12 P2 #5 (portable): proportional `WWWW iiii` uses real Helvetica glyph advances (`x < -3.0`) when system Helvetica is present!
      final hasMacHelvetica = File('/System/Library/Fonts/Helvetica.ttc').existsSync();
      for (final useFloat in [false, true]) {
        final propCode = _emit({
          'id': 'r12_pr_wrap',
          'tag': 'div',
          'style': {'display': 'block', 'width': '260px'},
          'children': [
            {
              'id': 'r12_pr_p',
              'tag': 'p',
              'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
              'text': {'font-family': 'Helvetica', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
              'children': [
                if (useFloat)
                  {
                    'id': 'r12_pr_fl',
                    'tag': 'span',
                    'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                  },
                {'text': 'Hi '},
                {
                  'id': 'r12_pr_s',
                  'tag': 'span',
                  'style': {
                    'display': 'inline',
                    'padding-left': '1px',
                    'color': 'transparent',
                    'background-color': '#ff0000',
                    'background-clip': 'border-box, text',
                    'background-repeat': 'no-repeat',
                    'background-size': '60px 100%, auto',
                    'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                  },
                  'text': {'font-family': 'Helvetica', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                  'children': [
                    {'text': 'WWWW iiii'},
                  ],
                },
              ],
            },
          ],
        });
        final xMatches = RegExp(r'x: (-\d+\.\d+)').allMatches(propCode).map((m) => double.parse(m.group(1)!)).toList();
        expect(xMatches, isNotEmpty, reason: 'useFloat=$useFloat must emit negative x shift for Word 2');
        if (hasMacHelvetica) {
          expect(xMatches.first, lessThan(-3.0), reason: 'useFloat=$useFloat must use Helvetica glyph advance (~ -4.56), not char count (-1.25)');
        }
      }

      // 54. Re-Audit #14 P1 #1: `opacity: 0` & `opacity: 0.5` on inline spans in FloatText!
      final op0Float = _emit({
        'id': 'r14_op0_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
        'children': [
          {
            'id': 'r14_op0_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r14_op0_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r14_op0_s',
                'tag': 'span',
                'style': {
                  'display': 'inline',
                  'vertical-align': '8px',
                  'opacity': '0',
                  'color': '#ff0000',
                  'border-left-width': '2px',
                  'border-left-style': 'solid',
                  'border-left-color': '#000000',
                  'background-image': 'linear-gradient(#0000ff, #0000ff)',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                'children': [
                  {'text': 'MMMM'},
                ],
              },
            ],
          },
        ],
      });
      expect(op0Float, contains('Color(0x00000000)'));
      expect(op0Float, isNot(contains('Color(0xFFFF0000)')));
      expect(op0Float, isNot(contains('Color(0xFF0000FF)')));
      expect(op0Float, contains('TopBaseline('));

      final opHalfFloat = _emit({
        'id': 'r14_op5_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
        'children': [
          {
            'id': 'r14_op5_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r14_op5_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r14_op5_s',
                'tag': 'span',
                'style': {'display': 'inline', 'vertical-align': '8px', 'opacity': '0.5', 'color': '#ff0000'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                'children': [
                  {'text': 'MMMM'},
                ],
              },
            ],
          },
        ],
      });
      expect(opHalfFloat, contains('Opacity(opacity: 0.5,'));
      expect(opHalfFloat, contains('TopBaseline('));

      // 55. Re-Audit #14 P1 #2: Empty `inline-block` & `svg` use bottom-edge `EdgeBaseline` (NOT paint-only Transform.translate)!
      final emptyIbFloat = _emit({
        'id': 'r14_ib_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
        'children': [
          {
            'id': 'r14_ib_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r14_ib_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r14_ib_box',
                'tag': 'span',
                'style': {'display': 'inline-block', 'vertical-align': '8px', 'width': '48px', 'height': '16px', 'background-color': '#ffff00'},
                'children': <Map<String, Object?>>[],
              },
            ],
          },
        ],
      });
      expect(emptyIbFloat, contains('EdgeBaseline(only: true,'));
      expect(emptyIbFloat, isNot(contains('Transform.translate(')));

      // 56. Re-Audit #14 P1 #3: `<wbr>`, `-` hyphen, `\u200B`, and CJK emit per-unit shifted struts!
      String softBreakFloat(List<Map<String, Object?>> spanKids, {String whiteSpace = 'normal'}) => _emit({
        'id': 'r14_sb_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
        'children': [
          {
            'id': 'r14_sb_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r14_sb_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r14_sb_s',
                'tag': 'span',
                'style': {
                  'display': 'inline',
                  'vertical-align': '8px',
                  'white-space': whiteSpace,
                  'background-image': 'linear-gradient(#0000ff, #0000ff)',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'white-space': whiteSpace, 'color': 'transparent'},
                'children': spanKids,
              },
            ],
          },
        ],
      });
      expect(
        RegExp(r'TopBaseline\(').allMatches(softBreakFloat([{'text': 'MMMM'}, {'id': 'w1', 'tag': 'wbr', 'style': {'display': 'inline'}}, {'text': 'MMMM'}])).length,
        2,
      );
      expect(RegExp(r'TopBaseline\(').allMatches(softBreakFloat([{'text': 'MMM-MMMM'}])).length, 2);
      expect(RegExp(r'TopBaseline\(').allMatches(softBreakFloat([{'text': 'MMMM\u200BMMMM'}])).length, 2);
      expect(RegExp(r'TopBaseline\(').allMatches(softBreakFloat([{'text': '你好你好'}])).length, 4);

      // 57. Re-Audit #14 P2 #4: `white-space: nowrap` keeps shifted `MMMM MMMM` intact (1 TopBaseline, \u00A0)!
      final nowrapCode = softBreakFloat([{'text': 'MMMM MMMM'}], whiteSpace: 'nowrap');
      expect(RegExp(r'TopBaseline\(').allMatches(nowrapCode).length, 1);
      expect(nowrapCode, contains('MMMM\u00A0MMMM'));

      // 58. Re-Audit #14 P2 #5: `font: 32px/38px; vertical-align: -8px` lifts words without emitting unshifted 32px TextSpan!
      final largeNegShift = _emit({
        'id': 'r14_lg_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
        'children': [
          {
            'id': 'r14_lg_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r14_lg_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r14_lg_s',
                'tag': 'span',
                'style': {
                  'display': 'inline',
                  'font-size': '32px',
                  'line-height': '38px',
                  'vertical-align': '-8px',
                  'color': '#ff0000',
                  'background-image': 'linear-gradient(#0000ff, #0000ff)',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                'children': [
                  {'text': 'MMMM'},
                ],
              },
            ],
          },
        ],
      });
      expect(largeNegShift, contains('InlineFrameSpan('));
      expect(largeNegShift, contains('TopBaseline('));
      expect(largeNegShift, contains('Baseline('));
      expect(largeNegShift, isNot(contains('OffsetSpan(')));

      // 59. Re-Audit #15 P1 #1: mixed-opacity unbroken word `AAAA<span opacity:.5>BBBB</span>` coalesces into ONE Row WidgetSpan!
      final mixedOpWord = _emit({
        'id': 'r15_mw_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
        'children': [
          {
            'id': 'r15_mw_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r15_mw_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r15_mw_s',
                'tag': 'span',
                'style': {'display': 'inline', 'vertical-align': '8px', 'color': '#ff0000'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                'children': [
                  {'text': 'AAAA'},
                  {
                    'id': 'r15_mw_in',
                    'tag': 'span',
                    'style': {'display': 'inline', 'opacity': '0.5', 'color': '#ff0000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                    'children': [
                      {'text': 'BBBB'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(RegExp(r'WidgetSpan\(').allMatches(mixedOpWord).length, 1);
      expect(mixedOpWord, contains('Row('));
      expect(mixedOpWord, contains('Opacity(opacity: 0.5,'));

      // 60. Re-Audit #15 P1 #2: multi-word & vertically-padded `opacity: 0.5` spans emit true group Opacity!
      final halfSpaceCode = _emit({
        'id': 'r15_hs_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
        'children': [
          {
            'id': 'r15_hs_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r15_hs_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r15_hs_s',
                'tag': 'span',
                'style': {
                  'display': 'inline',
                  'vertical-align': '8px',
                  'opacity': '0.5',
                  'color': '#ff0000',
                  'border-left-width': '2px',
                  'border-left-style': 'solid',
                  'border-left-color': '#000000',
                  'background-image': 'linear-gradient(#0000ff, #0000ff)',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                'children': [
                  {'text': 'MMMM MMMM'},
                ],
              },
            ],
          },
        ],
      });
      expect(RegExp(r'Opacity\(opacity: 0\.5,').allMatches(halfSpaceCode).length, 2);
      expect(halfSpaceCode, contains('InlineFrameSpan('));
      expect(halfSpaceCode, contains('Color(0x800000FF)'));

      // 61. Re-Audit #15 P2 #3: `font: 32px/38px; va: -8px` `AA<span>BB</span>` coalesces into ONE WidgetSpan!
      final largeNestedSpan = _emit({
        'id': 'r15_ln_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
        'children': [
          {
            'id': 'r15_ln_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r15_ln_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {'text': 'Hi '},
              {
                'id': 'r15_ln_s',
                'tag': 'span',
                'style': {'display': 'inline', 'font-size': '32px', 'line-height': '38px', 'vertical-align': '-8px', 'color': '#ff0000'},
                'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                'children': [
                  {'text': 'AA'},
                  {
                    'id': 'r15_ln_in',
                    'tag': 'span',
                    'style': {'display': 'inline', 'color': '#ff0000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                    'children': [
                      {'text': 'BB'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(RegExp(r'WidgetSpan\(').allMatches(largeNestedSpan).length, 1);

      // 62. Re-Audit #15 P2 #4: leading minus `-1234567` after `"Hi "` emits ONE TopBaseline (NO split after `-`)!
      final leadingMinusCode = softBreakFloat([{'text': '-1234567'}]);
      expect(RegExp(r'TopBaseline\(').allMatches(leadingMinusCode).length, 1);

      // 63. Re-Audit #15 P2 #5: wrapped multi-line inline-block with `va: 8px` emits dynamic `LastBaseline` (NOT hardcoded TopBaseline)!
      final multiLineIb = _emit({
        'id': 'r15_ib_wrap',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
        'children': [
          {
            'id': 'r15_ib_p',
            'tag': 'p',
            'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
            'children': [
              {'id': 'r15_ib_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
              {
                'id': 'r15_ib_box',
                'tag': 'span',
                'style': {'display': 'inline-block', 'width': '48px', 'vertical-align': '8px', 'color': '#ff0000', 'background-color': '#ffff00'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                'children': [
                  {'text': 'MM MM MM'},
                ],
              },
              {'text': ' Hi'},
            ],
          },
        ],
      });
      expect(multiLineIb, contains('LastBaseline('));
      expect(multiLineIb, isNot(contains('TopBaseline(')));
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

    test('5c-ext: currentColor in gradient stops resolves element own color-mix() instead of parent color', () {
      final code = _emit({
        'id': 'parent',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px', 'color': '#ff0000'},
        'children': [
          {
            'id': 'child1',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '100px',
              'height': '20px',
              'color': 'color-mix(in srgb, red 50%, blue)',
              'background-image': 'linear-gradient(90deg, currentColor, transparent)',
            },
          },
          {
            'id': 'child2',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '110px',
              'height': '20px',
              'color': 'color-mix(in srgb, currentcolor 50%, lime)',
              'background-image': 'linear-gradient(90deg, currentColor, transparent)',
            },
          },
        ],
      });
      // child1: 50% red + 50% blue = #800080; child2: 50% inherited red + 50% lime (#00ff00) = #808000.
      expect(code, contains('Color(0xFF800080)'));
      expect(code, contains('Color(0xFF808000)'));
      expect(code, isNot(contains('Color(0xFFFF0000)')));

      // Glyph color on `color: color-mix(in srgb, currentcolor 50%, blue)` under red parent must
      // resolve ONCE to purple #800080 (NOT double-resolved to #4000C0!).
      final glyphMix = _emit({
        'id': 'p_mix',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px', 'color': '#ff0000'},
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#ff0000'},
        'children': [
          {
            'id': 's_mix',
            'tag': 'div',
            'style': {
              'display': 'block',
              'color': 'color-mix(in srgb, currentcolor 50%, blue)',
              'background-color': 'currentcolor',
              'background-image': 'linear-gradient(90deg, currentcolor, transparent)',
            },
            'text': {
              'font-family': 'sans-serif',
              'font-size': '14px',
              'line-height': '20px',
              'color': 'color-mix(in srgb, currentcolor 50%, blue)',
            },
            'children': [
              {'text': 'Purple Once'},
            ],
          },
        ],
      });
      expect(glyphMix, contains('Color(0xFF800080)'));
      expect(glyphMix, isNot(contains('Color(0xFF4000C0)')));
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
      expect(keyed, contains('ExcludeSemantics('));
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

    test('5d-ext: nested drop-shadow stays linear/bounded and CSS filter ordering is preserved', () {
      // 1. Depth-9 nested drop-shadow must NOT explode exponentially (O(2^9) = 512 copies).
      Map<String, Object?> cur = {
        'id': 'leaf',
        'tag': 'span',
        'style': {'display': 'inline'},
        'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px'},
        'children': [
          {'text': 'Deep Label'},
        ],
      };
      for (var d = 8; d >= 0; d--) {
        cur = {
          'id': 'd$d',
          'tag': 'div',
          'style': {'display': 'block', 'filter': 'drop-shadow(0px 2px 2px rgba(0, 0, 0, 0.2))'},
          'children': [cur],
        };
      }
      final deep = _emit(cur);
      expect(deep.length, lessThan(8192));
      expect(RegExp(r'Positioned\.fill\(').allMatches(deep).length, lessThanOrEqualTo(15));

      // 2. Chained drop-shadow(10px 0) drop-shadow(0 10px): second shadow also shadows the first!
      final chained = _emit({
        'id': 'box',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '40px',
          'height': '40px',
          'background-color': '#111111',
          'filter': 'drop-shadow(10px 0px 0px #ff0000) drop-shadow(0px 10px 0px #0000ff)',
        },
      });
      // Outer Stack carries Offset(0, 10) shadow whose cloned child includes an inner Stack
      // with the first shadow (Offset(10, 0), possibly hoisted via CSE) AND the foreground Stack!
      expect(RegExp(r'Offset\(0, 10,?\)').allMatches(chained).length, 1);
      expect(RegExp(r'Offset\(10, 0,?\)').allMatches(chained).length, greaterThanOrEqualTo(1));
      expect(RegExp(r'Stack\(').allMatches(chained).length, 3);
      expect(RegExp(r'Positioned\.fill\(').allMatches(chained).length, 3);

      // 3. Filter pipeline order: `blur(4px) drop-shadow(...)` vs `drop-shadow(...) blur(4px)`.
      final blurThenShadow = _emit({
        'id': 'b1',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '40px',
          'height': '40px',
          'background-color': '#111111',
          'filter': 'blur(4px) drop-shadow(0px 6px 0px #ff0000)',
        },
      });
      final shadowThenBlur = _emit({
        'id': 'b2',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '40px',
          'height': '40px',
          'background-color': '#111111',
          'filter': 'drop-shadow(0px 6px 0px #ff0000) blur(4px)',
        },
      });
      final blurThenShadowRet = blurThenShadow.substring(blurThenShadow.indexOf('return '));
      final shadowThenBlurRet = shadowThenBlur.substring(shadowThenBlur.indexOf('return '));
      // In `blur() drop-shadow()`, Stack is the OUTER widget in the return tree (blur is inside Stack / CSE-hoisted child).
      expect(blurThenShadowRet, contains('Stack('));
      expect(blurThenShadowRet, isNot(contains('ImageFiltered(')));
      expect(blurThenShadow, contains('ImageFilter.blur(sigmaX: 4'));
      // In `drop-shadow() blur()`, ImageFiltered(blur(4)) wraps Stack in the return tree.
      expect(shadowThenBlurRet.indexOf('ImageFilter.blur(sigmaX: 4'), lessThan(shadowThenBlurRet.indexOf('Stack(')));

      // 4. Consecutive duplicate blurs (`blur(3px) blur(4px) drop-shadow(...)`) keep BOTH blurs in order!
      final doubleBlur = _emit({
        'id': 'b3',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '40px',
          'height': '40px',
          'background-color': '#111111',
          'filter': 'blur(3px) blur(4px) drop-shadow(0px 6px 0px #ff0000)',
        },
      });
      expect(doubleBlur, contains('ImageFilter.blur(sigmaX: 3, sigmaY: 3'));
      expect(doubleBlur, contains('ImageFilter.blur(sigmaX: 4, sigmaY: 4'));
      expect(doubleBlur.indexOf('ImageFilter.blur(sigmaX: 4'), lessThan(doubleBlur.indexOf('ImageFilter.blur(sigmaX: 3')));

      // 5. Color matrix BEFORE blur (`brightness(1.2) blur(4px)`) keeps blur OUTSIDE ColorFiltered!
      final colorThenBlur = _emit({
        'id': 'b4',
        'tag': 'div',
        'style': {
          'display': 'block',
          'width': '40px',
          'height': '40px',
          'background-color': '#111111',
          'filter': 'brightness(1.2) blur(4px)',
        },
      });
      expect(colorThenBlur.indexOf('ImageFiltered('), lessThan(colorThenBlur.indexOf('ColorFiltered(')));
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

    test('self-closing <linearGradient href="..."/> does not consume next sibling </linearGradient>', () {
      final code = emitSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">'
        '<defs>'
        '<linearGradient id="base" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#f00"/><stop offset="100%" stop-color="#00f"/>'
        '</linearGradient>'
        '<linearGradient id="alias" href="#base"/>'
        '<linearGradient id="other" x1="0%" y1="0%" x2="100%" y2="100%">'
        '<stop offset="0%" stop-color="#0f0"/><stop offset="100%" stop-color="#ff0"/>'
        '</linearGradient>'
        '</defs>'
        '<rect x="0" y="0" width="20" height="20" fill="url(#alias)"/>'
        '<rect x="0" y="0" width="200" height="40" fill="url(#other)"/>'
        '<rect x="0" y="50" width="40" height="50" fill="url(#other)"/>'
        '</svg>',
      );
      expect(code, contains('id="other" gradientUnits="userSpaceOnUse"'));
      expect(code, contains('id="other_u1" gradientUnits="userSpaceOnUse"'));
      // Self-closing alias must remain intact and appear only once (never duplicated into cloned sibling).
      expect(RegExp(r'id="alias"').allMatches(code).length, 1);
      expect(code, contains('href="#base"'));
      // Base gradient referenced by alias stays untouched.
      expect(code, isNot(contains('id="base" gradientUnits="userSpaceOnUse"')));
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
                'id': 'shadow_lbl',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'filter': 'drop-shadow(0px 2px 4px rgba(0, 0, 0, 0.3))',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '20px', 'color': '#111111'},
                'children': [
                  {'text': 'Shadowed Semantics Label'},
                ],
              },
              {
                'id': 'mixed_clip',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '300px',
                  'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                  'background-clip': 'text',
                  'color': 'rgba(0, 0, 0, 0)',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '28px',
                  'font-weight': '700',
                  'line-height': '34px',
                  'color': 'rgba(0, 0, 0, 0)',
                },
                'children': [
                  {'text': 'MMMM '},
                  {
                    'id': 'mixed_red',
                    'tag': 'span',
                    'style': {'display': 'inline', 'color': '#ff0000'},
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '28px',
                      'font-weight': '700',
                      'line-height': '34px',
                      'color': '#ff0000',
                    },
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                  {
                    'id': 'mixed_yellow',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'width': '120px',
                      'height': '24px',
                      'background-color': '#ffff00',
                    },
                  },
                ],
              },
              {
                'id': 'fill_override',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '240px',
                  'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                  'background-clip': 'text',
                  'color': 'transparent',
                  '-webkit-text-fill-color': '#111111',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '28px',
                  'font-weight': '700',
                  'line-height': '34px',
                  'color': 'transparent',
                  '-webkit-text-fill-color': '#111111',
                },
                'children': [
                  {'text': 'DDDD'},
                ],
              },
              {
                'id': 'padded_local_grad',
                'tag': 'p',
                'style': {'display': 'block', 'width': '350px', 'color': '#111111'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': '#111111',
                },
                'children': [
                  {'text': 'Prefix text '},
                  {
                    'id': 'padded_local_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '2px',
                      'padding-right': '2px',
                      'background-color': '#ff0000',
                      'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'QQQQ'},
                    ],
                  },
                ],
              },
              {
                'id': 'cb_flow_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '340px', 'color': '#111111'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': '#111111',
                },
                'children': [
                  {
                    'id': 'cb_grad_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '2px',
                      'padding-right': '2px',
                      'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'CCCC'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'cb_btn_live',
                    'tag': 'button',
                    'attrs': <String, String>{},
                    'callback': 'onLiveBtn',
                    'style': {'display': 'inline-block', 'width': '48px', 'height': '24px'},
                    'text': {'font-family': 'sans-serif', 'font-size': '14px', 'line-height': '20px', 'color': '#111111'},
                    'children': [
                      {'text': 'Go'},
                    ],
                  },
                ],
              },
              {
                'id': 'red_underlay_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '200px',
                  'background-color': '#ff0000',
                  'background-image': 'linear-gradient(transparent, transparent)',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': 'transparent',
                },
                'children': [
                  {'text': 'RRRR'},
                ],
              },
              {
                'id': 'wrap_pad_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '240px', 'color': '#111111'},
                'text': {
                  'font-family': 'monospace',
                  'font-size': '12px',
                  'line-height': '20px',
                  'color': '#111111',
                },
                'children': [
                  {'text': '1234567890 '},
                  {
                    'id': 'wrap_pad_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-top': '20px',
                      'padding-bottom': '20px',
                      'padding-left': '4px',
                      'padding-right': '4px',
                      'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'monospace',
                      'font-size': '12px',
                      'line-height': '20px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'ABCDEF GHIJKL MNOPQR'},
                    ],
                  },
                ],
              },
              {
                'id': 'local_inline_grad',
                'tag': 'p',
                'style': {'display': 'block', 'width': '340px', 'color': '#111111'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': '#111111',
                },
                'children': [
                  {'text': 'Prefix text '},
                  {
                    'id': 'local_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'flow_inline_grad',
                'tag': 'p',
                'style': {'display': 'block', 'width': '340px', 'color': '#111111'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': '#111111',
                },
                'children': [
                  {
                    'id': 'flow_grad_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '3px',
                      'padding-right': '3px',
                      'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'flow_op_sib',
                    'tag': 'span',
                    'style': {'display': 'inline', 'opacity': '0.5'},
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': '#111111',
                    },
                    'children': [
                      {'text': 'Sib'},
                    ],
                  },
                ],
              },
              {
                'id': 'inline_red_chip_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '16px',
                  'line-height': '24px',
                  'color': '#111111',
                },
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'inline_red_chip_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-top': '2px',
                      'padding-bottom': '2px',
                      'padding-left': '2px',
                      'padding-right': '2px',
                      'background-color': '#ff0000',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '16px',
                      'line-height': '24px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'VVVV'},
                    ],
                  },
                ],
              },
              {
                'id': 'border_none_red_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '200px',
                  'background-image': 'linear-gradient(transparent, transparent), none',
                  'background-clip': 'border-box, text',
                  'background-color': '#ff0000',
                  'color': 'transparent',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': 'transparent',
                },
                'children': [
                  {'text': 'KKKK'},
                ],
              },
              {
                'id': 'multi_layer_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '200px',
                  'background-image':
                      'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff)',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': 'transparent',
                },
                'children': [
                  {'text': 'PPPP'},
                ],
              },
              {
                'id': 'nested_solid_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '340px',
                  'background-image': 'linear-gradient(#ff0000, #0000ff)',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '16px',
                  'line-height': '22px',
                  'color': 'transparent',
                },
                'children': [
                  {'text': 'AAAA '},
                  {
                    'id': 'nested_solid_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-color': '#00ff00',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '16px',
                      'line-height': '22px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'GGGGGGGGGGGGGGGGGGGGGGGGGGGGGG'},
                    ],
                  },
                ],
              },
              {
                'id': 'nested_link_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Go '},
                  {
                    'id': 'nested_link_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {
                      'display': 'inline',
                      'padding-left': '2px',
                      'background-color': '#ff0000',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {
                        'id': 'nested_link_span',
                        'tag': 'span',
                        'style': {'display': 'inline'},
                        'text': {
                          'font-family': 'sans-serif',
                          'font-size': '18px',
                          'line-height': '24px',
                          'color': 'transparent',
                        },
                        'children': [
                          {'text': 'LLLL'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'zorder_purple_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '200px',
                  'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                  'background-clip': 'border-box, text',
                  'background-color': '#ff0000',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '20px', 'line-height': '26px', 'color': 'transparent'},
                'children': [
                  {'text': 'ZZZZ'},
                ],
              },
              {
                'id': 'float_clip_live',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'float_clip_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'float_clip_box',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'float_clip_span',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '8px',
                          'background-color': '#ff0000',
                          'background-clip': 'text',
                          'color': 'transparent',
                        },
                        'text': {
                          'font-family': 'sans-serif',
                          'font-size': '18px',
                          'line-height': '24px',
                          'color': 'transparent',
                        },
                        'children': [
                          {'text': 'FFFF'},
                        ],
                      },
                      {'text': ' ok'},
                    ],
                  },
                ],
              },
              {
                'id': 'emoji_grad',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  'color': '#111111',
                },
                'children': [
                  {
                    'id': 'emoji_grad_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': 'transparent',
                    },
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                  {'text': ' 👋'},
                ],
              },
              {
                'id': 'initial_reset_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '300px',
                  'background-image': 'linear-gradient(90deg, #0000ff, #00ff00)',
                  'background-clip': 'text',
                  '-webkit-text-fill-color': 'transparent',
                },
                'text': {
                  'font-family': 'sans-serif',
                  'font-size': '20px',
                  'line-height': '26px',
                  '-webkit-text-fill-color': 'transparent',
                },
                'children': [
                  {'text': 'MM '},
                  {
                    'id': 'initial_red_live',
                    'tag': 'span',
                    'style': {'display': 'inline', 'color': '#ff0000', '-webkit-text-fill-color': 'initial'},
                    'text': {
                      'font-family': 'sans-serif',
                      'font-size': '20px',
                      'line-height': '26px',
                      'color': '#ff0000',
                      '-webkit-text-fill-color': 'initial',
                    },
                    'children': [
                      {'text': 'MM'},
                    ],
                  },
                ],
              },
              {
                'id': 'decorated_link_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Go '},
                  {
                    'id': 'decorated_link_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {'display': 'inline', 'color': '#000000', 'background-color': '#ffff00'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'decorated_link_span',
                        'tag': 'span',
                        'style': {'display': 'inline'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'YEL'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'wrap_clipped_link_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'wrap_clipped_link_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {
                      'display': 'inline',
                      'padding-top': '20px',
                      'background-color': '#ff0000',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {
                        'id': 'wrap_clipped_link_span',
                        'tag': 'span',
                        'style': {'display': 'inline'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'REDW TEXTW'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'wrap_decorated_link_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'wrap_decorated_link_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {'display': 'inline', 'padding-top': '20px', 'color': '#000000', 'background-color': '#ffff00'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'wrap_decorated_link_span',
                        'tag': 'span',
                        'style': {'display': 'inline'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'GOW NOWW'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'inline_opaque_mixed_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'inline_opaque_marker',
                    'tag': 'span',
                    'style': {'display': 'inline-block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {'text': 'BLUB_M'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'inline_opaque_mixed_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-color': '#ff0000',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'BLUB'},
                    ],
                  },
                  {'text': ' ok'},
                ],
              },
              {
                'id': 'float_opaque_mixed_live',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'float_opaque_mixed_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'float_opaque_box',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'float_opaque_span',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-clip': 'border-box, text',
                          'background-color': '#ff0000',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'BLUF'},
                        ],
                      },
                      {'text': ' ok'},
                    ],
                  },
                ],
              },
              {
                'id': 'inner_opaque_blocks_outer_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '200px',
                  'background-color': '#ff0000',
                  'background-clip': 'text',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                'children': [
                  {
                    'id': 'inner_opaque_child',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-color': '#00ff00',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'HIDN'},
                    ],
                  },
                ],
              },
              {
                'id': 'single_pass_alpha_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '200px',
                  'border-top-width': '4px',
                  'border-top-style': 'solid',
                  'border-top-color': '#00ff00',
                  'border-right-width': '4px',
                  'border-right-style': 'solid',
                  'border-right-color': '#00ff00',
                  'border-bottom-width': '4px',
                  'border-bottom-style': 'solid',
                  'border-bottom-color': '#00ff00',
                  'border-left-width': '4px',
                  'border-left-style': 'solid',
                  'border-left-color': '#00ff00',
                  'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                  'background-clip': 'border-box, text',
                  'background-color': 'rgba(255, 0, 0, 0.5)',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '20px', 'line-height': '26px', 'color': 'transparent'},
                'children': [
                  {'text': 'WWWW'},
                ],
              },
              {
                'id': 'single_pass_inline_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '20px', 'line-height': '26px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'single_pass_inline_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '20px', 'line-height': '26px', 'color': 'transparent'},
                    'children': [
                      {'text': 'XXXX'},
                    ],
                  },
                ],
              },
              // Re-Audit #8 live fixtures:
              // 1A: 4x4 no-repeat blue over red text-clip (inline & float)
              {
                'id': 'partial_4x4_inline_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'partial_4x4_inline_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-size': '4px 4px',
                      'background-repeat': 'no-repeat',
                      'background-color': '#ff0000',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'P4I'},
                    ],
                  },
                ],
              },
              {
                'id': 'partial_4x4_float_live',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'partial_4x4_float_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'partial_4x4_float_box',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'partial_4x4_float_span',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-clip': 'border-box, text',
                          'background-size': '4px 4px',
                          'background-repeat': 'no-repeat',
                          'background-color': '#ff0000',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'P4F'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 1B: block contain + 100px 0 no-repeat blue over red text-clip
              {
                'id': 'block_shift100_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '220px',
                  'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                  'background-size': 'contain',
                  'background-position-x': '100px',
                  'background-position-y': '0px',
                  'background-repeat': 'no-repeat',
                  'background-clip': 'border-box, text',
                  'background-color': '#ff0000',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                'children': [
                  {'text': 'SHFT'},
                ],
              },
              // 2: Line-height parity (unlinked padded control vs clipped link vs yellow link; single-line & wrapped)
              {
                'id': 'lh_ctrl_sl_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '260px'},
                'children': [
                  {
                    'id': 'lh_ctrl_sl_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'HCS_TAG'},
                    ],
                  },
                  {
                    'id': 'lh_ctrl_sl',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'lh_ctrl_sl_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'padding-top': '20px', 'background-color': '#ffff00'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'Red text'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'lh_clnk_sl',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'lh_clnk_sl_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {
                      'display': 'inline',
                      'padding-top': '20px',
                      'background-color': '#ff0000',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'LCR1 LCR2'},
                    ],
                  },
                ],
              },
              {
                'id': 'lh_ylnk_sl',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'lh_ylnk_sl_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {'display': 'inline', 'padding-top': '20px', 'color': '#000000', 'background-color': '#ffff00'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'LYR1 LYR2'},
                    ],
                  },
                ],
              },
              {
                'id': 'lh_ctrl_wl_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '115px'},
                'children': [
                  {
                    'id': 'lh_ctrl_wl_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'HCW_TAG'},
                    ],
                  },
                  {
                    'id': 'lh_ctrl_wl',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '115px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'lh_ctrl_wl_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'padding-top': '20px', 'background-color': '#ffff00'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'AAA BBB'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'lh_clnk_wl',
                'tag': 'p',
                'style': {'display': 'block', 'width': '115px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'lh_clnk_wl_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {
                      'display': 'inline',
                      'padding-top': '20px',
                      'background-color': '#ff0000',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'WCR1 WCR2'},
                    ],
                  },
                ],
              },
              {
                'id': 'lh_ylnk_wl',
                'tag': 'p',
                'style': {'display': 'block', 'width': '115px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'lh_ylnk_wl_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {'display': 'inline', 'padding-top': '20px', 'color': '#000000', 'background-color': '#ffff00'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'WYR1 WYR2'},
                    ],
                  },
                ],
              },
              // 3: Inner opaque blue gradient inside outer red text-clip
              {
                'id': 'inner_blue_grad_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'inner_blue_grad_m',
                    'tag': 'span',
                    'style': {'display': 'inline-block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {'text': 'IBG_M'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'inner_blue_grad_outer',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'text',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {
                        'id': 'inner_blue_grad_inner',
                        'tag': 'span',
                        'style': {'display': 'inline', 'background-image': 'linear-gradient(#0000ff, #0000ff)'},
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'INNBLU'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4: Translucent #7F3FBF checks across wrapping InlineFlow, padded InlineFlow, FloatText, & non-whole-box block
              {
                'id': 'translucent_wrap_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'translucent_wrap_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'TWRP1 TWRP2'},
                    ],
                  },
                ],
              },
              {
                'id': 'translucent_pad_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'translucent_pad_span',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'TPAD1'},
                    ],
                  },
                ],
              },
              {
                'id': 'translucent_float_live',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'translucent_float_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'translucent_float_box',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'translucent_float_span',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                          'background-clip': 'border-box, text',
                          'background-color': 'rgba(255, 0, 0, 0.5)',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'TFLT1'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'translucent_block_mixed_live',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '260px',
                  'background-image': 'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                  'background-clip': 'border-box, text',
                  'background-color': 'rgba(255, 0, 0, 0.5)',
                  'color': 'transparent',
                },
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                'children': [
                  {'text': 'TBLK1 '},
                  {
                    'id': 'translucent_block_opaque_child',
                    'tag': 'span',
                    'style': {'display': 'inline', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#000000'},
                    'children': [
                      {'text': 'BLKK'},
                    ],
                  },
                ],
              },
              // 5: Bonus link gaps (short gradient-clipped <a> & float-adjacent links)
              {
                'id': 'grad_link_live',
                'tag': 'p',
                'style': {'display': 'block', 'width': '240px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'grad_link_a',
                    'tag': 'a',
                    'attrs': {'href': '#go'},
                    'style': {
                      'display': 'inline',
                      'background-image': 'linear-gradient(#0000ff, #0000ff)',
                      'background-clip': 'text',
                      'color': 'transparent',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {
                        'id': 'grad_link_span',
                        'tag': 'span',
                        'style': {'display': 'inline'},
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'GBLU'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'float_links_live',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'float_links_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'float_links_box',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'float_links_clip',
                        'tag': 'a',
                        'attrs': {'href': '#clip'},
                        'style': {
                          'display': 'inline',
                          'background-color': '#ff0000',
                          'background-clip': 'text',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'FCLNK'},
                        ],
                      },
                      {'text': ' '},
                      {
                        'id': 'float_links_yel',
                        'tag': 'a',
                        'attrs': {'href': '#yel'},
                        'style': {'display': 'inline', 'color': '#000000', 'background-color': '#ffff00'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'FYLNK'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #9 live fixtures (InlineFlow & FloatText for Repros 1a, 1b, 2, 3a, 3b, 4):
              // 1a: blue border-box over red text + border-left: 2px solid black
              {
                'id': 'r9_1a_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_1a_im',
                    'tag': 'span',
                    'style': {'display': 'inline-block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {'text': 'R1AI_M'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'r9_1a_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'color': 'transparent',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'border-left-width': '2px',
                      'border-left-style': 'solid',
                      'border-left-color': '#000000',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R1AI'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_1a_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_1a_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_1a_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_1a_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R1AF'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 1b: color: black; background-color: yellow; linear-gradient(blue,blue); background-size: 100% 100%
              {
                'id': 'r9_1b_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_1b_im',
                    'tag': 'span',
                    'style': {'display': 'inline-block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {'text': 'R1BI_M'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'r9_1b_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'color': '#000000',
                      'background-color': '#ffff00',
                      'background-image': 'linear-gradient(#0000ff, #0000ff)',
                      'background-size': '100% 100%',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#000000'},
                    'children': [
                      {'text': 'R1BI'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_1b_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_1b_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_1b_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_1b_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': '#000000',
                          'background-color': '#ffff00',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'background-size': '100% 100%',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#000000'},
                        'children': [
                          {'text': 'R1BF'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 2: interleaved `text, border-box, text` (`red50, blue50, none` + `lime`) -> #803F40
              {
                'id': 'r9_2_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_2_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'text, border-box, text',
                      'background-color': '#00ff00',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R2I_MMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_2_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_2_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_2_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_2_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                          'background-clip': 'text, border-box, text',
                          'background-color': '#00ff00',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R2F_MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3a: 50% 100% no-repeat blue + padding-left: 1px over red MMMMMMMM (InlineFlow & FloatText)
              {
                'id': 'r9_3a_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_3a_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-size': '50% 100%',
                      'background-repeat': 'no-repeat',
                      'background-color': '#ff0000',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R3AIMMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_3a_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_3a_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_3a_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_3a_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-clip': 'border-box, text',
                          'background-size': '50% 100%',
                          'background-repeat': 'no-repeat',
                          'background-color': '#ff0000',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R3AFMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3b: 4x4 at (8px, 6px) overlapping glyphs + padding-left: 1px (InlineFlow & FloatText)
              {
                'id': 'r9_3b_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_3b_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-size': '4px 4px',
                      'background-position-x': '8px',
                      'background-position-y': '6px',
                      'background-repeat': 'no-repeat',
                      'background-color': '#ff0000',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R3BIMMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_3b_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_3b_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_3b_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_3b_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-clip': 'border-box, text',
                          'background-size': '4px 4px',
                          'background-position-x': '8px',
                          'background-position-y': '6px',
                          'background-repeat': 'no-repeat',
                          'background-color': '#ff0000',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R3BFMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4: non-uniform translucent upper over translucent red text gradient (single & wrapping, inline & float)
              {
                'id': 'r9_4_is',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_4_is_s',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 80%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5))',
                      'background-clip': 'border-box, text',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R4ISMMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_4_iw',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_4_iw_s',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 80%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5))',
                      'background-clip': 'border-box, text',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R4IW1 R4IW2'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_4_fs',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_4_fsp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_4_fsb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_4_fss',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 80%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5))',
                          'background-clip': 'border-box, text',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R4FSMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r9_4_fw',
                'tag': 'div',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_4_fwp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_4_fwb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_4_fws',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 80%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5))',
                          'background-clip': 'border-box, text',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R4FW1 R4FW2'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #10 live fixtures (InlineFlow & FloatText for Findings #1, #2, #3a/3b/3c, #4a/4b):
              // 1: background-origin: content-box + no-repeat preserves yellow 25px padding + blue content
              {
                'id': 'r10_1_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_1_im',
                    'tag': 'span',
                    'style': {'display': 'inline-block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {'text': 'R101I_M'},
                    ],
                  },
                  {'text': ' '},
                  {
                    'id': 'r10_1_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'color': '#000000',
                      'padding-left': '25px',
                      'background-color': '#ffff00',
                      'background-image': 'linear-gradient(#0000ff, #0000ff)',
                      'background-origin': 'content-box',
                      'background-repeat': 'no-repeat',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#000000'},
                    'children': [
                      {'text': 'MMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_1_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_1_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_1_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_1_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': '#000000',
                          'padding-left': '25px',
                          'background-color': '#ffff00',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'background-origin': 'content-box',
                          'background-repeat': 'no-repeat',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#000000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 2: nested InlineBox vertical-align: 8px matches border-box control (height 30.0, coincident border & fill)
              {
                'id': 'r10_2_ctrl_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '280px'},
                'children': [
                  {
                    'id': 'r10_2_ctrl_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'R10VA_CTRL'},
                    ],
                  },
                  {
                    'id': 'r10_2_ctrl_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'r10_2_ctrl_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-origin': 'border-box',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMMMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r10_2_test_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '280px'},
                'children': [
                  {
                    'id': 'r10_2_test_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'R10VA_TEST'},
                    ],
                  },
                  {
                    'id': 'r10_2_test_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'r10_2_test_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMMMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3a: wrapping `MMMM MMMM` + 50% 100% no-repeat blue over red (InlineFlow & FloatText)
              {
                'id': 'r10_3a_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r10_3a_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-color': '#ff0000',
                      'background-size': '50% 100%, auto',
                      'background-repeat': 'no-repeat',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R10A1 R10A2'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_3a_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_3a_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_3a_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_3a_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-clip': 'border-box, text',
                          'background-color': '#ff0000',
                          'background-size': '50% 100%, auto',
                          'background-repeat': 'no-repeat',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R10AF1 R10AF2'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3b: vertical-padded (`padding-left: 1px; padding-top: 1px`) + 50% 100% no-repeat blue over red (height 22!)
              {
                'id': 'r10_3b_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r10_3b_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'padding-top': '1px',
                      'color': 'transparent',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                      'background-clip': 'border-box, text',
                      'background-color': '#ff0000',
                      'background-size': '50% 100%, auto',
                      'background-repeat': 'no-repeat',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R10BIMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_3b_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_3b_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_3b_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_3b_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'padding-top': '1px',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                          'background-clip': 'border-box, text',
                          'background-color': '#ff0000',
                          'background-size': '50% 100%, auto',
                          'background-repeat': 'no-repeat',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R10BFMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3c: interleaved `red50 (text), 50% 100% blue (border-box), lime (text)` -> #80007F left, #807F00 right!
              {
                'id': 'r10_3c_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r10_3c_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff), none',
                      'background-size': 'auto, 50% 100%, auto',
                      'background-repeat': 'no-repeat',
                      'background-clip': 'text, border-box, text',
                      'background-color': '#00ff00',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R10CIMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_3c_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_3c_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '280px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_3c_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_3c_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(rgba(255, 0, 0, 0.5), rgba(255, 0, 0, 0.5)), linear-gradient(#0000ff, #0000ff), none',
                          'background-size': 'auto, 50% 100%, auto',
                          'background-repeat': 'no-repeat',
                          'background-clip': 'text, border-box, text',
                          'background-color': '#00ff00',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R10CFMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4a: G(#0000ff80) over G(#ff000080) on wrapping `MMMM MMMM` (InlineFlow & FloatText)
              {
                'id': 'r10_4a_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r10_4a_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(to right, rgba(255, 0, 0, 0.5) 0%, rgba(255, 0, 0, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%)',
                      'background-clip': 'border-box, text',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R104A1 R104A2'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_4a_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_4a_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_4a_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_4a_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(to right, rgba(255, 0, 0, 0.5) 0%, rgba(255, 0, 0, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%)',
                          'background-clip': 'border-box, text',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R104AF1 R104AF2'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4b: G(#0000ff80), #0000ff80, none over #ff000080 (InlineFlow & FloatText)
              {
                'id': 'r10_4b_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r10_4b_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '4px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R104B1 R104B2'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_4b_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_4b_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_4b_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_4b_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '4px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                          'background-clip': 'border-box, border-box, text',
                          'background-color': 'rgba(255, 0, 0, 0.5)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R104BF1 R104BF2'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #11 live fixtures (InlineFlow & FloatText for Findings #1, #2, #3, #4):
              // 1: FloatText `vertical-align: 8px; border-left: 2px solid black; linear-gradient(blue,blue)` (black text + padding-box + border-box)
              {
                'id': 'r11_1_fblk',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r11_1_fblk_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r11_1_fblk_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r11_1_fblk_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': '#000000',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'R11VAB'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r11_1_fpad',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r11_1_fpad_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r11_1_fpad_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r11_1_fpad_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R11VAP'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r11_1_fbor',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r11_1_fbor_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r11_1_fbor_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r11_1_fbor_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'background-origin': 'border-box',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R11VAO'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 2: Hard transition (0%, 50%, 50%, 100%) `#0000ff80 -> #00ff0080` over red on 2 words (InlineFlow & FloatText)
              {
                'id': 'r11_2_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r11_2_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-image':
                          'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 50%, rgba(0, 255, 0, 0.5) 50%, rgba(0, 255, 0, 0.5) 100%), none',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R1121 R1122'},
                    ],
                  },
                ],
              },
              {
                'id': 'r11_2_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r11_2_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r11_2_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r11_2_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-image':
                              'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 50%, rgba(0, 255, 0, 0.5) 50%, rgba(0, 255, 0, 0.5) 100%), none',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R11F1 R11F2'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3: Fixed-width `60px 100% no-repeat` blue over red on 2 words (InlineFlow & FloatText)
              {
                'id': 'r11_3_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r11_3_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '60px 100%, auto',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R113A R113B'},
                    ],
                  },
                ],
              },
              {
                'id': 'r11_3_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r11_3_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r11_3_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r11_3_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '60px 100%, auto',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R113C R113D'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4: Right-aligned `50% 100% no-repeat; background-position-x: 100%` with `padding-left: 40px; padding-top: 1px` (InlineFlow & FloatText)
              {
                'id': 'r11_4_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r11_4_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '40px',
                      'padding-top': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '50% 100%, auto',
                      'background-position-x': '100%',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R114MM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r11_4_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r11_4_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r11_4_fb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r11_4_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '40px',
                          'padding-top': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '50% 100%, auto',
                          'background-position-x': '100%',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R114FM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #12 live fixtures (InlineFlow & FloatText for Findings #1a, #1b, #2, #3, #4):
              // 1a: nested decoration inside vertical-align: 8px (blue fill, yellow padding, & decorated outer + inner)
              {
                'id': 'r12_1a_blue',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_1a_bp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_1a_bfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_1a_bo',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r12_1a_bi',
                            'tag': 'span',
                            'style': {
                              'display': 'inline',
                              'color': 'transparent',
                              'background-image': 'linear-gradient(#0000ff, #0000ff)',
                            },
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                            'children': [
                              {'text': 'R12B'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r12_1a_yel',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_1a_yp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_1a_yfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_1a_yo',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r12_1a_yi',
                            'tag': 'span',
                            'style': {
                              'display': 'inline',
                              'padding-left': '20px',
                              'color': '#000000',
                              'background-color': '#ffff00',
                            },
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                            'children': [
                              {'text': 'R12Y'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r12_1a_both',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_1a_tp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_1a_tfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_1a_to',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'padding-left': '16px',
                          'background-color': '#ffff00',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r12_1a_ti',
                            'tag': 'span',
                            'style': {
                              'display': 'inline',
                              'color': 'transparent',
                              'background-color': '#0000ff',
                            },
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                            'children': [
                              {'text': 'R12O'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // 1b: nested cumulative vertical-align: 8px -> 8px (38.0px on BOTH InlineFlow & FloatText)
              {
                'id': 'r12_1b_inline_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '260px'},
                'children': [
                  {
                    'id': 'r12_1b_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'R12DI_TAG'},
                    ],
                  },
                  {
                    'id': 'r12_1b_inline',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'r12_1b_io',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r12_1b_ii',
                            'tag': 'span',
                            'style': {'display': 'inline', 'vertical-align': '8px'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                            'children': [
                              {'text': 'R12DI'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r12_1b_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_1b_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_1b_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_1b_fo',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r12_1b_fi',
                            'tag': 'span',
                            'style': {'display': 'inline', 'vertical-align': '8px'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                            'children': [
                              {'text': 'R12DF'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // 2: Shifted wrapping `MMMM MMMM` in 180px width beside 32x32 float -> exact 60.0px (two 30px lines)
              {
                'id': 'r12_2_wrap',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_2_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_2_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_2_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3: Equal-width centered `40% 100%` at `50%` on `MMMMM MMMM` (monospace & sans-serif, InlineFlow & FloatText)
              {
                'id': 'r12_3_mi',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r12_3_mis',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '40% 100%, auto',
                      'background-position-x': '50%',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R123M R12N'},
                    ],
                  },
                ],
              },
              {
                'id': 'r12_3_mf',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r12_3_mfp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r12_3_mfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_3_mfs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '40% 100%, auto',
                          'background-position-x': '50%',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R123P R12Q'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r12_3_si',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r12_3_sis',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '40% 100%, auto',
                      'background-position-x': '50%',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R123S R12T'},
                    ],
                  },
                ],
              },
              {
                'id': 'r12_3_sf',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r12_3_sfp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r12_3_sfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_3_sfs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '40% 100%, auto',
                          'background-position-x': '50%',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R123U R12V'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4: `vertical-align: top` and `bottom` in FloatText must stay 22.0px (NOT 28.0px!)
              {
                'id': 'r12_4_top',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_4_tp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_4_tfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_4_ts',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': 'top'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'R12TOP'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r12_4_bot',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r12_4_bp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r12_4_bfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_4_bs',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': 'bottom'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'R12BOT'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #13 live fixtures (all 6 findings on InlineFlow & FloatText):
              // 1a: 300px shifted `MMMM MMMM` continuous blue across space (zero white gap!)
              {
                'id': 'r13_1_sp300',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_1_sp300_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_1_sp300_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_1_sp300_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 1b: 300px & 180px shifted `MMMM MMMM` with yellow + single `40px 100% no-repeat` blue tile!
              {
                'id': 'r13_1_t300',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_1_t300_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_1_t300_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_1_t300_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-color': '#ffff00',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'background-size': '40px 100%',
                          'background-repeat': 'no-repeat',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r13_1_t180',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_1_t180_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_1_t180_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_1_t180_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-color': '#ffff00',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'background-size': '40px 100%',
                          'background-repeat': 'no-repeat',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 2: Nested `<span>MMMM MMMM</span>` and `MMMM <span>MMMM</span>` at 180px -> exact 60.0px!
              {
                'id': 'r13_2_n1',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_2_n1_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_2_n1_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_2_n1_o',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {
                            'id': 'r13_2_n1_i',
                            'tag': 'span',
                            'style': {'display': 'inline'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                            'children': [
                              {'text': 'MMMM MMMM'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r13_2_n2',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_2_n2_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_2_n2_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_2_n2_o',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'color': 'transparent',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM '},
                          {
                            'id': 'r13_2_n2_i',
                            'tag': 'span',
                            'style': {'display': 'inline'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                            'children': [
                              {'text': 'MMMM'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // 3: Atomic inline-block `48x16 yellow` inside `<span va:8px>` in FloatText -> exact 30.0px!
              {
                'id': 'r13_3_at',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_3_at_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_3_at_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_3_at_o',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r13_3_at_ib',
                            'tag': 'span',
                            'style': {'display': 'inline-block', 'width': '48px', 'height': '16px', 'background-color': '#ffea00'},
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4: Monospace `MMMMM MMMM` `40% 100% no-repeat; background-position-x: 130px` (InlineFlow & FloatText)
              {
                'id': 'r13_4_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r13_4_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '40% 100%, auto',
                      'background-position-x': '130px',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R134M R13N'},
                    ],
                  },
                ],
              },
              {
                'id': 'r13_4_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r13_4_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#111111'},
                    'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r13_4_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_4_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '40% 100%, auto',
                          'background-position-x': '130px',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'monospace', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R134P R13Q'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 5: Unbroken `<span va:8px>AAAA<span>BBBB</span></span>` at 180px -> exact 52.0px (NOT 60.0px!)
              {
                'id': 'r13_5_ub',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_5_ub_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_5_ub_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_5_ub_o',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {'text': 'AAAA'},
                          {
                            'id': 'r13_5_ub_i',
                            'tag': 'span',
                            'style': {'display': 'inline'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                            'children': [
                              {'text': 'BBBB'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // 6: Cancelling nested shifts `va: +8px` yellow -> `va: -8px` blue at 300px (InlineFlow control vs FloatText!)
              {
                'id': 'r13_6_ctrl_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '300px'},
                'children': [
                  {
                    'id': 'r13_6_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'R136_CTRL'},
                    ],
                  },
                  {
                    'id': 'r13_6_ctrl_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'r13_6_co',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'padding-left': '16px',
                          'background-color': '#ffff00',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r13_6_ci',
                            'tag': 'span',
                            'style': {
                              'display': 'inline',
                              'vertical-align': '-8px',
                              'color': 'transparent',
                              'background-image': 'linear-gradient(#0000ff, #0000ff)',
                            },
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                            'children': [
                              {'text': 'MMMM'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r13_6_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r13_6_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {
                        'id': 'r13_6_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_6_fo',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'padding-left': '16px',
                          'background-color': '#ffff00',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r13_6_fi',
                            'tag': 'span',
                            'style': {
                              'display': 'inline',
                              'vertical-align': '-8px',
                              'color': 'transparent',
                              'background-image': 'linear-gradient(#0000ff, #0000ff)',
                            },
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                            'children': [
                              {'text': 'MMMM'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #14 P1 #1: `opacity: 0` & `opacity: 0.5` on shifted inline spans in FloatText! (floatTexts 42, 43, 44)
              {
                'id': 'r14_1_op0',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_1_op0_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_1_op0_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_1_op0_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'opacity': '0',
                          'color': '#ff0000',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_1_op5',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_1_op5_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_1_op5_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_1_op5_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px', 'opacity': '0.5', 'color': '#ff0000'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_1_op5_box',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_1_op5b_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_1_op5b_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_1_op5b_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'opacity': '0.5',
                          'color': '#ff0000',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #14 P1 #2: Empty `inline-block` with direct `va: 8px` (48x16 -> 30px, 768 px) & inherited `va: 8px` (48x32 -> 46px, 1536 px)! (floatTexts 45, 46)
              {
                'id': 'r14_2_ib16',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_2_ib16_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_2_ib16_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_2_ib16_box',
                        'tag': 'span',
                        'style': {'display': 'inline-block', 'vertical-align': '8px', 'width': '48px', 'height': '16px', 'background-color': '#ffea00'},
                        'children': <Map<String, Object?>>[],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_2_ib32',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_2_ib32_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_2_ib32_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_2_ib32_va',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                        'children': [
                          {
                            'id': 'r14_2_ib32_box',
                            'tag': 'span',
                            'style': {'display': 'inline-block', 'width': '48px', 'height': '32px', 'background-color': '#ffea00'},
                            'children': <Map<String, Object?>>[],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #14 P1 #3: `<wbr>`, `-` hyphen (blue + red), `\u200B`, and CJK soft breaks at 180px -> 60.0px! (floatTexts 47..51)
              {
                'id': 'r14_3_wbr',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_3_wbr_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_3_wbr_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_3_wbr_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM'},
                          {'id': 'r14_3_wbr_el', 'tag': 'wbr', 'style': {'display': 'inline'}},
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_3_hyph_blue',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_3_hb_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_3_hb_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_3_hb_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMM-MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_3_hyph_red',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_3_hr_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_3_hr_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_3_hr_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px', 'color': '#ff0000'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMM-MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_3_zwsp',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_3_zw_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_3_zw_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_3_zw_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM\u200BMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_3_cjk',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_3_cjk_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_3_cjk_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_3_cjk_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': '你好你好你好你好'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #14 P2 #4: `white-space: nowrap` on shifted `MMMM MMMM` at 180px -> 52.0px! (floatText 52)
              {
                'id': 'r14_4_nowrap',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_4_nw_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_4_nw_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_4_nw_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'white-space': 'nowrap',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                          'color': 'transparent',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'white-space': 'nowrap', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #14 P2 #5: `font: 32px/38px; vertical-align: -8px` blue box + visible red glyphs (`InlineFlow` controls vs `FloatText` 53, 54)!
              {
                'id': 'r14_5_blue_ctrl_col',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '300px'},
                'children': [
                  {
                    'id': 'r14_5_blue_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'R145B_CTRL'},
                    ],
                  },
                  {
                    'id': 'r14_5_blue_inline',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'r14_5_bi_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'font-size': '32px',
                          'line-height': '38px',
                          'vertical-align': '-8px',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_5_blue_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_5_bf_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_5_bf_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_5_bf_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'font-size': '32px',
                          'line-height': '38px',
                          'vertical-align': '-8px',
                          'color': 'transparent',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': 'transparent'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_5_red_ctrl_col',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '300px'},
                'children': [
                  {
                    'id': 'r14_5_red_tag',
                    'tag': 'p',
                    'style': {'display': 'block'},
                    'text': {'font-family': 'sans-serif', 'font-size': '10px', 'line-height': '12px', 'color': '#111111'},
                    'children': [
                      {'text': 'R145R_CTRL'},
                    ],
                  },
                  {
                    'id': 'r14_5_red_inline',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'text': 'Hi '},
                      {
                        'id': 'r14_5_ri_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'font-size': '32px',
                          'line-height': '38px',
                          'vertical-align': '-8px',
                          'color': '#ff0000',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r14_5_red_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r14_5_rf_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r14_5_rf_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r14_5_rf_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'font-size': '32px',
                          'line-height': '38px',
                          'vertical-align': '-8px',
                          'color': '#ff0000',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #15 P1 #1: `AAAA<span opacity:.5>BBBB</span>` at 180px (normal & nowrap) stays unbroken on Line 2 (52.0px)! (floatTexts 55, 56)
              {
                'id': 'r15_1_mixop',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_1_mo_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_1_mo_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_1_mo_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px', 'color': '#ff0000'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'AAAA'},
                          {
                            'id': 'r15_1_mo_in',
                            'tag': 'span',
                            'style': {'display': 'inline', 'opacity': '0.5', 'color': '#ff0000'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                            'children': [
                              {'text': 'BBBB'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r15_1_mixop_nw',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_1_monw_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_1_monw_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_1_monw_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px', 'white-space': 'nowrap', 'color': '#ff0000'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'white-space': 'nowrap', 'color': '#ff0000'},
                        'children': [
                          {'text': 'AAAA'},
                          {
                            'id': 'r15_1_monw_in',
                            'tag': 'span',
                            'style': {'display': 'inline', 'opacity': '0.5', 'color': '#ff0000'},
                            'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'white-space': 'nowrap', 'color': '#ff0000'},
                            'children': [
                              {'text': 'BBBB'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #15 P1 #2: `halfSpace` (300px), `halfWrap` (180px), & `halfPad` (padding-top: 4px, 300px)! (floatTexts 57, 58, 59)
              {
                'id': 'r15_2_half_space',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_2_hs_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_2_hs_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_2_hs_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'opacity': '0.5',
                          'color': '#ff0000',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r15_2_half_wrap',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_2_hw_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_2_hw_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_2_hw_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'opacity': '0.5',
                          'color': '#ff0000',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r15_2_half_pad',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_2_hp_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_2_hp_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_2_hp_s',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'vertical-align': '8px',
                          'padding-top': '4px',
                          'opacity': '0.5',
                          'color': '#ff0000',
                          'border-left-width': '2px',
                          'border-left-style': 'solid',
                          'border-left-color': '#000000',
                          'background-image': 'linear-gradient(#0000ff, #0000ff)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #15 P2 #3: `font: 32px/38px; va: -8px` `AA<span>BB</span>` at 180px -> 60.0px intact on Line 2! (floatText 60)
              {
                'id': 'r15_3_lg_nested',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_3_ln_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_3_ln_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_3_ln_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'font-size': '32px', 'line-height': '38px', 'vertical-align': '-8px', 'color': '#ff0000'},
                        'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'AA'},
                          {
                            'id': 'r15_3_ln_in',
                            'tag': 'span',
                            'style': {'display': 'inline', 'color': '#ff0000'},
                            'text': {'font-family': 'sans-serif', 'font-size': '32px', 'line-height': '38px', 'color': '#ff0000'},
                            'children': [
                              {'text': 'BB'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #15 P2 #4: leading minus `-1234567` at 180px stays intact on Line 2 -> 52.0px! (floatText 61)
              {
                'id': 'r15_4_minus',
                'tag': 'div',
                'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_4_m_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '180px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_4_m_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {'text': 'Hi '},
                      {
                        'id': 'r15_4_m_s',
                        'tag': 'span',
                        'style': {'display': 'inline', 'vertical-align': '8px', 'color': '#ff0000'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': '-1234567'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #15 P2 #5: wrapped multi-line inline-block with `va: 8px` (3 lines -> 74.0px, 4 lines -> 96.0px)! (floatTexts 62, 63)
              {
                'id': 'r15_5_ib3',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_5_ib3_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_5_ib3_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {
                        'id': 'r15_5_ib3_box',
                        'tag': 'span',
                        'style': {'display': 'inline-block', 'width': '48px', 'vertical-align': '8px', 'color': '#ff0000', 'background-color': '#ffea00'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MM MM MM'},
                        ],
                      },
                      {'text': ' Hi'},
                    ],
                  },
                ],
              },
              {
                'id': 'r15_5_ib4',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                'children': [
                  {
                    'id': 'r15_5_ib4_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '300px', 'color': '#000000'},
                    'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#000000'},
                    'children': [
                      {'id': 'r15_5_ib4_fl', 'tag': 'span', 'style': {'display': 'block', 'float': 'left', 'width': '32px', 'height': '32px'}},
                      {
                        'id': 'r15_5_ib4_box',
                        'tag': 'span',
                        'style': {'display': 'inline-block', 'width': '48px', 'vertical-align': '8px', 'color': '#ff0000', 'background-color': '#ffea00'},
                        'text': {'font-family': 'sans-serif', 'font-size': '16px', 'line-height': '22px', 'color': '#ff0000'},
                        'children': [
                          {'text': 'MM MM MM MM'},
                        ],
                      },
                      {'text': ' Hi'},
                    ],
                  },
                ],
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

        // Separate transparent-backdrop page for raw RGBA alpha verification of Repro #5
        // (two #0000ff80 border-box layers over #ff000080 text -> ~0xC0 outside, ~0xE0 inside!).
        final alphaPage = Page.fromJson({
          'viewport': {'width': 390, 'height': 600},
          'root': {
            'id': 'alpha_root',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '12px',
              'width': '390px',
              'padding-top': '16px',
              'padding-left': '16px',
            },
            'children': [
              {
                'id': 'r9_5_is',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_5_iss',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '4px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R5ISMMMM'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_5_iw',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r9_5_iws',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '4px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R5IW1 R5IW2'},
                    ],
                  },
                ],
              },
              {
                'id': 'r9_5_fs',
                'tag': 'div',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_5_fsp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_5_fsb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_5_fss',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '4px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                          'background-clip': 'border-box, border-box, text',
                          'background-color': 'rgba(255, 0, 0, 0.5)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R5FSMMMM'},
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'id': 'r9_5_fw',
                'tag': 'div',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r9_5_fwp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r9_5_fwb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r9_5_fws',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '4px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                          'background-clip': 'border-box, border-box, text',
                          'background-color': 'rgba(255, 0, 0, 0.5)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R5FW1 R5FW2'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #10 P2 #4b transparent-canvas alpha check (inline & float):
              {
                'id': 'r10_4b_ai',
                'tag': 'p',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r10_4b_ais',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '4px',
                      'color': 'transparent',
                      'background-image':
                          'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                      'background-clip': 'border-box, border-box, text',
                      'background-color': 'rgba(255, 0, 0, 0.5)',
                    },
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R10A4BI1 R10A4BI2'},
                    ],
                  },
                ],
              },
              {
                'id': 'r10_4b_af',
                'tag': 'div',
                'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r10_4b_afp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '320px', 'color': '#111111'},
                    'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r10_4b_afb',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r10_4b_afs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '4px',
                          'color': 'transparent',
                          'background-image':
                              'linear-gradient(to right, rgba(0, 0, 255, 0.5) 0%, rgba(0, 0, 255, 0.5) 70%, rgba(0, 255, 0, 0.5) 100%), linear-gradient(rgba(0, 0, 255, 0.5), rgba(0, 0, 255, 0.5)), none',
                          'background-clip': 'border-box, border-box, text',
                          'background-color': 'rgba(255, 0, 0, 0.5)',
                        },
                        'text': {'font-family': 'sans-serif', 'font-size': '18px', 'line-height': '24px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R10A4BF1 R10A4BF2'},
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        }, id: 'alpha_screen');

        // Separate proportional-font page (`Arial`) for live verification of Re-Audit #12 P2 #5
        // (`WWWW iiii` with 60px 100% no-repeat blue over red on InlineFlow & FloatText).
        final propPage = Page.fromJson({
          'viewport': {'width': 390, 'height': 400},
          'root': {
            'id': 'prop_root',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '16px',
              'width': '390px',
              'padding-top': '16px',
              'padding-left': '16px',
              'background-color': '#ffffff',
            },
            'children': [
              {
                'id': 'r12_5_inline',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'Arial', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r12_5_is',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '60px 100%, auto',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'Arial', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'WWWW iiii'},
                    ],
                  },
                ],
              },
              {
                'id': 'r12_5_float',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r12_5_fp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'Arial', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r12_5_fl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r12_5_fs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '60px 100%, auto',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'Arial', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'WWWW jjjj'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // Re-Audit #13 P2 #4 under real Courier New TTF: `40% 100% no-repeat; background-position-x: 130px` -> 0 blue px on Word 2!
              {
                'id': 'r13_4_ci',
                'tag': 'p',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'text': {'font-family': 'Courier New', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                'children': [
                  {'text': 'Hi '},
                  {
                    'id': 'r13_4_cis',
                    'tag': 'span',
                    'style': {
                      'display': 'inline',
                      'padding-left': '1px',
                      'color': 'transparent',
                      'background-color': '#ff0000',
                      'background-clip': 'border-box, text',
                      'background-repeat': 'no-repeat',
                      'background-size': '40% 100%, auto',
                      'background-position-x': '130px',
                      'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                    },
                    'text': {'font-family': 'Courier New', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                    'children': [
                      {'text': 'R134C R13D'},
                    ],
                  },
                ],
              },
              {
                'id': 'r13_4_cf',
                'tag': 'div',
                'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                'children': [
                  {
                    'id': 'r13_4_cfp',
                    'tag': 'p',
                    'style': {'display': 'block', 'width': '260px', 'color': '#111111'},
                    'text': {'font-family': 'Courier New', 'font-size': '16px', 'line-height': '22px', 'color': '#111111'},
                    'children': [
                      {
                        'id': 'r13_4_cfl',
                        'tag': 'span',
                        'style': {'display': 'block', 'float': 'left', 'width': '24px', 'height': '24px'},
                      },
                      {'text': 'Hi '},
                      {
                        'id': 'r13_4_cfs',
                        'tag': 'span',
                        'style': {
                          'display': 'inline',
                          'padding-left': '1px',
                          'color': 'transparent',
                          'background-color': '#ff0000',
                          'background-clip': 'border-box, text',
                          'background-repeat': 'no-repeat',
                          'background-size': '40% 100%, auto',
                          'background-position-x': '130px',
                          'background-image': 'linear-gradient(#0000ff, #0000ff), none',
                        },
                        'text': {'font-family': 'Courier New', 'font-size': '16px', 'line-height': '22px', 'color': 'transparent'},
                        'children': [
                          {'text': 'R134E R13F'},
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        }, id: 'prop_screen');

        writePackage(
          [page, alphaPage, propPage],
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

        // Write a live Flutter widget test verifying runtime platform switching for Apple-gated trak,
        // single semantics node on drop-shadowed text, and pixel-accurate rendering of mixed
        // background-clip: text (opaque red span + yellow child box + -webkit-text-fill-color override).
        File('${outDir.path}/test/parity_runtime_test.dart').writeAsStringSync('''
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:parity_pkg/parity_pkg.dart';

void main() {
  testWidgets('Apple-gated trak, single drop-shadow semantics, and mixed bg-clip-text pixels', (tester) async {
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

    // 1. Live accessibility semantics test: shadowed label & stacked text-clip must produce ONE semantic node each!
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 13600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    final boundaryKey = GlobalKey();
    try {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(390, 13600)),
            child: RepaintBoundary(key: boundaryKey, child: const ParityScreen()),
          ),
        ),
      );
      var shadowSemCount = 0;
      var stackedSemCount = 0;
      void walk(SemanticsNode node) {
        if (node.label.contains('Shadowed Semantics Label')) shadowSemCount++;
        if (node.label.contains('PPPP')) stackedSemCount++;
        node.visitChildren((child) {
          walk(child);
          return true;
        });
      }
      walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      expect(shadowSemCount, 1, reason: 'Drop-shadow clone must be excluded from semantics tree');
      expect(stackedSemCount, 1, reason: 'Multi-layer translucent text-clip lower layers must exclude semantics');
    } finally {
      semantics.dispose();
    }

    // 2. Verify ShaderMask, GlyphBackgrounds, Opacity(0.6), and no runtime exceptions.
    expect(find.byType(ShaderMask), findsWidgets);
    final gradText = tester.widget<Text>(find.text('Gradient Title'));
    expect(gradText.style?.color, const Color(0xFFFFFFFF));
    final op = tester.widget<Opacity>(find.byType(Opacity).first);
    expect(op.opacity, closeTo(0.6, 1e-4));
    expect(tester.takeException(), isNull);

    // 3. Live Flutter pixel render check for mixed bg-clip-text (red span + yellow box) & -webkit-text-fill-color.
    final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 1.0);
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (w: img.width, h: img.height, buf: data!.buffer.asUint8List());
    });
    expect(bytes, isNotNull);
    final w = bytes!.w;
    final h = bytes.h;
    final buf = bytes.buf;

    int countPixelsInRect(Rect rect, bool Function(int r, int g, int b, int a) pred) {
      final x0 = rect.left.floor().clamp(0, w - 1);
      final x1 = rect.right.ceil().clamp(0, w);
      final y0 = rect.top.floor().clamp(0, h - 1);
      final y1 = rect.bottom.ceil().clamp(0, h);
      var n = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final off = (y * w + x) * 4;
          if (pred(buf[off], buf[off + 1], buf[off + 2], buf[off + 3])) n++;
        }
      }
      return n;
    }

    bool hasPixelInRect(Rect rect, bool Function(int r, int g, int b, int a) pred) =>
        countPixelsInRect(rect, pred) > 0;

    // Yellow child box inside mixed_clip must stay pure yellow (NOT tinted by ShaderMask).
    final yellowBoxFinder = find.byWidgetPredicate(
      (w) => w is ColoredBox && w.color == const Color(0xFFFFFF00),
    );
    expect(yellowBoxFinder, findsOneWidget);
    final yellowRect = tester.getRect(yellowBoxFinder);
    expect(
      hasPixelInRect(yellowRect, (r, g, b, a) => r > 240 && g > 240 && b < 20 && a > 240),
      isTrue,
      reason: 'Yellow child box inside bg-clip-text must keep yellow pixels',
    );

    // Mixed text row ("MMMM MMMM"): left half has blue/green gradient pixels, right half has pure red pixels!
    final mixedTextFinder = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null && w.textSpan!.toPlainText() == 'MMMM MMMM',
    );
    expect(mixedTextFinder, findsWidgets);
    final mixedRect = tester.getRect(mixedTextFinder.first);
    expect(
      hasPixelInRect(mixedRect, (r, g, b, a) => r < 40 && (b > 120 || g > 120) && a > 200),
      isTrue,
      reason: 'Transparent prefix in mixed bg-clip-text must render gradient pixels',
    );
    expect(
      hasPixelInRect(mixedRect, (r, g, b, a) => r > 180 && g < 60 && b < 60 && a > 200),
      isTrue,
      reason: 'Opaque red child span in mixed bg-clip-text must stay red',
    );

    // -webkit-text-fill-color: #111111 overriding color: transparent must paint visible dark glyphs!
    final overrideRect = tester.getRect(find.text('DDDD'));
    expect(
      hasPixelInRect(overrideRect, (r, g, b, a) => r < 60 && g < 60 && b < 60 && a > 200),
      isTrue,
      reason: 'Opaque -webkit-text-fill-color must render dark visible glyphs despite color: transparent',
    );

    // Padded inline gradient span after long prefix ("Prefix text " + QQQQ with padding: 2px + bg-color: red):
    // 1. Left edge of QQQQ must be BLUE and right edge GREEN (owner-local [0..1] bounds, NOT paragraph-wide!).
    // 2. ZERO uncut red pixels from background-color: #ff0000!
    final paddedSpanRect = tester.getRect(find.text('QQQQ'));
    final qLeft = Rect.fromLTRB(paddedSpanRect.left, paddedSpanRect.top, paddedSpanRect.left + 20, paddedSpanRect.bottom);
    final qRight = Rect.fromLTRB(paddedSpanRect.right - 20, paddedSpanRect.top, paddedSpanRect.right, paddedSpanRect.bottom);
    expect(
      hasPixelInRect(qLeft, (r, g, b, a) => r < 40 && b > 180 && g < 90 && a > 200),
      isTrue,
      reason: 'Padded inline gradient span left edge must be blue (owner-local [0..1] bounds!)',
    );
    expect(
      hasPixelInRect(qRight, (r, g, b, a) => r < 40 && g > 180 && b < 90 && a > 200),
      isTrue,
      reason: 'Padded inline gradient span right edge must be green (owner-local [0..1] bounds!)',
    );
    expect(
      hasPixelInRect(paddedSpanRect.inflate(2), (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isFalse,
      reason: 'background-color: red under background-clip: text must NOT paint an uncut red box',
    );

    // Padded inline gradient span next to callback <button> ("CCCC" + Go button) must render visible gradient!
    final cbSpanRect = tester.getRect(find.text('CCCC'));
    expect(
      hasPixelInRect(cbSpanRect, (r, g, b, a) => r < 40 && b > 180 && g < 90 && a > 200),
      isTrue,
      reason: 'Gradient span next to callback button must remain masked and visible (no clone rejection!)',
    );

    // background-color: #ff0000 under linear-gradient(transparent, transparent) + background-clip: text
    // MUST paint visible red glyph pixels on "RRRR" (and NOT disappear!).
    final redUnderlayRect = tester.getRect(find.text('RRRR'));
    expect(
      hasPixelInRect(redUnderlayRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Suppressed background-color must composite underneath transparent gradient inside glyphs',
    );

    // Multi-word padded gradient span (`padding: 20px 4px`, 12px/20px monospace at 240px) MUST wrap
    // across 2 lines (`ABCDEF` on line 1, `GHIJKL`/`MNOPQR` on line 2) with height <= 44px (NOT inflated by 40px)!
    final abcRect = tester.getRect(find.text('ABCDEF'));
    final ghiRect = tester.getRect(find.text('GHIJKL'));
    final mnoRect = tester.getRect(find.text('MNOPQR'));
    expect(ghiRect.top, greaterThan(abcRect.top + 10), reason: 'GHIJKL must wrap onto line 2');
    expect((mnoRect.top - ghiRect.top).abs(), lessThan(2.0), reason: 'MNOPQR must sit on line 2 beside GHIJKL');
    final wrapFlowFinder = find.ancestor(of: find.text('ABCDEF'), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'));
    expect(wrapFlowFinder, findsOneWidget);
    final wrapFlowSize = tester.getSize(wrapFlowFinder);
    expect(wrapFlowSize.height, lessThanOrEqualTo(44.0), reason: 'CSS inline vertical padding must NOT inflate line height (got \${wrapFlowSize.height})');
    expect(
      hasPixelInRect(abcRect, (r, g, b, a) => r < 40 && b > 140 && a > 200),
      isTrue,
      reason: 'First word ABCDEF must render blue end of gradient',
    );
    expect(
      hasPixelInRect(mnoRect, (r, g, b, a) => r < 40 && g > 140 && a > 200),
      isTrue,
      reason: 'Last word MNOPQR must render green end of gradient',
    );

    // Owner-local bounds check: "Prefix text " + inline gradient "MMMM" must start BLUE on MMMM's left
    // and end GREEN on MMMM's right (NOT sampled at the tail of the whole paragraph!).
    final localGradFinder = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null && w.textSpan!.toPlainText() == 'Prefix text MMMM',
    );
    expect(localGradFinder, findsOneWidget);
    final localRect = tester.getRect(localGradFinder);
    // In Ahem (20px), 'Prefix text ' is 12*20=240px wide, 'MMMM' occupies [240..320].
    final mmmmLeft = Rect.fromLTRB(localRect.left + 240, localRect.top, localRect.left + 265, localRect.bottom);
    final mmmmRight = Rect.fromLTRB(localRect.left + 295, localRect.top, localRect.left + 320, localRect.bottom);
    expect(
      hasPixelInRect(mmmmLeft, (r, g, b, a) => r < 40 && b > 180 && g < 90 && a > 200),
      isTrue,
      reason: 'Inline gradient span left edge must be blue (owner-local [0..1] bounds, not paragraph-wide!)',
    );
    expect(
      hasPixelInRect(mmmmRight, (r, g, b, a) => r < 40 && g > 180 && b < 90 && a > 200),
      isTrue,
      reason: 'Inline gradient span right edge must be green (owner-local [0..1] bounds!)',
    );

    // InlineFlow + gradient span with padding + opacity sibling must render visible blue/green gradient pixels!
    final flowGradFinder = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow');
    expect(flowGradFinder, findsWidgets);
    final flowRect = tester.getRect(flowGradFinder.first);
    expect(
      hasPixelInRect(flowRect, (r, g, b, a) => r < 40 && (b > 120 || g > 120) && a > 200),
      isTrue,
      reason: 'Gradient span in InlineFlow must render visible gradient pixels (not disappear!)',
    );

    // Emoji + inline gradient span ("MMMM 👋") must render visible gradient pixels on MMMM!
    final emojiGradFinder = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null && w.textSpan!.toPlainText() == 'MMMM 👋',
    );
    expect(emojiGradFinder, findsOneWidget);
    final emojiRect = tester.getRect(emojiGradFinder);
    expect(
      hasPixelInRect(emojiRect, (r, g, b, a) => r < 40 && b > 150 && a > 200),
      isTrue,
      reason: 'Inline gradient span alongside emoji must remain masked and visible',
    );

    // -webkit-text-fill-color: initial on red child span under transparent parent must stay red!
    final resetFinder = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null && w.textSpan!.toPlainText() == 'MM MM',
    );
    expect(resetFinder, findsWidgets);
    final resetRect = tester.getRect(resetFinder.first);
    expect(
      hasPixelInRect(resetRect, (r, g, b, a) => r < 40 && (b > 120 || g > 120) && a > 200),
      isTrue,
      reason: 'Transparent parent prefix under -webkit-text-fill-color: transparent must show gradient',
    );
    expect(
      hasPixelInRect(resetRect, (r, g, b, a) => r > 180 && g < 60 && b < 60 && a > 200),
      isTrue,
      reason: 'Child span with -webkit-text-fill-color: initial must revert to its own red color',
    );

    // Re-Audit #5 P1: padded inline chip with `background-color: red; background-clip: text` paints
    // red glyphs on VVVV and leaves the padding area around VVVV transparent (no solid red BoxDecoration!).
    final chipTextRect = tester.getRect(find.text('VVVV'));
    expect(
      hasPixelInRect(chipTextRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Inline text-clipped background-color chip must paint red glyphs',
    );
    final chipLeftPad = Rect.fromLTRB(chipTextRect.left - 2, chipTextRect.top, chipTextRect.left, chipTextRect.bottom);
    expect(
      hasPixelInRect(chipLeftPad, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isFalse,
      reason: 'Inline text-clipped background-color chip must NOT paint solid red padding box',
    );

    // Re-Audit #5 P1: `linear-gradient(transparent, transparent), none` with `background-clip: border-box, text`
    // and `background-color: red` renders red glyphs on KKKK!
    final borderNoneRect = tester.getRect(find.text('KKKK'));
    expect(
      hasPixelInRect(borderNoneRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Unrelated border-box layer must not prevent background-color clipped to text from rendering red glyphs',
    );

    // Re-Audit #5 P2: multi-layer translucent red (50%) over opaque blue composites purple pixels on PPPP!
    final multiLayerRect = tester.getRect(find.text('PPPP').last);
    expect(
      hasPixelInRect(multiLayerRect, (r, g, b, a) => r > 90 && b > 90 && g < 30 && a > 200),
      isTrue,
      reason: 'Translucent red gradient over opaque blue gradient must composite purple pixels inside glyphs',
    );

    // Re-Audit #5 P2: parent red->blue bg-clip-text with nested solid-clipped green span > 28 chars:
    // nested span must keep green pixels (NOT recolored by parent whole-box ShaderMask!).
    final nestedSolidFinder = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null && w.textSpan!.toPlainText().contains('GGGGGGGGGG'),
    );
    expect(nestedSolidFinder, findsWidgets);
    final nestedSolidRect = tester.getRect(nestedSolidFinder.first);
    expect(
      hasPixelInRect(nestedSolidRect, (r, g, b, a) => g > 180 && r < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Nested solid-clipped green span > 28 chars must stay green inside gradient parent',
    );

    // Re-Audit #6 P1: nested `<a href="#go" style="padding-left:2px;background-color:#f00;background-clip:text"><span>LLLL</span></a>`
    // renders red glyphs on LLLL (no solid red padding box) AND keeps its HtmlLink ancestor!
    final linkTextFinder = find.text('LLLL');
    expect(linkTextFinder, findsOneWidget);
    final linkAncestor = find.ancestor(
      of: linkTextFinder,
      matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HtmlLink'),
    );
    expect(linkAncestor, findsOneWidget, reason: 'Nested text-clipped <a href="#go"> must preserve HtmlLink');
    final linkRect = tester.getRect(linkTextFinder);
    expect(
      hasPixelInRect(linkRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Nested text-clipped link must paint red glyphs',
    );

    // Re-Audit #6 P1: translucent 50% blue border-box over text-clipped red composites purple glyphs on ZZZZ!
    final zorderRect = tester.getRect(find.text('ZZZZ'));
    expect(
      hasPixelInRect(zorderRect, (r, g, b, a) => r > 90 && b > 90 && g < 30 && a > 200),
      isTrue,
      reason: '50% blue border-box over text-clipped red must composite purple glyphs',
    );

    // Re-Audit #6 P1: float paragraph with padded text-clipped red span renders red glyphs on FFFF
    // without a solid red padding box!
    final floatTextRect = tester.getRect(find.text('FFFF'));
    expect(
      hasPixelInRect(floatTextRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Text-clipped span beside float must paint red glyphs',
    );
    final floatLeftPad = Rect.fromLTRB(floatTextRect.left - 7, floatTextRect.top, floatTextRect.left - 2, floatTextRect.bottom);
    expect(
      hasPixelInRect(floatLeftPad, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isFalse,
      reason: 'Text-clipped span beside float must NOT paint solid red padding box',
    );

    // Re-Audit #7 P1 #1: ordinary decorated nested `<a href="#go" style="background-color:yellow"><span>YEL</span></a>`
    // keeps HtmlLink AND yellow background pixels!
    final yelFinder = find.text('YEL');
    expect(yelFinder, findsOneWidget);
    expect(
      find.ancestor(of: yelFinder, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HtmlLink')),
      findsOneWidget,
      reason: 'Decorated nested <a href="#go"><span>YEL</span></a> must preserve HtmlLink',
    );
    expect(
      hasPixelInRect(tester.getRect(yelFinder), (r, g, b, a) => r > 230 && g > 230 && b < 30 && a > 200),
      isTrue,
      reason: 'Decorated nested link must preserve yellow background pixels',
    );

    // Re-Audit #7 P1 #2: wrapping clipped & decorated links inside InlineFlow keep HtmlLink on BOTH words!
    for (final word in ['REDW', 'TEXTW', 'GOW', 'NOWW']) {
      final wf = find.text(word);
      expect(wf, findsOneWidget, reason: 'Word \$word must render in InlineFlow');
      expect(
        find.ancestor(of: wf, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HtmlLink')),
        findsOneWidget,
        reason: 'Wrapping InlineFlow link word \$word must preserve HtmlLink',
      );
    }
    expect(
      hasPixelInRect(tester.getRect(find.text('REDW')), (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isTrue,
      reason: 'Wrapping clipped link must paint red glyphs',
    );

    // Re-Audit #7 P1 #3: opaque blue border-box over text-clipped red paints pure blue on inline (BLUB) and float (BLUF)!
    final blubRect = tester.getRect(
      find.ancestor(
        of: find.text('BLUB_M'),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      ),
    );
    expect(
      hasPixelInRect(blubRect, (r, g, b, a) => b > 220 && r < 30 && g < 30 && a > 200),
      isTrue,
      reason: 'Inline opaque blue border-box gradient must paint blue pixels',
    );
    expect(
      hasPixelInRect(blubRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isFalse,
      reason: 'Inline occluded text-clipped red must NOT paint red pixels',
    );
    final floatTexts = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'FloatText');
    expect(floatTexts, findsNWidgets(64));
    final blufRect = tester.getRect(floatTexts.at(1));
    expect(
      hasPixelInRect(blufRect, (r, g, b, a) => b > 220 && r < 30 && g < 30 && a > 200),
      isTrue,
      reason: 'Float opaque blue border-box gradient must paint blue pixels',
    );
    expect(
      hasPixelInRect(blufRect, (r, g, b, a) => r > 200 && g < 40 && b < 40 && a > 200),
      isFalse,
      reason: 'Float occluded text-clipped red must NOT paint red pixels',
    );

    // Re-Audit #7 P2 #4b: inner opaque blue border-box stops outer red text-clip from painting red on HIDN!
    final hidnRect = tester.getRect(find.text('HIDN'));
    expect(
      hasPixelInRect(hidnRect, (r, g, b, a) => b > 220 && r < 30 && g < 30 && a > 200),
      isTrue,
      reason: 'Inner opaque blue gradient must paint blue pixels on HIDN',
    );
    expect(
      hasPixelInRect(hidnRect, (r, g, b, a) => r > 180 && g < 60 && b < 60 && a > 200),
      isFalse,
      reason: 'Outer red text-clip must NOT bleed through inner opaque blue box',
    );

    // Re-Audit #7 P2 #5: translucent 50% blue border-box over 50% red text-clipped color over white (#ffffff)
    // MUST composite to 75% alpha bluish purple ~(127, 63, 191) (NEVER double-applied 87.5% ~(96, 32, 192)!),
    // AND the green border must paint cleanly ON TOP of the foreground blue gradient!
    final singlePassRect = tester.getRect(find.text('WWWW'));
    expect(
      hasPixelInRect(
        singlePassRect,
        (r, g, b, a) => r >= 115 && r <= 140 && g >= 52 && g <= 78 && b >= 180 && b <= 205 && a > 240,
      ),
      isTrue,
      reason: '50% blue over 50% red text over white must composite to ~(127, 63, 191) (75% alpha, single pass!)',
    );
    expect(
      hasPixelInRect(
        singlePassRect,
        (r, g, b, a) => r >= 85 && r <= 108 && g >= 20 && g <= 44 && b >= 180 && b <= 205 && a > 240,
      ),
      isFalse,
      reason: '50% blue must NOT be double-applied to ~(96, 32, 192) (87.5% alpha!)',
    );
    // Border sits 4px outside WWWW's padded content rect: check top border edge is pure green!
    final borderTopEdge = Rect.fromLTRB(singlePassRect.left, singlePassRect.top - 4, singlePassRect.right, singlePassRect.top);
    expect(
      hasPixelInRect(borderTopEdge, (r, g, b, a) => g > 220 && r < 30 && b < 30 && a > 240),
      isTrue,
      reason: 'Solid green border must paint cleanly on top of foreground upper blue gradient',
    );

    // Inline 50% blue over 50% red text over white (XXXX) also paints single-pass 75% bluish purple ~(127, 63, 191)!
    final inlineSinglePassRect = tester.getRect(find.text('XXXX'));
    expect(
      hasPixelInRect(
        inlineSinglePassRect,
        (r, g, b, a) => r >= 115 && r <= 140 && g >= 52 && g <= 78 && b >= 180 && b <= 205 && a > 240,
      ),
      isTrue,
      reason: 'Inline 50% blue over 50% red text over white must composite to ~(127, 63, 191) in exact CSS z-order',
    );

    // Re-Audit #8 P1 #1A: 4x4 no-repeat blue over red text-clip (inline P4I & float P4F) paints <= 20 blue
    // pixels and abundant red glyph pixels!
    for (final lbl in ['P4I', 'P4F']) {
      final r = tester.getRect(find.text(lbl));
      final bluePx = countPixelsInRect(r, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200);
      final redPx = countPixelsInRect(r, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200);
      expect(bluePx, lessThanOrEqualTo(20), reason: '\$lbl 4x4 no-repeat must NOT cover whole box (bluePx=\$bluePx)');
      expect(redPx, greaterThan(40), reason: '\$lbl red glyphs must stay visible outside 4x4 tile (redPx=\$redPx)');
    }

    // Re-Audit #8 P1 #1B: block `contain` + `100px 0 no-repeat` blue over red text-clip leaves [0..100px] open for red SHFT!
    final shiftRect = tester.getRect(find.text('SHFT'));
    final shiftLeft = Rect.fromLTRB(shiftRect.left, shiftRect.top, shiftRect.left + 95, shiftRect.bottom);
    final shiftRight = Rect.fromLTRB(shiftRect.left + 105, shiftRect.top, shiftRect.left + 210, shiftRect.bottom);
    expect(
      hasPixelInRect(shiftLeft, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200),
      isTrue,
      reason: 'Shifted 100px 0 no-repeat gradient must leave 0..100px open for red SHFT glyphs',
    );
    expect(
      hasPixelInRect(shiftRight, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200),
      isTrue,
      reason: 'Shifted 100px 0 no-repeat gradient must paint blue starting at x=100px',
    );

    // Re-Audit #8 P1 #2: linked padded 16px/22px InlineFlow heights MUST match identical unlinked padded controls!
    double inlineFlowHeightOf(String txt) {
      final f = find.ancestor(
        of: find.text(txt),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      );
      expect(f, findsOneWidget, reason: 'Expected InlineFlow ancestor for \$txt');
      return tester.getSize(f).height;
    }
    double controlFlowHeightByTag(String tag) {
      final col = find.ancestor(of: find.text(tag), matching: find.byType(Column)).first;
      final f = find.descendant(
        of: col,
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      );
      expect(f, findsOneWidget, reason: 'Expected InlineFlow under \$tag');
      return tester.getSize(f).height;
    }
    final ctrlSlH = controlFlowHeightByTag('HCS_TAG');
    final clnkSlH = inlineFlowHeightOf('LCR1');
    final ylnkSlH = inlineFlowHeightOf('LYR1');
    expect(clnkSlH, closeTo(ctrlSlH, 0.01), reason: 'Clipped linked InlineFlow single-line height must match control (\$ctrlSlH vs \$clnkSlH)');
    expect(ylnkSlH, closeTo(ctrlSlH, 0.01), reason: 'Yellow linked InlineFlow single-line height must match control (\$ctrlSlH vs \$ylnkSlH)');
    expect(clnkSlH, closeTo(22.0, 0.01));

    final ctrlWlH = controlFlowHeightByTag('HCW_TAG');
    final clnkWlH = inlineFlowHeightOf('WCR1');
    final ylnkWlH = inlineFlowHeightOf('WYR1');
    expect(clnkWlH, closeTo(ctrlWlH, 0.01), reason: 'Clipped linked wrapped InlineFlow height must match control (\$ctrlWlH vs \$clnkWlH)');
    expect(ylnkWlH, closeTo(ctrlWlH, 0.01), reason: 'Yellow linked wrapped InlineFlow height must match control (\$ctrlWlH vs \$ylnkWlH)');
    expect(clnkWlH, closeTo(44.0, 0.01));

    // Re-Audit #8 P2 #3: nested `<span bg:red bg-clip:text><span bg-image:linear-gradient(blue,blue)>INNBLU</span></span>`
    // paints blue and ZERO red!
    final ibgRect = tester.getRect(
      find.ancestor(
        of: find.text('IBG_M'),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      ),
    );
    expect(
      hasPixelInRect(ibgRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200),
      isTrue,
      reason: 'Inner opaque blue gradient must NOT be flattened away',
    );
    expect(
      hasPixelInRect(ibgRect, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200),
      isFalse,
      reason: 'Outer red text-clip must NOT bleed through inner opaque blue gradient',
    );

    // Re-Audit #8 P2 #4: Porter-Duff compensated `#7F3FBF` ~(127, 63, 191) on white (ZERO reversed `#BF3F7F`!)
    // across wrapping InlineFlow (TWRP1/TWRP2), padded InlineFlow (TPAD1), FloatText (TFLT1), and mixed block (TBLK1+BLKK)!
    bool isPurple7F3FBF(int R, int G, int B, int A) =>
        R >= 115 && R <= 140 && G >= 52 && G <= 78 && B >= 180 && B <= 205 && A > 240;
    bool isReversedBF3F7F(int R, int G, int B, int A) =>
        R >= 178 && R <= 205 && G >= 52 && G <= 78 && B >= 115 && B <= 140 && A > 240;

    for (final lbl in ['TWRP1', 'TWRP2', 'TPAD1', 'TFLT1']) {
      final r = tester.getRect(find.text(lbl));
      expect(hasPixelInRect(r, isPurple7F3FBF), isTrue, reason: '\$lbl must composite exact #7F3FBF');
      expect(hasPixelInRect(r, isReversedBF3F7F), isFalse, reason: '\$lbl must NOT reverse z-order to #BF3F7F');
    }
    final mixedBlkFinder = find.byWidgetPredicate(
      (w) => w is Text && w.textSpan != null && w.textSpan!.toPlainText() == 'TBLK1 BLKK',
    );
    expect(mixedBlkFinder, findsWidgets);
    final mixedBlkRect = tester.getRect(mixedBlkFinder.first);
    expect(hasPixelInRect(mixedBlkRect, isPurple7F3FBF), isTrue, reason: 'Non-whole-box block TBLK1 must composite exact #7F3FBF');
    expect(hasPixelInRect(mixedBlkRect, isReversedBF3F7F), isFalse, reason: 'Non-whole-box block TBLK1 must NOT reverse to #BF3F7F');
    expect(
      hasPixelInRect(mixedBlkRect, (R, G, B, A) => R < 30 && G < 30 && B < 30 && A > 240),
      isTrue,
      reason: 'Opaque black child BLKK inside mixed block must remain opaque black',
    );

    // Re-Audit #8 Bonus Gaps A & B: short gradient-clipped <a> (GBLU) & float-adjacent links (FCLNK, FYLNK)!
    for (final lbl in ['GBLU', 'FCLNK', 'FYLNK']) {
      final lf = find.text(lbl);
      expect(lf, findsOneWidget);
      expect(
        find.ancestor(of: lf, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HtmlLink')),
        findsOneWidget,
        reason: '\$lbl must preserve HtmlLink',
      );
    }
    expect(
      hasPixelInRect(tester.getRect(find.text('GBLU')), (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200),
      isTrue,
      reason: 'Gradient-clipped short link GBLU must render blue glyphs',
    );
    expect(
      hasPixelInRect(tester.getRect(find.text('FCLNK')), (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200),
      isTrue,
      reason: 'Float-adjacent clipped link FCLNK must render red glyphs',
    );

    // Re-Audit #9 P1 #1a/1b: multi-layer decorations (blue + left 2px black border; 100% 100% blue over yellow)
    // on BOTH InlineFlow and FloatText!
    final r1aInlineRect = tester.getRect(
      find.ancestor(
        of: find.text('R1AI_M'),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      ),
    );
    expect(countPixelsInRect(r1aInlineRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100));
    expect(countPixelsInRect(r1aInlineRect, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0);

    final r1aFloatRect = tester.getRect(floatTexts.at(5));
    expect(countPixelsInRect(r1aFloatRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100));
    expect(countPixelsInRect(r1aFloatRect, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0);

    final r1bInlineRect = tester.getRect(
      find.ancestor(
        of: find.text('R1BI_M'),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      ),
    );
    expect(countPixelsInRect(r1bInlineRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100));
    expect(countPixelsInRect(r1bInlineRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), 0);

    final r1bFloatRect = tester.getRect(floatTexts.at(6));
    expect(countPixelsInRect(r1bFloatRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100));
    expect(countPixelsInRect(r1bFloatRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), 0);

    // Re-Audit #9 P2 #2: interleaved `text, border-box, text` (`red50, blue50, none` + `lime`) -> #803F40 (NOT #403F80!)
    bool isInterleaved803F40(int R, int G, int B, int A) =>
        R >= 118 && R <= 138 && G >= 55 && G <= 72 && B >= 55 && B <= 72 && A > 240;
    bool isWrong403F80(int R, int G, int B, int A) =>
        R >= 55 && R <= 72 && G >= 55 && G <= 72 && B >= 118 && B <= 138 && A > 240;
    for (final lbl in ['R2I_MMMM', 'R2F_MMMM']) {
      final r = tester.getRect(find.text(lbl).last);
      expect(hasPixelInRect(r, isInterleaved803F40), isTrue, reason: '\$lbl must composite #803F40');
      expect(hasPixelInRect(r, isWrong403F80), isFalse, reason: '\$lbl must NOT composite wrong #403F80');
    }

    // Re-Audit #9 P2 #3a: 50% 100% no-repeat blue + padding-left: 1px over red (InlineFlow & FloatText)
    for (final lbl in ['R3AIMMMM', 'R3AFMMMM']) {
      final r = tester.getRect(find.text(lbl));
      final left30 = Rect.fromLTRB(r.left, r.top, r.left + 30, r.bottom);
      final rightHalf = Rect.fromLTRB(r.left + r.width * 0.55, r.top, r.right, r.bottom);
      expect(countPixelsInRect(left30, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100),
          reason: '\$lbl left 30px must paint foreground blue');
      expect(countPixelsInRect(left30, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
          reason: '\$lbl left 30px must have ZERO red pixels showing through blue');
      expect(countPixelsInRect(rightHalf, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(100),
          reason: '\$lbl right half must show pure red glyphs');
    }

    // Re-Audit #9 P2 #3b: 4x4 at (8px, 6px) overlapping glyphs + padding-left: 1px (InlineFlow & FloatText)
    for (final lbl in ['R3BIMMMM', 'R3BFMMMM']) {
      final r = tester.getRect(find.text(lbl));
      final overlap = Rect.fromLTRB(r.left + 5, r.top + 4, r.left + 15, r.top + 14);
      expect(countPixelsInRect(overlap, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThanOrEqualTo(12),
          reason: '\$lbl 4x4 foreground tile at (8,6) must paint >=12 blue pixels on top of glyphs');
      expect(countPixelsInRect(r, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(100),
          reason: '\$lbl remaining glyphs must stay red');
    }

    // Re-Audit #9 P2 #4: non-uniform translucent upper over translucent red text gradient -> #7F3FBF (ZERO #BF3F7F!)
    for (final lbl in ['R4ISMMMM', 'R4IW1', 'R4FSMMMM', 'R4FW1']) {
      final r = tester.getRect(find.text(lbl));
      final sample = Rect.fromLTRB(r.left, r.top, r.left + r.width * 0.65, r.bottom);
      expect(hasPixelInRect(sample, isPurple7F3FBF), isTrue, reason: '\$lbl must composite #7F3FBF in flat blue region');
      expect(hasPixelInRect(sample, isReversedBF3F7F), isFalse, reason: '\$lbl must NOT reverse to #BF3F7F');
    }

    // Re-Audit #10 P1 #1: `background-origin: content-box` + `no-repeat` keeps yellow 25px padding + blue content
    // on BOTH InlineFlow and FloatText!
    final r101InlineRect = tester.getRect(
      find.ancestor(
        of: find.text('R101I_M'),
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow'),
      ),
    );
    expect(countPixelsInRect(r101InlineRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(200),
        reason: 'Inline content-box no-repeat must preserve yellow padding');
    expect(countPixelsInRect(r101InlineRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(200),
        reason: 'Inline content-box no-repeat must paint blue content');

    final r101FloatRect = tester.getRect(floatTexts.at(12));
    expect(countPixelsInRect(r101FloatRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(200),
        reason: 'Float content-box no-repeat must preserve yellow padding');
    expect(countPixelsInRect(r101FloatRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(200),
        reason: 'Float content-box no-repeat must paint blue content');

    // Re-Audit #10 P1 #2: nested InlineBox `vertical-align: 8px` matches border-box control (height 30.0, coincident border & fill)!
    final vaCtrlH = controlFlowHeightByTag('R10VA_CTRL');
    final vaTestH = controlFlowHeightByTag('R10VA_TEST');
    expect(vaTestH, closeTo(vaCtrlH, 0.01), reason: 'Nested InlineBox vertical-align: 8px must NOT double shift (\$vaCtrlH vs \$vaTestH)');
    expect(vaTestH, closeTo(30.0, 0.01));
    final vaTestCol = find.ancestor(of: find.text('R10VA_TEST'), matching: find.byType(Column)).first;
    final vaTestFlowRect = tester.getRect(
      find.descendant(of: vaTestCol, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow')),
    );
    // Find min/max y of blue pixels vs pure black border pixels inside the span region (after 'Hi ' ~ 48px):
    final vaSpanRect = Rect.fromLTRB(vaTestFlowRect.left + 44, vaTestFlowRect.top, vaTestFlowRect.right, vaTestFlowRect.bottom);
    var blueMinY = h, blueMaxY = -1, blkMinY = h, blkMaxY = -1;
    for (var y = vaSpanRect.top.floor().clamp(0, h - 1); y < vaSpanRect.bottom.ceil().clamp(0, h); y++) {
      for (var x = vaSpanRect.left.floor().clamp(0, w - 1); x < vaSpanRect.right.ceil().clamp(0, w); x++) {
        final off = (y * w + x) * 4;
        final R = buf[off], G = buf[off + 1], B = buf[off + 2], A = buf[off + 3];
        if (A > 200 && B > 220 && R < 30 && G < 30) {
          if (y < blueMinY) blueMinY = y;
          if (y > blueMaxY) blueMaxY = y;
        }
        // Check first 10px of span where left 2px black border sits:
        if (x < vaSpanRect.left + 12 && A > 200 && R < 20 && G < 20 && B < 20) {
          if (y < blkMinY) blkMinY = y;
          if (y > blkMaxY) blkMaxY = y;
        }
      }
    }
    expect(blueMaxY, greaterThan(blueMinY));
    expect(blkMaxY, greaterThan(blkMinY));
    expect((blkMinY - blueMinY).abs(), lessThanOrEqualTo(1), reason: 'Border top (\$blkMinY) must match blue fill top (\$blueMinY)');
    expect((blkMaxY - blueMaxY).abs(), lessThanOrEqualTo(1), reason: 'Border bottom (\$blkMaxY) must match blue fill bottom (\$blueMaxY)');

    // Re-Audit #10 P2 #3a: wrapping `MMMM MMMM` + 50% 100% no-repeat blue over red (InlineFlow & FloatText)
    for (final (leftWord, rightWord) in [('R10A1', 'R10A2'), ('R10AF1', 'R10AF2')]) {
      final lr = tester.getRect(find.text(leftWord));
      final rr = tester.getRect(find.text(rightWord));
      expect(countPixelsInRect(lr, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100),
          reason: '\$leftWord must be solid foreground blue');
      expect(countPixelsInRect(lr, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
          reason: '\$leftWord must have ZERO red pixels');
      expect(countPixelsInRect(rr, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(100),
          reason: '\$rightWord must stay pure red');
    }

    // Re-Audit #10 P2 #3b: vertical-padded (`padding-top: 1px`) + 50% 100% no-repeat blue over red (InlineFlow & FloatText, height == 22!)
    expect(inlineFlowHeightOf('R10BIMMM'), closeTo(22.0, 0.01), reason: 'padding-top: 1px must keep exact 22px line height');
    for (final lbl in ['R10BIMMM', 'R10BFMMM']) {
      final r = tester.getRect(find.text(lbl));
      final left35 = Rect.fromLTRB(r.left, r.top, r.left + 35, r.bottom);
      final rightHalf = Rect.fromLTRB(r.left + r.width * 0.55, r.top, r.right, r.bottom);
      expect(countPixelsInRect(left35, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100),
          reason: '\$lbl left 35px must be solid foreground blue');
      expect(countPixelsInRect(left35, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
          reason: '\$lbl left 35px must have ZERO red pixels');
      expect(countPixelsInRect(rightHalf, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(100),
          reason: '\$lbl right half must be pure red');
    }

    // Re-Audit #10 P2 #3c: interleaved `red50 (text), 50% 100% blue (border-box), lime (text)` -> #80007F left, #807F00 right!
    bool isPurple80007F(int R, int G, int B, int A) =>
        R >= 118 && R <= 138 && G < 15 && B >= 118 && B <= 138 && A > 240;
    bool isOlive807F00(int R, int G, int B, int A) =>
        R >= 118 && R <= 138 && G >= 118 && G <= 138 && B < 15 && A > 240;
    for (final lbl in ['R10CIMMM', 'R10CFMMM']) {
      final r = tester.getRect(find.text(lbl));
      final left35 = Rect.fromLTRB(r.left, r.top, r.left + 35, r.bottom);
      final rightHalf = Rect.fromLTRB(r.left + r.width * 0.55, r.top, r.right, r.bottom);
      expect(countPixelsInRect(left35, isPurple80007F), greaterThan(100),
          reason: '\$lbl left 35px must composite #80007F (red50 over blue)');
      expect(countPixelsInRect(left35, isOlive807F00), 0,
          reason: '\$lbl left 35px must have ZERO #807F00 pixels');
      expect(countPixelsInRect(rightHalf, isOlive807F00), greaterThan(100),
          reason: '\$lbl right half must composite #807F00 (red50 over lime)');
    }

    // Re-Audit #10 P2 #4a: G(#0000ff80) over G(#ff000080) -> #7F3FBF (ZERO #BF3F7F!)
    for (final lbl in ['R104A1', 'R104AF1']) {
      final r = tester.getRect(find.text(lbl));
      expect(hasPixelInRect(r, isPurple7F3FBF), isTrue, reason: '\$lbl must composite #7F3FBF');
      expect(hasPixelInRect(r, isReversedBF3F7F), isFalse, reason: '\$lbl must NOT reverse to #BF3F7F');
    }

    // Re-Audit #10 P2 #4b: G(#0000ff80), #0000ff80, none over #ff000080 -> ~#3F1FDF (ZERO #9F1F7F!)
    bool isDeepPurple3F1FDF(int R, int G, int B, int A) =>
        R >= 54 && R <= 74 && G >= 22 && G <= 42 && B >= 212 && B <= 234 && A > 240;
    bool isReversed9F1F7F(int R, int G, int B, int A) =>
        R >= 145 && R <= 172 && G >= 22 && G <= 42 && B >= 115 && B <= 140 && A > 240;
    for (final lbl in ['R104B1', 'R104BF1']) {
      final r = tester.getRect(find.text(lbl));
      expect(hasPixelInRect(r, isDeepPurple3F1FDF), isTrue, reason: '\$lbl must composite ~#3F1FDF');
      expect(hasPixelInRect(r, isReversed9F1F7F), isFalse, reason: '\$lbl must NOT reverse to #9F1F7F');
    }

    // Re-Audit #11 P1 #1: FloatText `vertical-align: 8px` matches 30.0px height & coincident border/fill bounds (padding-box & border-box)!
    expect(tester.getSize(floatTexts.at(18)).height, closeTo(30.0, 0.01),
        reason: 'FloatText vertical-align: 8px (black text) must measure exact 30.0px height');
    for (final (idx, label) in [(19, 'padding-box'), (20, 'border-box')]) {
      final fr = tester.getRect(floatTexts.at(idx));
      expect(fr.height, closeTo(30.0, 0.01),
          reason: 'FloatText vertical-align: 8px (\$label) must measure exact 30.0px height');
      // Span starts after 32px float + 'Hi ' (~48px) = ~80px from FloatText left:
      final spanArea = Rect.fromLTRB(fr.left + 72, fr.top, fr.right, fr.bottom);
      var fBlueMinY = h, fBlueMaxY = -1, fBlkMinY = h, fBlkMaxY = -1;
      for (var y = spanArea.top.floor().clamp(0, h - 1); y < spanArea.bottom.ceil().clamp(0, h); y++) {
        for (var x = spanArea.left.floor().clamp(0, w - 1); x < spanArea.right.ceil().clamp(0, w); x++) {
          final off = (y * w + x) * 4;
          final R = buf[off], G = buf[off + 1], B = buf[off + 2], A = buf[off + 3];
          if (A > 200 && B > 220 && R < 30 && G < 30) {
            if (y < fBlueMinY) fBlueMinY = y;
            if (y > fBlueMaxY) fBlueMaxY = y;
          }
          if (x < spanArea.left + 20 && A > 200 && R < 20 && G < 20 && B < 20) {
            if (y < fBlkMinY) fBlkMinY = y;
            if (y > fBlkMaxY) fBlkMaxY = y;
          }
        }
      }
      expect(fBlueMaxY, greaterThan(fBlueMinY), reason: 'FloatText \$label must paint blue fill');
      expect(fBlkMaxY, greaterThan(fBlkMinY), reason: 'FloatText \$label must paint 2px black border');
      expect((fBlkMinY - fBlueMinY).abs(), lessThanOrEqualTo(1),
          reason: 'FloatText \$label border top (\$fBlkMinY) must match blue fill top (\$fBlueMinY)');
      expect((fBlkMaxY - fBlueMaxY).abs(), lessThanOrEqualTo(1),
          reason: 'FloatText \$label border bottom (\$fBlkMaxY) must match blue fill bottom (\$fBlueMaxY)');
    }

    // Re-Audit #11 P2 #2: Hard stop (0%, 50%, 50%, 100%) #0000ff80 -> #00ff0080 over red (InlineFlow & FloatText)!
    bool isSolidPurple7F0080(int R, int G, int B, int A) =>
        R >= 118 && R <= 138 && G < 12 && B >= 118 && B <= 138 && A > 240;
    bool isSolidOlive7F8000(int R, int G, int B, int A) =>
        R >= 118 && R <= 138 && G >= 118 && G <= 138 && B < 12 && A > 240;
    bool isBlended7F1C65(int R, int G, int B, int A) =>
        R >= 115 && R <= 140 && G >= 15 && G <= 110 && B >= 15 && B <= 115 && A > 240;
    for (final (w1, w2) in [('R1121', 'R1122'), ('R11F1', 'R11F2')]) {
      final r1 = tester.getRect(find.text(w1));
      final r2 = tester.getRect(find.text(w2));
      expect(countPixelsInRect(r1, isSolidPurple7F0080), greaterThan(500),
          reason: '\$w1 must render solid #7F0080');
      expect(countPixelsInRect(r2, isSolidOlive7F8000), greaterThan(500),
          reason: '\$w2 must render solid #7F8000 after 50% hard stop');
      expect(countPixelsInRect(r2, isBlended7F1C65), 0,
          reason: '\$w2 must have ZERO blended #7F1C65 pixels');
    }

    // Re-Audit #11 P2 #3: Fixed-width `60px 100% no-repeat` blue over red on 2 words (InlineFlow & FloatText)!
    for (final (w1, w2) in [('R113A', 'R113B'), ('R113C', 'R113D')]) {
      final r1 = tester.getRect(find.text(w1));
      final r2 = tester.getRect(find.text(w2));
      expect(countPixelsInRect(r1, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(300),
          reason: '\$w1 must have blue pixels under 60px tile');
      expect(countPixelsInRect(r2, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
          reason: '\$w2 must have ZERO blue pixels (60px tile must NOT restart per word)');
      expect(countPixelsInRect(r2, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(400),
          reason: '\$w2 must render pure red glyphs');
    }

    // Re-Audit #11 P2 #4: Right-aligned `50% 100% no-repeat; background-position-x: 100%` with `padding-left: 40px; padding-top: 1px`!
    expect(inlineFlowHeightOf('R114MM'), closeTo(22.0, 0.01),
        reason: 'Right-aligned padded span must keep exact 22.0px line height');
    expect(tester.getSize(floatTexts.at(23)).height, closeTo(22.0, 0.01),
        reason: 'FloatText right-aligned padded span must keep exact 22.0px line height');
    for (final lbl in ['R114MM', 'R114FM']) {
      final r = tester.getRect(find.text(lbl));
      final right40 = Rect.fromLTRB(r.right - 40, r.top, r.right, r.bottom);
      final left24 = Rect.fromLTRB(r.left, r.top, r.left + 24, r.bottom);
      expect(countPixelsInRect(right40, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(400),
          reason: '\$lbl right 40px must be solid blue aligned to border-box');
      expect(countPixelsInRect(right40, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
          reason: '\$lbl right 40px must have ZERO red pixels');
      expect(countPixelsInRect(left24, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(200),
          reason: '\$lbl left 24px must remain pure red');
      expect(countPixelsInRect(left24, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
          reason: '\$lbl left 24px must have ZERO blue pixels');
    }

    // Re-Audit #12 P1 #1a: nested decoration inside `vertical-align: 8px` in FloatText preserves backgrounds & exact 30.0px height!
    final r12BlueRect = tester.getRect(floatTexts.at(24));
    expect(r12BlueRect.height, closeTo(30.0, 0.01));
    expect(countPixelsInRect(r12BlueRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(400),
        reason: 'Nested blue linear-gradient inside shifted FloatText must paint >400 blue pixels');
    final r12YelRect = tester.getRect(floatTexts.at(25));
    expect(r12YelRect.height, closeTo(30.0, 0.01));
    expect(countPixelsInRect(r12YelRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(200),
        reason: 'Nested yellow background inside shifted FloatText must paint >200 yellow pixels');
    final r12BothRect = tester.getRect(floatTexts.at(26));
    expect(r12BothRect.height, closeTo(30.0, 0.01));
    expect(countPixelsInRect(r12BothRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(150),
        reason: 'Decorated outer shifted span must keep yellow background');
    expect(countPixelsInRect(r12BothRect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(200),
        reason: 'Decorated inner span inside shifted outer box must paint via InlineFrames');

    // Re-Audit #12 P1 #1b: nested cumulative `vertical-align: 8px -> 8px` measures exact 38.0px on BOTH InlineFlow & FloatText!
    expect(controlFlowHeightByTag('R12DI_TAG'), closeTo(38.0, 0.01));
    expect(tester.getSize(floatTexts.at(27)).height, closeTo(38.0, 0.01),
        reason: 'Nested vertical-align: 8px -> 8px in FloatText must accumulate to 38.0px');

    // Re-Audit #12 P1 #2: shifted wrapping `MMMM MMMM` in 180px width beside 32px float measures 60.0px (two 30px lines) with blue on BOTH lines!
    final r12WrapRect = tester.getRect(floatTexts.at(28));
    expect(r12WrapRect.height, closeTo(60.0, 0.01),
        reason: 'Shifted wrapping MMMM MMMM in 180px FloatText must wrap into two 30px lines (60.0px total)');
    final line1Rect = Rect.fromLTRB(r12WrapRect.left, r12WrapRect.top, r12WrapRect.right, r12WrapRect.top + 22);
    final line2Rect = Rect.fromLTRB(r12WrapRect.left, r12WrapRect.top + 30, r12WrapRect.right, r12WrapRect.top + 52);
    expect(countPixelsInRect(line1Rect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(400),
        reason: 'Wrapped shifted line 1 must paint blue glyphs starting near y=1..20');
    expect(countPixelsInRect(line2Rect, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(400),
        reason: 'Wrapped shifted line 2 must paint blue glyphs at y=31..50');

    // Re-Audit #12 P2 #3: equal-width centered `40% 100%` at `50%` on `MMMMM MMMM` (monospace & sans-serif, InlineFlow & FloatText)!
    for (final w2 in ['R12N', 'R12Q', 'R12T', 'R12V']) {
      final r = tester.getRect(find.text(w2));
      final tail40 = Rect.fromLTRB(r.right - 40, r.top, r.right, r.bottom);
      expect(countPixelsInRect(tail40, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
          reason: '\$w2 final 40px must have ZERO pure blue pixels');
      expect(countPixelsInRect(tail40, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(400),
          reason: '\$w2 final 40px must render pure red glyphs');
    }

    // Re-Audit #12 P2 #4: `vertical-align: top` and `bottom` in FloatText measure exact 22.0px (NOT 28.0px!)
    expect(tester.getSize(floatTexts.at(31)).height, closeTo(22.0, 0.01),
        reason: 'FloatText vertical-align: top must measure 22.0px, not 28.0px');
    expect(tester.getSize(floatTexts.at(32)).height, closeTo(22.0, 0.01),
        reason: 'FloatText vertical-align: bottom must measure 22.0px, not 28.0px');

    // Re-Audit #13 P1 #1: continuous shifted background across space at 300px & single 40px tile at 300px and 180px!
    final r13Sp300 = tester.getRect(floatTexts.at(33));
    expect(r13Sp300.height, closeTo(30.0, 0.01));
    // Space between MMMM and MMMM sits around left + 32 (float) + 48 ('Hi ') + 2 (border) + 64 ('MMMM') = left + 146..162:
    final spaceStrip = Rect.fromLTRB(r13Sp300.left + 147, r13Sp300.top + 2, r13Sp300.left + 161, r13Sp300.top + 19);
    expect(countPixelsInRect(spaceStrip, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(150),
        reason: '300px shifted MMMM MMMM must paint continuous blue across the space (zero white gap)');

    final r13Tile300 = tester.getRect(floatTexts.at(34));
    expect(r13Tile300.height, closeTo(30.0, 0.01));
    final tile300Blue = countPixelsInRect(r13Tile300, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200);
    expect(tile300Blue, greaterThan(500), reason: '300px shifted 40px tile must paint blue');
    expect(tile300Blue, lessThanOrEqualTo(800), reason: '300px shifted 40px no-repeat tile must NOT duplicate per word (was 1440)');
    expect(countPixelsInRect(r13Tile300, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(1000));

    final r13Tile180 = tester.getRect(floatTexts.at(35));
    expect(r13Tile180.height, closeTo(60.0, 0.01));
    final tile180Blue = countPixelsInRect(r13Tile180, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200);
    expect(tile180Blue, greaterThan(500));
    expect(tile180Blue, lessThanOrEqualTo(800), reason: '180px wrapped shifted 40px no-repeat tile must paint ONCE across slice');
    final tile180Line2 = Rect.fromLTRB(r13Tile180.left, r13Tile180.top + 30, r13Tile180.right, r13Tile180.bottom);
    expect(countPixelsInRect(tile180Line2, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
        reason: '180px wrapped Line 2 must have 0 blue pixels from 40px no-repeat tile');
    expect(countPixelsInRect(tile180Line2, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(800));

    // Re-Audit #13 P1 #2: nested `<span>MMMM MMMM</span>` and `MMMM <span>MMMM</span>` at 180px wrap to exact 60.0px!
    for (final idx in [36, 37]) {
      final nr = tester.getRect(floatTexts.at(idx));
      expect(nr.height, closeTo(60.0, 0.01), reason: 'Nested shifted span at idx=\$idx must wrap into two 30px lines (60.0px)');
      final l1 = Rect.fromLTRB(nr.left, nr.top, nr.right, nr.top + 22);
      final l2 = Rect.fromLTRB(nr.left, nr.top + 30, nr.right, nr.top + 52);
      expect(countPixelsInRect(l1, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(400));
      expect(countPixelsInRect(l2, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(400));
    }

    // Re-Audit #13 P1 #3: atomic inline-block inside `<span va:8px>` in FloatText measures exact 30.0px!
    final r13AtRect = tester.getRect(floatTexts.at(38));
    expect(r13AtRect.height, closeTo(30.0, 0.01),
        reason: 'Shifted atomic 48x16 inline-block in FloatText must measure 30.0px');
    expect(countPixelsInRect(r13AtRect, (R, G, B, A) => R > 220 && G > 220 && B < 30 && A > 200), greaterThan(600));

    // Re-Audit #13 P2 #4 (Ahem): monospace `40% 100% no-repeat; background-position-x: 130px` on InlineFlow & FloatText!
    for (final w2 in ['R13N', 'R13Q']) {
      final r = tester.getRect(find.text(w2));
      final left30 = Rect.fromLTRB(r.left, r.top, r.left + 30, r.bottom);
      final right28 = Rect.fromLTRB(r.right - 28, r.top, r.right, r.bottom);
      expect(countPixelsInRect(left30, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
          reason: '\$w2 left 30px must have ZERO blue pixels (130px tile starts at +33px)');
      expect(countPixelsInRect(left30, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(300),
          reason: '\$w2 left 30px must render pure red glyphs');
      expect(countPixelsInRect(right28, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(300),
          reason: '\$w2 right 28px must render blue tile');
    }

    // Re-Audit #13 P2 #5: unbroken `<span va:8px>AAAA<span>BBBB</span></span>` at 180px stays intact on Line 2 (52.0px, NOT 60.0px)!
    expect(tester.getSize(floatTexts.at(40)).height, closeTo(52.0, 0.01),
        reason: 'Unbroken shifted AAAA<span>BBBB</span> at 180px must stay intact on Line 2 (22+30=52.0px)');

    // Re-Audit #13 P2 #6: cancelling nested shifts (`va: +8px` yellow -> `va: -8px` blue) match InlineFlow vertical bounds!
    final r136CtrlCol = find.ancestor(of: find.text('R136_CTRL'), matching: find.byType(Column)).first;
    final r136InlineRect = tester.getRect(
      find.descendant(of: r136CtrlCol, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow')),
    );
    final r136FloatRect = tester.getRect(floatTexts.at(41));
    expect(r136InlineRect.height, closeTo(30.0, 0.01));
    expect(r136FloatRect.height, closeTo(30.0, 0.01));
    (int, int) blueRelY(Rect rect) {
      var minY = h, maxY = -1;
      for (var y = rect.top.floor().clamp(0, h - 1); y < rect.bottom.ceil().clamp(0, h); y++) {
        for (var x = rect.left.floor().clamp(0, w - 1); x < rect.right.ceil().clamp(0, w); x++) {
          final off = (y * w + x) * 4;
          if (buf[off + 3] > 200 && buf[off + 2] > 220 && buf[off] < 30 && buf[off + 1] < 30) {
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }
      return (minY - rect.top.floor(), maxY - rect.top.floor());
    }
    final (inBMin, inBMax) = blueRelY(r136InlineRect);
    final (flBMin, flBMax) = blueRelY(r136FloatRect);
    expect(inBMin, greaterThanOrEqualTo(8), reason: 'InlineFlow va:+8->-8 blue must sit at baseline (~y=9..27), got \$inBMin..\$inBMax');
    expect((flBMin - inBMin).abs(), lessThanOrEqualTo(1), reason: 'FloatText blue top (\$flBMin) must match InlineFlow (\$inBMin)');
    expect((flBMax - inBMax).abs(), lessThanOrEqualTo(1), reason: 'FloatText blue bottom (\$flBMax) must match InlineFlow (\$inBMax)');

    // Re-Audit #14 P1 #1: `opacity: 0` & `opacity: 0.5` on shifted inline spans in FloatText!
    final r14Op0Rect = tester.getRect(floatTexts.at(42));
    expect(r14Op0Rect.height, closeTo(30.0, 0.01), reason: 'opacity: 0 shifted span must keep exact 30.0px layout height');
    expect(countPixelsInRect(r14Op0Rect, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
        reason: 'opacity: 0 shifted span must paint 0 red pixels');
    expect(countPixelsInRect(r14Op0Rect, (R, G, B, A) => B > 200 && R < 40 && G < 40 && A > 200), 0,
        reason: 'opacity: 0 shifted span must paint 0 blue pixels');
    final r14Op0SpanArea = Rect.fromLTRB(r14Op0Rect.left + 72, r14Op0Rect.top, r14Op0Rect.right, r14Op0Rect.bottom);
    expect(countPixelsInRect(r14Op0SpanArea, (R, G, B, A) => R < 30 && G < 30 && B < 30 && A > 200), 0,
        reason: 'opacity: 0 shifted span must paint 0 black border pixels');

    bool isFadedRedFF8080(int R, int G, int B, int A) =>
        R >= 245 && G >= 115 && G <= 142 && B >= 115 && B <= 142 && A > 240;
    bool isFadedBlue7E7EFF(int R, int G, int B, int A) =>
        R >= 115 && R <= 142 && G >= 115 && G <= 142 && B >= 245 && A > 240;
    bool isFadedGrey7E7E7E(int R, int G, int B, int A) =>
        R >= 115 && R <= 142 && G >= 115 && G <= 142 && B >= 115 && B <= 142 && A > 240;
    bool isBadPurpleBF3F7F(int R, int G, int B, int A) =>
        R >= 175 && R <= 205 && G >= 50 && G <= 78 && B >= 115 && B <= 145 && A > 240;
    for (final (idx, label) in [(43, 'plain opacity: 0.5'), (44, 'box+border opacity: 0.5')]) {
      final r = tester.getRect(floatTexts.at(idx));
      expect(r.height, closeTo(30.0, 0.01), reason: '\$label must measure exact 30.0px height');
      expect(countPixelsInRect(r, isFadedRedFF8080), greaterThan(400),
          reason: '\$label must render faded #FF8080 red pixels');
      expect(countPixelsInRect(r, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
          reason: '\$label must paint 0 saturated #FF0000 red pixels');
      expect(countPixelsInRect(r, (R, G, B, A) => B > 220 && R < 40 && G < 40 && A > 200), 0,
          reason: '\$label must paint 0 saturated #0000FF blue pixels');
      expect(countPixelsInRect(r, isBadPurpleBF3F7F), 0,
          reason: '\$label must paint 0 purple #BF3F7F bleed pixels');
    }
    final r14Op5BoxSpan = Rect.fromLTRB(
      tester.getRect(floatTexts.at(44)).left + 72,
      tester.getRect(floatTexts.at(44)).top,
      tester.getRect(floatTexts.at(44)).right,
      tester.getRect(floatTexts.at(44)).bottom,
    );
    expect(countPixelsInRect(r14Op5BoxSpan, isFadedGrey7E7E7E), greaterThan(20),
        reason: 'box+border opacity: 0.5 must paint faded #7E7E7E grey border');
    expect(countPixelsInRect(r14Op5BoxSpan, (R, G, B, A) => R < 30 && G < 30 && B < 30 && A > 200), 0,
        reason: 'box+border opacity: 0.5 must paint 0 solid #000000 border pixels');

    // Re-Audit #14 P1 #2: Empty `inline-block` direct `va: 8px` (48x16 -> 30.0px, 768 px) & inherited `va: 8px` (48x32 -> 46.0px, 1536 px)!
    bool isBrightYellow(int R, int G, int B, int A) => R > 220 && G > 200 && B < 30 && A > 240;
    (int, int, int) yellowStats(Rect rect) {
      var n = 0, minY = h, maxY = -1;
      for (var y = rect.top.floor().clamp(0, h - 1); y < rect.bottom.ceil().clamp(0, h); y++) {
        for (var x = rect.left.floor().clamp(0, w - 1); x < rect.right.ceil().clamp(0, w); x++) {
          final off = (y * w + x) * 4;
          if (isBrightYellow(buf[off], buf[off + 1], buf[off + 2], buf[off + 3])) {
            n++;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }
      return (n, minY - rect.top.floor(), maxY - rect.top.floor());
    }
    final r14Ib16Rect = tester.getRect(floatTexts.at(45));
    expect(r14Ib16Rect.height, closeTo(30.0, 0.01), reason: 'Empty 48x16 inline-block va:8px must measure 30.0px');
    final (y16Count, y16Min, y16Max) = yellowStats(r14Ib16Rect);
    expect(y16Count, 768, reason: 'Empty 48x16 inline-block va:8px must paint ALL 768 yellow pixels (zero clipping)');
    expect(y16Min, 0);
    expect(y16Max, 15);

    final r14Ib32Rect = tester.getRect(floatTexts.at(46));
    expect(r14Ib32Rect.height, closeTo(46.0, 0.01), reason: 'Empty 48x32 inline-block inside va:8px must measure 46.0px');
    final (y32Count, y32Min, y32Max) = yellowStats(r14Ib32Rect);
    expect(y32Count, 1536, reason: 'Empty 48x32 inline-block inside va:8px must paint ALL 1536 yellow pixels (zero clipping)');
    expect(y32Min, 0);
    expect(y32Max, 31);

    // Re-Audit #14 P1 #3: `<wbr>`, `-` hyphen (blue & red), `\u200B`, and CJK soft breaks at 180px -> 60.0px!
    for (final (idx, label) in [(47, 'MMMM<wbr>MMMM'), (48, 'MMM-MMMM blue'), (50, 'MMMM\\u200BMMMM'), (51, 'CJK 你好你好你好你好')]) {
      final sr = tester.getRect(floatTexts.at(idx));
      expect(sr.height, closeTo(60.0, 0.01), reason: '\$label at 180px must measure exact 60.0px');
      final l1 = Rect.fromLTRB(sr.left, sr.top, sr.right, sr.top + 22);
      final l2 = Rect.fromLTRB(sr.left, sr.top + 30, sr.right, sr.top + 52);
      expect(countPixelsInRect(l1, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(200),
          reason: '\$label Line 1 must paint blue at y=0..22');
      expect(countPixelsInRect(l2, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(100),
          reason: '\$label Line 2 must paint blue at y=30..52');
    }
    final r14HyphRed = tester.getRect(floatTexts.at(49));
    expect(r14HyphRed.height, closeTo(60.0, 0.01), reason: 'MMM-MMMM red at 180px must measure exact 60.0px');
    final hrL1 = Rect.fromLTRB(r14HyphRed.left, r14HyphRed.top, r14HyphRed.right, r14HyphRed.top + 22);
    final hrL2 = Rect.fromLTRB(r14HyphRed.left, r14HyphRed.top + 30, r14HyphRed.right, r14HyphRed.top + 52);
    expect(countPixelsInRect(hrL1, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(300),
        reason: 'MMM-MMMM red Line 1 must render unclipped red glyphs');
    expect(countPixelsInRect(hrL2, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(400),
        reason: 'MMM-MMMM red Line 2 must render unclipped red glyphs');

    // Re-Audit #14 P2 #4: `white-space: nowrap` on shifted `MMMM MMMM` at 180px -> 52.0px intact on Line 2!
    final r14NowrapRect = tester.getRect(floatTexts.at(52));
    expect(r14NowrapRect.height, closeTo(52.0, 0.01), reason: 'white-space: nowrap shifted MMMM MMMM at 180px must measure 52.0px');
    final nwL1 = Rect.fromLTRB(r14NowrapRect.left, r14NowrapRect.top, r14NowrapRect.right, r14NowrapRect.top + 22);
    final nwL2 = Rect.fromLTRB(r14NowrapRect.left, r14NowrapRect.top + 22, r14NowrapRect.right, r14NowrapRect.bottom);
    expect(countPixelsInRect(nwL1, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
        reason: 'nowrap shifted span must NOT split onto Line 1');
    expect(countPixelsInRect(nwL2, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), greaterThan(800),
        reason: 'nowrap shifted span must paint intact on Line 2');

    // Re-Audit #14 P2 #5: `font: 32px/38px; vertical-align: -8px` blue box & visible red glyphs match InlineFlow (38.0px, zero clipping)!
    final r145BCtrlCol = find.ancestor(of: find.text('R145B_CTRL'), matching: find.byType(Column)).first;
    final r145BInlineRect = tester.getRect(
      find.descendant(of: r145BCtrlCol, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow')),
    );
    final r145BFloatRect = tester.getRect(floatTexts.at(53));
    expect(r145BInlineRect.height, closeTo(38.0, 0.01));
    expect(r145BFloatRect.height, closeTo(38.0, 0.01),
        reason: 'FloatText 32px/38px vertical-align: -8px must measure exact 38.0px (NOT 46.0px!)');
    final (in5BMin, in5BMax) = blueRelY(r145BInlineRect);
    final (fl5BMin, fl5BMax) = blueRelY(r145BFloatRect);
    expect((fl5BMin - in5BMin).abs(), lessThanOrEqualTo(1), reason: 'FloatText 32px/38px blue top (\$fl5BMin) must match InlineFlow (\$in5BMin)');
    expect((fl5BMax - in5BMax).abs(), lessThanOrEqualTo(1), reason: 'FloatText 32px/38px blue bottom (\$fl5BMax) must match InlineFlow (\$in5BMax)');

    final r145RCtrlCol = find.ancestor(of: find.text('R145R_CTRL'), matching: find.byType(Column)).first;
    final r145RInlineRect = tester.getRect(
      find.descendant(of: r145RCtrlCol, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'InlineFlow')),
    );
    final r145RFloatRect = tester.getRect(floatTexts.at(54));
    expect(r145RInlineRect.height, closeTo(38.0, 0.01));
    expect(r145RFloatRect.height, closeTo(38.0, 0.01));
    final in5RedPx = countPixelsInRect(r145RInlineRect, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200);
    final fl5RedPx = countPixelsInRect(r145RFloatRect, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200);
    expect(in5RedPx, greaterThan(1000));
    expect(fl5RedPx, greaterThanOrEqualTo((in5RedPx * 0.95).floor()),
        reason: 'FloatText 32px/38px red glyphs (\$fl5RedPx px) must NOT clip compared to InlineFlow (\$in5RedPx px)');
    (int, int) redRelY(Rect rect) {
      var minY = h, maxY = -1;
      for (var y = rect.top.floor().clamp(0, h - 1); y < rect.bottom.ceil().clamp(0, h); y++) {
        for (var x = rect.left.floor().clamp(0, w - 1); x < rect.right.ceil().clamp(0, w); x++) {
          final off = (y * w + x) * 4;
          if (buf[off + 3] > 200 && buf[off] > 200 && buf[off + 1] < 40 && buf[off + 2] < 40) {
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }
      return (minY - rect.top.floor(), maxY - rect.top.floor());
    }
    final (in5RMin, in5RMax) = redRelY(r145RInlineRect);
    final (fl5RMin, fl5RMax) = redRelY(r145RFloatRect);
    expect((fl5RMin - in5RMin).abs(), lessThanOrEqualTo(1),
        reason: 'FloatText 32px/38px red top (\$fl5RMin) must match InlineFlow (\$in5RMin)');
    expect((fl5RMax - in5RMax).abs(), lessThanOrEqualTo(1),
        reason: 'FloatText 32px/38px red bottom (\$fl5RMax) must match InlineFlow (\$in5RMax)');

    // Re-Audit #15 P1 #1: mixed-opacity unbroken `AAAA<span opacity:.5>BBBB</span>` (normal & nowrap) at 180px -> 52.0px!
    for (final (idx, label) in [(55, 'AAAA<span opacity:.5>BBBB</span>'), (56, 'nowrap AAAA<span opacity:.5>BBBB</span>')]) {
      final mr = tester.getRect(floatTexts.at(idx));
      expect(mr.height, closeTo(52.0, 0.01), reason: '\$label must move intact to Line 2 (52.0px)');
      final mL1 = Rect.fromLTRB(mr.left, mr.top, mr.right, mr.top + 22);
      final mL2 = Rect.fromLTRB(mr.left, mr.top + 22, mr.right, mr.bottom);
      expect(countPixelsInRect(mL1, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
          reason: '\$label must NOT split AAAA onto Line 1');
      expect(countPixelsInRect(mL2, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 1024,
          reason: '\$label must paint all 1,024 solid red pixels of AAAA on Line 2');
      expect(countPixelsInRect(mL2, isFadedRedFF8080), greaterThan(900),
          reason: '\$label must paint faded red pixels of BBBB on Line 2');
    }

    // Re-Audit #15 P1 #2: `halfSpace` (300px), `halfWrap` (180px), and `halfPad` (padding-top: 4px, 300px) true group opacity!
    final hsRect = tester.getRect(floatTexts.at(57));
    expect(hsRect.height, closeTo(30.0, 0.01), reason: 'halfSpace must measure exact 30.0px');
    expect(countPixelsInRect(hsRect, isFadedRedFF8080), greaterThanOrEqualTo(1900),
        reason: 'halfSpace must paint ~2,048 faded red #FF7E7E pixels');
    expect(countPixelsInRect(hsRect, isFadedBlue7E7EFF), greaterThan(200),
        reason: 'halfSpace must paint faded blue #7E7EFF across the space');
    final hsSpan = Rect.fromLTRB(hsRect.left + 72, hsRect.top, hsRect.right, hsRect.bottom);
    expect(countPixelsInRect(hsSpan, isFadedGrey7E7E7E), greaterThan(20),
        reason: 'halfSpace must paint faded #7E7E7E grey border');
    expect(countPixelsInRect(hsRect, isBadPurpleBF3F7F), 0, reason: 'halfSpace must have 0 purple #BF3F7F bleed pixels');
    expect(countPixelsInRect(hsSpan, (R, G, B, A) => R < 30 && G < 30 && B < 30 && A > 200), 0,
        reason: 'halfSpace must have 0 solid #000000 black border pixels');

    final hwRect = tester.getRect(floatTexts.at(58));
    expect(hwRect.height, closeTo(60.0, 0.01), reason: 'halfWrap at 180px must measure exact 60.0px');
    final hwL1 = Rect.fromLTRB(hwRect.left, hwRect.top, hwRect.right, hwRect.top + 30);
    final hwL2 = Rect.fromLTRB(hwRect.left, hwRect.top + 30, hwRect.right, hwRect.bottom);
    expect(countPixelsInRect(hwL1, isFadedRedFF8080), greaterThan(800), reason: 'halfWrap Line 1 must paint faded red');
    expect(countPixelsInRect(hwL2, isFadedRedFF8080), greaterThan(800), reason: 'halfWrap Line 2 must paint faded red');
    final hwL1Span = Rect.fromLTRB(hwRect.left + 72, hwRect.top, hwRect.right, hwRect.top + 30);
    expect(countPixelsInRect(hwL1Span, isFadedGrey7E7E7E), greaterThan(20), reason: 'halfWrap Line 1 must paint faded grey border');
    expect(countPixelsInRect(hwRect, isBadPurpleBF3F7F), 0, reason: 'halfWrap must have 0 purple #BF3F7F bleed pixels');
    expect(countPixelsInRect(hwL1Span, (R, G, B, A) => R < 30 && G < 30 && B < 30 && A > 200), 0,
        reason: 'halfWrap must have 0 solid #000000 black border pixels');

    final hpRect = tester.getRect(floatTexts.at(59));
    expect(hpRect.height, closeTo(30.0, 0.01), reason: 'halfPad (padding-top: 4px) must measure exact 30.0px');
    final hpPaintRect = Rect.fromLTRB(hpRect.left, hpRect.top - 4, hpRect.right, hpRect.bottom);
    final hpSpan = Rect.fromLTRB(hpRect.left + 72, hpRect.top - 4, hpRect.right, hpRect.bottom);
    expect(countPixelsInRect(hpPaintRect, isFadedRedFF8080), greaterThan(900), reason: 'halfPad must paint faded red');
    expect(countPixelsInRect(hpPaintRect, isFadedBlue7E7EFF), greaterThan(150),
        reason: 'halfPad must paint faded blue #7E7EFF in 4px top padding strip');
    expect(countPixelsInRect(hpSpan, isFadedGrey7E7E7E), greaterThan(20), reason: 'halfPad must paint faded grey border');
    expect(countPixelsInRect(hpPaintRect, isBadPurpleBF3F7F), 0, reason: 'halfPad must have 0 purple #BF3F7F bleed pixels');
    expect(countPixelsInRect(hpSpan, (R, G, B, A) => R < 30 && G < 30 && B < 30 && A > 200), 0,
        reason: 'halfPad must have 0 solid #000000 black border pixels');

    // Re-Audit #15 P2 #3: `font: 32px/38px; va: -8px` `AA<span>BB</span>` at 180px -> 60.0px intact on Line 2!
    final r15LnRect = tester.getRect(floatTexts.at(60));
    expect(r15LnRect.height, closeTo(60.0, 0.01), reason: '32px/38px AA<span>BB</span> at 180px must measure exact 60.0px (NOT 76px!)');
    final lnL1 = Rect.fromLTRB(r15LnRect.left, r15LnRect.top, r15LnRect.right, r15LnRect.top + 22);
    final lnL2 = Rect.fromLTRB(r15LnRect.left, r15LnRect.top + 22, r15LnRect.right, r15LnRect.bottom);
    expect(countPixelsInRect(lnL1, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
        reason: '32px/38px AA<span>BB</span> must NOT split AA onto Line 1');
    expect(countPixelsInRect(lnL2, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(3000),
        reason: '32px/38px AA<span>BB</span> must paint all 4 letters intact on Line 2');

    // Re-Audit #15 P2 #4: leading minus `-1234567` at 180px -> 52.0px intact on Line 2!
    final r15MinusRect = tester.getRect(floatTexts.at(61));
    expect(r15MinusRect.height, closeTo(52.0, 0.01), reason: 'Leading minus -1234567 at 180px must stay intact on Line 2 (52.0px, NOT 60px!)');
    final minL1 = Rect.fromLTRB(r15MinusRect.left, r15MinusRect.top, r15MinusRect.right, r15MinusRect.top + 22);
    final minL2 = Rect.fromLTRB(r15MinusRect.left, r15MinusRect.top + 22, r15MinusRect.right, r15MinusRect.bottom);
    expect(countPixelsInRect(minL1, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), 0,
        reason: 'Leading minus must NOT detach onto Line 1');
    expect(countPixelsInRect(minL2, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(1500));

    // Re-Audit #15 P2 #5: wrapped multi-line inline-block with `va: 8px` (3 lines -> 74.0px, 4 lines -> 96.0px)!
    for (final (idx, expH, expBoxMaxY, expHiMinY, label) in [
      (62, 74.0, 65, 52, '3-line inline-block va:8px'),
      (63, 96.0, 87, 74, '4-line inline-block va:8px'),
    ]) {
      final ibr = tester.getRect(floatTexts.at(idx));
      expect(ibr.height, closeTo(expH, 0.01), reason: '\$label must measure exact \$expH px');
      final (_, yMin, yMax) = yellowStats(ibr);
      expect(yMin, 0, reason: '\$label yellow top must start at y=0 (zero clipping)');
      expect(yMax, greaterThanOrEqualTo(expBoxMaxY), reason: '\$label yellow bottom must reach y>=\$expBoxMaxY');
      // Check trailing 'Hi' black glyphs right of the 32px float + 48px inline-block (= left + 80):
      final hiArea = Rect.fromLTRB(ibr.left + 80, ibr.top, ibr.right, ibr.bottom);
      var hiMinY = h, hiMaxY = -1;
      for (var y = hiArea.top.floor().clamp(0, h - 1); y < hiArea.bottom.ceil().clamp(0, h); y++) {
        for (var x = hiArea.left.floor().clamp(0, w - 1); x < hiArea.right.ceil().clamp(0, w); x++) {
          final off = (y * w + x) * 4;
          if (buf[off + 3] > 200 && buf[off] < 30 && buf[off + 1] < 30 && buf[off + 2] < 30) {
            if (y < hiMinY) hiMinY = y;
            if (y > hiMaxY) hiMaxY = y;
          }
        }
      }
      final relHiMinY = hiMinY - ibr.top.floor();
      expect(hiMaxY, greaterThan(hiMinY), reason: '\$label must paint trailing Hi black glyphs');
      expect(relHiMinY, greaterThanOrEqualTo(expHiMinY),
          reason: '\$label trailing Hi must align near bottom baseline (y>=\$expHiMinY, got \$relHiMinY)');
    }

    // Re-Audit #9 P2 #5 + Re-Audit #10 P2 #4b: transparent canvas straight-RGBA alpha (~0xC0 outside, ~0xE0 inside)!
    final alphaKey = GlobalKey();
    tester.view.physicalSize = const Size(390, 900);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(390, 900)),
          child: RepaintBoundary(key: alphaKey, child: const AlphaScreen()),
        ),
      ),
    );
    final alphaBoundary = alphaKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final alphaBytes = await tester.runAsync(() async {
      final img = await alphaBoundary.toImage(pixelRatio: 1.0);
      final data = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      return (w: img.width, h: img.height, buf: data!.buffer.asUint8List());
    });
    expect(alphaBytes, isNotNull);
    final aw = alphaBytes!.w, ah = alphaBytes.h, abuf = alphaBytes.buf;
    bool hasAlphaPixel(Rect rect, bool Function(int r, int g, int b, int a) pred) {
      final x0 = rect.left.floor().clamp(0, aw - 1);
      final x1 = rect.right.ceil().clamp(0, aw);
      final y0 = rect.top.floor().clamp(0, ah - 1);
      final y1 = rect.bottom.ceil().clamp(0, ah);
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final off = (y * aw + x) * 4;
          if (pred(abuf[off], abuf[off + 1], abuf[off + 2], abuf[off + 3])) return true;
        }
      }
      return false;
    }
    for (final lbl in ['R5ISMMMM', 'R5IW1', 'R5FSMMMM', 'R5FW1', 'R10A4BI1', 'R10A4BF1']) {
      final r = tester.getRect(find.text(lbl));
      final padLeftStrip = Rect.fromLTRB(r.left - 4, r.top, r.left, r.bottom);
      expect(
        hasAlphaPixel(padLeftStrip, (R, G, B, A) => A >= 188 && A <= 196 && B > 240 && R < 10 && G < 10),
        isTrue,
        reason: '\$lbl outside-glyph padding must have ~0xC0 (192) alpha from TWO 50% blue layers',
      );
      expect(
        hasAlphaPixel(r, (R, G, B, A) => A >= 220 && A <= 228),
        isTrue,
        reason: '\$lbl inside-glyph must have ~0xE0 (224) alpha from two 50% blue over 50% red',
      );
    }

    // Re-Audit #12 P2 #5 + Re-Audit #13 P2 #4: Proportional Arial + Courier New TTF live render checks!
    final arialFile = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (arialFile.existsSync()) {
      await tester.runAsync(() async {
        final bytes = await arialFile.readAsBytes();
        final loader = FontLoader('Arial')..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      });
    }
    final courierFile = File('/System/Library/Fonts/Supplemental/Courier New.ttf');
    final hasCourier = courierFile.existsSync();
    if (hasCourier) {
      await tester.runAsync(() async {
        final bytes = await courierFile.readAsBytes();
        final loader = FontLoader('Courier New')..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      });
    }
    final propKey = GlobalKey();
    tester.view.physicalSize = const Size(390, 500);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(390, 500)),
          child: RepaintBoundary(key: propKey, child: const PropScreen()),
        ),
      ),
    );
    final propBoundary = propKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final propBytes = await tester.runAsync(() async {
      final img = await propBoundary.toImage(pixelRatio: 1.0);
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (w: img.width, h: img.height, buf: data!.buffer.asUint8List());
    });
    expect(propBytes, isNotNull);
    final pw = propBytes!.w, ph = propBytes.h, pbuf = propBytes.buf;
    int countPropPixels(Rect rect, bool Function(int r, int g, int b, int a) pred) {
      final x0 = rect.left.floor().clamp(0, pw - 1);
      final x1 = rect.right.ceil().clamp(0, pw);
      final y0 = rect.top.floor().clamp(0, ph - 1);
      final y1 = rect.bottom.ceil().clamp(0, ph);
      var n = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final off = (y * pw + x) * 4;
          if (pred(pbuf[off], pbuf[off + 1], pbuf[off + 2], pbuf[off + 3])) n++;
        }
      }
      return n;
    }
    for (final narrowWord in ['iiii', 'jjjj']) {
      final nr = tester.getRect(find.text(narrowWord));
      expect(countPropPixels(nr, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
          reason: 'Proportional \$narrowWord after WWWW must have ZERO blue pixels under 60px tile');
      expect(countPropPixels(nr, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(20),
          reason: 'Proportional \$narrowWord after WWWW must render red glyphs');
    }
    if (hasCourier) {
      for (final courierWord2 in ['R13D', 'R13F']) {
        final cr = tester.getRect(find.text(courierWord2));
        expect(countPropPixels(cr, (R, G, B, A) => B > 220 && R < 30 && G < 30 && A > 200), 0,
            reason: 'Courier \$courierWord2 (40% tile at dx=130px past 97px owner) must have ZERO blue pixels');
        expect(countPropPixels(cr, (R, G, B, A) => R > 200 && G < 40 && B < 40 && A > 200), greaterThan(20),
            reason: 'Courier \$courierWord2 must render pure red glyphs');
      }
    }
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
