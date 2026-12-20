/// Regression tests for Wave 2 compact Flutter emission:
/// 1. Parameterized `const String` SVG template chunking (exact runtime bytes,
///    `$` escaping, lint-clean brace interpolation).
/// 2. Coalesced duplicate varying leaves across responsive `Pick` arms,
///    top-down `TableRow` folding, and post-state stride-k `TableBox` row
///    folding with clamped percentage share leaves.
/// 3. Typed data-record widget extraction (`required this.data`) preserving
///    the strict `<= 5` constructor parameter cap and `pure_states` liveness.
/// 4. JSX component/repeat provenance naming, `_uniteByComponent` boolean-prop
///    unification with list-`Sel` & budget guards, and hoisted `const _*Tone`
///    style-palette records (respecting enclosing multi-instance groups).
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  String? name,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  String? svg,
  Map<String, dynamic>? states,
  Map<String, dynamic>? component,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (name != null) 'name': name,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (svg != null) 'svg': svg,
  if (states != null) 'states': states,
  if (component != null) 'component': component,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _makePage(
  Map<String, dynamic> root, {
  String id = 'demo',
  int width = 1280,
  int height = 900,
  Map<String, List<String>>? stateIndex,
  Map<String, List<String>>? openers,
  Map<String, List<String>>? closers,
  List<Map<String, dynamic>>? extraViews,
}) => Page.fromJson(
  {
    'viewport': {'width': width, 'height': height},
    'fonts': const [],
    if (stateIndex != null) 'stateIndex': stateIndex,
    if (openers != null) 'openers': openers,
    if (closers != null) 'closers': closers,
    'root': root,
    if (extraViews != null)
      'views': [
        {
          'viewport': {'width': width, 'height': height},
          'root': root,
        },
        ...extraViews,
      ],
  },
  id: id,
);

String _emitSingle(
  Map<String, dynamic> root, {
  String id = 'demo',
  int width = 1280,
  int height = 900,
  Map<String, List<String>>? stateIndex,
  Map<String, List<String>>? openers,
  Map<String, List<String>>? closers,
  List<Map<String, dynamic>>? extraViews,
  Options options = const Options(plain: true, sourceShapeOnly: true, states: true, foldRepeats: true),
}) {
  final page = _makePage(
    root,
    id: id,
    width: width,
    height: height,
    stateIndex: stateIndex,
    openers: openers,
    closers: closers,
    extraViews: extraViews,
  );
  final tokens = Tokens();
  final em = Emitter(page, tokens, options: options);
  em.lower();
  em.render();
  tokens.frozen = true;
  return em.render();
}

