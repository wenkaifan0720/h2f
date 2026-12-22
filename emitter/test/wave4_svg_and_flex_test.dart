/// Regression tests for Wave 4 Part 1 (W4.1 + W4.3):
/// - W4.1: Lossless SVG XML cleanup (`layer-name`, root `<svg style>` layout
///   prop stripping, IEEE-754 float rounding, stack-aware inherited attribute
///   stripping), canonical `<defs>` ID dedup before `_svgs.putIfAbsent`,
///   intra-SVG repeated-element loop factoring (static & dynamic) with
///   byte-for-byte runtime identity, and `const`-context safety.
/// - W4.3: System-font width calibration in `_measureEstTextLine` (with Ahem
///   fallback), cross-band `Flexible` stabilization on bounded rows, vertical
///   auto-margin `Column` + `Spacer()` & `min-height`/`overflow: hidden`
///   promotion, single-child auto-width `Align` lowering, and empty
///   `FlexCell`/`TrackCell` elision (strictly preserving `FlexCell(frame: ...)`).
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  String? svg,
  List<Map<String, dynamic>>? ranges,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (svg != null) 'svg': svg,
  if (ranges != null) 'ranges': ranges,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _makePage(
  Map<String, dynamic> root, {
  String id = 'w4_demo',
  int width = 1280,
  int height = 900,
  List<Map<String, dynamic>>? bands,
}) => Page.fromJson(
  {
    'viewport': {'width': width, 'height': height},
    'root': root,
    if (bands != null) 'bands': bands,
  },
  id: id,
);

String _emitSingleSvg(String svgMarkup, {String id = 'svg_test'}) {
  final root = _el(
    'div',
    id: 'root',
    style: const {'display': 'block', 'width': '240px', 'height': '240px'},
    kids: [
      _el(
        'svg',
        id: 'pic',
        style: const {'display': 'block', 'width': '120px', 'height': '120px'},
        svg: svgMarkup,
      ),
    ],
  );
  final svgs = <String, String>{};
  (Emitter(_makePage(root, id: id), Tokens(), options: const Options(plain: true), svgs: svgs)..lower()).render();
  return svgs.keys.single;
}

