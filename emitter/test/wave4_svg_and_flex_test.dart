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
        '<path d="M130 63Q184.60000000000002 60 239 63L13.0000001.5" '
        'opacity="0.6699999999999999" stroke="#111" stroke-width="1.0000001e-2" fill="none"/>'
        '<circle cx="50" cy="50" r="0.000001" fill="#222"/>'
        '</svg>',
      );
      expect(out, contains('Q184.6 60 239 63'));
      expect(out, contains('L13 .5'));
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
      // Default opacity="1", font-weight="400", letter-spacing="normal", and inherited tspan font attrs stripped.
      expect(out, isNot(contains('opacity="1"')));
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

    test('promotes auto-margin vertical FlexLine to Column + Spacer and min-height overflow:hidden to Column', () {
      final root = _el(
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
          _el(
            'div',
            id: 'min_h_clipped_col',
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'justify-content': 'space-between',
              'min-height': '232px',
              'overflow-x': 'hidden',
              'overflow-y': 'hidden',
            },
            kids: [
              _el(
                'div',
                id: 'c_top',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Top'],
              ),
              _el(
                'div',
                id: 'c_bot',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                kids: ['Bottom'],
              ),
            ],
          ),
        ],
      );
      final code = (Emitter(_makePage(root, id: 'vert_col'), Tokens(), options: const Options(plain: true))..lower())
          .render();
      expect(code, contains('Spacer('));
      expect(code, contains('Column('));
      expect(code, isNot(contains('FlexLine(')));
    });

    test('promotes auto-width single-child flex container to Align instead of FlexLine', () {
      // Single-child auto-width flex row inside a responsive bar (same pattern as a
      // single button aligned end on mobile / start on desktop inside a constrained bar).
      final root = _el(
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
      final code = (Emitter(_makePage(root, id: 'single_align'), Tokens(), options: const Options(plain: true))
            ..lower())
          .render();
      expect(code, contains('Align('));
      expect(code, contains('centerRight'));
      expect(code, isNot(contains('FlexLine(')));
    });

    test('elides empty FlexCell(child:) and TrackCell(child:) while preserving FlexCell(frame:)', () {
      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'block', 'width': '400px'},
        kids: [
          // Reversed flex row forces FlexLine; child 0 has no props (empty FlexCell), child 1 has padding (frame).
          _el(
            'div',
            id: 'rev_flex',
            style: const {'display': 'flex', 'flex-direction': 'row-reverse'},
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
}