void main() {
  group('Pass 1: Parameterized const String SVG template deduplication', () {
    test('deduplicates repeated SVG skeletons into const chunks with exact runtime bytes', () async {
      String makeShoeSvg(String viewBox, String gradId, String accent) =>
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="$viewBox" width="240" height="160">'
          '<defs><linearGradient id="$gradId" x1="0%" y1="0%" x2="100%" y2="100%">'
          '<stop offset="0%" stop-color="$accent"/><stop offset="100%" stop-color="#0F172A"/>'
          '</linearGradient></defs>'
          '<g fill="url(#$gradId)">'
          '<path d="M12 110 C42 60, 128 32, 224 94 L218 136 C152 146, 62 144, 12 110 Z"/>'
          '<path d="M36 96 C78 68, 140 62, 198 102" stroke="#FFFFFF" stroke-width="3" fill="none"/>'
          '<text x="20" y="30">\$180</text>'
          '</g></svg>';

      final svgA = makeShoeSvg('0 0 240 160', 'shoeGrad0', '#3B82F6');
      final svgB = makeShoeSvg('0 0 120 80', 'shoeGrad1', '#EF4444');
      final svgC = makeShoeSvg('10 10 240 160', 'shoeGrad2', '#10B981');

      final root = _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'width': '800px'},
        kids: [
          for (final (i, s) in [svgA, svgB, svgC].indexed)
            _el(
              'svg',
              id: 'svg_$i',
              style: const {'display': 'block', 'width': '120px', 'height': '80px'},
              svg: s,
            ),
        ],
      );

      final page = _makePage(root, id: 'svg_dedup');
      final tmp = Directory.systemTemp.createTempSync('h2f_svg_dedup_');
      try {
        final emitted = emitPages(
          [page],
          tmp.path,
          const Options(plain: true, sourceShapeOnly: true, states: false),
        );
        final stylesPath = emitted.files.firstWhere(
          (p) => p.endsWith('_styles.dart'),
          orElse: () => emitted.files.firstWhere((p) => p.endsWith('.dart')),
        );
        final stylesDart = File(stylesPath).readAsStringSync();

        expect(stylesDart, contains('const _svgChunk'));
        // Escaped literal dollar sign inside raw/interpolated string must be preserved safely.
        expect(stylesDart, contains(r'<text x="20" y="30">$180</text>'));
        // No unnecessary braces before `<` or `"` (lint cleanliness).
        expect(stylesDart, isNot(contains(r'${_svgChunk}<')));
        expect(stylesDart, isNot(contains(r'${_svgChunk}"')));

        // Compile & execute the generated SVG constants in Dart to prove 100% const + byte-for-byte parity.
        final svgDecls = StringBuffer();
        for (final line in stylesDart.split('\n')) {
          if (line.startsWith('const _svgChunk') || line.startsWith('const _svg') || line.startsWith('const vectorSvg')) {
            svgDecls.writeln(line);
          }
        }
        final probeNames = RegExp(r'^const ((?:_)?(?:vector)?[A-Za-z0-9_]*[Ss]vg[0-9A-Za-z_]*)\s*=', multiLine: true)
            .allMatches(svgDecls.toString())
            .map((m) => m.group(1)!)
            .where((n) => !n.startsWith('_svgChunk'))
            .toList();
        expect(probeNames.length, 3);

        final harness = File('${tmp.path}/check.dart')
          ..writeAsStringSync('''
${svgDecls.toString()}
const allSvgs = <String>[${probeNames.join(', ')}];
void main() {
  for (final s in allSvgs) {
    print(s);
  }
}
''');
        final res = await Process.run(Platform.resolvedExecutable, ['run', harness.path]);
        expect(res.exitCode, 0, reason: 'Failed to run const SVG harness:\n${res.stderr}');
        final runtimeLines = res.stdout.toString().trim().split('\n');
        expect(runtimeLines, [
          makeShoeSvg('0 0 240 160', 'a', '#3B82F6'),
          makeShoeSvg('0 0 120 80', 'a', '#EF4444'),
          makeShoeSvg('10 10 240 160', 'a', '#10B981'),
        ]);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('preserves CRLF bytes in shared SVG chunks even with varying triple-apostrophe values', () async {
      // Dart raw multiline strings (`r'''...'''`) strip `\r` from `\r\n`. Shared
      // chunks containing CRLF must emit escaped string literals so runtime SVG
      // bytes match identically.
      String makeCrlfSvg(String gradId, String accent) =>
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 160" width="240" height="160">'
          '<defs><linearGradient id="$gradId" x1="0%" y1="0%" x2="100%" y2="100%">'
          '<stop offset="0%" stop-color="$accent"/><stop offset="100%" stop-color="#0F172A"/>'
          '</linearGradient></defs>'
          '<g fill="url(#$gradId)">'
          '<path d="M12 110 C42 60, 128 32, 224 94 L218 136 C152 146, 62 144, 12 110 Z"/>'
          '<text x="12" y="24">Line 1\r\nLine 2\r\nLine 3</text>'
          '</g></svg>';

      final svgA = makeCrlfSvg("crlf'''Grad0", '#3B82F6');
      final svgB = makeCrlfSvg("crlf'''Grad1", '#EF4444');
      final svgC = makeCrlfSvg("crlf'''Grad2", '#10B981');

      final root = _el(
        'div',
        id: 'crlf_root',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'width': '800px'},
        kids: [
          for (final (i, s) in [svgA, svgB, svgC].indexed)
            _el(
              'svg',
              id: 'crlf_svg_$i',
              style: const {'display': 'block', 'width': '120px', 'height': '80px'},
              svg: s,
            ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_svg_crlf_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'svg_crlf')],
          tmp.path,
          const Options(plain: true, sourceShapeOnly: true, states: false),
        );
        final dartCode = File(emitted.files.firstWhere((p) => p.endsWith('svg_crlf.dart'))).readAsStringSync();
        expect(dartCode, contains('const _svgChunk'));
        // Shared chunks with CRLF must use escaped single-quoted strings with `\r\n`, not `r'''`.
        final chunkLines = [
          for (final l in dartCode.split('\n'))
            if (l.startsWith('const _svgChunk')) l,
        ];
        expect(chunkLines, isNotEmpty);
        for (final cl in chunkLines) {
          if (cl.contains(r'\r\n')) expect(cl, isNot(contains("r'''")));
        }

        final svgDecls = StringBuffer();
        for (final line in dartCode.split('\n')) {
          if (line.startsWith('const _svgChunk') || line.startsWith('const _svg')) {
            svgDecls.writeln(line);
          }
        }
        final probeNames = RegExp(r'^const (_svg\d+)\s*=', multiLine: true)
            .allMatches(svgDecls.toString())
            .map((m) => m.group(1)!)
            .toList();
        expect(probeNames.length, 3);

        final harness = File('${tmp.path}/check_crlf.dart')
          ..writeAsStringSync('''
import 'dart:convert';
${svgDecls.toString()}
const allSvgs = <String>[${probeNames.join(', ')}];
void main() {
  print(jsonEncode(allSvgs));
}
''');
        final res = await Process.run(Platform.resolvedExecutable, ['run', harness.path]);
        expect(res.exitCode, 0, reason: 'Failed to run CRLF SVG harness:\n${res.stderr}');
        final outJson = res.stdout.toString().trim();
        expect(outJson, contains(r'\r\n'));
        // Each of the 3 SVGs contains 2 CRLFs inside `<text>`, so 6 CRLFs survive intact.
        expect(outJson.split(r'\r\n').length - 1, 6);
        expect(outJson, contains("crlf'''Grad0"));
        expect(outJson, contains("crlf'''Grad1"));
        expect(outJson, contains("crlf'''Grad2"));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });
  });

  group('Pass 2 & 3: Leaf coalescing, top-down TableRow & post-state TableBox folding', () {
    test('coalesces identical varying leaves across responsive Pick arms in anonymous loops', () {
      Map<String, dynamic> buildTree(bool wide) => _el(
        'div',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
        kids: [
          for (var i = 0; i < 4; i++)
            _el(
              'div',
              id: 'row_$i',
              style: {
                'display': 'flex',
                'flex-direction': 'row',
                'padding-top': wide ? '12px' : '8px',
                'padding-bottom': wide ? '12px' : '8px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': 'rgb(248, 250, 252)',
                'column-gap': '12px',
              },
              kids: [
                _el(
                  'div',
                  id: 'slot_a_$i',
                  style: const {'display': 'block', 'background-color': 'rgb(226, 232, 240)', 'padding-left': '6px'},
                  kids: [
                    _el(
                      'span',
                      id: 't1_$i',
                      style: const {'display': 'inline'},
                      text: {'font-size': wide ? '14px' : '12px', 'color': 'rgb(15, 23, 42)'},
                      kids: ['Item $i'],
                    ),
                  ],
                ),
                _el(
                  'div',
                  id: 'slot_b_$i',
                  style: const {'display': 'block', 'padding-left': '6px'},
                  kids: [
                    _el(
                      'span',
                      id: 't2_$i',
                      style: const {'display': 'inline'},
                      text: {'font-size': '12px', 'color': 'rgb(100, 116, 139)'},
                      kids: ['Meta $i'],
                    ),
                  ],
                ),
              ],
            ),
        ],
      );

      final code = _emitSingle(
        buildTree(true),
        width: 1280,
        extraViews: [
          {
            'viewport': {'width': 390, 'height': 844},
            'root': buildTree(false),
          },
        ],
      );
      // Should fold into a single loop/widget with each distinct text passed ONCE per row (no duplicate columns).
      expect(RegExp(r"'Item 0'").allMatches(code).length, 1);
      expect(RegExp(r"'Meta 0'").allMatches(code).length, 1);
    });

    test('folds TableRow lists top-down after pruning dead tr:hover states', () {
      final rows = [
        ('94,210.50', '0.412', '38,814'),
        ('94,209.00', '1.250', '117,761'),
        ('94,207.50', '0.880', '82,902'),
        ('94,206.00', '2.100', '197,832'),
        ('94,204.50', '0.505', '47,573'),
      ];
      final root = _el(
        'table',
        id: 'book',
        style: const {
          'display': 'table',
          'width': '480px',
          'border-collapse': 'collapse',
          'background-color': 'rgb(15, 23, 42)',
        },
        kids: [
          _el(
            'tbody',
            id: 'tb',
            style: const {'display': 'table-row-group'},
            kids: [
              for (final (i, r) in rows.indexed)
                _el(
                  'tr',
                  id: 'tr_$i',
                  style: const {'display': 'table-row', 'position': 'relative'},
                  // Dead hover state (same background as rest) that gets pruned after `_finishWidgets`.
                  states: {
                    'tr_$i:hover': {
                      'style': {'background-color': 'rgba(0, 0, 0, 0)'},
                    },
                  },
                  kids: [
                    _el(
                      'td',
                      id: 'p_$i',
                      style: const {'display': 'table-cell', 'padding-top': '4px', 'padding-bottom': '4px'},
                      text: const {'font-size': '12px', 'color': 'rgb(34, 197, 94)'},
                      kids: [r.$1],
                    ),
                    _el(
                      'td',
                      id: 's_$i',
                      style: const {'display': 'table-cell', 'padding-top': '4px', 'padding-bottom': '4px'},
                      text: const {'font-size': '12px', 'color': 'rgb(226, 232, 240)'},
                      kids: [r.$2],
                    ),
                    _el(
                      'td',
                      id: 't_$i',
                      style: const {'display': 'table-cell', 'padding-top': '4px', 'padding-bottom': '4px'},
                      text: const {'font-size': '12px', 'color': 'rgb(148, 163, 184)'},
                      kids: [r.$3],
                    ),
                  ],
                ),
            ],
          ),
        ],
      );

      final code = _emitSingle(
        root,
        id: 'orderbook',
        stateIndex: {for (var i = 0; i < rows.length; i++) 'tr_$i:hover': ['tr_$i']},
      );
      // All 5 rows should fold into a single loop instead of 5 unrolled TableRow blocks.
      expect(code, contains('for (final '));
      expect(RegExp(r'TableRow\(').allMatches(code).length, lessThanOrEqualTo(2));
    });

    test('folds TableBox stride-k rows with clamped percentage bars post-state (plain & css_box) and preserves live hover', () {
      final rows = [
        ('94,210.50', '0.412', '38,814', '92%'),
        ('94,209.00', '1.250', '117,761', '74%'),
        ('94,207.50', '0.880', '82,902', '58%'),
        ('94,206.00', '2.100', '197,832', '41%'),
        ('94,204.50', '0.505', '47,573', '25%'),
      ];
      Map<String, dynamic> buildOrderTable({required bool liveHover}) => _el(
        'table',
        id: 'book',
        style: const {
          'display': 'table',
          'width': '480px',
          'border-collapse': 'collapse',
          'background-color': 'rgb(15, 23, 42)',
        },
        kids: [
          _el(
            'tbody',
            id: 'tb',
            style: const {'display': 'table-row-group'},
            kids: [
              for (final (i, r) in rows.indexed)
                _el(
                  'tr',
                  id: 'tr_$i',
                  style: const {
                    'display': 'table-row',
                    'position': 'relative',
                    'background-color': 'rgb(15, 23, 42)',
                    'border-bottom-width': '1px',
                    'border-bottom-style': 'solid',
                    'border-bottom-color': 'rgb(30, 41, 59)',
                  },
                  states: {
                    'tr_$i:hover': {
                      'style': {
                        'background-color': liveHover ? 'rgb(30, 41, 59)' : 'rgb(15, 23, 42)',
                      },
                    },
                  },
                  kids: [
                    _el(
                      'td',
                      id: 'p_$i',
                      style: const {'display': 'table-cell', 'position': 'relative', 'padding-top': '4px', 'padding-bottom': '4px'},
                      kids: [
                        _el(
                          'div',
                          id: 'bar_$i',
                          style: {
                            'display': 'block',
                            'position': 'absolute',
                            'top': '0px',
                            'bottom': '0px',
                            'right': '0px',
                            'width': r.$4,
                            'min-width': '4px',
                            'max-width': '100%',
                            'background-color': 'rgba(34, 197, 94, 0.14)',
                          },
                        ),
                        _el('span', id: 'pt_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(34, 197, 94)'}, kids: [r.$1]),
                      ],
                    ),
                    _el(
                      'td',
                      id: 's_$i',
                      style: const {
                        'display': 'table-cell',
                        'padding-top': '4px',
                        'padding-bottom': '4px',
                        'background-color': 'rgb(15, 23, 42)',
                      },
                      states: liveHover
                          ? {
                              's_$i:hover': {
                                'style': {'background-color': 'rgb(51, 65, 85)'},
                              },
                            }
                          : null,
                      text: const {'font-size': '12px', 'color': 'rgb(226, 232, 240)'},
                      kids: [r.$2],
                    ),
                    _el(
                      'td',
                      id: 't_$i',
                      style: const {'display': 'table-cell', 'padding-top': '4px', 'padding-bottom': '4px'},
                      text: const {'font-size': '12px', 'color': 'rgb(148, 163, 184)'},
                      kids: [r.$3],
                    ),
                  ],
                ),
            ],
          ),
        ],
      );

      final deadHoverCode = _emitSingle(
        buildOrderTable(liveHover: false),
        id: 'orderbook_tablebox',
        stateIndex: {for (var i = 0; i < rows.length; i++) 'tr_$i:hover': ['tr_$i']},
        options: const Options(plain: true, sourceShapeOnly: true, states: true, foldRepeats: true),
      );
      // Bordered collapsed table emits `TableBox` with `TableBand` + `TableSlot` spread-folded post-state:
      // 1 tbody band (`rows: 5`) + row 0 (omits default `row: 0`) + 1 folded loop band (rows 1..4) = 3.
      expect(deadHoverCode, contains('TableBox('));
      expect(deadHoverCode, contains('for (final '));
      expect(deadHoverCode, contains('...['));
      expect(deadHoverCode, contains('.clamp('));
      expect(RegExp(r'TableBand\(').allMatches(deadHoverCode).length, 3);

      // Live hover state MUST NOT be collapsed into a stateless loop without per-row state identity.
      final liveHoverCode = _emitSingle(
        buildOrderTable(liveHover: true),
        id: 'orderbook_live',
        stateIndex: {for (var i = 0; i < rows.length; i++) 's_$i:hover': ['s_$i']},
        options: const Options(plain: true, sourceShapeOnly: true, states: true, foldRepeats: true),
      );
      expect(liveHoverCode, contains('TableBox('));
      expect(liveHoverCode, anyOf(contains('StateOwner('), contains('MouseRegion('), contains('ListenableBuilder(')));
      // Live-hover cells keep their own distinct hover color (`rgb(51, 65, 85)` -> `0xFF334155`,
      // distinct from border color `0xFF1E293B`) and interactive stateful widget on the folded rows.
      expect(liveHoverCode, contains('Color(0xFF334155)'));
      expect(liveHoverCode, contains('extends StatefulWidget'));
      final loopIdx = liveHoverCode.indexOf('for (final ');
      if (loopIdx >= 0) {
        // When TableBox rows fold around stateful hover cells, the folded row slot inside the loop
        // body itself (not a later class/constructor declaration) must invoke the stateful cell widget.
        final statefulMatch = RegExp(r'class (_[A-Za-z0-9_]+) extends StatefulWidget').firstMatch(liveHoverCode);
        expect(statefulMatch, isNotNull);
        final nextClassIdx = liveHoverCode.indexOf('\nclass ', loopIdx);
        final loopSlice = nextClassIdx > loopIdx
            ? liveHoverCode.substring(loopIdx, nextClassIdx)
            : liveHoverCode.substring(loopIdx);
        expect(loopSlice, contains('${statefulMatch!.group(1)}('));
      }

      // Also verify `plain: false` CSS-box TableBox path folds stride-k rows with clamped percentage bars.
      final cssBoxCode = _emitSingle(
        buildOrderTable(liveHover: false),
        id: 'orderbook_cssbox',
        stateIndex: {for (var i = 0; i < rows.length; i++) 'tr_$i:hover': ['tr_$i']},
        options: const Options(plain: false, sourceShapeOnly: true, states: true, foldRepeats: true),
      );
      expect(cssBoxCode, contains('TableBox('));
      expect(cssBoxCode, contains('for (final '));
      expect(cssBoxCode, contains('...['));
      expect(cssBoxCode, contains('.clamp('));
      expect(RegExp(r'TableBand\(').allMatches(cssBoxCode).length, 3);
    });
  });

  group('Pass 4: Typed data-record widget extraction (<= 5 constructor params)', () {
    test('bundles 7 varying content leaves into required this.data record keeping <= 5 ctor params', () {
      Map<String, dynamic> richCard(int i) => _el(
        'article',
        id: 'card_$i',
        component: const {'name': 'IssueCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '14px',
          'padding-bottom': '14px',
          'padding-left': '16px',
          'padding-right': '16px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-top-left-radius': '10px',
          'border-top-right-radius': '10px',
          'border-bottom-right-radius': '10px',
          'border-bottom-left-radius': '10px',
        },
        kids: [
          _el(
            'div',
            id: 'top_$i',
            style: const {'display': 'flex', 'flex-direction': 'row', 'justify-content': 'space-between'},
            kids: [
              _el('span', id: 'key_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(100, 116, 139)'}, kids: ['ENG-${100 + i}']),
              _el('span', id: 'prio_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(239, 68, 68)'}, kids: ['P$i']),
            ],
          ),
          _el('h3', id: 'title_$i', style: const {'display': 'block'}, text: const {'font-size': '15px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'}, kids: ['Refactor parser pass $i']),
          _el('p', id: 'desc_$i', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: ['Detailed summary line for task $i']),
          _el(
            'div',
            id: 'meta_$i',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '10px'},
            kids: [
              _el('span', id: 'owner_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(51, 65, 85)'}, kids: ['Owner $i']),
              _el('span', id: 'team_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(59, 130, 246)'}, kids: ['Core-$i']),
              _el('span', id: 'eta_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['${i + 2}d']),
            ],
          ),
        ],
      );

      final root = _el(
        'section',
        id: 'board',
        component: const {'repeat': 'issues'},
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '420px'},
        kids: [for (var i = 0; i < 5; i++) richCard(i)],
      );

      final code = _emitSingle(root, id: 'board_screen');
      expect(code, contains('class _IssueCard extends StatelessWidget'));
      expect(code, contains('const _IssueCard({required this.data});'));
      expect(code, contains('data.'));
      // Data list should inherit JSX `repeat: 'issues'` provenance.
      expect(code, contains('const _issues ='));
      // Verify constructor param cap (<= 5 params on every generated widget).
      for (final m in RegExp(r'const (_[A-Za-z0-9_]+)\(\{([^}]*)\}\);').allMatches(code)) {
        final params = m.group(2)!.split(',').where((p) => p.trim().isNotEmpty).length;
        expect(params, lessThanOrEqualTo(5), reason: 'Widget ${m.group(1)} exceeded 5 params: ${m.group(2)}');
      }
    });
  });

  group('Pass 5: JSX component unification & hoisted style-tone records', () {
    test('unifies two structural variants of the same JSX component using its boolean prop', () {
      Map<String, dynamic> metricTile(int i, {required bool featured}) => _el(
        'div',
        id: 'tile_$i',
        component: {
          'name': 'MetricTile',
          'props': {'featured': featured},
        },
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '6px',
          'padding-top': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'padding-right': '16px',
          'background-color': featured ? 'rgb(15, 23, 42)' : 'rgb(255, 255, 255)',
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
          if (featured) 'box-shadow': '0px 8px 24px rgba(15, 23, 42, 0.25)',
        },
        kids: [
          _el('span', id: 'lbl_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['Metric $i']),
          _el(
            'div',
            id: 'valwrap_$i',
            style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
            kids: [
              _el(
                'span',
                id: 'val_$i',
                style: const {'display': 'inline'},
                text: {'font-size': '24px', 'font-weight': '700', 'color': featured ? 'rgb(255, 255, 255)' : 'rgb(15, 23, 42)'},
                kids: ['${(i + 1) * 142}'],
              ),
              if (featured)
                _el(
                  'div',
                  id: 'dot_$i',
                  style: const {
                    'display': 'block',
                    'width': '8px',
                    'height': '8px',
                    'background-color': 'rgb(34, 197, 94)',
                    'border-top-left-radius': '4px',
                    'border-top-right-radius': '4px',
                    'border-bottom-right-radius': '4px',
                    'border-bottom-left-radius': '4px',
                  },
                )
              else
                _el(
                  'span',
                  id: 'unit_$i',
                  style: const {'display': 'inline'},
                  text: const {'font-size': '12px', 'color': 'rgb(148, 163, 184)'},
                  kids: ['req/s'],
                ),
            ],
          ),
        ],
      );

      final root = _el(
        'div',
        id: 'grid',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'width': '800px'},
        kids: [
          metricTile(0, featured: false),
          metricTile(1, featured: true),
          metricTile(2, featured: false),
          metricTile(3, featured: true),
        ],
      );

      final code = _emitSingle(root, id: 'metrics_screen');
      // All 4 tiles unify into a single `_MetricTile` parameterized by `bool featured`.
      expect(RegExp(r'class _MetricTile\b').allMatches(code).length, 1);
      expect(code, isNot(contains('class _MetricTileAlt')));
      expect(code, contains('final bool featured;'));
    });

    test('hoists correlated style palettes into const _*Tone records on non-nested cells', () {
      const palettes = [
        ('rgb(220, 252, 231)', 'rgb(22, 163, 74)', 'rgb(21, 128, 61)'),
        ('rgb(219, 234, 254)', 'rgb(37, 99, 235)', 'rgb(29, 78, 216)'),
      ];
      final root = _el(
        'section',
        id: 'heatmap',
        component: const {'repeat': 'cohorts'},
        style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'wrap', 'column-gap': '6px', 'row-gap': '6px', 'width': '600px'},
        kids: [
          for (var i = 0; i < 8; i++)
            _el(
              'div',
              id: 'cell_$i',
              component: const {'name': 'RetentionCell', 'props': {}},
              style: {
                'display': 'flex',
                'flex-direction': 'column',
                'padding-top': '6px',
                'padding-bottom': '6px',
                'padding-left': '10px',
                'padding-right': '10px',
                'background-color': palettes[i % 2].$1,
                'border-top-width': '1px',
                'border-top-style': 'solid',
                'border-top-color': palettes[i % 2].$2,
                'border-top-left-radius': '6px',
                'border-top-right-radius': '6px',
                'border-bottom-right-radius': '6px',
                'border-bottom-left-radius': '6px',
              },
              kids: [
                _el(
                  'span',
                  id: 'pct_$i',
                  style: const {'display': 'inline'},
                  text: {'font-size': '13px', 'font-weight': '600', 'color': palettes[i % 2].$3},
                  kids: ['${92 - i * 4}%'],
                ),
                _el(
                  'span',
                  id: 'wk_$i',
                  style: const {'display': 'inline'},
                  text: {'font-size': '10px', 'color': palettes[i % 2].$2},
                  kids: ['W$i'],
                ),
              ],
            ),
        ],
      );

      final code = _emitSingle(root, id: 'retention_screen');
      expect(code, contains('class _RetentionCell extends StatelessWidget'));
      expect(code, contains('const _retentionCellTone ='));
      expect(code, contains('const _retentionCellToneAlt ='));
      expect(code, contains('tone: _retentionCellTone'));
    });

    test('skips tone hoisting on inner groups nested inside an enclosing multi-instance widget', () {
      const palettes = [
        ('rgb(239, 246, 255)', 'rgb(59, 130, 246)', 'rgb(30, 64, 175)'),
        ('rgb(240, 253, 244)', 'rgb(34, 197, 94)', 'rgb(22, 101, 52)'),
      ];
      final root = _el(
        'div',
        id: 'list',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '400px'},
        text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
        kids: [
          _el('h2', id: 'hdr', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: ['Schedule']),
          for (var i = 0; i < 6; i++)
            _el(
              'article',
              id: 'event_$i',
              component: const {'name': 'EventCard', 'props': {}},
              style: {
                'display': 'flex',
                'flex-direction': 'column',
                'row-gap': '4px',
                'padding-top': '10px',
                'padding-bottom': '10px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': palettes[i % 2].$1,
                'border-left-width': '4px',
                'border-left-style': 'solid',
                'border-left-color': palettes[i % 2].$2,
              },
              kids: [
                _el(
                  'h4',
                  id: 'eh_$i',
                  style: const {'display': 'block'},
                  text: {'font-size': '15px', 'font-weight': '600', 'color': palettes[i % 2].$3},
                  kids: ['Meeting $i'],
                ),
                // Inner repeated sub-group (3 style leaves + 1 text leaf <= 5 params) whose style leaves
                // vary in lockstep with outer EventCard: must skip tone-hoisting so outer `touches` succeeds.
                _el(
                  'div',
                  id: 'erow_$i',
                  attrs: const {'class': 'event-time-row'},
                  style: {
                    'display': 'flex',
                    'flex-direction': 'row',
                    'column-gap': '6px',
                    'background-color': palettes[i % 2].$1,
                    'border-top-width': '1px',
                    'border-top-style': 'solid',
                    'border-top-color': palettes[i % 2].$2,
                  },
                  kids: [
                    _el('span', id: 'st_$i', style: const {'display': 'inline'}, text: {'font-size': '12px', 'color': palettes[i % 2].$3}, kids: ['${9 + i}:00 – ${10 + i}:00']),
                  ],
                ),
              ],
            ),
        ],
      );

      final code = _emitSingle(root, id: 'schedule_screen');
      // Outer `_EventCard` MUST extract cleanly (inner row must NOT break outer `touches`).
      expect(code, contains('class _EventCard extends StatelessWidget'));
      expect(code, contains('const _eventCardTone ='));
      expect(code, isNot(contains('const _eventTimeRowTone')));
    });

    test('preserves data-record param when pure_states prunes parameters on interactive hover cards', () {
      Map<String, dynamic> hoverCard(int i) => _el(
        'article',
        id: 'hcard_$i',
        component: const {'name': 'TaskCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-top-left-radius': '10px',
          'border-top-right-radius': '10px',
          'border-bottom-right-radius': '10px',
          'border-bottom-left-radius': '10px',
        },
        states: {
          'hcard_$i:hover': {
            'style': {'background-color': 'rgb(248, 250, 252)'},
          },
        },
        kids: [
          _el('span', id: 'hk_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(100, 116, 139)'}, kids: ['LIN-${200 + i}']),
          _el('h3', id: 'ht_$i', style: const {'display': 'block'}, text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'}, kids: ['Task title $i']),
          _el('p', id: 'hd_$i', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(71, 85, 105)'}, kids: ['Task detail body $i']),
          _el('span', id: 'ha_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(59, 130, 246)'}, kids: ['Assignee $i']),
          _el('span', id: 'hb_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(16, 185, 129)'}, kids: ['Sprint $i']),
          _el('span', id: 'hc_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(245, 158, 11)'}, kids: ['${i + 1} pts']),
        ],
      );

      final root = _el(
        'section',
        id: 'col',
        component: const {'repeat': 'tasks'},
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '360px'},
        kids: [for (var i = 0; i < 5; i++) hoverCard(i)],
      );

      final code = _emitSingle(
        root,
        id: 'kanban_screen',
        stateIndex: {for (var i = 0; i < 5; i++) 'hcard_$i:hover': ['hcard_$i']},
      );
      expect(code, contains('class _TaskCard extends StatefulWidget'));
      expect(code, contains('const _TaskCard({required this.data});'));
      expect(code, contains('widget.data.'));
    });

    test('_uniteByComponent refuses to wrap unequal children lists in Sel', () {
      Map<String, dynamic> card(int i, {required bool withFooter}) => _el(
        'article',
        id: 'uc_$i',
        component: const {'name': 'FeedCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '6px',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-top-left-radius': '10px',
          'border-top-right-radius': '10px',
          'border-bottom-right-radius': '10px',
          'border-bottom-left-radius': '10px',
        },
        kids: [
          _el('h4', id: 'ut_$i', style: const {'display': 'block'}, text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'}, kids: ['Headline $i']),
          _el('p', id: 'ub_$i', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(71, 85, 105)'}, kids: ['Summary copy $i']),
          if (withFooter)
            _el('span', id: 'uf_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(100, 116, 139)'}, kids: ['Footer $i']),
        ],
      );

      final root = _el(
        'div',
        id: 'feed',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '400px'},
        kids: [
          card(0, withFooter: true),
          card(1, withFooter: true),
          card(2, withFooter: false),
          card(3, withFooter: false),
        ],
      );

      final code = _emitSingle(root, id: 'feed_screen');
      // Must NOT emit `children: (detailed ? [...] : [...])` list-level Sel duplication.
      expect(code, isNot(contains('children: (detailed ?')));
      expect(code, isNot(contains('children: (alt ?')));
      expect(code, contains('class _FeedCard extends StatelessWidget'));
    });

    test('_StyleSheet._maybeHoistDataField preserves substituted TextStyle Toks inside nested RecordX args', () {
      // Nested outer + inner data-record widgets where outer forwards a varying
      // TextStyle Tok into inner's `data: (style: ..., ...)` RecordX call site.
      // Regression test for `styles.dart` `_maybeHoistDataField` unwrapping `Tok`
      // before checking `subst.containsKey(val)`, which hardcoded `styles.*Text`.
      const colors = ['rgb(30, 64, 175)', 'rgb(22, 101, 52)', 'rgb(153, 27, 27)', 'rgb(107, 33, 168)', 'rgb(146, 64, 14)'];
      Map<String, dynamic> card(int i) => _el(
        'article',
        id: 'nc_$i',
        component: const {'name': 'ThreadCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
        },
        kids: [
          _el('span', id: 'na_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(100, 116, 139)'}, kids: ['Badge $i']),
          _el('span', id: 'ns_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(59, 130, 246)'}, kids: ['Inbox']),
          _el('span', id: 'nu_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(16, 185, 129)'}, kids: ['Active']),
          _el(
            'div',
            id: 'nin_$i',
            component: const {'name': 'ThreadSummary', 'props': {}},
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '4px',
              'padding-top': '6px',
              'padding-bottom': '6px',
              'background-color': 'rgb(248, 250, 252)',
            },
            kids: [
              _el('span', id: 'nt1_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: ['Sender $i']),
              _el('span', id: 'nt2_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(71, 85, 105)'}, kids: ['Time $i']),
              _el('span', id: 'nt3_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['Channel $i']),
              _el('span', id: 'nt4_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(51, 65, 85)'}, kids: ['Tag $i']),
              _el('span', id: 'nt5_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(30, 41, 59)'}, kids: ['Status $i']),
              _el(
                'p',
                id: 'np_$i',
                style: const {'display': 'block'},
                text: {'font-size': '14px', 'font-weight': '600', 'color': colors[i]},
                kids: ['Preview line $i'],
              ),
            ],
          ),
        ],
      );

      final root = _el(
        'div',
        id: 'inbox',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '420px'},
        text: const {'font-size': '12px', 'color': 'rgb(15, 23, 42)'},
        kids: [for (var i = 0; i < 5; i++) card(i)],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_nested_rec_');
      try {
        final emitted = emitPages(
          [_makePage(root, id: 'inbox_screen')],
          tmp.path,
          const Options(sourceShapeOnly: true, states: false, foldRepeats: true, splitStyles: true),
        );
        final screenCode = File(emitted.files.firstWhere((p) => p.endsWith('inbox_screen.dart'))).readAsStringSync();
        expect(screenCode, contains('class _ThreadSummary extends StatelessWidget'));
        expect(screenCode, contains('class _ThreadCard extends StatelessWidget'));
        // Outer `_ThreadCard` must forward `data.style` (NOT hardcoded `styles.*Text`) into `_ThreadSummary(data: ...)`.
        final outerIdx = screenCode.indexOf('class _ThreadCard extends StatelessWidget');
        final outerEnd = screenCode.indexOf('\nconst ', outerIdx);
        final outerBody = screenCode.substring(outerIdx, outerEnd > 0 ? outerEnd : screenCode.length);
        final summaryCallIdx = outerBody.indexOf('_ThreadSummary(');
        expect(summaryCallIdx, greaterThan(0));
        final summaryCall = outerBody.substring(summaryCallIdx);
        expect(summaryCall, contains('style: data.style'));
        expect(summaryCall, isNot(contains('style: styles.')));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('recursive nested JSX component with same name never creates a cyclic Sel or overflows _walk', () {
      // Exact trigger: flex-column TreeCard(header span, TreeCard(header span, "Done"))
      Map<String, dynamic> treeCard(String id, String heading, List<dynamic> bodyKids) => _el(
        'div',
        id: id,
        component: const {'name': 'TreeCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-top-left-radius': '8px',
          'border-top-right-radius': '8px',
          'border-bottom-right-radius': '8px',
          'border-bottom-left-radius': '8px',
        },
        kids: [
          _el('span', id: '${id}_hdr', style: const {'display': 'inline'}, text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'}, kids: [heading]),
          ...bodyKids,
        ],
      );

      final root = _el(
        'div',
        id: 'tree_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '480px'},
        kids: [
          treeCard('tc_outer', 'Parent task', [
            treeCard('tc_inner', 'Child task', [
              _el('span', id: 'tc_done', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(22, 163, 74)'}, kids: ['Done']),
            ]),
          ]),
        ],
      );

      for (final plain in [true, false]) {
        final code = _emitSingle(
          root,
          id: 'tree_screen',
          options: Options(plain: plain, sourceShapeOnly: true, states: false, foldRepeats: true),
        );
        expect(code, contains('Parent task'));
        expect(code, contains('Child task'));
        expect(code, contains('Done'));
      }
    });

    test('recursive same-class elements with opposite aria-expanded never cycle in _uniteByAttribute', () {
      // Pre-existing P1 repro: nested `class="card"` elements with opposite `aria-expanded`
      // values must never produce a cyclic Ref graph or overflow `_walk` in either plain mode.
      Map<String, dynamic> ariaCard(String id, String expanded, String heading, List<dynamic> bodyKids) => _el(
        'div',
        id: id,
        attrs: {'class': 'card', 'aria-expanded': expanded},
        component: const {'name': 'TreeCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-top-left-radius': '8px',
          'border-top-right-radius': '8px',
          'border-bottom-right-radius': '8px',
          'border-bottom-left-radius': '8px',
        },
        kids: [
          _el('span', id: '${id}_hdr', style: const {'display': 'inline'}, text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'}, kids: [heading]),
          ...bodyKids,
        ],
      );

      final root = _el(
        'div',
        id: 'aria_tree_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '480px'},
        kids: [
          ariaCard('ac_outer', 'true', 'Parent node', [
            ariaCard('ac_inner', 'false', 'Child node', [
              _el('span', id: 'ac_done', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(22, 163, 74)'}, kids: ['Done']),
            ]),
          ]),
        ],
      );

      for (final plain in [true, false]) {
        final code = _emitSingle(
          root,
          id: 'aria_tree_screen',
          options: Options(plain: plain, sourceShapeOnly: true, states: false, foldRepeats: true),
        );
        expect(code, contains('Parent node'));
        expect(code, contains('Child node'));
        expect(code, contains('Done'));
      }
    });

    test('pure_states auto-popovers use distinct ValueNotifier TapRegion groupIds without const Object() tokens', () {
      // Two auto-popovers sharing cleaned prefix (`menu`) plus a repeat named `menuPopoverGroup`
      // must use their own runtime ValueNotifier<bool> as TapRegion.groupId (never canonicalized
      // `const Object()` tokens) and emit zero duplicate top-level declarations.
      final root = _el(
        'div',
        id: 'pop_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '420px'},
        kids: [
          _el(
            'section',
            id: 'pop_list',
            component: const {'repeat': 'menuPopoverGroup'},
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px'},
            kids: [
              for (var i = 0; i < 3; i++)
                _el(
                  'div',
                  id: 'pop_row_$i',
                  component: const {'name': 'ActionRow', 'props': {}},
                  style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'padding-top': '6px', 'padding-bottom': '6px', 'background-color': 'rgb(255, 255, 255)'},
                  kids: [
                    _el('span', id: 'pr_a_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: ['Item $i']),
                    _el('span', id: 'pr_b_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['Desc $i']),
                  ],
                ),
            ],
          ),
          _el('button', id: 'btn_a', attrs: const {'popovertarget': 'menu_a'}, style: const {'display': 'block'}, kids: ['Open A']),
          _el(
            'div',
            id: 'menu_a',
            attrs: const {'id': 'menu', 'popover': 'auto'},
            style: const {'display': 'none', 'background-color': 'rgb(255, 255, 255)'},
            states: const {
              'menu_a:popover-open': {'style': {'display': 'block'}},
            },
            kids: ['Menu A'],
          ),
          _el('button', id: 'btn_b', attrs: const {'popovertarget': 'menu_b'}, style: const {'display': 'block'}, kids: ['Open B']),
          _el(
            'div',
            id: 'menu_b',
            attrs: const {'id': 'menu', 'popover': 'auto'},
            style: const {'display': 'none', 'background-color': 'rgb(255, 255, 255)'},
            states: const {
              'menu_b:popover-open': {'style': {'display': 'block'}},
            },
            kids: ['Menu B'],
          ),
        ],
      );

      final code = _emitSingle(
        root,
        id: 'pop_collision_screen',
        stateIndex: const {
          'menu_a:popover-open': ['menu_a'],
          'menu_b:popover-open': ['menu_b'],
        },
        openers: const {
          'menu_a:popover-open': ['btn_a'],
          'menu_b:popover-open': ['btn_b'],
        },
        closers: const {
          'menu_a:popover-open': ['btn_a'],
          'menu_b:popover-open': ['btn_b'],
        },
      );
      expect(code, contains('const _menuPopoverGroup ='));
      expect(code, isNot(contains('= Object();')));
      expect(code, contains('TapRegionSurface('));
      expect(code, contains('CallbackShortcuts('));
      final groupIds = RegExp(r'TapRegion\(\s*groupId:\s*([^,\n]+)')
          .allMatches(code)
          .map((m) => m.group(1)!.trim())
          .toList();
      expect(groupIds.length, 4, reason: 'Expected 2 trigger + 2 panel TapRegions, got: $groupIds');
      final distinctGroups = groupIds.toSet();
      expect(distinctGroups.length, 2, reason: 'Two sibling popovers must have distinct runtime groupIds: $groupIds');
      for (final g in distinctGroups) {
        expect(groupIds.where((x) => x == g).length, 2, reason: 'Each popover trigger & panel must share groupId $g');
      }
      final topConsts = RegExp(r'^const (_[A-Za-z0-9_]+)\s*=', multiLine: true)
          .allMatches(code)
          .map((m) => m.group(1)!)
          .toList();
      expect(topConsts.toSet().length, topConsts.length, reason: 'Duplicate top-level consts: $topConsts');
    });

    test('extracted popover widget emits TapRegion + Escape on typed ValueNotifier param without const collisions', () {
      Map<String, dynamic> menuHolder(String idPrefix, String popId, String btnLabel, String panelLabel) => _el(
        'section',
        id: '${idPrefix}_holder',
        component: const {'name': 'MenuHolder', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '6px',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'padding-left': '12px',
          'padding-right': '12px',
          'background-color': 'rgb(248, 250, 252)',
        },
        kids: [
          _el(
            'button',
            id: '${idPrefix}_btn',
            attrs: {'popovertarget': popId},
            style: const {
              'display': 'block',
              'padding-top': '6px',
              'padding-bottom': '6px',
              'background-color': 'rgb(255, 255, 255)',
            },
            text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'},
            kids: [btnLabel],
          ),
          _el(
            'div',
            id: popId,
            attrs: {'id': popId, 'popover': 'auto'},
            style: const {
              'display': 'none',
              'padding-top': '8px',
              'padding-bottom': '8px',
              'background-color': 'rgb(255, 255, 255)',
            },
            text: const {'font-size': '13px', 'color': 'rgb(30, 41, 59)'},
            states: {
              '$popId:popover-open': {'style': {'display': 'block'}},
            },
            kids: [panelLabel],
          ),
        ],
      );

      final root = _el(
        'div',
        id: 'mh_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '420px'},
        kids: [
          _el(
            'section',
            id: 'mh_list',
            component: const {'repeat': 'menuPopoverGroup'},
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px'},
            kids: [
              for (var i = 0; i < 3; i++)
                _el(
                  'div',
                  id: 'mh_row_$i',
                  component: const {'name': 'ActionRow', 'props': {}},
                  style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'padding-top': '6px', 'padding-bottom': '6px', 'background-color': 'rgb(255, 255, 255)'},
                  kids: [
                    _el('span', id: 'mhr_a_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: ['Row $i']),
                    _el('span', id: 'mhr_b_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['Meta $i']),
                  ],
                ),
            ],
          ),
          menuHolder('m1', 'menu', 'Open Menu', 'Menu Panel'),
          menuHolder('m2', 'tools', 'Open Tools', 'Tools Panel'),
        ],
      );

      final code = _emitSingle(
        root,
        id: 'menu_holder_screen',
        stateIndex: const {
          'menu:popover-open': ['menu'],
          'tools:popover-open': ['tools'],
        },
        openers: const {
          'menu:popover-open': ['m1_btn'],
          'tools:popover-open': ['m2_btn'],
        },
        closers: const {
          'menu:popover-open': ['m1_btn'],
          'tools:popover-open': ['m2_btn'],
        },
      );
      expect(code, contains('const _menuPopoverGroup ='));
      expect(code, isNot(contains('= Object();')));
      expect(code, contains('TapRegionSurface('));
      expect(code, contains('class _MenuHolder extends StatelessWidget'));
      final holderStart = code.indexOf('class _MenuHolder ');
      final holderNext = code.indexOf('\nclass ', holderStart + 1);
      final holderCode = holderNext > holderStart ? code.substring(holderStart, holderNext) : code.substring(holderStart);
      expect(holderCode, contains('ValueNotifier<bool>'));
      expect(holderCode, contains('CallbackShortcuts('));
      final holderGroups = RegExp(r'TapRegion\(\s*groupId:\s*([^,\n]+)')
          .allMatches(holderCode)
          .map((m) => m.group(1)!.trim())
          .toList();
      expect(holderGroups.length, 2, reason: 'Extracted _MenuHolder must wrap both trigger and panel in TapRegion: $holderCode');
      expect(holderGroups.toSet().length, 1, reason: 'Trigger and panel inside _MenuHolder must share the typed notifier param: $holderGroups');
      final passedNotifiers = RegExp(r'_MenuHolder\([^)]*?open:\s*([A-Za-z0-9_.]+)')
          .allMatches(code)
          .map((m) => m.group(1)!)
          .toSet();
      expect(passedNotifiers.length, 2, reason: 'Two _MenuHolder instances must receive two distinct state notifiers: $passedNotifiers');
      final topConsts = RegExp(r'^const (_[A-Za-z0-9_]+)\s*=', multiLine: true)
          .allMatches(code)
          .map((m) => m.group(1)!)
          .toList();
      expect(topConsts.toSet().length, topConsts.length, reason: 'Duplicate top-level consts: $topConsts');
    });

    test('widget allocator avoids screen State, _Tokens, and stateful _Def State class collisions', () {
      Map<String, dynamic> namedBox(String compName, String id, String title, String subtitle, {bool bindVar = false, bool hover = false}) => {
        ..._el(
          'div',
          id: id,
          component: {'name': compName, 'props': const <String, Object?>{}},
          style: {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '6px',
            'padding-top': '10px',
            'padding-bottom': '10px',
            'padding-left': '12px',
            'padding-right': '12px',
            'background-color': bindVar ? 'rgb(59, 130, 246)' : 'rgb(255, 255, 255)',
          },
          states: hover
              ? {
                  '$id:hover': {'style': {'background-color': 'rgb(241, 245, 249)'}},
                }
              : null,
          kids: [
            _el('span', id: '${id}_a', style: const {'display': 'inline'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: [title]),
            _el('span', id: '${id}_b', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: [subtitle]),
          ],
        ),
        if (bindVar) 'vars': const {'background-color': '--brand'},
      };

      final page = Page.fromJson(
        {
          'viewport': {'width': 1280, 'height': 900},
          'fonts': const [],
          'tokens': {'--brand': '#3B82F6'},
          'stateIndex': {
            'pop_x:popover-open': ['pop_x'],
            'c_0:hover': ['c_0'],
            'c_1:hover': ['c_1'],
          },
          'openers': {
            'pop_x:popover-open': ['pop_btn'],
          },
          'closers': {
            'pop_x:popover-open': ['pop_btn'],
          },
          'root': _el(
            'div',
            id: 'col_root',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '480px'},
            kids: [
              // Component whose name collides with `_PopCollisionScreenState`.
              namedBox('PopCollisionScreenState', 's_0', 'State A', 'Sub A'),
              namedBox('PopCollisionScreenState', 's_1', 'State B', 'Sub B'),
              // Component whose name collides with inline `abstract final class _Tokens`.
              namedBox('Tokens', 't_0', 'Token A', 'Sub A', bindVar: true),
              namedBox('Tokens', 't_1', 'Token B', 'Sub B', bindVar: true),
              // Stateful `Card` alongside sibling component named `CardState`.
              namedBox('Card', 'c_0', 'Card A', 'Hover A', hover: true),
              namedBox('Card', 'c_1', 'Card B', 'Hover B', hover: true),
              namedBox('CardState', 'cs_0', 'CardState A', 'Sub A'),
              namedBox('CardState', 'cs_1', 'CardState B', 'Sub B'),
              // Screen-level state so `PopCollisionScreen` itself emits `_PopCollisionScreenState`.
              _el('button', id: 'pop_btn', attrs: const {'popovertarget': 'pop_x'}, style: const {'display': 'block'}, kids: ['Toggle']),
              _el(
                'div',
                id: 'pop_x',
                attrs: const {'id': 'pop_x', 'popover': 'auto'},
                style: const {'display': 'none', 'background-color': 'rgb(255, 255, 255)'},
                states: const {
                  'pop_x:popover-open': {'style': {'display': 'block'}},
                },
                kids: ['Popup'],
              ),
            ],
          ),
        },
        id: 'pop_collision_screen',
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_name_collision_');
      try {
        final detailed = emitPagesDetailed(
          [page],
          tmp.path,
          const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: false, foldRepeats: true),
        );
        final allSrc = Directory(tmp.path)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart') && f.path.contains('pop_collision_screen'))
            .map((f) => f.readAsStringSync())
            .join('\n');

        expect(allSrc, contains('class _PopCollisionScreenState extends State<PopCollisionScreen>'));
        expect(allSrc, contains('abstract final class _Tokens'));
        expect(allSrc, contains('class _Card extends StatefulWidget'));
        expect(allSrc, contains('class _CardWidgetState extends State<_Card>'));
        final classNames = RegExp(r'^(?:abstract\s+|final\s+)*class\s+([A-Za-z_][A-Za-z0-9_]*)\b', multiLine: true)
            .allMatches(allSrc)
            .map((m) => m.group(1)!)
            .toList();
        expect(classNames.toSet().length, classNames.length, reason: 'Duplicate class declarations: $classNames');

        final manifest = detailed.manifest;
        final tokenDecls = manifest.declarations.where((d) => d.name == '_Tokens').toList();
        expect(tokenDecls.length, 1);
        expect(tokenDecls.single.kind, 'helper');
        expect(tokenDecls.single.usesContext, isFalse, reason: '_Tokens manifest entry must stay the token class, not be overwritten by a widget');
        expect(
          manifest.declarations.any((d) => d.kind == 'helper' && d.usesContext && d.name.startsWith('_Tokens') && d.name != '_Tokens'),
          isTrue,
          reason: 'Renamed Tokens component widget must be recorded separately in manifest',
        );
        expect(
          manifest.declarations.any(
            (d) => d.kind == 'helper' && d.usesContext && d.name.startsWith('_PopCollisionScreenState') && d.name != '_PopCollisionScreenState',
          ),
          isTrue,
          reason: 'Renamed PopCollisionScreenState component widget must avoid screen State name',
        );
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('late stateful disclosure and radio synthesis reserve _Tokens and screen State names', () {
      Page makeLateCollisionPage({required String compName, required bool radio}) {
        final stateIndex = <String, List<String>>{
          'pop_x:popover-open': ['pop_x'],
        };
        final openers = <String, List<String>>{
          'pop_x:popover-open': ['pop_btn'],
        };
        final closers = <String, List<String>>{
          'pop_x:popover-open': ['pop_btn'],
        };
        Map<String, dynamic> widgetChild;
        if (!radio) {
          stateIndex['faq:open'] = ['faq', 'faq_ans'];
          openers['faq:open'] = ['faq_sum'];
          closers['faq:open'] = ['faq_sum'];
          widgetChild = _el(
            'details',
            id: 'faq',
            component: {'name': compName, 'props': const <String, Object?>{}},
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '6px',
              'padding-top': '8px',
              'padding-bottom': '8px',
              'background-color': 'rgb(255, 255, 255)',
            },
            states: const {
              'faq:open': {'attrs': {'open': ''}},
            },
            kids: [
              _el(
                'summary',
                id: 'faq_sum',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                kids: const ['Question'],
              ),
              _el(
                'p',
                id: 'faq_ans',
                style: const {'display': 'none'},
                text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'},
                states: const {
                  'faq:open': {'style': {'display': 'block'}},
                },
                kids: const ['Answer'],
              ),
            ],
          );
        } else {
          for (var idx = 0; idx < 3; idx++) {
            final k = idx == 0 ? 'rinp1_0:not(:checked)' : 'rinp1_$idx:checked';
            stateIndex[k] = ['rlbl1_$idx'];
          }
          widgetChild = _el(
            'div',
            id: 'rrow1',
            component: {'name': compName, 'props': const <String, Object?>{}},
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
            kids: [
              for (final (idx, lbl) in [(0, 'S'), (1, 'M'), (2, 'L')])
                _el(
                  'label',
                  id: 'rlbl1_$idx',
                  style: {
                    'display': 'block',
                    'padding-top': '4px',
                    'padding-bottom': '4px',
                    'padding-left': '8px',
                    'padding-right': '8px',
                    'background-color': idx == 0 ? 'rgb(20, 22, 28)' : 'rgb(238, 240, 244)',
                  },
                  text: {'font-size': '13px', 'color': idx == 0 ? 'rgb(255, 255, 255)' : 'rgb(20, 22, 28)'},
                  states: idx == 0
                      ? const {
                          'rinp1_0:not(:checked)': {
                            'style': {'background-color': 'rgb(238, 240, 244)'},
                            'text': {'color': 'rgb(20, 22, 28)'},
                          },
                        }
                      : {
                          'rinp1_$idx:checked': const {
                            'style': {'background-color': 'rgb(20, 22, 28)'},
                            'text': {'color': 'rgb(255, 255, 255)'},
                          },
                        },
                  kids: [
                    _el(
                      'input',
                      id: 'rinp1_$idx',
                      attrs: {'type': 'radio', 'name': 'sz1', if (idx == 0) 'checked': ''},
                      style: const {'display': 'none'},
                    ),
                    lbl,
                  ],
                ),
            ],
          );
        }

        return Page.fromJson(
          {
            'viewport': {'width': 480, 'height': 640},
            'fonts': const [],
            'tokens': {'--brand': '#3B82F6'},
            'stateIndex': stateIndex,
            'openers': openers,
            'closers': closers,
            'root': {
              ..._el(
                'div',
                id: 'late_root',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'row-gap': '8px',
                  'width': '480px',
                  'background-color': 'rgb(59, 130, 246)',
                },
                kids: [
                  widgetChild,
                  _el('button', id: 'pop_btn', attrs: const {'popovertarget': 'pop_x'}, style: const {'display': 'block'}, kids: const ['Toggle']),
                  _el(
                    'div',
                    id: 'pop_x',
                    attrs: const {'id': 'pop_x', 'popover': 'auto'},
                    style: const {'display': 'none', 'background-color': 'rgb(255, 255, 255)'},
                    states: const {
                      'pop_x:popover-open': {'style': {'display': 'block'}},
                    },
                    kids: const ['Popup'],
                  ),
                ],
              ),
              'vars': const {'background-color': '--brand'},
            },
          },
          id: 'pop_collision_screen',
        );
      }

      for (final radio in [false, true]) {
        for (final compName in ['Tokens', 'PopCollisionScreenState']) {
          final tmp = Directory.systemTemp.createTempSync('h2f_late_col_');
          try {
            final detailed = emitPagesDetailed(
              [makeLateCollisionPage(compName: compName, radio: radio)],
              tmp.path,
              const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: false, foldRepeats: true),
            );
            final allSrc = Directory(tmp.path)
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart') && f.path.contains('pop_collision_screen'))
                .map((f) => f.readAsStringSync())
                .join('\n');

            expect(allSrc, contains('class _PopCollisionScreenState extends State<PopCollisionScreen>'));
            expect(allSrc, contains('abstract final class _Tokens'));
            expect(
              allSrc,
              contains('class _${compName}Alt extends StatefulWidget'),
              reason: 'Late synthesized widget must avoid _$compName and remain StatefulWidget (radio=$radio)',
            );
            expect(
              allSrc,
              contains(radio ? 'var _selected = 0;' : 'var _open = false;'),
              reason: 'Fixture must genuinely trigger late ${radio ? 'radio-group' : 'disclosure'} synthesis',
            );
            final classNames = RegExp(r'^(?:abstract\s+|final\s+)*class\s+([A-Za-z_][A-Za-z0-9_]*)\b', multiLine: true)
                .allMatches(allSrc)
                .map((m) => m.group(1)!)
                .toList();
            expect(
              classNames.toSet().length,
              classNames.length,
              reason: 'Duplicate class declarations for radio=$radio compName=$compName: $classNames',
            );
            final tokenDecls = detailed.manifest.declarations.where((d) => d.name == '_Tokens').toList();
            expect(tokenDecls.length, 1);
            expect(tokenDecls.single.usesContext, isFalse, reason: '_Tokens metadata overwritten for radio=$radio compName=$compName');
          } finally {
            if (tmp.existsSync()) tmp.deleteSync(recursive: true);
          }
        }
      }
    });

    test('library name allocator prevents duplicate _wordJoiner and _svgChunk private constants', () {
      // 1. Repeat named `wordJoiner` alongside `req/s` text that emits `const _wordJoiner`.
      final wjRoot = _el(
        'div',
        id: 'wj_root',
        component: const {'repeat': 'wordJoiner'},
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px', 'width': '400px'},
        kids: [
          for (var i = 0; i < 4; i++)
            _el(
              'div',
              id: 'wj_tile_$i',
              component: const {'name': 'MetricTile', 'props': {}},
              style: const {
                'display': 'flex',
                'flex-direction': 'row',
                'justify-content': 'space-between',
                'padding-top': '10px',
                'padding-bottom': '10px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': 'rgb(255, 255, 255)',
              },
              kids: [
                _el('span', id: 'wj_k_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: ['Rate $i']),
                _el('span', id: 'wj_v_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(59, 130, 246)'}, kids: ['${100 + i} req/s']),
              ],
            ),
        ],
      );
      final wjCode = _emitSingle(wjRoot, id: 'wj_screen');
      expect(RegExp(r'^const _wordJoiner\s*=', multiLine: true).allMatches(wjCode).length, lessThanOrEqualTo(1));

      // 2. Repeat named `svgChunk` alongside inline factored SVGs that emit `const _svgChunk*`.
      String makeInlineSvg(String gradId, String accent) =>
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 160" width="240" height="160">'
          '<defs><linearGradient id="$gradId" x1="0%" y1="0%" x2="100%" y2="100%">'
          '<stop offset="0%" stop-color="$accent"/><stop offset="100%" stop-color="#0F172A"/>'
          '</linearGradient></defs>'
          '<g fill="url(#$gradId)">'
          '<path d="M12 110 C42 60, 128 32, 224 94 L218 136 C152 146, 62 144, 12 110 Z"/>'
          '</g></svg>';

      final scRoot = _el(
        'div',
        id: 'sc_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '480px'},
        kids: [
          _el(
            'div',
            id: 'sc_svgs',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
            kids: [
              _el('svg', id: 'sc_s0', style: const {'display': 'block', 'width': '80px', 'height': '60px'}, svg: makeInlineSvg('g0', '#3B82F6')),
              _el('svg', id: 'sc_s1', style: const {'display': 'block', 'width': '80px', 'height': '60px'}, svg: makeInlineSvg('g1', '#EF4444')),
              _el('svg', id: 'sc_s2', style: const {'display': 'block', 'width': '80px', 'height': '60px'}, svg: makeInlineSvg('g2', '#10B981')),
            ],
          ),
          _el(
            'section',
            id: 'sc_list',
            component: const {'repeat': 'svgChunk'},
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
            kids: [
              for (var i = 0; i < 4; i++)
                _el(
                  'article',
                  id: 'sc_card_$i',
                  component: const {'name': 'IssueCard', 'props': {}},
                  style: const {
                    'display': 'flex',
                    'flex-direction': 'row',
                    'justify-content': 'space-between',
                    'padding-top': '10px',
                    'padding-bottom': '10px',
                    'padding-left': '12px',
                    'padding-right': '12px',
                    'background-color': 'rgb(255, 255, 255)',
                  },
                  kids: [
                    _el('span', id: 'sc_a_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: ['ENG-$i']),
                    _el('span', id: 'sc_b_$i', style: const {'display': 'inline'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: ['Title $i']),
                  ],
                ),
            ],
          ),
        ],
      );
      final scCode = _emitSingle(scRoot, id: 'sc_screen');
      expect(RegExp(r'^const _svgChunk\s*=', multiLine: true).allMatches(scCode).length, 1);
      // Both the repeat data list and the SVG chunks must have unique top-level names.
      final topConsts = RegExp(r'^const (_[A-Za-z0-9_]+)\s*=', multiLine: true)
          .allMatches(scCode)
          .map((m) => m.group(1)!)
          .toList();
      expect(topConsts.toSet().length, topConsts.length, reason: 'Duplicate top-level consts: $topConsts');
    });

    test('manifest preserves bundled RecordX column schemas and resolves hoisted tone metadata', () {
      const palettes = [
        ('rgb(220, 252, 231)', 'rgb(22, 163, 74)', 'rgb(21, 128, 61)'),
        ('rgb(219, 234, 254)', 'rgb(37, 99, 235)', 'rgb(29, 78, 216)'),
      ];
      final root = _el(
        'div',
        id: 'm_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px', 'width': '600px'},
        kids: [
          // 1. 7-field bundled IssueCard repeat (`_issues`)
          _el(
            'section',
            id: 'm_issues',
            component: const {'repeat': 'issues'},
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px'},
            kids: [
              for (var i = 0; i < 5; i++)
                _el(
                  'article',
                  id: 'mi_$i',
                  component: const {'name': 'IssueCard', 'props': {}},
                  style: const {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'row-gap': '6px',
                    'padding-top': '10px',
                    'padding-bottom': '10px',
                    'padding-left': '12px',
                    'padding-right': '12px',
                    'background-color': 'rgb(255, 255, 255)',
                    'border-top-width': '1px',
                    'border-top-style': 'solid',
                    'border-top-color': 'rgb(226, 232, 240)',
                  },
                  kids: [
                    _el('span', id: 'mk_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(100, 116, 139)'}, kids: ['ENG-${100 + i}']),
                    _el('span', id: 'mp_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(239, 68, 68)'}, kids: ['P$i']),
                    _el('h3', id: 'mt_$i', style: const {'display': 'block'}, text: const {'font-size': '15px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'}, kids: ['Task $i']),
                    _el('p', id: 'md_$i', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: ['Summary $i']),
                    _el('span', id: 'mo_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(51, 65, 85)'}, kids: ['Owner $i']),
                    _el('span', id: 'mc_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(59, 130, 246)'}, kids: ['Core-$i']),
                    _el('span', id: 'me_$i', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['${i + 1}d']),
                  ],
                ),
            ],
          ),
          // 2. Tone-hoisted RetentionCell repeat (`_cohorts`)
          _el(
            'section',
            id: 'm_cohorts',
            component: const {'repeat': 'cohorts'},
            style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'wrap', 'column-gap': '6px', 'row-gap': '6px'},
            kids: [
              for (var i = 0; i < 6; i++)
                _el(
                  'div',
                  id: 'mc_cell_$i',
                  component: const {'name': 'RetentionCell', 'props': {}},
                  style: {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'padding-top': '6px',
                    'padding-bottom': '6px',
                    'padding-left': '10px',
                    'padding-right': '10px',
                    'background-color': palettes[i % 2].$1,
                    'border-top-width': '1px',
                    'border-top-style': 'solid',
                    'border-top-color': palettes[i % 2].$2,
                  },
                  kids: [
                    _el('span', id: 'mc_p_$i', style: const {'display': 'inline'}, text: {'font-size': '13px', 'font-weight': '600', 'color': palettes[i % 2].$3}, kids: ['${90 - i * 5}%']),
                    _el('span', id: 'mc_w_$i', style: const {'display': 'inline'}, text: {'font-size': '10px', 'color': palettes[i % 2].$2}, kids: ['W$i']),
                  ],
                ),
            ],
          ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_manifest_w2_');
      try {
        final emitted = emitPagesDetailed(
          [_makePage(root, id: 'manifest_screen')],
          tmp.path,
          const Options(plain: true, sourceShapeOnly: true, states: false, foldRepeats: true),
        );
        final manifest = emitted.manifest;
        final issuesTable = manifest.repeatTables.firstWhere((t) => t.name == '_issues');
        expect(issuesTable.params.length, 7, reason: 'Bundled IssueCard table must retain all 7 column schemas');
        expect(issuesTable.rows.length, 5);

        final cohortsTable = manifest.repeatTables.firstWhere((t) => t.name == '_cohorts');
        final toneParam = cohortsTable.params.firstWhere((p) => p.name == 'tone');
        expect(toneParam.semanticRole, 'color');
        final firstToneRow = cohortsTable.rows.first['tone'];
        expect(firstToneRow, isA<Map<String, Object?>>(), reason: 'Tone cell must resolve to structured map, not raw identifier string');

        final allDecls = manifest.declarations;
        final cohortsDecl = allDecls.firstWhere((d) => d.name == '_cohorts');
        expect(cohortsDecl.hasColor, isTrue);
        final toneDecl = allDecls.firstWhere((d) => d.name == '_retentionCellTone');
        expect(toneDecl.isConst, isTrue);
        expect(toneDecl.hasColor, isTrue);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('_uniteByComponent hasListSel rejects unequal children lists inside nested Ref children', () {
      // Exact trigger: FeedCard with 5 common spans then a nested flex section with optional footer.
      Map<String, dynamic> feedCard(int i, {required bool withFooter}) => _el(
        'article',
        id: 'nf_$i',
        component: const {'name': 'FeedCard', 'props': {}},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '6px',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
        },
        kids: [
          for (var s = 0; s < 5; s++)
            _el('span', id: 'nfs_${i}_$s', style: const {'display': 'inline'}, text: const {'font-size': '12px', 'color': 'rgb(15, 23, 42)'}, kids: ['Fixed label $s']),
          _el(
            'section',
            id: 'nf_sec_$i',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px', 'padding-top': '8px'},
            kids: [
              _el('h4', id: 'nfh_$i', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: ['Card $i']),
              if (withFooter)
                _el('span', id: 'nff_$i', style: const {'display': 'inline'}, text: const {'font-size': '11px', 'color': 'rgb(100, 116, 139)'}, kids: ['Footer $i']),
            ],
          ),
        ],
      );

      final root = _el(
        'div',
        id: 'nf_root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px', 'width': '420px'},
        kids: [
          feedCard(0, withFooter: true),
          feedCard(1, withFooter: true),
          feedCard(2, withFooter: false),
          feedCard(3, withFooter: false),
        ],
      );

      final code = _emitSingle(root, id: 'nested_feed_screen');
      expect(code, isNot(contains('children: (detailed ?')));
      expect(code, isNot(contains('children: (data.detailed ?')));
      expect(code, isNot(contains('children: (alt ?')));
      expect(code, isNot(contains('children: (data.alt ?')));
    });

    test('paletteColorCall never merges CSS var key across states, width bands, or repeats', () {
      // Regression for live Alpha crash:
      //   type 'Sel' is not a subtype of type 'Lit' in type cast at Call.renderTyped (code.dart:1018)
      // when dual-scheme themed CSS vars (--surface vs --accent) differ across interactive states
      // (_unite), responsive width bands (_merge), or repeated sibling items.
      Map<String, dynamic> pill(int i, {required bool active}) => {
        'tag': 'button',
        'id': 'pill_$i',
        'component': {'name': 'FilterPill', 'props': {'active': active}},
        'style': {
          'display': 'flex',
          'padding-top': '8px',
          'padding-bottom': '8px',
          'padding-left': '14px',
          'padding-right': '14px',
          'border-top-left-radius': '999px',
          'border-top-right-radius': '999px',
          'border-bottom-right-radius': '999px',
          'border-bottom-left-radius': '999px',
          'background-color': active ? 'rgb(180, 83, 9)' : 'rgb(245, 240, 235)',
        },
        'text': {
          'font-size': '13px',
          'font-weight': '600',
          'color': active ? 'rgb(255, 255, 255)' : 'rgb(30, 27, 24)',
        },
        'states': {
          'scheme:dark': {
            'style': {
              'background-color': active ? 'rgb(245, 158, 11)' : 'rgb(41, 37, 36)',
            },
            'text': {
              'color': active ? 'rgb(20, 18, 16)' : 'rgb(245, 240, 235)',
            },
          },
          'pill_$i:hover': {
            'style': {
              'background-color': active ? 'rgb(245, 240, 235)' : 'rgb(180, 83, 9)',
            },
          },
          'scheme:dark+pill_$i:hover': {
            'style': {
              'background-color': active ? 'rgb(41, 37, 36)' : 'rgb(245, 158, 11)',
            },
          },
        },
        'ranges': [
          {
            'min': 768,
            'max': null,
            'style': {
              'background-color': active ? 'rgb(245, 240, 235)' : 'rgb(180, 83, 9)',
            },
            'states': {
              'scheme:dark': {
                'style': {
                  'background-color': active ? 'rgb(41, 37, 36)' : 'rgb(245, 158, 11)',
                },
              },
            },
          },
        ],
        'children': [
          {'text': 'Tab $i'},
        ],
      };

      final pageJson = <String, dynamic>{
        'format': 'h2f.page/2',
        'viewport': {'width': 390, 'height': 844},
        'tokens': {
          '--surface': 'rgb(245, 240, 235)',
          '--accent': 'rgb(180, 83, 9)',
          '--ink': 'rgb(30, 27, 24)',
          '--on-accent': 'rgb(255, 255, 255)',
        },
        'darkTokens': {
          '--surface': 'rgb(41, 37, 36)',
          '--accent': 'rgb(245, 158, 11)',
          '--ink': 'rgb(245, 240, 235)',
          '--on-accent': 'rgb(20, 18, 16)',
        },
        'stateIndex': {
          for (var i = 0; i < 4; i++) 'pill_$i:hover': ['pill_$i'],
          for (var i = 0; i < 4; i++) 'scheme:dark+pill_$i:hover': ['pill_$i'],
        },
        'root': {
          'tag': 'div',
          'id': 'root',
          'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'width': '390px'},
          'children': [
            pill(0, active: true),
            pill(1, active: false),
            pill(2, active: false),
            pill(3, active: false),
          ],
        },
      };
      final page = Page.fromJson(pageJson, id: 'palette_merge_screen');
      final tmp = Directory.systemTemp.createTempSync('h2f_palette_merge_');
      try {
        emitPages(
          [page],
          tmp.path,
          const Options(plain: true, states: true, splitStyles: true, foldRepeats: true, sourceShapeOnly: true),
        );
        final outDart = File('${tmp.path}/palette_merge_screen.dart').readAsStringSync();
        expect(outDart, isNotEmpty);
        expect(outDart, isNot(contains('__paletteColor')));
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });
  });
}
