/// Wave 14A: Deterministic Property-Based Reliability & Render-Crash Fuzzer.
///
/// Exercises compile-error hazards (CE-1..CE-8), analyzer hygiene hazards
/// (AN-1..AN-5), and runtime render/layout crash hazards (RE-1..RE-4) across
/// three PRNG-seeded fuzz harnesses plus targeted AST/IR unit checks:
/// 1. Identifier, Keyword & String-Pollution Fuzz Harness (24 pages)
/// 2. State + Responsive + Repeat + Cross-Screen Fuzz Harness (splitStyles on/off)
/// 3. Constraint & Intrinsic Crash Fuzz Harness (18 pages, analyzed + live flutter_test)
library;

import 'dart:io';
import 'dart:math';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _baseOptions = Options(
  plain: true,
  states: true,
  fillFrame: true,
  sourceShapeOnly: true,
  splitStyles: true,
  webLinks: true,
  foldRepeats: true,
  verifyIr: true,
);

Map<String, Object?> _el(
  String tag, {
  required String id,
  String? name,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? vars,
  Map<String, String>? text,
  Map<String, Object?>? states,
  Map<String, Object?>? component,
  List<Map<String, Object?>>? ranges,
  String? svg,
  List<Object>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (name != null) 'name': name,
  if (attrs != null) 'attrs': attrs,
  'style': {'display': 'block', 'box-sizing': 'border-box', ...?style},
  if (vars != null) 'vars': vars,
  if (text != null) 'text': text,
  if (states != null) 'states': states,
  if (component != null) 'component': component,
  if (ranges != null) 'ranges': ranges,
  if (svg != null) 'svg': svg,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _buildPage(
  Map<String, Object?> root, {
  required String id,
  int width = 1280,
  int height = 900,
  Map<String, String>? tokens,
  Map<String, String>? darkTokens,
  Map<String, List<String>>? openers,
  Map<String, List<String>>? closers,
  Map<String, List<Map<String, Object?>>>? keyframes,
}) {
  final stateIndex = <String, Set<String>>{};
  void scan(Object? node) {
    if (node is! Map) return;
    final nid = node['id'] as String?;
    final st = node['states'] as Map?;
    if (nid != null && st != null) {
      for (final k in st.keys) {
        (stateIndex[k as String] ??= <String>{}).add(nid);
      }
    }
    for (final r in (node['ranges'] as List? ?? const [])) {
      if (r is Map && nid != null && r['states'] is Map) {
        for (final k in (r['states'] as Map).keys) {
          (stateIndex[k as String] ??= <String>{}).add(nid);
        }
      }
    }
    for (final child in (node['children'] as List? ?? const [])) {
      scan(child);
    }
  }

  scan(root);
  return Page.fromJson(
    {
      'viewport': {'width': width, 'height': height},
      'fonts': const <Object>[],
      if (tokens != null && tokens.isNotEmpty) 'tokens': tokens,
      if (darkTokens != null && darkTokens.isNotEmpty) 'darkTokens': darkTokens,
      if (stateIndex.isNotEmpty) 'stateIndex': {for (final e in stateIndex.entries) e.key: e.value.toList()},
      if (openers != null && openers.isNotEmpty) 'openers': openers,
      if (closers != null && closers.isNotEmpty) 'closers': closers,
      if (keyframes != null && keyframes.isNotEmpty) 'keyframes': keyframes,
      'root': root,
    },
    id: id,
    resources: const PageResources(fonts: []),
  );
}

String _svgIcon(String fill, {String? extraText}) =>
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">'
    '<rect x="2" y="2" width="20" height="20" rx="4" fill="$fill"/>'
    '${extraText == null ? '' : '<title>$extraText</title>'}'
    '</svg>';

String _className(String id) {
  final parts = id.split(RegExp(r'[^A-Za-z0-9]+')).where((p) => p.isNotEmpty).toList();
  return [for (final p in parts) '${p[0].toUpperCase()}${p.substring(1)}'].join();
}

Future<void> _pubGetAndAnalyze(String dir) async {
  final pubOffline = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
  final pub = pubOffline.exitCode == 0 ? pubOffline : await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
  expect(pub.exitCode, 0, reason: 'flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');

  final analyze = await Process.run(
    _flutter,
    ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
    workingDirectory: dir,
  );
  expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
}

T _pick<T>(Random rng, List<T> items) => items[rng.nextInt(items.length)];

void main() {
  group('Targeted CE / AN / RE unit invariants', () {
    test('CE-7: localDecl never emits untyped dot-shorthand const', () {
      expect(isWholeConstExpr('const EdgeInsets.all(8)'), isTrue);
      expect(isWholeConstExpr('const .all(8)'), isFalse);
      expect(localDecl('pad', 'const EdgeInsets.all(8)'), 'const pad = EdgeInsets.all(8);');
      expect(localDecl('pad', 'const .all(8)'), isNot(startsWith('const pad = .')));
      expect(localDecl('pad', 'const .all(8)', type: 'EdgeInsets'), 'const EdgeInsets pad = .all(8);');
    });

    test('CE-7: Pick.renderTyped guards supertype .bp(...) arms and keeps <double> on mixed numeric arms', () {
      final tokens = Tokens();
      tokens.breakpoint(640);
      tokens.breakpoint(1024);

      final padCall = Call(
        'Container',
        named: {
          'padding': Pick([
            (0, Call('EdgeInsets.all', pos: [Lit('8')])),
            (640, Call('EdgeInsets.symmetric', named: {'horizontal': Lit('16')})),
            (1024, Call('EdgeInsets.only', named: {'left': Lit('24')})),
          ], tokens),
          'alignment': Pick([
            (0, const Lit('Alignment.topLeft')),
            (640, const Lit('Alignment.center')),
            (1024, const Lit('Alignment.bottomRight')),
          ], tokens),
          'decoration': Call(
            'BoxDecoration',
            named: {
              'borderRadius': Pick([
                (0, Call('BorderRadius.circular', pos: [Lit('4')])),
                (640, Call('BorderRadius.circular', pos: [Lit('8')])),
                (1024, Call('BorderRadius.circular', pos: [Lit('12')])),
              ], tokens),
              'border': Pick([
                (0, Call('Border.all', named: {'width': Lit('1')})),
                (640, Call('Border.all', named: {'width': Lit('2')})),
                (1024, Call('Border.all', named: {'width': Lit('3')})),
              ], tokens),
            },
          ),
          'width': Pick([(0, Lit('100')), (640, Lit('200')), (1024, Lit('300'))], tokens),
        },
      );
      final rendered = padCall.render(false);
      expect(rendered, isNot(contains('.bp(const .')));
      expect(rendered, isNot(contains(': .all(')));
      expect(rendered, isNot(contains(': .symmetric(')));
      expect(rendered, isNot(contains(': .only(')));
      expect(rendered, isNot(contains(': .circular(')));
      expect(rendered, isNot(contains(': .center')));
      expect(rendered, contains('EdgeInsets.all(8)'));
      expect(rendered, contains('Alignment.topLeft'));
      expect(rendered, contains('BorderRadius.circular(4)'));
      expect(rendered, contains('Border.all('));
      expect(rendered, contains('.bp<double>(100,'));

      final rowSpacing = Call(
        'Row',
        named: {
          'spacing': Pick([(0, Lit('4')), (640, Lit('8')), (1024, Lit('12'))], tokens),
          'children': ListX(const []),
        },
      ).render(false);
      expect(rowSpacing, contains('.bp<double>(4,'));

      final posLeft = Call(
        'Positioned',
        named: {
          'left': Pick([(0, Lit('0')), (640, Lit('16')), (1024, Lit('32'))], tokens),
          'child': Call('SizedBox'),
        },
      ).render(false);
      expect(posLeft, contains('.bp<double>(0,'));

      final flexCell = Call(
        'FlexCell',
        named: {
          'mainSize': Pick([(0, Lit('80')), (640, Lit('120')), (1024, Lit('160'))], tokens),
          'child': Call('SizedBox'),
        },
      ).render(false);
      expect(flexCell, contains('.bp<double>(80,'));
    });

    test('CE-7: readSizeOnceBlock forwards reserved names into _readSizeOnceCore', () {
      const body = 'SizedBox(width: $viewportWidth > 600 ? $viewportWidth * 0.5 : 200)';
      final (locals, ret) = readSizeOnceBlock(const [], body, reserved: const {'width'});
      expect(locals, ['final width2 = context.w;']);
      expect(ret, contains('width2 > 600'));
    });

    test('AN-4: Sel._renderChain inside const context omits nested const', () {
      final sel = Sel(
        '',
        const Lit('flag', k: true),
        Call('EdgeInsets.all', pos: [Lit('4')]),
        Call('EdgeInsets.all', pos: [Lit('8')]),
      );
      final outer = Call('Padding', named: {'padding': sel, 'child': Call('SizedBox')});
      final rendered = outer.render(false);
      expect(rendered, startsWith('const Padding('));
      expect(rendered.indexOf('const ', 6), -1, reason: 'nested const emitted inside const Padding:\n$rendered');
    });

    test('AN-5: str() escapes all Unicode BiDi control characters', () {
      const bidiChars = [
        '\u061C',
        '\u200E',
        '\u200F',
        '\u202A',
        '\u202B',
        '\u202C',
        '\u202D',
        '\u202E',
        '\u2066',
        '\u2067',
        '\u2068',
        '\u2069',
      ];
      for (final ch in bidiChars) {
        final lit = str('hi${ch}there');
        expect(hasBidiControlChars(lit), isFalse, reason: 'raw BiDi char leaked into $lit');
        final hex = ch.codeUnitAt(0).toRadixString(16).toUpperCase().padLeft(4, '0');
        expect(lit, contains('\\u$hex'));
      }
    });

    test('AN-2: string-polluted styles.css does not emit unused _styles.dart import', () {
      final page = _buildPage(
        _el(
          'body',
          id: 'b_poll',
          style: const {'display': 'block'},
          kids: [
            _el(
              'p',
              id: 'p_poll',
              text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(20, 20, 20)'},
              kids: ['Import styles.css, Timer(d, cb), ImageFilter.blur, SvgPicture.string, context.w'],
            ),
          ],
        ),
        id: 'polluted_only',
      );
      final em = Emitter(page, Tokens(), options: _baseOptions)..lower();
      final code = em.render();
      expect(code, isNot(contains("import 'dart:async'")));
      expect(code, isNot(contains("import 'dart:ui'")));
      expect(code, isNot(contains("import 'package:flutter_svg/flutter_svg.dart'")));
      expect(code, isNot(contains("as styles;")));
    });

    test('CE-8: repeated cards with base64 MemoryImage never hoist invalid const _items', () {
      // 1x1 transparent PNG data URI -> forces `final _image0 = base64Decode(...)` + `MemoryImage`.
      const png1x1 =
          'url("data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")';
      final page = _buildPage(
        _el(
          'body',
          id: 'b_img',
          style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
          kids: [
            for (var i = 0; i < 3; i++)
              _el(
                'div',
                id: 'img_card_$i',
                component: const {'name': 'PhotoTile'},
                style: {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'width': '100px',
                  'height': '80px',
                  'background-image': png1x1,
                  'background-size': 'cover',
                  'background-color': 'rgb(${20 + i * 30}, 40, 60)',
                },
                text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(255, 255, 255)'},
                kids: ['Tile $i'],
              ),
          ],
        ),
        id: 'ce8_mem_img',
      );
      final em = Emitter(page, Tokens(), options: _baseOptions)..lower();
      final code = em.render();
      expect(code, isNot(contains(RegExp(r'\bconst\s+_[A-Za-z0-9_]+\s*=\s*<[^>]+>\[[^\]]*MemoryImage'))));
    });

    test('RE-1: verifyIr flags LayoutBuilder inside intrinsic Table', () {
      final lb = Call('LayoutBuilder', named: {'builder': Fn('context, box', Call('SizedBox'))});
      final intrinsicHeightTable = Call(
        'Table',
        named: {
          'defaultVerticalAlignment': const Lit('TableCellVerticalAlignment.intrinsicHeight'),
          'children': ListX([
            Call('TableRow', named: {'children': ListX([lb])}),
          ]),
        },
        ctorConst: false,
      );
      final v1 = verifyIrInvariants(tree: intrinsicHeightTable);
      expect(v1.any((v) => v.invariant == 'I7' && v.message.contains('LayoutBuilder in Table')), isTrue);

      final intrinsicColTable = Call(
        'Table',
        named: {
          'defaultColumnWidth': Call('IntrinsicColumnWidth'),
          'children': ListX([
            Call('TableRow', named: {'children': ListX([lb])}),
          ]),
        },
        ctorConst: false,
      );
      final v2 = verifyIrInvariants(tree: intrinsicColTable);
      expect(v2.any((v) => v.invariant == 'I7' && v.message.contains('LayoutBuilder in Table')), isTrue);

      final flexTopTable = Call(
        'Table',
        named: {
          'defaultVerticalAlignment': const Lit('TableCellVerticalAlignment.top'),
          'defaultColumnWidth': Call('FlexColumnWidth'),
          'children': ListX([
            Call('TableRow', named: {'children': ListX([lb])}),
          ]),
        },
        ctorConst: false,
      );
      final v3 = verifyIrInvariants(tree: flexTopTable);
      expect(v3.where((v) => v.invariant == 'I7'), isEmpty);
    });
  });

  group('Harness 1: Identifier, Keyword & String-Pollution Fuzz Harness', () {
    test('24 deterministic PRNG pages emit cleanly with verifyIr + flutter analyze --fatal-infos --fatal-warnings', () async {
      final rng = Random(0x14A0001);
      const hazardVars = [
        '--default',
        '--rethrow',
        '--operator',
        '--factory',
        '--get',
        '--set',
        '--hash-code',
        '--to-string',
        '--no-such-method',
        '--runtime-type',
        '--math',
        '--styles',
        '--pictures',
        '--class',
        '--switch',
        '--in',
        '--new',
        '--return',
        '--static',
        '--typedef',
        '--light',
        '--dark',
        '--of',
      ];
      const hazardOwners = [
        'default',
        'switch',
        'class',
        'in',
        'new',
        'hashCode',
        'toString',
        'rethrow',
        'operator',
        'factory',
        'get',
        'set',
        'static',
        'typedef',
        'runtimeType',
        'noSuchMethod',
      ];
      const hazardParams = ['math', 'size', 'colors', 'pictures', 'width', 'height', 'styles', 'default'];
      const pollutionStrings = [
        'styles.css',
        'Timer(Duration.zero, () {})',
        'Timer.periodic(d, cb)',
        'ImageFilter.blur(sigmaX: 4)',
        'SvgPicture.string(raw)',
        'SvgTheme(currentColor: c)',
        'context.w / context.h',
        'context.isDark ? dark : light',
        'size.width + colors.primary',
        'math.max<double>(1, 2)',
        'pictures("hero")',
        'LogicalKeyboardKey.enter',
        'width.bp(1, const {sm: 2})',
        'AppTokens.spacing / AppColors.ink',
      ];
      const bidiPayload = [
        'RTL \u202Eoverride\u202C badge',
        'Isolate \u2066price\u2069 tag',
        'Marks \u200Eleft\u200F and \u061Carabic',
        'Nested \u202Aembed\u202Bdir\u202C end',
      ];
      const lightColors = [
        'rgb(24, 34, 48)',
        'rgb(37, 99, 235)',
        'rgb(16, 185, 129)',
        'rgb(239, 68, 68)',
        'rgb(245, 158, 11)',
        'rgb(124, 58, 237)',
      ];
      const darkColors = [
        'rgb(226, 232, 240)',
        'rgb(96, 165, 250)',
        'rgb(52, 211, 153)',
        'rgb(248, 113, 113)',
        'rgb(251, 191, 36)',
        'rgb(167, 139, 250)',
      ];

      final pages = <Page>[];
      for (var p = 0; p < 24; p++) {
        final tokens = <String, String>{};
        final darkTokens = <String, String>{};
        final chosenVars = <String>[];
        for (var v = 0; v < 5; v++) {
          final vn = hazardVars[(p * 3 + v * 5) % hazardVars.length];
          if (!chosenVars.contains(vn)) chosenVars.add(vn);
          final ci = (p + v) % lightColors.length;
          if (v % 3 == 0) {
            tokens[vn] = '${10 + (p + v) * 2}px';
          } else if (v % 3 == 1) {
            tokens[vn] = lightColors[ci];
            darkTokens[vn] = darkColors[ci];
          } else {
            tokens[vn] = lightColors[ci];
          }
        }

        final radioName = hazardOwners[p % hazardOwners.length];
        final ownerA = hazardOwners[(p + 3) % hazardOwners.length];
        final ownerB = hazardOwners[(p + 7) % hazardOwners.length];
        final paramHint = hazardParams[p % hazardParams.length];
        final pollA = _pick(rng, pollutionStrings);
        final pollB = _pick(rng, pollutionStrings);
        final bidi = _pick(rng, bidiPayload);

        final kids = <Object>[
          // Polluted text + BiDi + CSS var reference.
          _el(
            'div',
            id: 'hero_$p',
            name: 'Hero $bidi',
            style: {
              'padding-top': '12px',
              'padding-bottom': '12px',
              'padding-left': '16px',
              'padding-right': '16px',
              'background-color': lightColors[p % lightColors.length],
              if (p % 4 == 0) 'backdrop-filter': 'blur(6px)',
            },
            vars: {'background-color': chosenVars.firstWhere((k) => tokens[k]!.startsWith('rgb'), orElse: () => chosenVars.first)},
            states: {
              'scheme:dark': {
                'style': {'background-color': darkColors[p % darkColors.length]},
              },
            },
            text: const {'font-size': '15px', 'line-height': '22px', 'color': 'rgb(255, 255, 255)'},
            kids: ['$pollA | $bidi | $pollB'],
          ),
          // Radio group with keyword name (`default`, `switch`, `class`, `hashCode`, etc.).
          _el(
            'div',
            id: 'rg_$p',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
            kids: [
              for (var r = 0; r < 2; r++)
                _el(
                  'label',
                  id: 'rl_${p}_$r',
                  style: const {'display': 'inline-flex', 'align-items': 'center', 'column-gap': '4px'},
                  kids: [
                    _el(
                      'input',
                      id: '${radioName}_${p}_$r',
                      attrs: {'type': 'radio', 'name': radioName, if (r == 0) 'checked': ''},
                      style: const {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                      states: {
                        '${radioName}_${p}_$r:checked': {
                          'style': {'background-color': 'rgb(37, 99, 235)'},
                        },
                      },
                    ),
                    _el(
                      'span',
                      id: 'rt_${p}_$r',
                      style: const {'display': 'inline'},
                      text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                      kids: ['Option $r: ${_pick(rng, pollutionStrings)}'],
                    ),
                  ],
                ),
            ],
          ),
          // Interactive hover/checked owners named after Dart keywords / Object members.
          _el(
            'button',
            id: ownerA,
            style: const {
              'display': 'inline-flex',
              'padding-top': '8px',
              'padding-bottom': '8px',
              'padding-left': '12px',
              'padding-right': '12px',
              'background-color': 'rgb(241, 245, 249)',
            },
            states: {
              '$ownerA:hover': {
                'style': {'background-color': 'rgb(226, 232, 240)'},
              },
            },
            text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
            kids: ['$ownerA action ${_pick(rng, pollutionStrings)}'],
          ),
          // Repeated component cards with hazard param/role names + optional SVG + BiDi title.
          _el(
            'div',
            id: 'cards_$p',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            kids: [
              for (var c = 0; c < 3; c++)
                _el(
                  'div',
                  id: 'card_${p}_$c',
                  component: {'name': 'Fuzz${_className(paramHint)}Card'},
                  style: {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'row-gap': '6px',
                    'width': '${120 + c * 20}px',
                    'padding-top': '10px',
                    'padding-bottom': '10px',
                    'padding-left': '10px',
                    'padding-right': '10px',
                    'background-color': 'rgb(255, 255, 255)',
                    'border-top-width': '1px',
                    'border-top-style': 'solid',
                    'border-top-color': 'rgb(203, 213, 225)',
                  },
                  states: {
                    '$ownerB:hover': {
                      'style': {'background-color': 'rgb(248, 250, 252)'},
                    },
                  },
                  kids: [
                    if (p % 2 == 0)
                      _el(
                        'svg',
                        id: 'ico_${p}_$c',
                        style: const {'display': 'block', 'width': '20px', 'height': '20px'},
                        svg: _svgIcon('#${(0x305070 + c * 0x112233).toRadixString(16)}', extraText: c == 0 ? bidi : null),
                      ),
                    _el(
                      'div',
                      id: 'ct_${p}_$c',
                      name: paramHint,
                      text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                      kids: ['Card $c $pollA'],
                    ),
                    _el(
                      'div',
                      id: 'cd_${p}_$c',
                      text: const {'font-size': '12px', 'line-height': '18px', 'color': 'rgb(100, 116, 139)'},
                      kids: [bidi],
                    ),
                  ],
                ),
            ],
          ),
        ];

        pages.add(
          _buildPage(
            _el(
              'body',
              id: 'body_$p',
              name: 'FuzzPage $p',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'row-gap': '12px',
                'padding-top': '16px',
                'padding-bottom': '16px',
                'padding-left': '16px',
                'padding-right': '16px',
                'background-color': 'rgb(248, 250, 252)',
              },
              kids: kids,
            ),
            id: 'fuzz_id_$p',
            tokens: tokens,
            darkTokens: darkTokens,
          ),
        );
      }

      // Emit splitStyles: true package + splitStyles: false sample subset and analyze in parallel.
      final tmpSplit = Directory.systemTemp.createTempSync('h2f_fuzz_h1_split_');
      addTearDown(() => tmpSplit.deleteSync(recursive: true));
      writePackage(pages, tmpSplit.path, name: 'fuzz_h1_split', options: _baseOptions);

      final tmpFlat = Directory.systemTemp.createTempSync('h2f_fuzz_h1_flat_');
      addTearDown(() => tmpFlat.deleteSync(recursive: true));
      writePackage(
        pages.take(6).toList(),
        tmpFlat.path,
        name: 'fuzz_h1_flat',
        options: const Options(
          plain: true,
          states: true,
          fillFrame: true,
          sourceShapeOnly: true,
          splitStyles: false,
          webLinks: true,
          foldRepeats: true,
          verifyIr: true,
        ),
      );
      await Future.wait([_pubGetAndAnalyze(tmpSplit.path), _pubGetAndAnalyze(tmpFlat.path)]);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Harness 2: State + Responsive + Repeat + Cross-Screen Fuzz Harness', () {
    test('multi-screen states, details, keyframes, 4-breakpoint .bp, and repeat records analyze cleanly', () async {
      final rng = Random(0x14A0002);
      const bpWidths = [0, 640, 768, 1024, 1280];

      List<Map<String, Object?>> responsiveRanges(Map<String, String> Function(int bandIdx) makeStyle) => [
        for (var b = 0; b < bpWidths.length; b++)
          {
            'min': bpWidths[b],
            if (b + 1 < bpWidths.length) 'max': bpWidths[b + 1] - 1,
            'style': makeStyle(b),
          },
      ];

      final pages = <Page>[];
      for (var s = 0; s < 8; s++) {
        final openers = <String, List<String>>{};
        final closers = <String, List<String>>{};
        final detId = 'det_$s';
        final sumId = 'sum_$s';
        openers['$detId:open'] = [sumId];
        closers['$detId:open'] = [sumId];

        final kfName = 'pulse_$s';
        final infinite = s.isEven;
        final iterStr = infinite ? 'infinite' : '${1 + (s % 3)}.5';
        final dirStr = _pick(rng, const ['normal', 'reverse', 'alternate', 'alternate-reverse']);
        final fillStr = _pick(rng, const ['none', 'forwards', 'both']);

        final root = _el(
          'body',
          id: 's2_body_$s',
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '16px',
            'padding-top': '16px',
            'padding-bottom': '16px',
            'padding-left': '16px',
            'padding-right': '16px',
            'background-color': 'rgb(255, 255, 255)',
          },
          kids: [
            // 1. 4-5 breakpoint responsive box exercising Pick.bp on EdgeInsets, Alignment, Border, BorderRadius, spacing, width.
            _el(
              'div',
              id: 'resp_box_$s',
              style: const {
                'display': 'flex',
                'flex-direction': 'row',
                'justify-content': 'flex-start',
                'align-items': 'center',
                'column-gap': '4px',
                'padding-top': '8px',
                'padding-bottom': '8px',
                'padding-left': '8px',
                'padding-right': '8px',
                'border-top-width': '1px',
                'border-right-width': '1px',
                'border-bottom-width': '1px',
                'border-left-width': '1px',
                'border-top-style': 'solid',
                'border-right-style': 'solid',
                'border-bottom-style': 'solid',
                'border-left-style': 'solid',
                'border-top-color': 'rgb(203, 213, 225)',
                'border-right-color': 'rgb(203, 213, 225)',
                'border-bottom-color': 'rgb(203, 213, 225)',
                'border-left-color': 'rgb(203, 213, 225)',
                'border-top-left-radius': '4px',
                'border-top-right-radius': '4px',
                'border-bottom-left-radius': '4px',
                'border-bottom-right-radius': '4px',
                'background-color': 'rgb(241, 245, 249)',
              },
              ranges: responsiveRanges(
                (b) => {
                  'column-gap': b.isEven ? '${4 + b * 4}px' : '${6 + b * 3}.5px',
                  'padding-top': '${8 + b * 4}px',
                  'padding-bottom': '${8 + b * 4}px',
                  'padding-left': '${10 + b * 6}px',
                  'padding-right': '${10 + b * 6}px',
                  'border-top-width': '${1 + (b % 3)}px',
                  'border-right-width': '${1 + (b % 3)}px',
                  'border-bottom-width': '${1 + (b % 3)}px',
                  'border-left-width': '${1 + (b % 3)}px',
                  'border-top-left-radius': '${4 + b * 4}px',
                  'border-top-right-radius': '${4 + b * 4}px',
                  'border-bottom-left-radius': '${4 + b * 4}px',
                  'border-bottom-right-radius': '${4 + b * 4}px',
                  'justify-content': const ['flex-start', 'center', 'flex-end', 'space-between', 'space-around'][b],
                },
              ),
              kids: [
                _el(
                  'div',
                  id: 'resp_align_$s',
                  style: const {'width': '100px', 'height': '40px', 'background-color': 'rgb(59, 130, 246)'},
                  ranges: responsiveRanges(
                    (b) => {
                      'width': b == 2 ? '140.5px' : '${100 + b * 30}px',
                      'height': '${32 + b * 6}px',
                    },
                  ),
                  text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(255, 255, 255)'},
                  kids: ['Band $s'],
                ),
              ],
            ),

            // 2. `@keyframes` animation (infinite + fractional + polluted text containing `size.` / `colors.`).
            _el(
              'div',
              id: 'anim_$s',
              style: {
                'width': '160px',
                'height': '44px',
                'background-color': 'rgb(16, 185, 129)',
                'opacity': '1',
                'animation-name': kfName,
                'animation-duration': '${400 + s * 100}ms',
                'animation-delay': s % 2 == 0 ? '0ms' : '150ms',
                'animation-iteration-count': iterStr,
                'animation-direction': dirStr,
                'animation-fill-mode': fillStr,
                'animation-timing-function': 'ease-in-out',
              },
              text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(255, 255, 255)'},
              kids: ['Anim $s size.width colors.ink'],
            ),

            // 3. `<details>` disclosure + inner hover/active/focus states.
            _el(
              'details',
              id: detId,
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'row-gap': '8px',
                'padding-top': '10px',
                'padding-bottom': '10px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': 'rgb(248, 250, 252)',
              },
              states: {
                '$detId:open': {
                  'attrs': {'open': ''},
                },
              },
              kids: [
                _el(
                  'summary',
                  id: sumId,
                  style: const {'display': 'block', 'cursor': 'pointer'},
                  text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                  kids: ['Disclosure $s'],
                ),
                _el(
                  'button',
                  id: 'det_btn_$s',
                  style: const {
                    'display': 'inline-flex',
                    'padding-top': '6px',
                    'padding-bottom': '6px',
                    'padding-left': '10px',
                    'padding-right': '10px',
                    'background-color': 'rgb(226, 232, 240)',
                  },
                  states: {
                    'det_btn_$s:hover': {
                      'style': {'background-color': 'rgb(148, 163, 184)'},
                    },
                    'det_btn_$s:active': {
                      'style': {'background-color': 'rgb(100, 116, 139)'},
                    },
                    'det_btn_$s:focus-visible': {
                      'style': {
                        'border-top-width': '2px',
                        'border-top-style': 'solid',
                        'border-top-color': 'rgb(37, 99, 235)',
                      },
                    },
                  },
                  text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                  kids: ['Action inside details $s'],
                ),
              ],
            ),

            // 4. Repeated cards folding into `_DataDecl` records + shared cross-screen widget + hover/checked loop states.
            _el(
              'div',
              id: 'rep_row_$s',
              style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'flex-wrap': 'wrap'},
              kids: [
                for (var i = 0; i < 4; i++)
                  _el(
                    'div',
                    id: 'rep_card_${s}_$i',
                    component: const {'name': 'SharedMetricCard'},
                    style: {
                      'display': 'flex',
                      'flex-direction': 'column',
                      'row-gap': '4px',
                      'width': '160px',
                      'padding-top': '12px',
                      'padding-bottom': '12px',
                      'padding-left': '12px',
                      'padding-right': '12px',
                      'background-color': i.isEven ? 'rgb(255, 255, 255)' : 'rgb(241, 245, 249)',
                      'border-top-left-radius': '8px',
                      'border-top-right-radius': '8px',
                      'border-bottom-left-radius': '8px',
                      'border-bottom-right-radius': '8px',
                    },
                    states: {
                      'rep_card_${s}_$i:hover': {
                        'style': {'background-color': 'rgb(219, 234, 254)'},
                      },
                    },
                    kids: [
                      _el(
                        'svg',
                        id: 'rep_ico_${s}_$i',
                        style: const {'display': 'block', 'width': '18px', 'height': '18px'},
                        svg: _svgIcon('#${(0x224466 + i * 0x221100).toRadixString(16)}'),
                      ),
                      _el(
                        'div',
                        id: 'rep_title_${s}_$i',
                        text: const {'font-size': '14px', 'font-weight': '600', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                        kids: ['Metric ${s}_$i'],
                      ),
                      _el(
                        'div',
                        id: 'rep_val_${s}_$i',
                        text: {
                          'font-size': '18px',
                          'font-weight': '700',
                          'line-height': '24px',
                          'color': i.isEven ? 'rgb(37, 99, 235)' : 'rgb(16, 185, 129)',
                        },
                        kids: ['${100 + s * 10 + i * 7}%'],
                      ),
                    ],
                  ),
              ],
            ),
          ],
        );

        pages.add(
          _buildPage(
            root,
            id: 'fuzz_state_$s',
            tokens: const {'--brand': 'rgb(37, 99, 235)', '--ink': 'rgb(15, 23, 42)'},
            darkTokens: const {'--brand': 'rgb(96, 165, 250)', '--ink': 'rgb(241, 245, 249)'},
            openers: openers,
            closers: closers,
            keyframes: {
              kfName: const [
                {
                  'offset': 0.0,
                  'style': {'opacity': '0.4'},
                },
                {
                  'offset': 1.0,
                  'style': {'opacity': '1'},
                },
              ],
            },
          ),
        );
      }

      // Test both splitStyles: true and splitStyles: false in parallel!
      final dirs = <String>[];
      for (final split in [true, false]) {
        final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h2_${split ? 'split' : 'flat'}_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        writePackage(
          pages,
          tmp.path,
          name: split ? 'fuzz_h2_split' : 'fuzz_h2_flat',
          options: Options(
            plain: true,
            states: true,
            fillFrame: true,
            sourceShapeOnly: true,
            splitStyles: split,
            webLinks: true,
            foldRepeats: true,
            verifyIr: true,
          ),
        );
        dirs.add(tmp.path);
      }
      await Future.wait([for (final d in dirs) _pubGetAndAnalyze(d)]);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Harness 3: Constraint & Intrinsic Crash Fuzz Harness', () {
    test('18 randomized tables, fit/max-content, dynamic ratioBounds, and negative boxes analyze & pump with 0 errors', () async {
      final rng = Random(0x14A0003);
      final pages = <Page>[];

      Map<String, Object?> pctRowCell(String idPrefix) => _el(
        'div',
        id: '${idPrefix}_wrap',
        style: const {'display': 'flex', 'flex-direction': 'row', 'width': '100%'},
        kids: [
          _el(
            'div',
            id: '${idPrefix}_a',
            style: const {'width': '40%', 'height': '20px', 'background-color': 'rgb(59, 130, 246)'},
            text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(255, 255, 255)'},
            kids: ['40%'],
          ),
          _el(
            'div',
            id: '${idPrefix}_b',
            style: const {'width': '60%', 'height': '20px', 'background-color': 'rgb(16, 185, 129)'},
            text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(255, 255, 255)'},
            kids: ['60%'],
          ),
        ],
      );

      for (var i = 0; i < 18; i++) {
        final fixedTable = i.isEven;
        final hideColMobile = i % 3 != 0;
        final cellHasPctRow = i % 2 == 0 || i % 3 == 1;
        final widthKw = _pick(rng, const ['fit-content', '-webkit-fit-content', 'max-content']);
        final minWExpr = _pick(rng, const ['50vw', '60vw', '120px', '300px']);
        final maxWExpr = _pick(rng, const ['200px', '45vw', 'none', '100px']);
        final minHExpr = _pick(rng, const ['180px', '40px', '260px', 'auto']);
        final maxHExpr = _pick(rng, const ['100px', '220px', '80px', 'none']);
        final ratio = _pick(rng, const ['2 / 1', '16 / 9', '1 / 2', '3 / 2']);

        final table = _el(
          'table',
          id: 'tbl_$i',
          style: {
            'display': 'table',
            'width': fixedTable ? '100%' : 'auto',
            'table-layout': fixedTable ? 'fixed' : 'auto',
            'border-collapse': 'collapse',
          },
          kids: [
            _el(
              'thead',
              id: 'thg_$i',
              style: const {'display': 'table-header-group'},
              kids: [
                _el(
                  'tr',
                  id: 'thr_$i',
                  style: const {'display': 'table-row'},
                  kids: [
                    _el(
                      'th',
                      id: 'th0_$i',
                      style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
                      text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                      kids: ['Name'],
                    ),
                    _el(
                      'th',
                      id: 'th1_$i',
                      style: {'display': hideColMobile ? 'table-cell' : 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
                      ranges: hideColMobile
                          ? const [
                              {
                                'min': 0,
                                'max': 639,
                                'style': {'display': 'none'},
                              },
                              {
                                'min': 640,
                                'style': {'display': 'table-cell'},
                              },
                            ]
                          : null,
                      text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                      kids: ['Details'],
                    ),
                    _el(
                      'th',
                      id: 'th2_$i',
                      style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
                      text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                      kids: ['Progress'],
                    ),
                  ],
                ),
              ],
            ),
            _el(
              'tbody',
              id: 'tbg_$i',
              style: const {'display': 'table-row-group'},
              kids: [
                for (var r = 0; r < 2; r++)
                  _el(
                    'tr',
                    id: 'tr_${i}_$r',
                    style: const {'display': 'table-row'},
                    kids: [
                      _el(
                        'td',
                        id: 'td0_${i}_$r',
                        style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
                        text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                        kids: ['Row $r'],
                      ),
                      _el(
                        'td',
                        id: 'td1_${i}_$r',
                        style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
                        ranges: hideColMobile
                            ? const [
                                {
                                  'min': 0,
                                  'max': 639,
                                  'style': {'display': 'none'},
                                },
                                {
                                  'min': 640,
                                  'style': {'display': 'table-cell'},
                                },
                              ]
                            : null,
                        text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(71, 85, 105)'},
                        kids: ['Meta $r'],
                      ),
                      _el(
                        'td',
                        id: 'td2_${i}_$r',
                        style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px', 'padding-left': '8px', 'padding-right': '8px'},
                        kids: [
                          if (cellHasPctRow)
                            pctRowCell('cell_${i}_$r')
                          else
                            _el(
                              'span',
                              id: 'td2t_${i}_$r',
                              style: const {'display': 'inline'},
                              text: const {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                              kids: ['OK $r'],
                            ),
                        ],
                      ),
                    ],
                  ),
              ],
            ),
          ],
        );

        // fit-content / max-content wrapping a percentage-width child (LayoutBuilder / infinite-width hazard).
        final kwBox = _el(
          'div',
          id: 'kw_$i',
          style: {
            'display': 'block',
            'width': widthKw,
            'background-color': 'rgb(241, 245, 249)',
            'padding-top': '6px',
            'padding-bottom': '6px',
            'padding-left': '8px',
            'padding-right': '8px',
          },
          kids: [
            if (i % 2 == 0)
              pctRowCell('kw_pct_$i')
            else
              _el(
                'div',
                id: 'kw_fill_$i',
                style: const {'width': '100%', 'height': '24px', 'background-color': 'rgb(226, 232, 240)'},
                text: const {'font-size': '12px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                kids: ['Full-width child inside $widthKw'],
              ),
          ],
        );

        // Unstretched flex column item (`_fitChild`) + inline-block `WidgetSpan` atom with percentage child.
        final fitColAndSpan = _el(
          'div',
          id: 'fitcol_$i',
          style: const {'display': 'flex', 'flex-direction': 'column', 'align-items': 'flex-start', 'row-gap': '8px'},
          kids: [
            _el(
              'div',
              id: 'fititem_$i',
              style: const {'background-color': 'rgb(224, 242, 254)'},
              kids: [pctRowCell('fitpct_$i')],
            ),
            _el(
              'p',
              id: 'inline_p_$i',
              style: const {'display': 'block'},
              text: const {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
              kids: [
                'Lead ',
                _el(
                  'span',
                  id: 'atom_$i',
                  style: const {'display': 'inline-block', 'background-color': 'rgb(254, 243, 199)'},
                  kids: [pctRowCell('atompct_$i')],
                ),
                ' trail',
              ],
            ),
          ],
        );

        // Aspect-ratio + dynamic vw min/max bounds (`ratioBounds` clamping) inside a block container.
        final (effMinW, effMaxW, effMinH, effMaxH) = switch (i % 4) {
          0 => ('50vw', 'none', 'auto', '100px'), // dynamic minWidth vs transferred ratio maxWidth
          1 => ('auto', '50vw', '200px', 'none'), // dynamic maxWidth vs transferred ratio minWidth
          2 => ('50vw', '200px', 'auto', 'none'), // dynamic minWidth vs fixed px maxWidth
          _ => (minWExpr, maxWExpr, minHExpr, maxHExpr),
        };
        final ratioBox = _el(
          'div',
          id: 'ratio_wrap_$i',
          style: const {'display': 'block', 'width': '100%'},
          kids: [
            _el(
              'div',
              id: 'ratio_$i',
              style: {
                'display': 'block',
                'aspect-ratio': ratio,
                if (effMinW != 'auto') 'min-width': effMinW,
                if (effMaxW != 'none') 'max-width': effMaxW,
                if (effMinH != 'auto') 'min-height': effMinH,
                if (effMaxH != 'none') 'max-height': effMaxH,
                'background-color': 'rgb(199, 210, 254)',
              },
              text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(30, 27, 75)'},
              kids: ['Ratio $ratio ($effMinW/$effMaxW)'],
            ),
          ],
        );

        // Negative margins, negative paddings, negative radii.
        final negBox = _el(
          'div',
          id: 'neg_$i',
          style: const {
            'display': 'block',
            'margin-top': '-8px',
            'margin-left': '-4px',
            'padding-top': '-6px',
            'padding-left': '-10px',
            'border-top-left-radius': '-12px',
            'border-bottom-right-radius': '-4px',
            'width': '180px',
            'height': '32px',
            'background-color': 'rgb(254, 226, 226)',
          },
          text: const {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(127, 29, 29)'},
          kids: ['Negative box $i'],
        );

        pages.add(
          _buildPage(
            _el(
              'body',
              id: 'h3_body_$i',
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'row-gap': '12px',
                'padding-top': '16px',
                'padding-bottom': '16px',
                'padding-left': '16px',
                'padding-right': '16px',
                'background-color': 'rgb(255, 255, 255)',
              },
              kids: [table, kwBox, fitColAndSpan, ratioBox, negBox],
            ),
            id: 'fuzz_crash_$i',
          ),
        );
      }

      final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h3_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final pkg = writePackage(pages, tmp.path, name: 'fuzz_h3_pkg', options: _baseOptions);

      // Verify runtime crash guards actually activated across the generated corpus:
      final allGeneratedCode = [
        for (final f in pkg.emitted.files)
          if (f.endsWith('.dart')) File(f).readAsStringSync(),
      ].join('\n');
      expect(allGeneratedCode, contains('TableBox('), reason: 'RE-1/RE-4 should fall back to TableBox for LayoutBuilder/responsive-col tables');
      expect(
        allGeneratedCode,
        anyOf(contains('ShrinkWidth('), contains('IntrinsicWidth(')),
        reason: 'RE-2 should hold fit/max-content boxes to their content',
      );
      expect(
        allGeneratedCode.contains('math.max<double>(') || allGeneratedCode.contains('math.min<double>('),
        isTrue,
        reason: 'RE-3 should emit dynamic min/max clamping for viewport-dynamic ratioBounds',
      );

      await _pubGetAndAnalyze(tmp.path);

      // Pump all 18 screens across mobile/tablet/desktop widths in flutter_test
      // and verify zero render/layout exceptions.
      final screenEntries = [for (final p in pages) "    '${p.id}': ${_className(p.id)}.new,"].join('\n');
      final testFile = File('${tmp.path}/test/fuzz_h3_pump_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzz_h3_pkg/fuzz_h3_pkg.dart';

void main() {
  final screens = <String, Widget Function()>{
$screenEntries
  };
  const sizes = [Size(360, 800), Size(768, 900), Size(1280, 900)];
  testWidgets('all 18 fuzz screens pump across 3 viewports with zero errors', (tester) async {
    for (final entry in screens.entries) {
      for (final size in sizes) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        final errors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details.exceptionAsString());
        };
        try {
          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(size: size),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: entry.value(),
              ),
            ),
          );
          await tester.pump();
          final caught = tester.takeException();
          expect(caught, isNull, reason: '\${entry.key} at \$size threw: \$caught');
          expect(errors, isEmpty, reason: '\${entry.key} at \$size reported FlutterErrors:\\n\${errors.join('\\n')}');
        } finally {
          FlutterError.onError = prevOnError;
          tester.view.reset();
        }
      }
    }
  });
}
''');

      final run = await Process.run(_flutter, ['test', '--no-pub', testFile.path], workingDirectory: tmp.path);
      expect(run.exitCode, 0, reason: 'Harness 3 flutter test failed:\n${run.stdout}\n${run.stderr}');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
