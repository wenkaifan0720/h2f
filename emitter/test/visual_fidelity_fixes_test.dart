/// Unit tests for SVG sprite `<use>`, SVG `<textPath>`, `vmax`/`vmin` + `clip-path: inset()`,
/// and CSS Text Decoration 3 (`underline` / `line-through` / `overline`).
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  String? svg,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (svg != null) 'svg': svg,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

String _emit(Map<String, dynamic> root, {Options options = const Options(referenceOnly: true, sourceShapeOnly: true, states: false)}) {
  final page = Page.fromJson(
    {
      'viewport': {'width': 1440, 'height': 900},
      'fonts': const [],
      'root': root,
    },
    id: 'demo',
  );
  final tokens = Tokens();
  final em = Emitter(page, tokens, options: options);
  em.lower();
  em.render();
  tokens.frozen = true;
  return em.render();
}

void main() {
  group('Visual fidelity fixes', () {
    test('inlines cross-SVG <use href="#symbol"> sprite sheet with viewBox and currentColor', () {
      final root = _el(
        'body',
        id: 'e0',
        style: const {'display': 'block', 'color': 'rgb(243, 239, 230)'},
        kids: [
          _el(
            'svg',
            id: 'e1',
            style: const {'display': 'block', 'width': '0px', 'height': '0px', 'position': 'absolute'},
            svg: '<svg width="0" height="0" xmlns="http://www.w3.org/2000/svg">'
                '<symbol id="i-arrow" viewBox="0 0 24 24">'
                '<path d="M5 12h14M13 6l6 6-6 6" fill="none" stroke="currentColor" stroke-width="1.8"></path>'
                '</symbol></svg>',
          ),
          _el(
            'a',
            id: 'e2',
            style: const {'display': 'inline-flex', 'color': 'rgb(243, 239, 230)'},
            text: const {'color': 'rgb(243, 239, 230)', 'font-size': '16px'},
            kids: [
              'See our work',
              _el(
                'svg',
                id: 'e3',
                style: const {'display': 'block', 'width': '18px', 'height': '18px'},
                svg: '<svg xmlns="http://www.w3.org/2000/svg">'
                    '<use href="#i-arrow" fill="rgb(0, 0, 0)" stroke="none"></use>'
                    '</svg>',
              ),
            ],
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('viewBox="0 0 24 24"'));
      expect(dart, contains('M5 12h14M13 6l6 6-6 6'));
      expect(dart, contains('SvgTheme(currentColor: Color(0xFFF3EFE6))'));
      expect(dart, isNot(contains('<use ')));
    });

    test('expands SVG <textPath> along circular arc into rotated per-character <text> nodes', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'svg',
            id: 'e1',
            style: const {'display': 'block', 'width': '120px', 'height': '120px'},
            svg: '<svg viewBox="0 0 200 200" xmlns="http://www.w3.org/2000/svg">'
                '<defs><path id="ring" d="M100,100 m-72,0 a72,72 0 1,1 144,0 a72,72 0 1,1 -144,0"></path></defs>'
                '<circle cx="100" cy="100" r="99" fill="rgb(255, 91, 55)"></circle>'
                '<text fill="rgb(22, 20, 15)" font-size="14" text-transform="uppercase">'
                '<textPath href="#ring" textLength="448">Studio Nine ·</textPath>'
                '</text></svg>',
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, isNot(contains('<textPath')));
      expect(dart, contains('transform="rotate('));
      expect(dart, contains('>S</text>'));
      expect(dart, contains('>N</text>'));
      // Every character must lie on the r=72 circle centered at (100, 100);
      // consecutive M/m movetos must not emit a horizontal radius segment.
      final coords = RegExp(r'<text x="([0-9.-]+)" y="([0-9.-]+)"').allMatches(dart).toList();
      expect(coords.length, greaterThanOrEqualTo(10));
      for (final m in coords) {
        final x = double.parse(m[1]!);
        final y = double.parse(m[2]!);
        final r = math.sqrt((x - 100) * (x - 100) + (y - 100) * (y - 100));
        expect(r, closeTo(72.0, 0.5));
      }
    });

    test('supports CSS vmax/vmin in box-shadow spread and clip-path: inset(0px -100vmax)', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'section',
            id: 'e1',
            style: const {
              'display': 'block',
              'background-color': 'rgb(23, 20, 42)',
              'box-shadow': 'rgb(23, 20, 42) 0px 0px 0px 100vmax',
              'clip-path': 'inset(0px -100vmax)',
            },
            kids: [
              _el(
                'p',
                id: 'e2',
                style: const {'display': 'block'},
                text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'},
                kids: const ['Hero'],
              ),
            ],
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('BoxShadow('));
      expect(dart, contains('spreadRadius:'));
      expect(dart, contains('math.max<double>(size.width, size.height)'));
      expect(dart, contains('InsetClip('));
      expect(dart, contains('ClipRect('));
    });

    test('emits CSS Text Decoration 3 underline, line-through, color, and style', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'p',
            id: 'e1',
            style: const {'display': 'block'},
            text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'},
            kids: [
              _el(
                'span',
                id: 'e2',
                style: const {
                  'display': 'inline',
                  'text-decoration-line': 'underline',
                  'text-decoration-color': 'rgba(255, 255, 255, 0.3)',
                  'text-decoration-style': 'dashed',
                },
                text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'},
                kids: const ['12,486 ratings'],
              ),
              _el(
                'span',
                id: 'e3',
                style: const {
                  'display': 'inline',
                  'text-decoration-line': 'line-through',
                },
                text: const {'font-size': '18px', 'color': 'rgb(148, 163, 184)'},
                kids: const [r'$149.99'],
              ),
            ],
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('decoration: .underline'));
      expect(dart, contains('decorationColor: Color(0x4DFFFFFF)'));
      expect(dart, contains('decorationStyle: .dashed'));
      expect(dart, contains('decoration: .lineThrough'));
    });

    test('inherits <use> stroke/fill paint over frozen SVG initial defaults inside <symbol>', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'svg',
            id: 'e1',
            style: const {'display': 'none'},
            svg: '<svg xmlns="http://www.w3.org/2000/svg">'
                '<symbol id="i-cal" viewBox="0 0 24 24">'
                '<rect x="3" y="4" width="18" height="18" rx="2" fill="rgb(0, 0, 0)" stroke="none" stroke-width="1" stroke-linecap="butt" stroke-linejoin="miter"></rect>'
                '</symbol></svg>',
          ),
          _el(
            'svg',
            id: 'e2',
            style: const {'display': 'block', 'width': '16px', 'height': '16px', 'color': 'rgb(209, 68, 13)'},
            svg: '<svg xmlns="http://www.w3.org/2000/svg">'
                '<use href="#i-cal" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"></use>'
                '</svg>',
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('fill="none" stroke="currentColor" stroke-width="2"'));
      expect(dart, isNot(contains('fill="rgb(0, 0, 0)"')));
      expect(dart, contains('SvgTheme(currentColor: Color(0xFFD1440D))'));
    });

    test('omits zero-size background gradients (CSS Backgrounds 3 §3.9) and resolves currentcolor stops', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'a',
            id: 'e1',
            style: const {
              'display': 'inline-block',
              'color': 'rgb(177, 53, 6)',
              'background-image': 'linear-gradient(currentcolor, currentcolor)',
              'background-size': '0px 1.5px',
              'background-repeat': 'no-repeat',
            },
            text: const {'color': 'rgb(177, 53, 6)', 'font-size': '14px'},
            kids: const ['Details'],
          ),
          _el(
            'a',
            id: 'e2',
            style: const {
              'display': 'inline-block',
              'color': 'rgb(177, 53, 6)',
              'background-image': 'linear-gradient(currentcolor, currentcolor)',
              'background-size': '100% 1.5px',
              'background-repeat': 'no-repeat',
            },
            text: const {'color': 'rgb(177, 53, 6)', 'font-size': '14px'},
            kids: const ['Hovered'],
          ),
        ],
      );

      final dart = _emit(root);
      // Zero-width gradient on e1 must not paint; 100% gradient on e2 uses rgb(177, 53, 6).
      expect('LinearGradient('.allMatches(dart).length, 1);
      expect(dart, contains('colors: [Color(0xFFB13506), Color(0xFFB13506)'));
    });

    test('preserves bold/light fontWeight for multi-face macOS .ttc system collections', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'h1',
            id: 'e1',
            style: const {'display': 'block'},
            text: const {'font-family': 'Helvetica, sans-serif', 'font-size': '32px', 'font-weight': '700'},
            kids: const ['Bold Heading'],
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('fontWeight: .w700'));
    });

    test('converts dashed progress-ring <circle> with calc() dasharray/dashoffset into partial arc path', () {
      final root = _el(
        'body',
        id: 'e0',
        kids: [
          _el(
            'svg',
            id: 'e1',
            style: const {'display': 'block', 'width': '200px', 'height': '200px'},
            svg: '<svg viewBox="0 0 200 200" xmlns="http://www.w3.org/2000/svg">'
                '<circle cx="100" cy="100" r="86" fill="none" stroke="rgb(225, 29, 72)" stroke-width="17" opacity="0.16"></circle>'
                '<circle cx="100" cy="100" r="86" fill="none" stroke="rgb(225, 29, 72)" stroke-width="17" stroke-linecap="round" stroke-dasharray="calc(540.35), calc(540.35)" stroke-dashoffset="calc(116.716px)"></circle>'
                '</svg>',
          ),
        ],
      );

      final dart = _emit(root);
      expect(dart, contains('opacity="0.16"'));
      expect(dart, contains('<path '));
      expect(dart, contains('stroke-dasharray="none" d="M'));
    });

    test('Page.read discovers reader-written pics/ beside page.json even when source HTML is elsewhere', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_pics_read_test_');
      try {
        final readDir = Directory('${tmp.path}/read/demo')..createSync(recursive: true);
        final picsDir = Directory('${tmp.path}/read/pics')..createSync(recursive: true);
        final srcHtml = File('${tmp.path}/site/demo.html')..createSync(recursive: true);
        final pageJson = File('${readDir.path}/page.json')
          ..writeAsStringSync(
            '{"viewport":{"width":390,"height":844},"fonts":[],"tokens":{},"root":{"id":"e0","tag":"body","attrs":{},"style":{},"children":[]}}',
          );
        final page = Page.read(pageJson.path, source: srcHtml.path);
        expect(page.picsDir, picsDir.absolute.path);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('qualifies SVG <text font-family> with packages/<pkg>/ for bundled package fonts', () {
      final page = Page.fromJson({
        'viewport': {'width': 400, 'height': 400},
        'fonts': [
          {'family': 'Inter Tight', 'weight': '600', 'style': 'normal', 'file': '/tmp/InterTight-600.ttf'},
        ],
        'tokens': <String, dynamic>{},
        'root': _el(
          'body',
          id: 'e0',
          kids: [
            _el(
              'svg',
              id: 'e1',
              style: const {'display': 'block', 'width': '120px', 'height': '120px'},
              svg: '<svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg">'
                  '<text x="50" y="50" font-family="Inter Tight" font-size="14">HI</text></svg>',
            ),
          ],
        ),
      }, id: 'demo');
      final tokens = Tokens();
      final em = Emitter(page, tokens, options: const Options(package: 'my_pkg'));
      em.lower();
      em.render();
      tokens.frozen = true;
      final dart = em.render();
      expect(dart, contains('font-family="packages/my_pkg/Inter Tight"'));
    });

    test('inlines positioned <use x y width height> symbol as <g transform="translate(...) scale(...)">', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          kids: [
            _el(
              'svg',
              id: 'sprite',
              style: const {'display': 'block', 'width': '0px', 'height': '0px'},
              svg: '<svg width="0" height="0" xmlns="http://www.w3.org/2000/svg">'
                  '<symbol id="bird" viewBox="0 0 24 24"><path fill="currentColor" d="M2 14L18 5L12 19Z"/></symbol>'
                  '</svg>',
            ),
            _el(
              'svg',
              id: 'mark',
              style: const {'display': 'block', 'width': '40px', 'height': '40px'},
              svg: '<svg viewBox="0 0 40 40" xmlns="http://www.w3.org/2000/svg">'
                  '<circle cx="20" cy="20" r="20" fill="rgb(13, 76, 99)"/>'
                  '<use href="#bird" x="7" y="7" width="26" height="26" color="rgb(255, 255, 255)"/>'
                  '</svg>',
            ),
          ],
        ),
      );
      expect(dart, contains('translate(7, 7)'));
      expect(dart, contains('scale(1.0833)'));
      expect(dart, contains('fill="rgb(255, 255, 255)"'));
      expect(dart, isNot(contains('<svg x="7"')));
    });

    test('applies <symbol> target x/y inside target transform, resolves nested <use> % viewport, and expands overflow/letterbox root viewBox', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          kids: [
            _el(
              'svg',
              id: 'symIn',
              style: const {'display': 'block', 'width': '24px', 'height': '24px'},
              svg: '<svg width="24" height="24" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                  '<defs><symbol id="i" x="24" width="16" height="20" viewBox="0 0 16 20" transform="translate(-24 0)">'
                  '<rect x="3" y="5" width="10" height="12" fill="red"/></symbol></defs><use href="#i" x="0"/></svg>',
            ),
            _el(
              'svg',
              id: 'uLocal',
              style: const {'display': 'block', 'width': '64px', 'height': '64px'},
              svg: '<svg width="64" height="64" viewBox="0 0 64 64" xmlns="http://www.w3.org/2000/svg">'
                  '<defs><rect id="q" width="8" height="8" fill="red"/></defs>'
                  '<svg x="8" y="8" width="16" height="16" viewBox="0 0 16 16"><use href="#q" x="50%" y="50%"/></svg></svg>',
            ),
            _el(
              'svg',
              id: 'letter',
              style: const {'display': 'block', 'width': '48px', 'height': '24px'},
              svg: '<svg width="48" height="24" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="26" y="5" width="8" height="13" fill="red"/></svg>',
            ),
            _el(
              'svg',
              id: 'ovVis',
              style: const {'display': 'block', 'width': '24px', 'height': '24px'},
              svg: '<svg width="24" height="24" viewBox="0 0 24 24" overflow="visible" xmlns="http://www.w3.org/2000/svg">'
                  '<g transform="translate(24 0)"><rect x="4" y="6" width="12" height="12" fill="red"/></g></svg>',
            ),
          ],
        ),
      );
      expect(dart, contains('translate(-24 0) translate(24, 0)'));
      expect(dart, contains('translate(8, 8)'));
      expect(dart, contains('viewBox="0 0 48 24"'));
      expect(dart, contains('clipBehavior: .none'));
    });

    test('evaluates CSS calc() angles and scales inside transform functions', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          kids: [
            _el(
              'div',
              id: 'e1',
              style: const {
                'display': 'block',
                'width': '40px',
                'height': '40px',
                'transform': 'rotate(calc(0deg + 90deg)) scale(calc(1))',
              },
            ),
          ],
        ),
      );
      expect(dart, contains('Transform.rotate('));
      expect(dart, contains('1.5708'));
    });

    test('vertically centers inline-only <button> content via HTML UA align-content default', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          kids: [
            _el(
              'button',
              id: 'e1',
              style: const {'display': 'inline-block', 'min-height': '36px'},
              kids: [
                {'text': 'Return'},
              ],
            ),
          ],
        ),
      );
      expect(dart, contains('mainAxisAlignment: .center'));
    });

    test('formats ISO <input type="date"> values as MM/DD/YYYY', () {
      final page = Page.fromJson({
        'viewport': {'width': 400, 'height': 400},
        'tokens': <String, dynamic>{},
        'root': {
          'id': 'e0',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'e1',
              'tag': 'input',
              'attrs': {'type': 'date', 'value': '2026-12-12'},
              'style': {'display': 'inline-block', 'width': '140px', 'height': '24px'},
              'control': {'kind': 'date', 'value': '2026-12-12', 'disabled': false},
              'children': [],
            },
          ],
        },
      }, id: 'demo');
      final tokens = Tokens();
      final em = Emitter(page, tokens, options: const Options(states: false))..lower();
      em.render();
      tokens.frozen = true;
      expect(em.render(), contains("'12/12/2026'"));
    });

    test('percentage SVG inside finite FlexCell does not double-multiply widthFactor', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'flex', 'flex-direction': 'column'},
          kids: [
            _el(
              'svg',
              id: 'e1',
              style: const {'display': 'block', 'width': '50%', 'height': '24px'},
              svg: '<svg width="50%" height="24" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="78" y="5" width="10" height="12" fill="red"/></svg>',
            ),
          ],
        ),
      );
      expect(dart, contains('crossSizeFraction: 0.5'));
      // The window's width is read once, for the box and for the picture in it.
      expect(dart, contains('final width2 = context.w;'));
      expect(dart, contains('box.maxWidth.isFinite && box.maxWidth > 0 ? box.maxWidth : width2 * 0.5'));
      expect(dart, isNot(contains('? box.maxWidth : width2) * 0.5')));
    });

    test('fluid 100% overflow="visible" SVG computes dynamic letterbox centering offset', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'flex', 'flex-direction': 'column'},
          kids: [
            _el(
              'svg',
              id: 'e1',
              style: const {'display': 'block', 'width': '100%', 'height': '24px', 'overflow': 'visible'},
              svg: '<svg width="100%" height="24" overflow="visible" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="28" y="5" width="10" height="12" fill="red"/></svg>',
            ),
          ],
        ),
      );
      expect(dart, contains('LayoutBuilder'));
      expect(dart, contains('clipBehavior: .none'));
      expect(dart, contains('exMinX'));
      expect(dart, contains('exW'));
    });

    test('shrinkable height="100%" SVG with flow sibling shrinks inside viewport column so sibling stays visible', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'e1',
              style: const {'display': 'flex', 'flex-direction': 'column'},
              kids: [
                _el(
                  'svg',
                  id: 'e2',
                  style: const {'display': 'block', 'width': '24px', 'height': '100%'},
                  svg: '<svg width="24" height="100%" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                      '<rect x="3" y="60" width="10" height="12" fill="red"/></svg>',
                ),
                _el(
                  'span',
                  id: 'e3',
                  style: const {'display': 'block'},
                  kids: [
                    {'text': 'Morning Run'},
                  ],
                ),
              ],
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(dart, contains('constraints.minHeight'));
      expect(dart, contains('Expanded('));
      expect(dart, contains("'Morning Run'"));
    });

    test('negative viewBox origin avoids -- unary token and overflow="visible" slice expands', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'flex', 'flex-direction': 'column'},
          kids: [
            _el(
              'svg',
              id: 'neg',
              style: const {'display': 'block', 'width': '50%', 'height': '24px', 'overflow': 'visible'},
              svg: '<svg width="50%" height="24" viewBox="-12 -12 24 24" overflow="visible" preserveAspectRatio="none" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="4" y="-4" width="10" height="12" fill="red"/></svg>',
            ),
            _el(
              'svg',
              id: 'slice',
              style: const {'display': 'block', 'width': '100%', 'height': '24px', 'overflow': 'visible'},
              svg: '<svg width="100%" height="24" viewBox="0 0 24 24" overflow="visible" preserveAspectRatio="xMidYMid slice" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="4" y="7" width="10" height="12" fill="red"/></svg>',
            ),
          ],
        ),
      );
      expect(dart, isNot(contains('--12')));
      expect(dart, contains('12 * sx'));
      expect(dart, contains('clipBehavior: .none'));
      expect(dart, contains('exMinY'));
    });

    test('CSS height/max-height override and nested SVG height="100%" do not expand auto-height columns', () {
      final dart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'flex', 'flex-direction': 'column'},
          kids: [
            _el(
              'div',
              id: 'wrapFixed',
              style: const {'display': 'flex', 'flex-direction': 'column'},
              kids: [
                _el(
                  'svg',
                  id: 's1',
                  style: const {'display': 'block', 'width': '24px', 'height': '24px'},
                  svg: '<svg width="24" height="100%" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                      '<rect x="3" y="5" width="10" height="12" fill="none"/></svg>',
                ),
                _el('div', id: 'sp1', style: const {'display': 'block', 'height': '20px'}),
              ],
            ),
            _el(
              'div',
              id: 'wrapNest',
              style: const {'display': 'flex', 'flex-direction': 'column'},
              kids: [
                _el(
                  'svg',
                  id: 's2',
                  style: const {'display': 'block', 'width': '24px'},
                  svg: '<svg width="24" height="24" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                      '<svg width="24" height="100%" viewBox="0 0 24 24"><rect x="3" y="5" width="10" height="12" fill="none"/></svg></svg>',
                ),
                _el('div', id: 'sp2', style: const {'display': 'block', 'height': '20px'}),
              ],
            ),
            _el(
              'svg',
              id: 'sMax',
              style: const {'display': 'block', 'width': '24px', 'height': '100%', 'max-height': '160px'},
              svg: '<svg width="24" height="100%" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="32" y="5" width="10" height="12" fill="red"/></svg>',
            ),
            _el(
              'svg',
              id: 'blue',
              style: const {'display': 'block', 'width': '24px', 'height': '24px'},
              svg: '<svg width="24" height="24" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="3" y="5" width="10" height="12" fill="blue"/></svg>',
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(dart, isNot(contains('Expanded(')));
    });

    test('SibCenter and SibPaddedParent with sibling shrink height="100%" items without viewport fallback', () {
      final centerDart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'sb',
              style: const {'display': 'flex', 'flex-direction': 'column'},
              kids: [
                _el(
                  'div',
                  id: 'c1',
                  style: const {'display': 'flex', 'flex-direction': 'column', 'justify-content': 'center', 'height': '100%'},
                  kids: [
                    _el(
                      'svg',
                      id: 's1',
                      style: const {'display': 'block', 'width': '24px', 'height': '100%'},
                      svg: '<svg width="24" height="100%" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                          '<rect x="32" y="5" width="10" height="12" fill="red"/></svg>',
                    ),
                    _el('span', id: 't1', style: const {'display': 'block'}, kids: [{'text': 'Today'}]),
                  ],
                ),
              ],
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(centerDart, contains('Expanded('));
      expect(centerDart, isNot(contains('constraints.minHeight > 0 ? constraints.minHeight : context.h')));

      final paddedDart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'sb',
              style: const {'display': 'flex', 'flex-direction': 'column'},
              kids: [
                _el(
                  'div',
                  id: 'pad',
                  style: const {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'height': '100%',
                    'padding-top': '20px',
                    'padding-bottom': '20px',
                    'padding-left': '20px',
                    'padding-right': '20px',
                  },
                  kids: [
                    _el(
                      'svg',
                      id: 's1',
                      style: const {'display': 'block', 'width': '24px', 'height': '100%'},
                      svg: '<svg width="24" height="100%" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                          '<rect x="32" y="5" width="10" height="12" fill="red"/></svg>',
                    ),
                    _el('span', id: 't1', style: const {'display': 'block'}, kids: [{'text': 'Today'}]),
                  ],
                ),
                _el('span', id: 't2', style: const {'display': 'block'}, kids: [{'text': 'Morning Run'}]),
              ],
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(paddedDart, contains('Expanded('));
      expect(paddedDart, contains("'Today'"));
      expect(paddedDart, contains("'Morning Run'"));

      // CSE hoisting out of Sel branches must preserve Sel ternary syntax (never emit `?(...)`).
      final cseDart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'sb',
              style: const {'display': 'flex', 'flex-direction': 'column'},
              kids: [
                _el(
                  'div',
                  id: 'w1',
                  style: const {'display': 'flex', 'flex-direction': 'column', 'height': '100%'},
                  kids: [
                    _el(
                      'svg',
                      id: 's1',
                      style: const {'display': 'block', 'width': '24px', 'height': '24px'},
                      svg: '<svg width="24" height="100%" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                          '<rect x="3" y="5" width="10" height="12" fill="none"/></svg>',
                    ),
                    _el('div', id: 'sp', style: const {'display': 'block', 'height': '20px'}),
                  ],
                ),
                _el(
                  'svg',
                  id: 's2',
                  style: const {'display': 'block', 'width': '24px', 'height': '24px'},
                  svg: '<svg width="24" height="24" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
                      '<rect x="3" y="5" width="10" height="12" fill="blue"/></svg>',
                ),
              ],
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(cseDart, isNot(contains('?(')));
      expect(cseDart, contains('constraints.maxHeight.isFinite || constraints.minHeight > 0'));
    });

    test('responsive width:100% height:auto SVG with out-of-viewBox path preserves aspect ratio without hardcoded vh', () {
      // Default overflow: hidden with width: 100%; height: auto has zero letterbox margins
      // (w/h == vw/vh), so stock SvgPicture.string renders and clips directly without LayoutBuilder.
      final clippedDart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'block', 'width': '358px'},
          kids: [
            _el(
              'svg',
              id: 'banner',
              style: const {'display': 'block', 'width': '100%', 'height': 'auto'},
              svg: '<svg width="380" height="132" viewBox="0 0 380 132" xmlns="http://www.w3.org/2000/svg">'
                  '<path transform="translate(-22 0)" d="M0 132V72A32 32 0 0 1 64 72V132Z" fill="#783e2c"/></svg>',
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(clippedDart, contains('SvgPicture.string('));
      expect(clippedDart, isNot(contains('LayoutBuilder')));
      expect(clippedDart, isNot(contains(', 132)')));

      // When overflow="visible" IS set on width: 100%; height: auto, LayoutBuilder must
      // derive height dynamically from box.maxHeight (or w * vh/vw), never hardcode vh (132).
      final visibleDart = _emit(
        _el(
          'body',
          id: 'e0',
          style: const {'display': 'block', 'width': '358px'},
          kids: [
            _el(
              'svg',
              id: 'bannerVis',
              style: const {'display': 'block', 'width': '100%', 'height': 'auto', 'overflow': 'visible'},
              svg: '<svg viewBox="0 0 380 132" overflow="visible" xmlns="http://www.w3.org/2000/svg">'
                  '<path transform="translate(-22 0)" d="M0 132V72A32 32 0 0 1 64 72V132Z" fill="#783e2c"/></svg>',
            ),
          ],
        ),
        options: const Options(states: false),
      );
      expect(visibleDart, contains('LayoutBuilder'));
      expect(visibleDart, contains('box.maxHeight.isFinite'));
      expect(visibleDart, isNot(contains(', 132)')));
    });
  });
}