void main() {
  group('W4.1: Lossless SVG XML cleanup & canonical <defs> ID dedup', () {
    test('strips layer-name and root <svg style> layout props while preserving color & viewBox-less px dims', () {
      final withVb = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" layer-name="hero-icon" '
        'style="position:absolute;top:0;right:4px;left:0;bottom:0;width:100%;height:100%;color:#123456">'
        '<path layer-name="stroke" d="M2 12H22" stroke="currentColor" stroke-width="2" fill="none"/>'
        '</svg>',
      );
      expect(withVb, contains('xmlns="http://www.w3.org/2000/svg"'));
      expect(withVb, contains('style="color:#123456"'));
      expect(withVb, isNot(contains('layer-name')));
      expect(withVb, isNot(contains('position:')));
      expect(withVb, isNot(contains('top:')));
      expect(withVb, isNot(contains('right:')));
      expect(withVb, isNot(contains('left:')));
      expect(withVb, isNot(contains('bottom:')));
      expect(withVb, isNot(contains('width:100%')));
      expect(withVb, isNot(contains('height:100%')));

      // Without viewBox or XML width/height attrs, positive px style dims are kept so
      // vector_graphics_compiler does not throw StateError('SVG did not specify dimensions').
      final noVbPx = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" style="position:relative;width:32px;height:32px">'
        '<circle cx="16" cy="16" r="10" fill="#000"/>'
        '</svg>',
      );
      expect(noVbPx, contains('width:32px'));
      expect(noVbPx, contains('height:32px'));
      expect(noVbPx, isNot(contains('position:relative')));
    });

    test('rounds IEEE-754 precision artifacts while guarding tiny values, scientific notation, and .5 adjacency', () {
      final out = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400">'
        '<path d="M130 63Q184.60000000000002 60 239 63L13.000000000000002.5M10.5.999999999999999" '
        'opacity="0.6699999999999999" stroke="#111" stroke-width="1.0000001e-2" fill="none"/>'
        '<circle cx="50" cy="50" r="0.000001" fill="#222"/>'
        '</svg>',
      );
      expect(out, contains('Q184.6 60 239 63'));
      expect(out, contains('L13 .5'));
      expect(out, contains('M10.5 1'));
      expect(out, contains('opacity="0.67"'));
      expect(out, contains('stroke-width="1.0000001e-2"'));
      expect(out, contains('r="0.000001"'));
    });

    test('performs stack-aware inherited attribute stripping and skips <defs> paint servers', () {
      final out = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" fill="none" stroke="#aaaabb" stroke-width="2">'
        '<defs>'
        '<linearGradient id="g0"><stop offset="0%" stop-color="#fff"/></linearGradient>'
        '<clipPath id="c0"><path d="M0 0H100V100H0Z" fill="none" stroke="#aab" stroke-width="2"/></clipPath>'
        '</defs>'
        '<g stroke="#aab" stroke-width="2" stroke-linecap="round">'
        '<path d="M1 1L9 9" fill="none" stroke="#aaaabb" stroke-width="2" stroke-linecap="round"/>'
        '<g stroke="#f00">'
        '<path d="M2 2L8 8" stroke="#aaaabb" fill="none"/>'
        '</g>'
        '</g>'
        '<rect width="10" height="10" fill="url(#g0)" clip-path="url(#c0)" opacity="1"/>'
        '<text x="4" y="20" font-family="Arial" font-size="12" font-weight="400" letter-spacing="normal">'
        '<tspan font-family="Arial" font-size="12px">Hi</tspan></text>'
        '</svg>',
      );
      // Enclosing <svg> sets fill="none" stroke="#aaaabb" stroke-width="2"; redundant attrs on
      // outer <g> and its direct <path> are stripped while color override on inner <g> keeps child stroke.
      expect(out, contains('<g stroke-linecap="round"><path d="M1 1L9 9"/>'));
      expect(out, contains('<g stroke="#f00"><path d="M2 2L8 8" stroke="#aaaabb"/></g>'));
      // Attributes inside <defs>/<clipPath> are never stripped via outer container inheritance.
      expect(out, contains('<clipPath id="b"><path d="M0 0H100V100H0Z" fill="none" stroke="#aab" stroke-width="2"/></clipPath>'));
      // Explicit opacity is preserved (never stripped across save-layer boundaries),
      // while default font-weight="400", letter-spacing="normal", and inherited tspan font attrs are stripped.
      expect(out, contains('opacity="1"'));
      expect(out, isNot(contains('font-weight="400"')));
      expect(out, isNot(contains('letter-spacing="normal"')));
      expect(out, contains('<tspan>Hi</tspan>'));
    });

    test('canonicalizes internal <defs> IDs in encounter order and deduplicates prefixed SVGs', () {
      String makePrefixed(String prefix) =>
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 80">'
          '<defs>'
          '<linearGradient id="${prefix}Body"><stop offset="0" stop-color="#111"/><stop offset="1" stop-color="#333"/></linearGradient>'
          '<radialGradient id="${prefix}Glow"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#000"/></radialGradient>'
          '</defs>'
          '<rect width="120" height="80" fill="url(#${prefix}Glow)"/>'
          '<path d="M10 40H110" stroke="url(#${prefix}Body)" stroke-width="4" fill="none"/>'
          '</svg>';

      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
        kids: [
          _el('svg', id: 'main', style: const {'width': '120px', 'height': '80px'}, svg: makePrefixed('main0')),
          _el('svg', id: 'thumb', style: const {'width': '60px', 'height': '40px'}, svg: makePrefixed('thumb0')),
        ],
      );
      final svgs = <String, String>{};
      (Emitter(_makePage(root, id: 'dedup_ids'), Tokens(), options: const Options(plain: true), svgs: svgs)..lower())
          .render();
      expect(svgs.length, 1, reason: 'main0* and thumb0* SVGs must deduplicate to 1 canonical SVG');
      final canonical = svgs.keys.single;
      expect(canonical, contains('id="a"'));
      expect(canonical, contains('id="b"'));
      expect(canonical, contains('url(#a)'));
      expect(canonical, contains('url(#b)'));
      expect(canonical, isNot(contains('main0')));
      expect(canonical, isNot(contains('thumb0')));
    });

    test('factors repeated sibling primitives into loops with byte-for-byte runtime identity', () async {
      final ribs = [
        for (var i = 0; i < 10; i++)
          '<path d="M${(630 + i * 175) % 10 == 0 ? (630 + i * 175) ~/ 10 : (630 + i * 175) / 10} 310Q${(600 + i * 178) % 10 == 0 ? (600 + i * 178) ~/ 10 : (600 + i * 178) / 10} 137 300 78" stroke="#a25122" stroke-width="1.6" fill="none"/>',
      ].join();
      final ripples = [
        for (var i = 0; i < 6; i++)
          '<path fill="#f9cd93" d="M${410 + (i % 3) * 42} ${221 + i * 9}h${310 - i * 13}l-60 3Z"/>',
      ].join();
      final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 480"><g>$ribs</g>$ripples</svg>';

      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'block', 'width': '400px', 'height': '320px'},
        kids: [
          _el('svg', id: 'lamp', style: const {'display': 'block', 'width': '400px', 'height': '320px'}, svg: svg),
        ],
      );
      final tmp = Directory.systemTemp.createTempSync('h2f_w4_loop_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'svg_loop')],
          tmp.path,
          const Options(plain: true, splitStyles: true, states: false),
        );
        final stylesPath = emitted.files.firstWhere((p) => p.endsWith('_styles.dart'));
        final stylesCode = File(stylesPath).readAsStringSync();
        expect(stylesCode, contains('final vectorSvg ='));
        expect(stylesCode, contains('for (var i = 0; i < 10; i++)'));
        expect(stylesCode, contains('for (var i = 0; i < 6; i++)'));
        expect(stylesCode, contains('String _svgNum('));

        // Execute the generated SVG declaration in Dart and verify byte-for-byte identity.
        final harness = File('${tmp.path}/verify_loop.dart')
          ..writeAsStringSync('''
import 'dart:io';
${stylesCode.split('\n').where((l) => !l.startsWith('import ')).join('\n')}
void main() {
  stdout.write(vectorSvg);
}
''');
        final run = await Process.run(Platform.resolvedExecutable, ['run', harness.path]);
        expect(run.exitCode, 0, reason: 'Generated SVG loop failed to run:\n${run.stderr}');
        expect(run.stdout.toString(), svg);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('multi-column non-periodic & periodic <g><rect/></g> SVG runs emit safely and match byte-for-byte', () async {
      final cases = <List<int>>[
        [10, 10, 10, 10, 10, 10, 20, 30, 40, 50],
        [10, 10, 20, 10, 15, 25, 30, 12],
        [10, 20, 10, 30, 10, 40, 10, 50],
        [10, 10, 10, 20],
        [10, 10, 10, 10, 10, 20],
        [for (var i = 0; i < 64; i++) 10 + (i % 2) * 5, 99],
        [for (var i = 0; i < 64; i++) 10 + (i ~/ 2) * 5, 99],
        [10, 20, 30, 10, 20, 30, 10, 20, 30, 10, 20, 30],
      ];
      final svgs = <String>[
        for (final heights in cases)
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 50"><g>'
              '${[for (var i = 0; i < heights.length; i++) '<rect x="${i * 8}" y="${heights[i]}" width="${heights[(i + 1) % heights.length]}" height="${heights[(i + 2) % heights.length]}" fill="#fff"/>'].join()}'
              '</g></svg>',
      ];

      final tmp = Directory.systemTemp.createTempSync('h2f_w4_jit_svg_');
      try {
        for (var iter = 0; iter < 6; iter++) {
          for (var k = 0; k < svgs.length; k++) {
            final root = _el(
              'div',
              id: 'root',
              style: const {'display': 'block', 'width': '240px', 'height': '120px'},
              kids: [
                _el('svg', id: 'pic', style: const {'display': 'block', 'width': '120px', 'height': '50px'}, svg: svgs[k]),
              ],
            );
            final emitted = emitPages(
              [_makePage(root, id: 'jit_case_$k')],
              tmp.path,
              const Options(plain: true, splitStyles: true, foldRepeats: true, states: false),
            );
            if (iter == 0 && k == svgs.length - 1) {
              // Verify periodic multi-column output is byte-for-byte identical at runtime.
              final stylesCode = File(emitted.files.firstWhere((p) => p.endsWith('_styles.dart'))).readAsStringSync();
              final harness = File('${tmp.path}/verify_periodic.dart')
                ..writeAsStringSync('''
import 'dart:io';
${stylesCode.split('\n').where((l) => !l.startsWith('import ')).join('\n')}
void main() {
  stdout.write(vectorSvg);
}
''');
              final run = await Process.run(Platform.resolvedExecutable, ['run', harness.path]);
              expect(run.exitCode, 0, reason: 'Generated periodic SVG failed:\n${run.stderr}');
              expect(run.stdout.toString(), svgs[k]);
            }
          }
        }
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('keeps SVG const when referenced inside a const data list while sharing repeated ray chunks', () async {
      final rays = [
        for (var i = 0; i < 8; i++)
          '<path transform="rotate(${i * 45})" stroke="#ffdc74" stroke-width="4" stroke-linecap="round" d="M0 -21V-25M0 21V25" fill="none"/>',
      ].join();
      final sunSvg =
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 56"><g transform="translate(32 28)"><circle r="15" fill="#ffda68"/>$rays</g></svg>';

      // 4 identical cards with varying text + same sun SVG triggers repeat folding into a `const` data list.
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'width': '600px'},
        kids: [
          for (var i = 0; i < 4; i++)
            _el(
              'div',
              id: 'card_$i',
              style: const {'display': 'flex', 'flex-direction': 'column', 'align-items': 'center', 'width': '120px'},
              kids: [
                _el('svg', id: 'sun_$i', style: const {'width': '32px', 'height': '28px'}, svg: sunSvg),
                _el(
                  'span',
                  id: 'lbl_$i',
                  style: const {'display': 'block'},
                  text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                  kids: ['${i + 1}PM'],
                ),
                _el(
                  'span',
                  id: 'temp_$i',
                  style: const {'display': 'block'},
                  text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                  kids: ['${70 + i}°'],
                ),
              ],
            ),
        ],
      );
      final tmp = Directory.systemTemp.createTempSync('h2f_w4_const_svg_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'const_sun')],
          tmp.path,
          const Options(plain: true, splitStyles: true, foldRepeats: true, states: false),
        );
        final stylesPath = emitted.files.firstWhere((p) => p.endsWith('_styles.dart'));
        final stylesCode = File(stylesPath).readAsStringSync();
        final screenPath = emitted.files.firstWhere((p) => p.endsWith('const_sun.dart'));
        final screenCode = File(screenPath).readAsStringSync();
        // If `styles.vectorSvg` appears in a `const` declaration/constructor, it MUST stay `const`.
        final usedInConst = RegExp(r'const\s+[^;]*styles\.vectorSvg').hasMatch(screenCode);
        if (usedInConst) {
          expect(stylesCode, contains('const vectorSvg ='));
          expect(stylesCode, isNot(contains('final vectorSvg =')));
          expect(stylesCode, contains('const _svgChunk'));
        }
        // Runtime byte-for-byte identity regardless of const vs final.
        final svgDecls = StringBuffer();
        for (final line in stylesCode.split('\n')) {
          if (line.startsWith('const _svgChunk') ||
              line.startsWith('const vectorSvg') ||
              line.startsWith('final vectorSvg') ||
              line.startsWith('String _svgNum')) {
            svgDecls.writeln(line);
          }
        }
        final harness = File('${tmp.path}/verify_sun.dart')
          ..writeAsStringSync('''
import 'dart:io';
${svgDecls.toString()}
void main() {
  stdout.write(vectorSvg);
}
''');
        final run = await Process.run(Platform.resolvedExecutable, ['run', harness.path]);
        expect(run.exitCode, 0, reason: 'Generated const sun SVG failed to run:\n${run.stderr}');
        expect(run.stdout.toString(), sunSvg);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('factors repeated sibling <g> bars inside dynamic _flattenResponsiveSvg templates', () {
      const ys = [116, 90, 104, 81, 62, 87];
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun'];
      final bars = [
        for (var i = 0; i < ys.length; i++)
          '<g>'
          '<rect x="${(5 + i * 15)}%" width="5%" y="${ys[i]}" height="${178 - ys[i]}" fill="#087e76"/>'
          '<text x="${(7.5 + i * 15)}%" y="201" font-size="10">${months[i]}</text>'
          '</g>',
      ].join();
      final dynSvg =
          '<svg xmlns="http://www.w3.org/2000/svg" style="position:absolute;top:0;left:0;width:100%;height:100%">$bars</svg>';
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'block', 'width': '600px', 'height': '220px'},
        kids: [
          _el('svg', id: 'chart', style: const {'display': 'block', 'width': '100%', 'height': '220px'}, svg: dynSvg),
        ],
      );
      final code = (Emitter(_makePage(root, id: 'dyn_chart'), Tokens(), options: const Options(plain: true))..lower())
          .render();
      expect(code, contains('LayoutBuilder'));
      expect(code, contains('for (final '));
      expect(code, contains('.join()'));
      // Derived height `178 - y` should be factored instead of storing both y and height.
      expect(code, contains('178 -'));
      // No corrupted `<g<rect` tag.
      expect(code, isNot(contains('<g<rect')));
    });
  });

  group('W4.3: Flex promotion, Flexible stabilization & empty cell elision', () {
    test('calibrates system-font width estimation while keeping Ahem conservative', () {
      String emitNavRow(String fontFamily) {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '340px'},
          kids: [
            _el(
              'div',
              id: 'row',
              style: const {
                'display': 'flex',
                'flex-direction': 'row',
                'align-items': 'center',
                'column-gap': '12px',
              },
              kids: [
                for (final (i, label) in ['Overview', 'Analytics', 'Billing', 'Settings'].indexed)
                  _el(
                    'span',
                    id: 'tab_$i',
                    style: const {'display': 'block'},
                    text: {'font-family': fontFamily, 'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                    kids: [label],
                  ),
              ],
            ),
          ],
        );
        return (Emitter(_makePage(root, id: 'font_est', width: 340), Tokens(), options: const Options(plain: true))
              ..lower())
            .render();
      }

      // On macOS, Arial exists under /System/Library/Fonts so 4 short labels fit in 340px -> Row.
      if (File('/System/Library/Fonts/Supplemental/Arial.ttf').existsSync()) {
        final arialCode = emitNavRow('Arial');
        expect(arialCode, contains('Row('));
        expect(arialCode, isNot(contains('FlexLine(')));
      }
      // Under Ahem, each glyph is 1.0em (32 chars * 14px + gaps > 340px) -> stays FlexLine.
      final ahemCode = emitNavRow('Ahem');
      expect(ahemCode, contains('FlexLine('));
    });

    test('stabilizes Flexible on bounded multi-band rows and never emits Flexible on unbounded rows', () {
      Map<String, dynamic> buildRoot(int pad) => _el(
        'div',
        id: 'root',
        style: {'display': 'block', 'width': '100%', 'padding-left': '${pad}px', 'padding-right': '${pad}px'},
        kids: [
          _el(
            'div',
            id: 'bounded_row',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'justify-content': 'space-between',
              'column-gap': '8px',
            },
            kids: [
              _el(
                'span',
                id: 'title',
                style: const {'display': 'block'},
                text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                kids: ['Quarterly enterprise renewal summary'],
              ),
              _el(
                'span',
                id: 'badge',
                style: const {'display': 'block'},
                text: const {'font-family': 'Arial', 'font-size': '12px', 'color': 'rgb(15, 23, 42)'},
                kids: ['128 reviews'],
              ),
            ],
          ),
        ],
      );
      final page = Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'root': buildRoot(16),
          'views': [
            {
              'viewport': {'width': 390, 'height': 844},
              'root': buildRoot(16),
            },
            {
              'viewport': {'width': 1280, 'height': 900},
              'root': buildRoot(32),
            },
          ],
        },
        id: 'flex_stab',
      );
      final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
      expect(code, contains('Row('));
      expect(code, contains('Flexible('));
      // Must NOT flip between bare Text and Flexible across width breakpoints.
      expect(code, isNot(RegExp(r'(?:width|size\.width|context\.w)\s*>=.*Flexible\(')));
    });

    test('conservatively retains FlexLine for auto-margin vertical flex columns and auto-width single-child flex bars', () {
      // Auto-margin vertical flex columns and auto-width single-child flex bars
      // retain `FlexLine` so CSS Flexbox/Grid/aspect-ratio/flex-basis/sibling
      // shrinkage rules are never approximated at compile time.
      final autoMarginRoot = _el(
        'div',
        id: 'root',
        style: const {'display': 'block', 'width': '320px'},
        kids: [
          _el(
            'div',
            id: 'definite_auto_col',
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'justify-content': 'space-between',
              'height': '300px',
              'row-gap': '8px',
            },
            kids: [
              _el(
                'div',
                id: 'top_item',
                style: const {'display': 'block', 'height': '40px'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Header'],
              ),
              _el(
                'div',
                id: 'bottom_item',
                style: const {'display': 'block', 'height': '40px', 'margin-top': 'auto'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Footer'],
              ),
            ],
          ),
        ],
      );
      final autoColCode = (Emitter(_makePage(autoMarginRoot, id: 'vert_col'), Tokens(), options: const Options(plain: true))
            ..lower())
          .render();
      expect(autoColCode, contains('FlexLine('));

      final singleBarRoot = _el(
        'div',
        id: 'root',
        style: const {'display': 'block', 'width': '400px'},
        kids: [
          _el(
            'div',
            id: 'btn_bar',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'justify-content': 'flex-end',
              'height': '56px',
              'align-items': 'center',
            },
            kids: [
              _el(
                'div',
                id: 'save_btn',
                style: const {
                  'display': 'inline-flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'justify-content': 'center',
                  'padding-left': '16px',
                  'padding-right': '16px',
                  'padding-top': '8px',
                  'padding-bottom': '8px',
                  'background-color': 'rgb(37, 99, 235)',
                  'min-width': '120px',
                },
                text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                kids: ['Save changes'],
              ),
            ],
          ),
        ],
      );
      final singleBarCode = (Emitter(_makePage(singleBarRoot, id: 'single_bar'), Tokens(), options: const Options(plain: true))
            ..lower())
          .render();
      expect(singleBarCode, contains('FlexLine('));
    });

    test('elides empty FlexCell(child:) and TrackCell(child:) while preserving FlexCell(frame:)', () {
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'block', 'width': '400px'},
        kids: [
          // Lines stacked upwards force FlexLine; child 0 has no props (empty FlexCell), child 1 has padding (frame).
          _el(
            'div',
            id: 'rev_flex',
            style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'wrap-reverse'},
            kids: [
              _el(
                'div',
                id: 'bare_kid',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Bare'],
              ),
              _el(
                'div',
                id: 'framed_kid',
                style: const {
                  'display': 'block',
                  'padding-left': '12px',
                  'padding-right': '12px',
                  'padding-top': '6px',
                  'padding-bottom': '6px',
                },
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Framed'],
              ),
            ],
          ),
          // Grid with row-spanning item forces Tracks; bare children must omit TrackCell(child:),
          // while the spanning child preserves TrackCell(rowSpan: 2, ...).
          _el(
            'div',
            id: 'grid',
            style: const {
              'display': 'grid',
              'grid-template-columns': '120px 1fr',
              'grid-template-rows': 'auto auto',
              'column-gap': '12px',
              'row-gap': '8px',
            },
            kids: [
              _el(
                'div',
                id: 'g0',
                style: const {'display': 'block', 'grid-row-start': '1', 'grid-row-end': 'span 2'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Tall'],
              ),
              _el(
                'div',
                id: 'g1',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Cell 1'],
              ),
              _el(
                'div',
                id: 'g2',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Cell 2'],
              ),
            ],
          ),
        ],
      );
      final code = (Emitter(_makePage(root, id: 'empty_cells'), Tokens(), options: const Options(plain: true))..lower())
          .render();
      expect(code, contains('FlexLine('));
      expect(code, contains('Tracks('));
      // Empty wrappers must be elided.
      expect(code, isNot(RegExp(r'FlexCell\(\s*child:')));
      expect(code, isNot(RegExp(r'TrackCell\(\s*child:')));
      // Non-empty `FlexCell(frame: ...)` and `TrackCell(rowSpan: 2, ...)` MUST be preserved!
      expect(code, contains('frame:'));
      expect(code, contains('rowSpan: 2'));
    });
  });

  group('PR #21 Audit #1 regressions (unit + live Flutter)', () {
    test('SVG cleanup preserves compact path coords, decimal IDs, small geometry, opacity, and mixed url() quotes', () {
      // P1 #1: Compact path commands with leading decimals (`fraction`, `adjacent`).
      final frac = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="10 0 8 8"><path d="M10.5.999999L10 7L17 7Z" fill="red"/></svg>',
      );
      expect(frac, contains('d="M10.5.999999L10 7L17 7Z"'));
      final adj = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><path fill="red" d="M.5.999999L.5 7L7 7Z"/></svg>',
      );
      expect(adj, contains('d="M.5.999999L.5 7L7 7Z"'));

      // P1 #2: Decimal fragment IDs (`decimal`, `decimalclip`) stay connected & canonicalized.
      final decGrad = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<defs><linearGradient id="grad1.123456"><stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs>'
        '<rect width="100" height="100" fill="url(#grad1.123456)"/></svg>',
      );
      expect(decGrad, contains('id="a"'));
      expect(decGrad, contains('fill="url(#a)"'));
      expect(decGrad, isNot(contains('1.1235')));

      final decClip = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<defs><clipPath id="clip1.123456"><rect width="25" height="50"/></clipPath></defs>'
        '<rect width="100" height="100" fill="red" clip-path="url(#clip1.123456)"/></svg>',
      );
      expect(decClip, contains('id="a"'));
      expect(decClip, contains('clip-path="url(#a)"'));
      expect(decClip, isNot(contains('1.1235')));

      // P2 #7: Explicit fill-opacity / stroke-opacity (and paired stroke attr for
      // vector_graphics_compiler `_parseStrokeAttributes`) preserved across save layers.
      final opReal = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g fill="red" fill-opacity="0.5" stroke="blue" stroke-opacity="0.25" stroke-width="20">'
        '<rect width="100" height="100" fill="red" stroke="blue" stroke-opacity="0.25"/></g></svg>',
      );
      expect(opReal, contains('<rect width="100" height="100" stroke="blue" stroke-opacity="0.25"/>'));
      final opDup = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g fill="red" fill-opacity="0.5"><rect width="100" height="100" fill="red" fill-opacity="0.5"/></g></svg>',
      );
      expect(opDup, contains('<rect width="100" height="100" fill-opacity="0.5"/>'));
      final opStyle = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g style="fill:red;fill-opacity:0.5"><rect width="100" height="100" fill="red" fill-opacity="0.5"/></g></svg>',
      );
      expect(opStyle, contains('<rect width="100" height="100" fill-opacity="0.5"/>'));

      // P2 #8: Small geometry & distinct gradient transforms (`precision`, `scale`, `gradcollision`).
      final prec = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0.001 0 0.0005 0.0005">'
        '<rect x="0.001249" y="0" width="0.000251" height="0.0005" fill="red"/></svg>',
      );
      expect(prec, contains('x="0.001249"'));
      expect(prec, contains('width="0.000251"'));
      final scl = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g transform="scale(0.001249)"><rect width="40000" height="80000" fill="red"/></g></svg>',
      );
      expect(scl, contains('scale(0.001249)'));

      final gradCollRoot = _el(
        'div',
        id: 'root',
        style: const {'display': 'block'},
        kids: [
          _el(
            'svg',
            id: 'g1',
            style: const {'width': '160px', 'height': '160px'},
            svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
                '<defs><linearGradient id="old" gradientTransform="translate(0.001211 0) scale(0.001211)">'
                '<stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs>'
                '<rect width="100" height="100" fill="url(#old)"/></svg>',
          ),
          _el(
            'svg',
            id: 'g2',
            style: const {'width': '160px', 'height': '160px'},
            svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
                '<defs><linearGradient id="new" gradientTransform="translate(0.001244 0) scale(0.001244)">'
                '<stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs>'
                '<rect width="100" height="100" fill="url(#new)"/></svg>',
          ),
        ],
      );
      final svgs = <String, String>{};
      (Emitter(_makePage(gradCollRoot, id: 'gradcoll'), Tokens(), options: const Options(plain: true), svgs: svgs)
            ..lower())
          .render();
      expect(svgs.length, 2, reason: '0.001211 and 0.001244 gradientTransforms must NOT collide');
      expect(svgs.keys.any((s) => s.contains('0.001211')), isTrue);
      expect(svgs.keys.any((s) => s.contains('0.001244')), isTrue);

      // P2 #10: Mixed bare, single-quoted, and double-quoted url(...) refs (`mixed`, `quotedstyle`).
      final mixed = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<defs><linearGradient id="grad"><stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs>'
        '<rect width="100" height="100" fill="url(#grad)"/><rect width="50" height="100" fill="url(\'#grad\')"/></svg>',
      );
      expect(mixed, contains('id="a"'));
      expect(mixed, contains('fill="url(#a)"'));
      expect(mixed, contains('fill="url(\'#a\')"'));
      expect(mixed, isNot(contains('#grad')));

      final quotedStyle = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<defs><linearGradient id="grad"><stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs>'
        '<rect width="100" height="100" style="fill:url(\'#grad\');stroke:url(#grad)"/></svg>',
      );
      expect(quotedStyle, contains('id="a"'));
      expect(quotedStyle, contains("url('#a')"));
      expect(quotedStyle, contains('url(#a)'));
      expect(quotedStyle, isNot(contains('#grad')));

      // Re-Audit #2 P2 #5 (`hexstroke`), P2 #6 (`smallstroke`), P2 #7 (`floatgeo`, `tinysvg`),
      // P3 #1 (`urlup`, `urlquot`, `urlapos`), and P3 #2 (inherited `overflow-wrap: anywhere`).
      final hexStroke = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g stroke="#f00" style="stroke:blue" opacity="0.5" stroke-width="20">'
        '<rect width="100" height="100" stroke="#f00"/></g></svg>',
      );
      expect(hexStroke, contains('<rect width="100" height="100" stroke="#f00"/>'));

      final smallStroke = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 0.000002 0.000002">'
        '<g stroke="red" stroke-width="0.0000001">'
        '<rect width="0.000002" height="0.000002" stroke-width="0.0000004"/></g></svg>',
      );
      expect(smallStroke, contains('stroke-width="0.0000004"'));

      final floatGeo = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="1 0 0.000000002 0.000000002">'
        '<rect x="1.0000000009" width="0.000000001" height="0.000000002" fill="red"/></svg>',
      );
      expect(floatGeo, contains('x="1.0000000009"'));

      final tinySvg = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0.00000001 0 0.000000000002 0.000000000002">'
        '<rect x="0.0000000100009" width="0.000000000001" height="0.000000000002" fill="red"/></svg>',
      );
      expect(tinySvg, contains('x="0.0000000100009"'));

      final urlVariants = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<defs><linearGradient id="grad"><stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs>'
        '<rect width="25" height="100" fill="url(#grad)"/>'
        '<rect x="25" width="25" height="100" fill="URL(#grad)"/>'
        '<rect x="50" width="25" height="100" fill="url(&quot;#grad&quot;)"/>'
        '<rect x="75" width="25" height="100" fill="url(&apos;#grad&apos;)"/></svg>',
      );
      expect(urlVariants, contains('id="a"'));
      expect(urlVariants, isNot(contains('#grad')));
      expect(urlVariants, contains('url(&quot;#a&quot;)'));
      expect(urlVariants, contains('url(&apos;#a&apos;)'));

      // P3 #2: inherited `overflow-wrap: anywhere` in children's text records retains `FlexLine`.
      final navAnywhere = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {'display': 'flex', 'align-items': 'center', 'column-gap': '12px'},
              kids: [
                for (final (i, label) in ['Overview', 'Analytics', 'Billing', 'Settings'].indexed)
                  _el(
                    'span',
                    id: 'n$i',
                    style: const {'display': 'block'},
                    text: const {
                      'font-family': 'Arial',
                      'font-size': '14px',
                      'color': 'rgb(0, 0, 0)',
                      'overflow-wrap': 'anywhere',
                    },
                    kids: [label],
                  ),
              ],
            ),
          ],
        ),
        id: 'nav_anywhere',
        width: 390,
      );
      final navAnywhereCode = (Emitter(navAnywhere, Tokens(), options: const Options(plain: true))..lower()).render();
      expect(navAnywhereCode, contains('FlexLine('));

      // Re-Audit #3 proactive guards: percent ancestor padding, multi-level fixed-height
      // ancestor for auto-height auto-margin column, and fluid ancestor font-size with `1.5em` child.
      final pctPadAnc = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'padding-left': '30%'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'height': '56px',
                'justify-content': 'flex-end',
                'align-items': 'center',
              },
              kids: [
                _el(
                  'span',
                  id: 'buy',
                  style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)', 'min-width': '240px'},
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['Buy'],
                ),
              ],
            ),
          ],
        ),
        id: 'pct_pad_anc',
        width: 390,
      );
      expect((Emitter(pctPadAnc, Tokens(), options: const Options(plain: true))..lower()).render(), contains('FlexLine('));

      final deepFixedH = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'outer',
              style: const {'display': 'flex', 'flex-direction': 'column', 'height': '80px'},
              kids: [
                _el(
                  'div',
                  id: 'mid',
                  style: const {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '1'},
                  kids: [
                    _el(
                      'div',
                      id: 'inner',
                      style: const {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '1', 'row-gap': '16px'},
                      kids: [
                        _el(
                          'span',
                          id: 't',
                          style: const {'display': 'block'},
                          text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                          kids: ['WWWWW WWWWW'],
                        ),
                        _el(
                          'span',
                          id: 'f',
                          style: const {'display': 'block', 'height': '40px', 'margin-top': 'auto'},
                          text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                          kids: ['X'],
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        id: 'deep_fixed_h',
        width: 390,
      );
      expect((Emitter(deepFixedH, Tokens(), options: const Options(plain: true))..lower()).render(), contains('FlexLine('));

      final fluidEmChild = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'font-size': 'clamp(20px, 5vw, 64px)'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'height': '100px',
                'row-gap': '16px',
                'justify-content': 'space-between',
              },
              kids: [
                _el(
                  'span',
                  id: 't',
                  style: const {'display': 'block', 'font-size': '1.5em'},
                  text: const {'font-family': 'Arial', 'font-size': '20px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['Hi'],
                ),
                _el(
                  'span',
                  id: 'f',
                  style: const {'display': 'block', 'height': '40px', 'margin-top': 'auto'},
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['X'],
                ),
              ],
            ),
          ],
        ),
        id: 'fluid_em_child',
        width: 390,
      );
      expect(
        (Emitter(fluidEmChild, Tokens(), options: const Options(plain: true))..lower()).render(),
        contains('FlexLine('),
      );

      // Re-Audit #5 P1 #1: `<use>`-targeted groups/elements outside `<defs>` preserve explicit
      // presentation attrs while unreferenced sibling shapes still strip redundant inherited attrs.
      final reuseFill = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g fill="#f00"><rect fill="#f00" x="0" y="0" width="4" height="4"/>'
        '<g id="target"><rect fill="#f00" x="10" y="10" width="30" height="80"/></g></g>'
        '<use href="#target" x="50" fill="blue"/></svg>',
      );
      expect(reuseFill, contains('<rect x="0" y="0" width="4" height="4"/>'));
      expect(reuseFill, contains('<g id="a"><rect fill="#f00" x="10" y="10" width="30" height="80"/></g>'));

      final reuseDirect = _emitSingleSvg(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<g fill="#f00"><rect id="target" fill="#f00" x="10" y="10" width="30" height="80"/></g>'
        '<use xlink:href="#target" x="50" fill="blue"/></svg>',
      );
      expect(reuseDirect, contains('<rect id="a" fill="#f00" x="10" y="10" width="30" height="80"/>'));

      // Re-Audit #5 P1 #2: outer end-aligned/center-aligned column containing a 4-item nav row
      // uses conservative `ahemSafe: true` default in `_estimatedRigidFit` and retains `FlexLine`.
      final coleEnd = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'col',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'align-items': 'flex-end',
                'width': '320px',
              },
              kids: [
                _el(
                  'div',
                  id: 'nav',
                  style: const {'display': 'flex', 'column-gap': '8px', 'align-items': 'center'},
                  kids: [
                    for (final (i, lbl) in ['Overview', 'Analytics', 'Billing', 'Settings'].indexed)
                      _el(
                        'span',
                        id: 'n$i',
                        style: const {'display': 'block'},
                        text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                        kids: [lbl],
                      ),
                  ],
                ),
                _el(
                  'div',
                  id: 'done',
                  style: const {'display': 'block'},
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['Done'],
                ),
              ],
            ),
          ],
        ),
        id: 'cole_end_unit',
        width: 390,
      );
      final coleEndCode = (Emitter(coleEnd, Tokens(), options: const Options(plain: true))..lower()).render();
      expect(coleEndCode, isNot(contains('IntrinsicWidth(')));
    });

    test(
      'all audit repros pass strict flutter analyze and live Flutter pixel/geometry parity',
      timeout: const Timeout(Duration(minutes: 2)),
      () async {
      Page svgPage(String id, String svg, {String w = '160px', String h = '160px'}) => _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el('svg', id: 'pic', style: {'display': 'block', 'width': w, 'height': h}, svg: svg),
          ],
        ),
        id: id,
        width: 390,
        height: 844,
      );

      final dynamicGroups = [
        for (var i = 0; i < 8; i++)
          '<g><rect x="${5 + i * 10}%" width="5%" height="80" fill="#00aa33"/>'
          '<text x="${7.5 + i * 10}%" y="100" font-size="10">Label $i</text></g>',
      ].join();

      Page makeGapReal(String id, String text) => _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'height': '100px',
                'row-gap': '16px',
                'justify-content': 'space-between',
              },
              kids: [
                _el(
                  'span',
                  id: 'title',
                  style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)'},
                  text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                  kids: [text],
                ),
                _el(
                  'span',
                  id: 'footer',
                  style: const {
                    'display': 'block',
                    'background-color': 'rgb(0, 0, 255)',
                    'height': '40px',
                    'margin-top': 'auto',
                  },
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                  kids: ['Footer'],
                ),
              ],
            ),
          ],
        ),
        id: id,
        width: 390,
        height: 844,
      );

      final navWrapPage = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {'display': 'flex', 'align-items': 'center', 'column-gap': '12px'},
              kids: [
                for (final (i, label) in ['My profile', 'New orders', 'My billing', 'Our team'].indexed)
                  _el(
                    'span',
                    id: 'lbl$i',
                    style: const {'display': 'block'},
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                    kids: [label],
                  ),
              ],
            ),
          ],
        ),
        id: 'navwrap_screen',
        width: 390,
        height: 844,
      );

      final gapGrowMaxPage = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'justify-content': 'space-between',
                'row-gap': '16px',
                'height': '240px',
              },
              kids: [
                _el(
                  'span',
                  id: 'lbl0',
                  style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)', 'height': '40px'},
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['0'],
                ),
                _el(
                  'span',
                  id: 'lbl1',
                  style: const {
                    'display': 'block',
                    'background-color': 'rgb(0, 0, 255)',
                    'height': '40px',
                    'flex-grow': '1',
                    'flex-basis': '0px',
                    'max-height': '60px',
                  },
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['1'],
                ),
              ],
            ),
          ],
        ),
        id: 'gapgrowmax_screen',
        width: 390,
        height: 844,
      );

      Page makeAlignBadge(String id, {required String barW, required String minW, String? height}) => _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: {
                'display': 'flex',
                'align-items': 'center',
                'height': '56px',
                'justify-content': 'flex-end',
                'width': barW,
              },
              kids: [
                _el(
                  'span',
                  id: 'label',
                  style: {
                    'display': 'inline-flex',
                    'background-color': 'rgb(255, 0, 0)',
                    'justify-content': 'center',
                    'align-items': 'center',
                    'min-width': minW,
                    'padding-left': '16px',
                    'padding-right': '16px',
                    'padding-top': '8px',
                    'padding-bottom': '8px',
                    if (height != null) 'height': height,
                  },
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['Save changes now'],
                ),
              ],
            ),
          ],
        ),
        id: id,
        width: 390,
        height: 844,
      );

      Page makeAutoColRepro(
        String id, {
        String text = 'WWWW WWWW',
        Map<String, String> rootExtra = const {},
        Map<String, String> colExtra = const {},
        Map<String, String> titleExtra = const {},
        Map<String, String> textExtra = const {},
      }) => _makePage(
        _el(
          'div',
          id: 'root',
          style: {'display': 'block', ...rootExtra},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: {
                'display': 'flex',
                'flex-direction': 'column',
                'height': '100px',
                'row-gap': '16px',
                'justify-content': 'space-between',
                ...colExtra,
              },
              kids: [
                _el(
                  'span',
                  id: 'title',
                  style: {'display': 'block', 'background-color': 'rgb(255, 0, 0)', ...titleExtra},
                  text: {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)', ...textExtra},
                  kids: [text],
                ),
                _el(
                  'span',
                  id: 'footer',
                  style: const {
                    'display': 'block',
                    'background-color': 'rgb(0, 0, 255)',
                    'height': '40px',
                    'margin-top': 'auto',
                  },
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                  kids: ['X'],
                ),
              ],
            ),
          ],
        ),
        id: id,
        width: 390,
        height: 844,
      );

      Page makeAlignRootRepro(String id, String rootWidth) => _makePage(
        _el(
          'div',
          id: 'root',
          style: {'display': 'block', 'width': rootWidth},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'height': '56px',
                'justify-content': 'flex-end',
                'align-items': 'center',
              },
              kids: [
                _el(
                  'span',
                  id: 'buy',
                  style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)', 'min-width': '180px'},
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                  kids: ['Buy'],
                ),
              ],
            ),
          ],
        ),
        id: id,
        width: 390,
        height: 844,
      );

      final gridColPage = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'height': '100px',
                'row-gap': '16px',
                'justify-content': 'space-between',
              },
              kids: [
                _el(
                  'div',
                  id: 'g',
                  style: const {
                    'display': 'grid',
                    'grid-template-columns': '50px 1fr',
                    'background-color': 'rgb(255, 0, 0)',
                  },
                  kids: [
                    _el(
                      'span',
                      id: 'g0',
                      style: const {'display': 'block'},
                      text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                      kids: ['W WW'],
                    ),
                    _el(
                      'span',
                      id: 'g1',
                      style: const {'display': 'block'},
                      text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                      kids: ['X'],
                    ),
                  ],
                ),
                _el(
                  'span',
                  id: 'footer',
                  style: const {
                    'display': 'block',
                    'background-color': 'rgb(0, 0, 255)',
                    'height': '40px',
                    'margin-top': 'auto',
                  },
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                  kids: ['X'],
                ),
              ],
            ),
          ],
        ),
        id: 'grid_col_screen',
        width: 390,
        height: 844,
      );

      final flexbColPage = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'bar',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'width': '320px',
                'height': '100px',
                'row-gap': '16px',
                'justify-content': 'space-between',
              },
              kids: [
                _el(
                  'div',
                  id: 'row',
                  style: const {'display': 'flex', 'background-color': 'rgb(255, 0, 0)'},
                  kids: [
                    _el(
                      'span',
                      id: 'f0',
                      style: const {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
                      text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                      kids: ['W WW'],
                    ),
                    _el(
                      'span',
                      id: 'f1',
                      style: const {'display': 'block', 'flex-grow': '6', 'flex-basis': '0px', 'min-width': '0px'},
                      text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                      kids: ['X'],
                    ),
                  ],
                ),
                _el(
                  'span',
                  id: 'footer',
                  style: const {
                    'display': 'block',
                    'background-color': 'rgb(0, 0, 255)',
                    'height': '40px',
                    'margin-top': 'auto',
                  },
                  text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                  kids: ['X'],
                ),
              ],
            ),
          ],
        ),
        id: 'flexb_col_screen',
        width: 390,
        height: 844,
      );

      final htmlPctPage = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'wrap',
              style: const {'display': 'block', 'padding-left': '64px'},
              kids: [
                _el(
                  'div',
                  id: 'bar',
                  style: const {
                    'display': 'flex',
                    'height': '56px',
                    'width': '50%',
                    'justify-content': 'flex-end',
                    'align-items': 'center',
                  },
                  kids: [
                    _el(
                      'span',
                      id: 'buy',
                      style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)', 'min-width': '180px'},
                      text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                      kids: ['Buy'],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        id: 'htmlpct_screen',
        width: 390,
        height: 844,
      );

      final htmlDynRects = [
        for (var i = 0; i < 8; i++) '<rect x="${(2 + i) * 100}%" width="50%" height="80" fill="#00aa33"/>',
      ].join();
      final dynModRects = [
        for (var i = 0; i < 6; i++) '<rect x="${(2 + (i % 3)) * 100}%" y="${i * 20}" width="50%" height="15" fill="#00aa33"/>',
      ].join();
      final dynDivRects = [
        for (var i = 0; i < 6; i++) '<rect x="${(2 + (i ~/ 2)) * 100}%" y="${i * 20}" width="50%" height="15" fill="#00aa33"/>',
      ].join();

      final pages = <Page>[
        svgPage(
          'fraction_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="10 0 8 8"><path d="M10.5.999999L10 7L17 7Z" fill="red"/></svg>',
        ),
        svgPage(
          'adjacent_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><path fill="red" d="M.5.999999L.5 7L7 7Z"/></svg>',
        ),
        svgPage(
          'decimal_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs><linearGradient id="grad1.123456"><stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient></defs><rect width="100" height="100" fill="url(#grad1.123456)"/></svg>',
        ),
        svgPage(
          'decimalclip_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs><clipPath id="clip1.123456"><rect width="25" height="50"/></clipPath></defs><rect width="100" height="100" fill="red" clip-path="url(#clip1.123456)"/></svg>',
        ),
        svgPage(
          'opacityreal_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g fill="red" fill-opacity="0.5" stroke="blue" stroke-opacity="0.25" stroke-width="20"><rect width="100" height="100" fill="red" stroke="blue" stroke-opacity="0.25"/></g></svg>',
        ),
        svgPage(
          'opacity_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g fill="red" fill-opacity="0.5"><rect width="100" height="100" fill="red" fill-opacity="0.5"/></g></svg>',
        ),
        svgPage(
          'opacitystyle_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g style="fill:red;fill-opacity:0.5"><rect width="100" height="100" fill="red" fill-opacity="0.5"/></g></svg>',
        ),
        svgPage(
          'precision_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0.001 0 0.0005 0.0005"><rect x="0.001249" y="0" width="0.000251" height="0.0005" fill="red"/></svg>',
        ),
        svgPage(
          'scale_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g transform="scale(0.001249)"><rect width="40000" height="80000" fill="red"/></g></svg>',
        ),
        svgPage(
          'dynamic_screen',
          '<svg xmlns="http://www.w3.org/2000/svg">$dynamicGroups</svg>',
          w: '100%',
          h: '160px',
        ),
        makeGapReal('gapreal_screen', 'WWWWW WWWWW WWWWW'),
        makeGapReal('gapreal_short_screen', 'A long text bla hello'),
        navWrapPage,
        gapGrowMaxPage,
        makeAlignBadge('aligne_screen', barW: '320px', minW: '330px'),
        makeAlignBadge('alignh_screen', barW: '320px', minW: '120px', height: '80px'),
        makeAlignBadge('large_screen', barW: '150px', minW: '120px'),
        // Re-Audit #2 live Flutter screens:
        makeAutoColRepro('htmlcap_screen', colExtra: const {'max-width': '100px'}),
        makeAutoColRepro('htmlchildcap_screen', titleExtra: const {'max-width': '100px'}),
        makeAutoColRepro('htmlfrac_screen', colExtra: const {'width': '30%'}),
        makeAutoColRepro('htmltrack_screen', textExtra: const {'letter-spacing': '10px'}),
        makeAutoColRepro(
          'htmlnow_screen',
          text: 'Hi',
          titleExtra: const {'min-height': '80px'},
          textExtra: const {'white-space': 'nowrap'},
        ),
        makeAutoColRepro(
          'htmlpre_screen',
          text: 'A\nB\nC',
          textExtra: const {'white-space': 'pre'},
        ),
        htmlPctPage,
        svgPage(
          'htmldyn_screen',
          '<svg xmlns="http://www.w3.org/2000/svg"><g transform="scale(0.1 1)">$htmlDynRects</g></svg>',
          w: '100%',
          h: '160px',
        ),
        svgPage(
          'dynmod_screen',
          '<svg xmlns="http://www.w3.org/2000/svg"><g transform="scale(0.1 1)">$dynModRects</g></svg>',
          w: '100%',
          h: '160px',
        ),
        svgPage(
          'dyndiv_screen',
          '<svg xmlns="http://www.w3.org/2000/svg"><g transform="scale(0.1 1)">$dynDivRects</g></svg>',
          w: '100%',
          h: '160px',
        ),
        svgPage(
          'hexstroke_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g stroke="#f00" style="stroke:blue" opacity="0.5" stroke-width="20"><rect width="100" height="100" stroke="#f00"/></g></svg>',
        ),
        svgPage(
          'smallstroke_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 0.000002 0.000002"><g stroke="red" stroke-width="0.0000001"><rect width="0.000002" height="0.000002" stroke-width="0.0000004"/></g></svg>',
        ),
        svgPage(
          'floatgeo_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="1 0 0.000000002 0.000000002"><rect x="1.0000000009" width="0.000000001" height="0.000000002" fill="red"/></svg>',
        ),
        svgPage(
          'tinysvg_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0.00000001 0 0.000000000002 0.000000000002"><rect x="0.0000000100009" width="0.000000000001" height="0.000000000002" fill="red"/></svg>',
        ),
        // Re-Audit #3 live Flutter screens:
        makeAutoColRepro('capped_screen', text: 'Hi', colExtra: const {'max-height': '65px'}),
        makeAutoColRepro('narrowhtml_screen', rootExtra: const {'width': '100px'}),
        makeAlignRootRepro('alignroot_px_screen', '100px'),
        makeAlignRootRepro('alignroot_pct_screen', '30%'),
        gridColPage,
        flexbColPage,
        makeAutoColRepro(
          'fluid_col_screen',
          text: 'Hi',
          titleExtra: const {'font-size': 'clamp(20px, 5vw, 64px)'},
          textExtra: const {'font-size': '20px'},
        ),
        makeAutoColRepro('fluidheight_screen', text: 'Hi', colExtra: const {'height': '25vh'}),
        makeAutoColRepro(
          'prelong_screen',
          text: List.filled(110, 'A').join('\n'),
          colExtra: const {'height': '2700px'},
          textExtra: const {'white-space': 'pre'},
        ),
        // Re-Audit #4 live Flutter screens (all 8 findings: inline-span grid, fixed grid rows,
        // single flex/grid item margins, shrinking flex sibling width/min-width/grow-basis,
        // parent-shrunk fixed-height column, nested column flex-basis, and aspect-ratio + padding):
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'span',
                    id: 'g',
                    style: const {
                      'display': 'grid',
                      'grid-template-columns': '50px 1fr',
                      'background-color': 'rgb(255, 0, 0)',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                    kids: [
                      // Reader leaves span display unspecified (inline default).
                      _el(
                        'span',
                        id: 'g0',
                        style: const {},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['W WW'],
                      ),
                      _el(
                        'span',
                        id: 'g1',
                        style: const {},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['X'],
                      ),
                    ],
                  ),
                  _el(
                    'span',
                    id: 'footer',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'grid_inline_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'div',
                    id: 'g',
                    style: const {
                      'display': 'grid',
                      'grid-template-columns': '1fr 1fr',
                      'grid-template-rows': '80px',
                      'background-color': 'rgb(255, 0, 0)',
                    },
                    kids: [
                      _el('div', id: 'c0', style: const {'display': 'block', 'height': '20px'}),
                      _el('div', id: 'c1', style: const {'display': 'block', 'height': '20px'}),
                    ],
                  ),
                  _el(
                    'span',
                    id: 'footer',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'gridfixedrowblock_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'width': '320px',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'div',
                    id: 'title',
                    style: const {'display': 'flex', 'background-color': 'rgb(255, 0, 0)'},
                    kids: [
                      _el(
                        'span',
                        id: 'inner',
                        style: const {'display': 'block', 'margin-left': '260px', 'min-width': '0px'},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['W WW'],
                      ),
                    ],
                  ),
                  _el(
                    'span',
                    id: 'footer',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'marginrow_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'width': '320px',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'div',
                    id: 'title',
                    style: const {
                      'display': 'grid',
                      'grid-template-columns': '1fr',
                      'background-color': 'rgb(255, 0, 0)',
                    },
                    kids: [
                      _el(
                        'span',
                        id: 'inner',
                        style: const {'display': 'block', 'margin-left': '260px', 'min-width': '0px'},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['W WW'],
                      ),
                    ],
                  ),
                  _el(
                    'span',
                    id: 'footer',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'margingrid_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'width': '320px'},
                kids: [
                  _el('div', id: 'sib', style: const {'display': 'block', 'width': '240px', 'flex-shrink': '0'}),
                  _el(
                    'div',
                    id: 'col',
                    style: const {
                      'display': 'flex',
                      'flex-direction': 'column',
                      'width': '320px',
                      'min-width': '0px',
                      'height': '100px',
                      'row-gap': '16px',
                      'justify-content': 'space-between',
                    },
                    kids: [
                      _el(
                        'span',
                        id: 't',
                        style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)'},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['WWWW WWWW'],
                      ),
                      _el(
                        'span',
                        id: 'f',
                        style: const {
                          'display': 'block',
                          'background-color': 'rgb(0, 0, 255)',
                          'height': '40px',
                          'margin-top': 'auto',
                        },
                        text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                        kids: ['X'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          id: 'colsibwidthfixed_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'width': '320px'},
                kids: [
                  _el('div', id: 'sib', style: const {'display': 'block', 'width': '240px', 'flex-shrink': '0'}),
                  _el(
                    'div',
                    id: 'bar',
                    style: const {
                      'display': 'flex',
                      'width': '320px',
                      'min-width': '0px',
                      'height': '56px',
                      'justify-content': 'flex-end',
                      'align-items': 'center',
                    },
                    kids: [
                      _el(
                        'span',
                        id: 'buy',
                        style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)', 'min-width': '180px'},
                        text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['Buy'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          id: 'alignsibwidthfixed_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'width': '320px'},
                kids: [
                  _el(
                    'div',
                    id: 'sib',
                    style: const {'display': 'block', 'flex-grow': '6', 'flex-basis': '0px', 'min-width': '0px'},
                  ),
                  _el(
                    'div',
                    id: 'col',
                    style: const {
                      'display': 'flex',
                      'flex-direction': 'column',
                      'flex-grow': '1',
                      'flex-basis': '0px',
                      'min-width': '0px',
                      'height': '100px',
                      'row-gap': '16px',
                      'justify-content': 'space-between',
                    },
                    kids: [
                      _el(
                        'span',
                        id: 't',
                        style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)'},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['WWWW WWWW'],
                      ),
                      _el(
                        'span',
                        id: 'f',
                        style: const {
                          'display': 'block',
                          'background-color': 'rgb(0, 0, 255)',
                          'height': '40px',
                          'margin-top': 'auto',
                        },
                        text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                        kids: ['X'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          id: 'colsibgrowbasis_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'width': '320px'},
                kids: [
                  _el('div', id: 'sib', style: const {'display': 'block', 'width': '10px', 'min-width': '240px'}),
                  _el(
                    'div',
                    id: 'col',
                    style: const {
                      'display': 'flex',
                      'flex-direction': 'column',
                      'flex-grow': '1',
                      'min-width': '0px',
                      'height': '100px',
                      'row-gap': '16px',
                      'justify-content': 'space-between',
                    },
                    kids: [
                      _el(
                        'span',
                        id: 't',
                        style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)'},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['WWWW WWWW'],
                      ),
                      _el(
                        'span',
                        id: 'f',
                        style: const {
                          'display': 'block',
                          'background-color': 'rgb(0, 0, 255)',
                          'height': '40px',
                          'margin-top': 'auto',
                        },
                        text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                        kids: ['X'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          id: 'colsibminauto_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'width': '320px'},
                kids: [
                  _el('div', id: 'sib', style: const {'display': 'block', 'width': '10px', 'min-width': '240px'}),
                  _el(
                    'div',
                    id: 'bar',
                    style: const {
                      'display': 'flex',
                      'flex-grow': '1',
                      'min-width': '0px',
                      'height': '56px',
                      'justify-content': 'flex-end',
                      'align-items': 'center',
                    },
                    kids: [
                      _el(
                        'span',
                        id: 'buy',
                        style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)', 'min-width': '180px'},
                        text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['Buy'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          id: 'alignsibminauto_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'flex', 'flex-direction': 'column', 'height': '65px'},
            kids: [
              _el(
                'div',
                id: 'col',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'flex-grow': '1',
                  'flex-shrink': '1',
                  'flex-basis': '0px',
                  'min-height': '0px',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'span',
                    id: 't',
                    style: const {'display': 'block', 'background-color': 'rgb(255, 0, 0)'},
                    text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                    kids: ['Hi'],
                  ),
                  _el(
                    'span',
                    id: 'f',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'basisflex_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'div',
                    id: 'inner_col',
                    style: const {'display': 'flex', 'flex-direction': 'column', 'background-color': 'rgb(255, 0, 0)'},
                    kids: [
                      _el(
                        'span',
                        id: 'b',
                        style: const {'display': 'block', 'flex-basis': '80px'},
                        text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                        kids: ['Hi'],
                      ),
                    ],
                  ),
                  _el(
                    'span',
                    id: 'f',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'basiscol_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el('div', id: 'ar', style: const {'display': 'block', 'aspect-ratio': '10 / 1', 'background-color': 'rgb(255, 0, 0)'}),
                  _el(
                    'span',
                    id: 'f',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'aspect_screen',
          width: 390,
          height: 844,
        ),
        _makePage(
          _el(
            'div',
            id: 'root',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'bar',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'height': '100px',
                  'row-gap': '16px',
                  'justify-content': 'space-between',
                },
                kids: [
                  _el(
                    'div',
                    id: 'ar',
                    style: const {
                      'display': 'block',
                      'aspect-ratio': '10 / 1',
                      'padding-top': '15px',
                      'padding-bottom': '15px',
                      'padding-left': '15px',
                      'padding-right': '15px',
                      'background-color': 'rgb(255, 0, 0)',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '22px', 'color': 'rgb(0, 0, 0)'},
                    kids: ['Hi'],
                  ),
                  _el(
                    'span',
                    id: 'f',
                    style: const {
                      'display': 'block',
                      'background-color': 'rgb(0, 0, 255)',
                      'height': '40px',
                      'margin-top': 'auto',
                    },
                    text: const {'font-family': 'Arial', 'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                    kids: ['X'],
                  ),
                ],
              ),
            ],
          ),
          id: 'aspectpad_screen',
          width: 390,
          height: 844,
        ),
        // Re-Audit #5 live Flutter screens:
        svgPage(
          'reusefill1_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
          '<g fill="#f00"><g id="target"><rect fill="#f00" x="10" y="10" width="30" height="80"/></g></g>'
          '<use href="#target" x="50" fill="blue"/></svg>',
        ),
        svgPage(
          'reusestroke1_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
          '<g stroke="#f00"><g id="target"><rect fill="none" stroke="#f00" stroke-width="12" x="15" y="15" width="20" height="70"/></g></g>'
          '<use href="#target" x="50" stroke="blue"/></svg>',
        ),
        svgPage(
          'reusestrokewidth1_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
          '<g stroke="red" stroke-width="4"><g id="target"><rect fill="none" stroke="red" stroke-width="4" x="15" y="15" width="20" height="70"/></g></g>'
          '<use href="#target" x="50" stroke-width="12"/></svg>',
        ),
        svgPage(
          'reusegroupattr_screen',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
          '<g fill="#f00"><rect fill="#f00" x="0" y="0" width="5" height="5"/>'
          '<g id="target" fill="#f00"><rect x="10" y="10" width="30" height="80"/></g></g>'
          '<use href="#target" x="50" fill="blue"/></svg>',
        ),
        for (final (id, align, fs) in const [
          ('cole_end_screen', 'flex-end', '14px'),
          ('cole_center_screen', 'center', '14px'),
          ('cole16_screen', 'flex-end', '16px'),
        ])
          _makePage(
            _el(
              'div',
              id: 'root',
              style: const {'display': 'block'},
              kids: [
                _el(
                  'div',
                  id: 'col',
                  style: {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'align-items': align,
                    'width': '320px',
                  },
                  kids: [
                    _el(
                      'div',
                      id: 'nav',
                      style: const {'display': 'flex', 'column-gap': '8px', 'align-items': 'center'},
                      kids: [
                        for (final (i, lbl) in ['Overview', 'Analytics', 'Billing', 'Settings'].indexed)
                          _el(
                            'span',
                            id: 'n$i',
                            style: const {'display': 'block'},
                            text: {'font-family': 'Arial', 'font-size': fs, 'color': 'rgb(0, 0, 0)'},
                            kids: [lbl],
                          ),
                      ],
                    ),
                    _el(
                      'div',
                      id: 'done',
                      style: const {'display': 'block'},
                      text: {'font-family': 'Arial', 'font-size': fs, 'color': 'rgb(0, 0, 0)'},
                      kids: ['Done'],
                    ),
                  ],
                ),
              ],
            ),
            id: id,
            width: 390,
            height: 844,
          ),
      ];

      final outDir = Directory.systemTemp.createTempSync('h2f_w4_audit_');
      try {
        writePackage(
          pages,
          outDir.path,
          name: 'wave4_audit_pkg',
          options: const Options(
            plain: true,
            states: true,
            sourceShapeOnly: true,
            splitStyles: true,
            foldRepeats: true,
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

        File('${outDir.path}/test/wave4_runtime_test.dart').writeAsStringSync(r'''
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave4_audit_pkg/wave4_audit_pkg.dart';

Future<({int w, int h, Uint8List rgba})> _captureRgba(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(160, 160),
}) async {
  final key = GlobalKey();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: size, devicePixelRatio: 1.0),
        child: RepaintBoundary(key: key, child: SizedBox(width: size.width, height: size.height, child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final out = await tester.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 1.0);
    try {
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (w: img.width, h: img.height, rgba: data!.buffer.asUint8List());
    } finally {
      img.dispose();
    }
  });
  return out!;
}

int _countNonTransparent(Uint8List rgba) {
  var n = 0;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] > 0) n++;
  }
  return n;
}

void main() {
  final arialFile = File('/System/Library/Fonts/Supplemental/Arial.ttf');
  final hasArial = arialFile.existsSync();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    if (hasArial) {
      final bytes = arialFile.readAsBytesSync();
      final loader = FontLoader('Arial')..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });

  testWidgets('P1 #1: fraction and adjacent compact SVG paths paint full triangles', (tester) async {
    final f = await _captureRgba(tester, const FractionScreen());
    expect(_countNonTransparent(f.rgba), greaterThan(7000));
    final a = await _captureRgba(tester, const AdjacentScreen());
    expect(_countNonTransparent(a.rgba), greaterThan(7000));
  });

  testWidgets('P1 #2: decimal gradient and clipPath IDs stay connected', (tester) async {
    final g = await _captureRgba(tester, const DecimalScreen());
    expect(_countNonTransparent(g.rgba), 25600);
    final c = await _captureRgba(tester, const DecimalclipScreen());
    expect(_countNonTransparent(c.rgba), inInclusiveRange(3100, 3300));
  });

  testWidgets('P2 #7: opacityreal, opacity, and opacitystyle preserve renderer save-layer parity', (tester) async {
    final real = await _captureRgba(tester, const OpacityrealScreen());
    final off = (10 * real.w + 10) * 4;
    // Matches premultiplied RGBA ~(96, 0, 31, 127), not (0, 0, 127, 127).
    expect(real.rgba[off], greaterThan(70));
    expect(real.rgba[off + 2], lessThan(60));
    expect(real.rgba[off + 3], inInclusiveRange(120, 134));

    for (final w in const [OpacityScreen(), OpacitystyleScreen()]) {
      final cap = await _captureRgba(tester, w);
      final mid = (80 * cap.w + 80) * 4;
      expect(cap.rgba[mid + 3], inInclusiveRange(58, 70));
    }
  });

  testWidgets('P2 #8: precision and scale keep small-coordinate SVG geometry intact', (tester) async {
    final prec = await _captureRgba(tester, const PrecisionScreen());
    // x=0.001249..0.001500 inside viewBox 0.001..0.0015 -> right half (~12,850 px, not shifted ~15,360 px).
    expect(_countNonTransparent(prec.rgba), inInclusiveRange(12400, 13400));
    final scl = await _captureRgba(tester, const ScaleScreen());
    // 40000 * 0.001249 = 49.96 in 100-wide viewBox -> ~80px * 160px = ~12,800 px (not 76.8 * 160 = ~12,288).
    expect(_countNonTransparent(scl.rgba), inInclusiveRange(12700, 12950));
  });

  testWidgets('P2 #9: dynamic responsive chart reproduces exact 215.62 at 375px', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(375, 200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: Size(375, 200), devicePixelRatio: 1.0),
          child: DynamicScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pic = tester.widget<SvgPicture>(find.byType(SvgPicture).first);
    final loader = pic.bytesLoader as SvgStringLoader;
    final xml = loader.provideSvg(null);
    expect(xml, contains('x="215.62"'));
    expect(xml, isNot(contains('x="215.63"')));
  });

  testWidgets('P1 #3: auto-margin columns never overflow RenderFlex across widths and text scalers', (tester) async {
    for (final screen in const [GaprealScreen(), GaprealShortScreen()]) {
      for (final w in const [320.0, 375.0, 390.0]) {
        for (final scale in const [1.0, 1.5]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = Size(w, 200);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(size: Size(w, 200), textScaler: TextScaler.linear(scale)),
                child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: screen)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow on $screen at w=$w scale=$scale');
          if (scale == 1.0 && hasArial) {
            final footerRect = tester.getRect(find.text('Footer'));
            expect(footerRect.bottom, lessThanOrEqualTo(100.5));
          }
        }
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('P1 #4: navwrap shrinks/wraps inside 320px under 1.5x text scaling', (tester) async {
    for (final scale in const [1.0, 1.5]) {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 200);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: const Size(320, 200), textScaler: TextScaler.linear(scale)),
            child: const Align(alignment: Alignment.topLeft, child: SizedBox(width: 320, child: NavwrapScreen())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final lastRect = tester.getRect(find.text('Our team'));
      if (hasArial) {
        expect(lastRect.right, lessThanOrEqualTo(320.5), reason: 'Our team pushed offscreen at scale=$scale: $lastRect');
      } else if (scale == 1.0) {
        // Under Ahem 1x, CSS min-content sum of longest words (profile+orders+billing+team + 3*12 gap) is 372px
        // wrapped to 2 lines (28px tall), vs 568px single-line under a rigid OverflowBox Row.
        expect(lastRect.right, closeTo(372.0, 2.0), reason: 'Expected FlexLine min-content wrap under Ahem: $lastRect');
      }
      if (scale > 1.0 || !hasArial) {
        expect(lastRect.height, greaterThan(26.0), reason: 'Expected wrapping at scale=$scale');
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('P1 #5: gapgrowmax respects max-height 60px and space-between justification', (tester) async {
    for (final w in const [320.0, 375.0, 390.0, 1280.0]) {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(w, 300);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(w, 300)),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: const GapgrowmaxScreen())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final blueBoxes = find
          .byWidgetPredicate((widget) => widget is ColoredBox && widget.color == const Color(0xFF0000FF));
      expect(blueBoxes, findsOneWidget);
      final rect = tester.getRect(blueBoxes);
      expect(rect.top, closeTo(180.0, 0.5), reason: 'gapgrowmax blue box top at w=$w');
      expect(rect.height, closeTo(60.0, 0.5), reason: 'gapgrowmax blue box height at w=$w');
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('P1 #6: aligne, alignh, and large do not clamp child min-width, height, or content-box frame', (tester) async {
    Future<Rect> measureRedBadge(Widget screen, {double viewW = 390}) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(viewW, 200);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(viewW, 200)),
            child: Align(alignment: Alignment.topLeft, child: screen),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final red = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFFFF0000));
      expect(red, findsOneWidget);
      return tester.getRect(red);
    }

    final rE = await measureRedBadge(const AligneScreen());
    expect(rE.left, closeTo(-42.0, 0.5));
    expect(rE.right, closeTo(320.0, 0.5));
    expect(rE.width, closeTo(362.0, 0.5));

    final rH = await measureRedBadge(const AlignhScreen());
    expect(rH.top, closeTo(-20.0, 0.5));
    expect(rH.bottom, closeTo(76.0, 0.5));
    expect(rH.height, closeTo(96.0, 0.5));

    if (hasArial) {
      final rL = await measureRedBadge(const LargeScreen());
      expect(rL.width, closeTo(152.0, 0.5));
      expect(rL.height, lessThan(44.0), reason: 'large badge must stay single-line under 1x Arial, got $rL');
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Re-Audit #2 P1 #1 & #2: htmlcap, htmlchildcap, htmlfrac, htmltrack, htmlnow, htmlpre have 0 RenderFlex overflows', (tester) async {
    for (final screen in const [
      HtmlcapScreen(),
      HtmlchildcapScreen(),
      HtmlfracScreen(),
      HtmltrackScreen(),
      HtmlnowScreen(),
      HtmlpreScreen(),
    ]) {
      for (final w in const [320.0, 375.0, 390.0]) {
        for (final scale in const [1.0, 1.5]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = Size(w, 240);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(size: Size(w, 240), textScaler: TextScaler.linear(scale)),
                child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: screen)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow on $screen at w=$w scale=$scale');
        }
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Re-Audit #2 P1 #3: htmlpct does not clamp 180px min-width child inside 128px 50%-wide bar', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: Size(320, 200)),
          child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 320, child: HtmlpctScreen())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final red = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFFFF0000));
    expect(red, findsOneWidget);
    final rect = tester.getRect(red);
    expect(rect.left, closeTo(12.0, 0.5));
    expect(rect.right, closeTo(192.0, 0.5));
    expect(rect.width, closeTo(180.0, 0.5));
  });

  testWidgets('Re-Audit #2 P1 #4: htmldyn, dynmod, and dyndiv parenthesize dynamic coefficients before multiplication', (tester) async {
    Future<String> svgXmlAt320(Widget screen) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 200);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(320, 200), devicePixelRatio: 1.0),
            child: SizedBox(width: 320, height: 160, child: screen),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pic = tester.widget<SvgPicture>(find.byType(SvgPicture).first);
      return (pic.bytesLoader as SvgStringLoader).provideSvg(null);
    }

    final dynXml = await svgXmlAt320(const HtmldynScreen());
    expect(dynXml, contains('x="640.00"'));
    expect(dynXml, contains('x="960.00"'));
    expect(dynXml, contains('x="2880.00"'));
    expect(dynXml, isNot(contains('x="641.00"')));

    final modXml = await svgXmlAt320(const DynmodScreen());
    expect(modXml, contains('x="640.00"'));
    expect(modXml, contains('x="960.00"'));
    expect(modXml, contains('x="1280.00"'));
    expect(modXml, isNot(contains('x="641.00"')));

    final divXml = await svgXmlAt320(const DyndivScreen());
    expect(divXml, contains('x="640.00"'));
    expect(divXml, contains('x="960.00"'));
    expect(divXml, contains('x="1280.00"'));
    expect(divXml, isNot(contains('x="641.00"')));

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Re-Audit #2 P2 #5/#6/#7: hexstroke, smallstroke, floatgeo, and tinysvg render exact pixels', (tester) async {
    final hex = await _captureRgba(tester, const HexstrokeScreen());
    final p10 = (10 * hex.w + 10) * 4;
    // Red stroke wins over group inline style="stroke:blue" -> ~(127, 0, 0, 127).
    expect(hex.rgba[p10], inInclusiveRange(120, 134));
    expect(hex.rgba[p10 + 2], lessThan(10));
    expect(hex.rgba[p10 + 3], inInclusiveRange(120, 134));

    final small = await _captureRgba(tester, const SmallstrokeScreen());
    // 0.0000004 in 0.000002 viewBox -> 32px wide stroke on 160px canvas (16px inward), so (12, 80) is red!
    final s12 = (80 * small.w + 12) * 4;
    expect(small.rgba[s12], greaterThan(200));
    expect(small.rgba[s12 + 3], greaterThan(200));

    for (final screen in const [FloatgeoScreen(), TinysvgScreen()]) {
      final cap = await _captureRgba(tester, screen);
      // Rect sits at x = 0.9 / 2.0 = 45% -> x = 72..152px: left edge (x=20) must be transparent, x=100 must be red!
      final leftPx = (80 * cap.w + 20) * 4;
      final rightPx = (80 * cap.w + 100) * 4;
      expect(cap.rgba[leftPx + 3], 0, reason: '$screen rect shifted left into x=20');
      expect(cap.rgba[rightPx], greaterThan(200), reason: '$screen rect missing at x=100');
      expect(cap.rgba[rightPx + 3], greaterThan(200));
    }
  });

  testWidgets('Re-Audit #3 P1 #1/#2/#3/#4/#5 & P2 #6: capped, narrowhtml, grid, flexb, fluid, fluidheight, prelong have 0 RenderFlex overflows', (tester) async {
    for (final screen in const [
      CappedScreen(),
      NarrowhtmlScreen(),
      GridColScreen(),
      FlexbColScreen(),
      FluidColScreen(),
    ]) {
      for (final w in const [320.0, 375.0, 390.0, 1280.0]) {
        for (final scale in const [1.0, 1.5]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = Size(w, 240);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(size: Size(w, 240), textScaler: TextScaler.linear(scale)),
                child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: screen)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow on $screen at w=$w scale=$scale');
        }
      }
    }

    // P1 #5: 25vh column rendered at 390x320 and 320x320 (25vh = 80px).
    for (final w in const [320.0, 390.0]) {
      for (final scale in const [1.0, 1.5]) {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = Size(w, 320);
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(size: Size(w, 320), textScaler: TextScaler.linear(scale)),
              child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: const FluidheightScreen())),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow on FluidheightScreen at ${w}x320 scale=$scale');
      }
    }

    // P2 #6: 110-line white-space:pre column at height: 2700px.
    for (final scale in const [1.0, 1.5]) {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 2800);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: const Size(390, 2800), textScaler: TextScaler.linear(scale)),
            child: const Align(alignment: Alignment.topLeft, child: SizedBox(width: 390, child: PrelongScreen())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow on PrelongScreen at scale=$scale');
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Re-Audit #3 P1 #2: alignroot (html width 100px and 30%) preserves 180px child min-width without clamping', (tester) async {
    Future<Rect> measureRed(Widget screen, double viewW) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(viewW, 200);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(viewW, 200)),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: viewW, child: screen)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final red = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFFFF0000));
      expect(red, findsOneWidget);
      return tester.getRect(red);
    }

    final rPx = await measureRed(const AlignrootPxScreen(), 390.0);
    expect(rPx.width, closeTo(180.0, 0.5));
    expect(rPx.right, closeTo(100.0, 0.5));
    expect(rPx.left, closeTo(-80.0, 0.5));

    final rPct = await measureRed(const AlignrootPctScreen(), 320.0);
    expect(rPct.width, closeTo(180.0, 0.5));
    expect(rPct.right, closeTo(96.0, 0.5));
    expect(rPct.left, closeTo(-84.0, 0.5));

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Re-Audit #4: all 8 CSS Grid/Flex/basis/aspect-ratio repros have 0 RenderFlex overflows and exact geometry parity', (tester) async {
    Future<void> pumpAt(Widget screen, double w, double scale) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(w, 240);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(w, 240), textScaler: TextScaler.linear(scale)),
            child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: screen)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow on $screen at w=$w scale=$scale');
    }

    final blueFinder = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFF0000FF));
    final redFinder = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFFFF0000));

    for (final screen in const [
      GridInlineScreen(),
      GridfixedrowblockScreen(),
      MarginrowScreen(),
      MargingridScreen(),
      ColsibwidthfixedScreen(),
      ColsibgrowbasisScreen(),
      ColsibminautoScreen(),
      BasisflexScreen(),
      BasiscolScreen(),
      AspectScreen(),
      AspectpadScreen(),
    ]) {
      for (final w in const [320.0, 375.0, 390.0, 1280.0]) {
        for (final scale in const [1.0, 1.5]) {
          await pumpAt(screen, w, scale);
          // Footer follows the title + 16px row-gap with 0 RenderFlex overflow exceptions.
          final red = tester.getRect(redFinder);
          final blue = tester.getRect(blueFinder);
          expect(blue.top, greaterThanOrEqualTo(red.bottom + 15.5), reason: 'Gap broken on $screen at w=$w scale=$scale');
        }
      }
    }

    // Representative geometry parity assertions matching ead8032 at 320px / 1280px:
    // 1. GridInlineScreen: 50px first track wraps `W WW` to 52px under Arial (26px line-height -> footer shrinks
    //    from 40px to 32px inside 100px) and 44px under Ahem (22px line-height -> 44 + 16 + 40 = 100px exact fit).
    await pumpAt(const GridInlineScreen(), 320.0, 1.0);
    if (hasArial) {
      expect(tester.getRect(blueFinder).height, lessThan(39.5));
    }
    expect(tester.getRect(blueFinder).bottom, closeTo(100.0, 0.5));

    // 2. GridfixedrowblockScreen: 80px grid row + 16px gap shrinks footer cleanly inside 100px (red box is 80px tall).
    await pumpAt(const GridfixedrowblockScreen(), 320.0, 1.0);
    expect(tester.getRect(redFinder).height, closeTo(80.0, 0.5));
    expect(tester.getRect(blueFinder).height, lessThan(39.5));

    // 3. BasiscolScreen: nested 80px flex-basis child fills 80px; footer shrinks cleanly.
    await pumpAt(const BasiscolScreen(), 320.0, 1.0);
    expect(tester.getRect(redFinder).height, closeTo(80.0, 0.5));
    expect(tester.getRect(blueFinder).height, lessThan(39.5));

    // 4. BasisflexScreen: 65px flex parent shrinks 100px child; footer shrinks below 40px (23px under Arial 1x).
    await pumpAt(const BasisflexScreen(), 320.0, 1.0);
    expect(tester.getRect(blueFinder).height, lessThan(39.5));
    expect(tester.getRect(blueFinder).bottom, closeTo(65.0, 0.5));

    // 5. AspectScreen at 1280px: 10/1 aspect-ratio red box spans 1280px with 0 overflow exceptions.
    await pumpAt(const AspectScreen(), 1280.0, 1.0);
    expect(tester.getRect(redFinder).width, closeTo(1280.0, 0.5));

    // 6. AlignsibwidthfixedScreen & AlignsibminautoScreen across 320/1280 and 1.0/1.5:
    for (final screen in const [AlignsibwidthfixedScreen(), AlignsibminautoScreen()]) {
      for (final w in const [320.0, 1280.0]) {
        for (final scale in const [1.0, 1.5]) {
          await pumpAt(screen, w, scale);
          final rect = tester.getRect(redFinder);
          expect(rect.width, closeTo(180.0, 0.5), reason: '$screen clamped at w=$w scale=$scale');
          expect(rect.left, closeTo(140.0, 0.5), reason: '$screen flex-end alignment shifted at w=$w scale=$scale');
          expect(rect.right, closeTo(320.0, 0.5));
        }
      }
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Re-Audit #5 P1 #1: <use>-targeted SVG subtrees preserve explicit fill, stroke, and stroke-width overrides', (tester) async {
    // reusefill1: cloned rect at x=60..90 in 100-wide viewBox (96..144px) must stay RED, not blue!
    final fillCap = await _captureRgba(tester, const Reusefill1Screen());
    final f120 = (80 * fillCap.w + 120) * 4;
    expect(fillCap.rgba[f120], 255, reason: 'reusefill1 clone (120,80) R channel must be 255');
    expect(fillCap.rgba[f120 + 2], 0, reason: 'reusefill1 clone (120,80) B channel must be 0 (not inherited blue)');
    expect(fillCap.rgba[f120 + 3], 255);

    // reusestroke1: cloned stroke at left edge x=65 (104px) must stay RED, not blue!
    final strokeCap = await _captureRgba(tester, const Reusestroke1Screen());
    final s104 = (80 * strokeCap.w + 104) * 4;
    expect(strokeCap.rgba[s104], 255, reason: 'reusestroke1 clone stroke must stay red');
    expect(strokeCap.rgba[s104 + 2], 0);
    expect(strokeCap.rgba[s104 + 3], 255);

    // reusestrokewidth1: stroke-width=4 kept (not widened to 12), so pixel (97,80) stays transparent!
    // (Left stroke center is x=65 -> 104px; width=4 covers 100.8..107.2, width=12 covers 94.4..113.6.)
    final swCap = await _captureRgba(tester, const Reusestrokewidth1Screen());
    final sw97 = (80 * swCap.w + 97) * 4;
    expect(swCap.rgba[sw97 + 3], 0, reason: 'reusestrokewidth1 (97,80) must be transparent (stroke-width=4, not 12)');
    final sw104 = (80 * swCap.w + 104) * 4;
    expect(swCap.rgba[sw104], 255);
    expect(swCap.rgba[sw104 + 3], 255);

    // reusegroupattr: explicit fill="#f00" on referenced <g id="target"> preserves red in clone.
    final grpCap = await _captureRgba(tester, const ReusegroupattrScreen());
    final g120 = (80 * grpCap.w + 120) * 4;
    expect(grpCap.rgba[g120], 255);
    expect(grpCap.rgba[g120 + 2], 0);
    expect(grpCap.rgba[g120 + 3], 255);
  });

  testWidgets('Re-Audit #5 P1 #2: end-aligned and center-aligned columns keep nested nav row inside 320px under Ahem and Arial 1.5x', (tester) async {
    for (final screen in const [ColeEndScreen(), ColeCenterScreen(), Cole16Screen()]) {
      for (final w in const [320.0, 375.0, 390.0, 1280.0]) {
        for (final scale in const [1.0, 1.5]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = Size(w, 200);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(size: Size(w, 200), textScaler: TextScaler.linear(scale)),
                child: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: screen)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Exception on $screen at w=$w scale=$scale');
          final settingsRect = tester.getRect(find.text('Settings'));
          if (screen is ColeEndScreen || screen is Cole16Screen) {
            expect(
              settingsRect.right,
              lessThanOrEqualTo(320.5),
              reason: 'Settings pushed outside 320px on $screen at w=$w scale=$scale (hasArial=$hasArial): $settingsRect',
            );
          } else {
            // ColeCenterScreen: centered in 320px -> must remain symmetric around x=160 (right <= 320.5 when fits/wraps).
            final overviewRect = tester.getRect(find.text('Overview'));
            expect(
              (overviewRect.left + settingsRect.right) / 2.0,
              closeTo(160.0, 2.0),
              reason: 'ColeCenterScreen shifted off center at w=$w scale=$scale: left=${overviewRect.left}, right=${settingsRect.right}',
            );
          }
        }
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
''');

        final run = await Process.run(
          'flutter',
          ['test', '--no-pub', '-r', 'expanded', 'test/wave4_runtime_test.dart'],
          workingDirectory: outDir.path,
        );
        expect(run.exitCode, 0, reason: 'Live Flutter audit repro test failed:\n${run.stdout}\n${run.stderr}');
      } finally {
        if (outDir.existsSync()) outDir.deleteSync(recursive: true);
      }
    });

    test('resolves <use href="#id"> pointing to nested <defs><svg id="..."> with viewBox scaling', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_use_svg_');
      try {
        for (final targetAttrs in ['width="0" height="0" viewBox="0 0 30 30"', 'viewBox="0 0 30 30"', 'width="45" height="45" viewBox="0 0 30 30"']) {
          final svg =
              '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><defs><svg id="gem" $targetAttrs><rect width="25" height="25" fill="rgb(0, 0, 0)"/></svg></defs><use href="#gem" width="45" height="45"/></svg>';
          final root = _el(
            'div',
            id: 'root',
            style: const {'display': 'block', 'width': '100px', 'height': '100px'},
            kids: [
              _el('svg', id: 'pic', style: const {'display': 'block', 'width': '45px', 'height': '45px'}, svg: svg),
            ],
          );
          final emitted = emitPages(
            [_makePage(root, id: 'use_svg')],
            tmp.path,
            const Options(plain: true, states: false),
          );
          final code = emitted.files.map((p) => File(p).readAsStringSync()).join('\n');
          expect(code, isNot(contains('<use ')));
          expect(code, contains('scale(1.5)'));
          expect(code, contains('<rect'));
        }
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('materializes default 300x150 dimensions on viewBox-less <svg> missing width/height', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_svg_default_dims_');
      try {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '390px', 'height': '200px'},
          kids: [
            _el(
              'svg',
              id: 'unsized',
              style: const {'display': 'block'},
              svg: '<svg xmlns="http://www.w3.org/2000/svg"><rect width="25" height="25" fill="#f00"/></svg>',
            ),
            _el(
              'svg',
              id: 'wfull',
              style: const {'display': 'block', 'width': '100%'},
              svg: '<svg height="45" xmlns="http://www.w3.org/2000/svg"><rect width="25" height="25" fill="#f00"/></svg>',
            ),
          ],
        );
        final emitted = emitPages(
          [_makePage(root, id: 'default_dims')],
          tmp.path,
          const Options(plain: true, states: false),
        );
        final code = emitted.files.map((p) => File(p).readAsStringSync()).join('\n');
        expect(code, contains('width="300" height="150"'));
        expect(code, contains('width="390" height="45"'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('normalizes width="auto" on viewBox-less <svg>, drops hidden <use>/target, and clips nested <svg> viewport', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_svg_r13_');
      try {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '390px', 'height': '200px'},
          kids: [
            _el(
              'svg',
              id: 'autoW',
              style: const {'display': 'block'},
              svg: '<svg xmlns="http://www.w3.org/2000/svg" width="auto" height="45"><rect width="25" height="25" fill="#f00"/></svg>',
            ),
            _el(
              'svg',
              id: 'hiddenUse',
              style: const {'display': 'block', 'width': '45px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><defs><svg id="gem" viewBox="0 0 45 45"><rect width="25" height="25" fill="red"/></svg></defs><use href="#gem" width="45" height="45" display="none"/><rect x="30" y="10" width="8" height="11" fill="blue"/></svg>',
            ),
            _el(
              'svg',
              id: 'clippedUse',
              style: const {'display': 'block', 'width': '100px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="45"><defs><svg id="gem2" viewBox="0 0 45 45"><rect x="48" width="25" height="25" fill="red"/></svg></defs><use href="#gem2" width="45" height="45"/><rect x="30" y="10" width="8" height="11" fill="blue"/></svg>',
            ),
            _el(
              'svg',
              id: 'bareUse',
              style: const {'display': 'block', 'width': '45px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><defs><svg id="bare"><rect width="25" height="25" fill="red"/></svg></defs><use href="#bare" width="45" height="45"/></svg>',
            ),
          ],
        );
        final emitted = emitPages(
          [_makePage(root, id: 'r13_svg')],
          tmp.path,
          const Options(plain: true, states: false),
        );
        final code = emitted.files.map((p) => File(p).readAsStringSync()).join('\n');
        expect(code, isNot(contains('width="auto"')));
        expect(code, contains('width="300" height="45"'));
        expect(code, contains('clip-path="url(#'));
        expect(code, isNot(contains('<defs><svg')));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('resolves <use> in outer viewBox user units, preserves direct nested <svg>, enforces per-node visibility, and forwards target paint', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_svg_r14_');
      try {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '390px', 'height': '600px'},
          kids: [
            _el(
              'svg',
              id: 'vbSmallPct',
              style: const {'display': 'block', 'width': '180px', 'height': '180px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="180" height="180" viewBox="0 0 45 45"><defs><svg id="gem1" viewBox="0 0 45 45"><rect x="15" y="15" width="25" height="25" fill="red"/></svg></defs><use href="#gem1" width="100%" height="100%"/></svg>',
            ),
            _el(
              'svg',
              id: 'directHidden',
              style: const {'display': 'block', 'width': '45px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><svg id="gem2" viewBox="0 0 45 45"><rect width="25" height="25" fill="red"/></svg><use href="#gem2" display="none"/></svg>',
            ),
            _el(
              'svg',
              id: 'visTgtOverride',
              style: const {'display': 'block', 'width': '45px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><defs><svg id="gem3" viewBox="0 0 45 45" visibility="visible"><rect width="25" height="25" fill="red"/></svg></defs><use href="#gem3" visibility="hidden"/></svg>',
            ),
            _el(
              'svg',
              id: 'visMixedStyle',
              style: const {'display': 'block', 'width': '45px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><defs><svg id="gem4" viewBox="0 0 45 45"><rect width="25" height="25" fill="red"/><g style="visibility:visible"><rect x="30" y="10" width="8" height="11" fill="blue"/></g></svg></defs><use href="#gem4" visibility="hidden"/></svg>',
            ),
            _el(
              'svg',
              id: 'targetBlack',
              style: const {'display': 'block', 'width': '45px', 'height': '45px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="45" height="45"><defs><svg id="gem5" viewBox="0 0 45 45" style="fill:black"><rect width="25" height="25"/></svg></defs><use href="#gem5" fill="none"/></svg>',
            ),
          ],
        );
        final emitted = emitPages(
          [_makePage(root, id: 'r14_svg')],
          tmp.path,
          const Options(plain: true, states: false),
        );
        final code = emitted.files.map((p) => File(p).readAsStringSync()).join('\n');
        // vbSmallPct: clip in user units (45x45), NOT physical 180x180 and no bogus scale(4).
        expect(code, isNot(contains('scale(4)')));
        expect(code, isNot(contains('<rect width="180" height="180"/>')));
        // directHidden: direct nested <svg> outside <defs> is preserved and flattened into a clipped <g> (not dropped).
        expect(code, isNot(contains('<svg viewBox="0 0 45 45">')));
        expect(code, contains('<g clip-path="url(#a)"><rect width="25" height="25" fill="red"/></g>'));
        // visTgtOverride: target visibility="visible" survives <use visibility="hidden">.
        expect(code, contains('<rect width="25" height="25" fill="red"/>'));
        // visMixedStyle: unstyled red sibling gets visibility="hidden", blue inside style="visibility:visible" stays visible.
        expect(code, contains('<rect width="25" height="25" fill="red" visibility="hidden"/>'));
        expect(code, contains('<rect x="30" y="10" width="8" height="11" fill="blue"/>'));
        // targetBlack: target's fill="black" wraps inner rect inside <use fill="none">.
        expect(code, contains('<g fill="none"><g fill="black"><rect width="25" height="25"/></g></g>'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('applies target clip-path inside the viewBox transform for <use> and direct nested <svg>', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_svg_r15_');
      try {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '390px', 'height': '300px'},
          kids: [
            _el(
              'svg',
              id: 'useScaledClip',
              style: const {'display': 'block', 'width': '90px', 'height': '90px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="90" height="90"><defs><clipPath id="cp"><rect x="15" y="15" width="10" height="10"/></clipPath><svg id="gem" viewBox="0 0 45 45" clip-path="url(#cp)"><rect x="15" y="15" width="10" height="10" fill="red"/></svg></defs><use href="#gem" width="90" height="90"/></svg>',
            ),
            _el(
              'svg',
              id: 'directScaledClip',
              style: const {'display': 'block', 'width': '90px', 'height': '90px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="90" height="90"><defs><clipPath id="cp2"><rect x="15" y="15" width="10" height="10"/></clipPath></defs><svg viewBox="0 0 45 45" clip-path="url(#cp2)"><rect x="15" y="15" width="10" height="10" fill="red"/></svg></svg>',
            ),
          ],
        );
        final emitted = emitPages(
          [_makePage(root, id: 'r15_svg')],
          tmp.path,
          const Options(plain: true, states: false),
        );
        final code = emitted.files.map((p) => File(p).readAsStringSync()).join('\n');
        // Both <use> target clip and direct nested <svg> clip MUST nest INSIDE `transform="scale(2)"`.
        expect(code, contains('<g transform="scale(2)"><g clip-path="url(#'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('skips single-use <symbol> viewBox hoisting when <use> has clip-path so outer clip stays in parent units', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_svg_r16_');
      try {
        final root = _el(
          'div',
          id: 'root',
          style: const {'display': 'block', 'width': '390px', 'height': '200px'},
          kids: [
            _el(
              'svg',
              id: 'hoistClip',
              style: const {'display': 'block', 'width': '90px', 'height': '90px'},
              svg:
                  '<svg xmlns="http://www.w3.org/2000/svg" width="90" height="90"><defs><clipPath id="cp"><rect x="15" y="15" width="10" height="10"/></clipPath><clipPath id="outside"><rect x="30" y="30" width="20" height="20"/></clipPath><symbol id="gem" viewBox="0 0 45 45" clip-path="url(#cp)"><rect x="15" y="15" width="10" height="10" fill="red"/></symbol></defs><use href="#gem" clip-path="url(#outside)"/></svg>',
            ),
          ],
        );
        final emitted = emitPages(
          [_makePage(root, id: 'r16_svg')],
          tmp.path,
          const Options(plain: true, states: false),
        );
        final code = emitted.files.map((p) => File(p).readAsStringSync()).join('\n');
        // Must NOT hoist viewBox="0 0 45 45" onto the 90x90 outer <svg>; outer clip wraps scale(2) which wraps target clip.
        expect(code, isNot(contains('<svg viewBox="0 0 45 45"')));
        expect(code, contains('<g clip-path="url(#c)"><g clip-path="url(#a)"><g transform="scale(2)"><g clip-path="url(#b)">'));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });
  });
}
