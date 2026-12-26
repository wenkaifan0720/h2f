import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emitCode(
  Map<String, dynamic> root, {
  String id = 'test_page',
  int width = 390,
  int height = 844,
  Map<String, List<String>> stateIndex = const {},
  bool sourceShapeOnly = false,
}) {
  final page = Page.fromJson({
    'source': '$id.html',
    'viewport': {'width': width, 'height': height},
    'fonts': const [],
    if (stateIndex.isNotEmpty) 'stateIndex': stateIndex,
    'root': root,
  }, id: id);
  final tmp = Directory.systemTemp.createTempSync('h2f-wave1-$id-');
  try {
    emitPages(
      [page],
      tmp.path,
      Options(plain: true, states: true, splitStyles: false, sourceShapeOnly: sourceShapeOnly),
    );
    return File('${tmp.path}/$id.dart').readAsStringSync();
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  test('Cond is never wrapped inside Ref.body or FlexCell(child: ...) when merging hidden sm:inline with :focus-visible', () {
    final page = Page.fromJson({
      'source': 'send_btn.html',
      'viewport': {'width': 390, 'height': 844},
      'fonts': const [],
      'stateIndex': {'e2:focus-visible': ['e2']},
      'root': {
        'id': 'e0',
        'tag': 'html',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'body',
            'style': {'display': 'block', 'margin-top': '0px', 'margin-right': '0px', 'margin-bottom': '0px', 'margin-left': '0px'},
            'children': [
              {
                'id': 'e2',
                'tag': 'button',
                'attrs': {'aria-label': 'Send'},
                'style': {
                  'display': 'flex',
                  'align-items': 'center',
                  'column-gap': '8px',
                  'padding-top': '10px',
                  'padding-bottom': '10px',
                  'padding-left': '10px',
                  'padding-right': '10px',
                  'background-color': 'rgb(84, 75, 217)',
                  'color': 'rgb(255, 255, 255)',
                  'font-size': '14px',
                },
                'ranges': [
                  {
                    'min': 640,
                    'max': 1023,
                    'style': {'padding-left': '16px', 'padding-right': '16px'},
                  },
                  {
                    'min': 1024,
                    'max': null,
                    'style': {'padding-left': '16px', 'padding-right': '16px'},
                  },
                ],
                'states': {
                  'e2:focus-visible': {
                    'style': {'outline-color': 'rgb(0, 95, 204)', 'outline-style': 'solid', 'outline-width': '2px'},
                  },
                },
                'children': [
                  {
                    'id': 'e3',
                    'tag': 'span',
                    'style': {'display': 'none'},
                    'ranges': [
                      {
                        'min': 640,
                        'max': 1023,
                        'style': {'display': 'inline'},
                      },
                      {
                        'min': 1024,
                        'max': null,
                        'style': {'display': 'inline'},
                      },
                    ],
                    'children': [
                      {'text': 'Send'},
                    ],
                  },
                  {
                    'id': 'e4',
                    'tag': 'svg',
                    'style': {'display': 'block', 'width': '20px', 'height': '20px'},
                    'svg': '<svg viewBox="0 0 20 20" xmlns="http://www.w3.org/2000/svg"><path d="M2 10L18 2L14 18Z" fill="#fff"/></svg>',
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'send_btn');

    final tmp = Directory.systemTemp.createTempSync('h2f-cond-flex-');
    try {
      // `writePackage` runs `dart format`, which fails immediately on invalid syntax like `FlexCell(child: if (...))`.
      writePackage([page], tmp.path, name: 'send_btn');
      final src = File('${tmp.path}/lib/src/send_btn.dart').readAsStringSync();
      expect(src, isNot(contains('child: if (')));
      expect(src, isNot(contains('if (width >= 640) if (')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('TableBand renders positioned row descendants and hoists single-row td/th px height for vertical alignment', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '360px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'table',
          'style': {'display': 'table', 'width': '100%', 'table-layout': 'fixed'},
          'children': [
            {
              'id': 'e2',
              'tag': 'tbody',
              'style': {'display': 'table-row-group'},
              'children': [
                {
                  'id': 'e3',
                  'tag': 'tr',
                  'style': {'display': 'table-row', 'position': 'relative'},
                  'children': [
                    {
                      'id': 'e4',
                      'tag': 'td',
                      'style': {'display': 'table-cell', 'height': '38px', 'vertical-align': 'middle'},
                      'children': [
                        {
                          'id': 'e5',
                          'tag': 'i',
                          'style': {
                            'display': 'block',
                            'position': 'absolute',
                            'top': '0px',
                            'bottom': '0px',
                            'right': '0px',
                            'width': '72%',
                            'background-color': 'rgba(250, 82, 111, 0.13)',
                          },
                        },
                        {
                          'id': 'e6',
                          'tag': 'span',
                          'style': {'display': 'inline', 'position': 'relative'},
                          'children': [
                            {'text': '94,285.00'},
                          ],
                        },
                      ],
                    },
                    {
                      'id': 'e7',
                      'tag': 'td',
                      'style': {'display': 'table-cell', 'height': '38px', 'vertical-align': 'middle'},
                      'children': [
                        {'text': '0.6831'},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
    }, id: 'orderbook_table');

    // Row TableBand carries the hoisted 38px floor AND the positioned depth bar Stack.
    expect(code, contains('TableBand('));
    expect(code, contains('height: 38'));
    expect(code, contains('Stack('));
    expect(code, contains('0.72'));
    // TableSlot child does NOT hardcode `height: 38` on the cell Container/SizedBox, allowing TableShift to center.
    expect(code, contains('TableShift('));
    final slotIdx = code.indexOf('TableSlot(');
    expect(slotIdx, greaterThan(0));
    expect(code.substring(slotIdx), isNot(contains('height: 38')));
  });

  test('background-attachment: fixed on full-bleed JSX shell wrapper lifts gradient onto canvas behind SingleChildScrollView', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {
            'display': 'block',
            'background-color': 'rgb(25, 36, 73)',
            'margin-top': '0px',
            'margin-right': '0px',
            'margin-bottom': '0px',
            'margin-left': '0px',
          },
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'min-height': '100vh',
                'background-image': 'linear-gradient(180deg, rgb(20, 25, 69), rgb(56, 117, 136))',
                'background-attachment': 'fixed',
              },
              'children': [
                {
                  'id': 'e3',
                  'tag': 'p',
                  'style': {'display': 'block', 'color': 'rgb(255, 255, 255)', 'font-size': '16px'},
                  'children': [
                    {'text': 'San Francisco'},
                  ],
                },
              ],
            },
          ],
        },
      ],
    }, id: 'fixed_bg_shell');

    // Gradient decoration paints OUTSIDE SingleChildScrollView (on the viewport canvas).
    final gradIdx = code.indexOf('LinearGradient(');
    final scrollIdx = code.indexOf('SingleChildScrollView(');
    expect(gradIdx, greaterThan(0));
    expect(scrollIdx, greaterThan(gradIdx));
    // Redundant opaque body ColoredBox inside SingleChildScrollView is suppressed so it does not occlude the canvas gradient.
    expect(code.substring(scrollIdx), isNot(contains('Color(0xFF192449)')));
  });

  test('Bounded-width AspectRatio SVG inside a plain Row is not wrapped in IntrinsicHeight', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'align-items': 'center', 'width': '1160px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'span',
          'style': {'display': 'block', 'font-size': '64px', 'color': 'rgb(255, 255, 255)'},
          'children': [
            {'text': '68°'},
          ],
        },
        {
          'id': 'e2',
          'tag': 'svg',
          'style': {'display': 'block', 'width': '146px', 'margin-left': 'auto'},
          'svg': '<svg viewBox="0 0 64 56" xmlns="http://www.w3.org/2000/svg"><circle cx="32" cy="28" r="20" fill="#ffd"/></svg>',
        },
      ],
    }, id: 'hero_svg_row', width: 1440, height: 900);

    expect(code, contains('width: 146'));
    expect(code, isNot(contains('IntrinsicHeight(')));
  });

  test('Responsive viewBox-less SVG with nested <svg> and % coords flattens dynamically via LayoutBuilder inside Stack', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '358px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'svg',
          'style': {'display': 'block', 'width': '100%', 'height': '213px'},
          'svg':
              '<svg xmlns="http://www.w3.org/2000/svg">'
              '<g><line x1="36" x2="100%" y1="178" y2="178" stroke="#e4e9ef" stroke-dasharray="0"/>'
              '<text x="30" y="182" font-size="10" fill="#637587">\$0k</text></g>'
              '<svg x="36" width="88%" height="213">'
              '<rect x="10%" width="5%" y="50" height="128" fill="#087e76"/>'
              '</svg></svg>',
        },
      ],
    }, id: 'responsive_svg_chart');

    expect(code, contains('Positioned.fill('));
    expect(code, contains('LayoutBuilder('));
    expect(code, contains('transform="translate(36 0)"'));
    expect(code, contains(r'\$0k'));
    expect(code, isNot(contains('stroke-dasharray="0"')));
    expect(code, contains('w * 0.088'));
  });

  test('Static viewBox SVG with nested <svg> and % coords flattens statically without LayoutBuilder', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '200px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'svg',
          'style': {'display': 'block', 'width': '200px', 'height': '100px'},
          'svg':
              '<svg viewBox="0 0 200 100" xmlns="http://www.w3.org/2000/svg">'
              '<svg x="20" width="50%" height="100">'
              '<rect x="10%" width="20%" y="10" height="40" fill="#087e76"/>'
              '</svg></svg>',
        },
      ],
    }, id: 'static_nested_svg');

    expect(code, isNot(contains('LayoutBuilder(')));
    expect(code, contains('transform="translate(20 0)"'));
    expect(code, contains('x="10"'));
    expect(code, contains('width="20"'));
  });

  test('simplifyTest folds false || false disjunctions so unproducible sibling focus-visible outlines emit no dead code', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '360px'},
      'children': [
        {
          'id': 'r0',
          'tag': 'input',
          'attrs': {'type': 'radio', 'name': 'g', 'id': 'v0', 'checked': ''},
          'style': {'display': 'block', 'position': 'absolute', 'width': '1px', 'height': '1px', 'opacity': '0'},
        },
        {
          'id': 'r1',
          'tag': 'input',
          'attrs': {'type': 'radio', 'name': 'g', 'id': 'v1'},
          'style': {'display': 'block', 'position': 'absolute', 'width': '1px', 'height': '1px', 'opacity': '0'},
        },
        {
          'id': 'thumbs',
          'tag': 'div',
          'style': {'display': 'flex', 'width': '200px', 'height': '40px'},
          'states': {
            'r0:focus-visible': {
              'style': {'outline-style': 'solid', 'outline-width': '2px', 'outline-color': 'rgb(52, 94, 85)'},
            },
            'r1:focus-visible': {
              'style': {'outline-style': 'solid', 'outline-width': '2px', 'outline-color': 'rgb(52, 94, 85)'},
            },
          },
          'children': [
            {
              'id': 'l0',
              'tag': 'label',
              'attrs': {'for': 'v0'},
              'style': {'display': 'block', 'width': '40px', 'height': '40px'},
              'children': [
                {'text': 'A'},
              ],
            },
            {
              'id': 'l1',
              'tag': 'label',
              'attrs': {'for': 'v1'},
              'style': {'display': 'block', 'width': '40px', 'height': '40px'},
              'children': [
                {'text': 'B'},
              ],
            },
          ],
        },
      ],
    }, id: 'dead_or_prune', stateIndex: {'r0:focus-visible': ['thumbs'], 'r1:focus-visible': ['thumbs']});

    expect(code, isNot(contains('if (false')));
    expect(code, isNot(contains('false || false')));
  });

  test('P1 #1: negative -100% coordinate in viewBox-less SVG parenthesizes unary minus so generated Dart parses cleanly', () {
    final page = Page.fromJson({
      'source': 'neg_svg.html',
      'viewport': {'width': 390, 'height': 844},
      'fonts': const [],
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'e1',
            'tag': 'svg',
            'style': {'display': 'block', 'width': '100%', 'height': '40px'},
            'svg':
                '<svg xmlns="http://www.w3.org/2000/svg">'
                '<rect x="-100%" width="100%" y="0" height="10" fill="#123456"/>'
                '</svg>',
          },
        ],
      },
    }, id: 'neg_svg');
    final tmp = Directory.systemTemp.createTempSync('h2f-neg-svg-');
    try {
      // `writePackage` formats the generated Dart and throws on syntax errors like `${-w.toStringAsFixed(2)}`.
      writePackage([page], tmp.path, name: 'neg_svg');
      final src = File('${tmp.path}/lib/src/neg_svg.dart').readAsStringSync();
      expect(src, contains(r'${(-w).toStringAsFixed(2)}'));
      expect(src, isNot(contains(r'${-w.toStringAsFixed(2)}')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('P1 #2: tbody position:relative with positive z-index positioned badge appends row-group overlay TableBand', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '320px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'table',
          'style': {'display': 'table', 'width': '100%', 'table-layout': 'fixed'},
          'children': [
            {
              'id': 'e2',
              'tag': 'tbody',
              'style': {'display': 'table-row-group', 'position': 'relative'},
              'children': [
                {
                  'id': 'e3',
                  'tag': 'tr',
                  'style': {'display': 'table-row'},
                  'children': [
                    {
                      'id': 'e4',
                      'tag': 'td',
                      'style': {'display': 'table-cell', 'height': '30px'},
                      'children': [
                        {
                          'id': 'e5',
                          'tag': 'span',
                          'style': {
                            'display': 'block',
                            'position': 'absolute',
                            'top': '0px',
                            'right': '0px',
                            'z-index': '1',
                            'background-color': 'rgb(255, 0, 0)',
                          },
                          'children': [
                            {'text': 'NEW'},
                          ],
                        },
                        {'text': 'Cell'},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
    }, id: 'tbody_overlay');

    expect(code, contains("'NEW'"));
    final slotIdx = code.indexOf('TableSlot(');
    final newIdx = code.indexOf("'NEW'");
    expect(slotIdx, greaterThan(0));
    expect(newIdx, greaterThan(slotIdx));
  });

  test('P1 #3 & #4 & P2 #5: fixed canvas lifting respects height coverage, intervening body paint, body margin, and hover state changes', () {
    // (a) Short auto-height div with fixed gradient must NOT lift to full viewport canvas.
    final shortCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {'display': 'block', 'margin-top': '0px', 'margin-right': '0px', 'margin-bottom': '0px', 'margin-left': '0px'},
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'background-image': 'linear-gradient(180deg, rgb(255, 0, 0), rgb(0, 0, 255))',
                'background-attachment': 'fixed',
              },
              'children': [
                {'text': 'Short banner'},
              ],
            },
          ],
        },
      ],
    }, id: 'short_fixed_div');
    expect(shortCode.indexOf('LinearGradient('), greaterThan(shortCode.indexOf('SingleChildScrollView(')));

    // (b) html:white + body:black leaves opaque body paint -> must NOT lift shell gradient behind body.
    final occludeCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {
            'display': 'block',
            'background-color': 'rgb(0, 0, 0)',
            'margin-top': '0px',
            'margin-right': '0px',
            'margin-bottom': '0px',
            'margin-left': '0px',
          },
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'min-height': '100vh',
                'background-image': 'linear-gradient(180deg, rgb(255, 0, 0), rgb(0, 0, 255))',
                'background-attachment': 'fixed',
              },
              'children': [
                {'text': 'Shell'},
              ],
            },
          ],
        },
      ],
    }, id: 'html_body_occlude');
    expect(occludeCode.indexOf('LinearGradient('), greaterThan(occludeCode.indexOf('SingleChildScrollView(')));

    // (c) body with default 8px margin + white bg + fixed gradient lifts gradient AND suppresses in-scroll white fill.
    final bodyMarginCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {
            'display': 'block',
            'margin-top': '8px',
            'margin-right': '8px',
            'margin-bottom': '8px',
            'margin-left': '8px',
            'background-color': 'rgb(255, 255, 255)',
            'background-image': 'linear-gradient(180deg, rgb(20, 25, 69), rgb(56, 117, 136))',
            'background-attachment': 'fixed',
          },
          'children': [
            {'text': 'Body fixed'},
          ],
        },
      ],
    }, id: 'body_margin_fixed');
    final bScroll = bodyMarginCode.indexOf('SingleChildScrollView(');
    expect(bodyMarginCode.indexOf('LinearGradient('), lessThan(bScroll));
    expect(bodyMarginCode.substring(bScroll), isNot(contains('0xFFFFFFFF')));

    // (d) Hover changing lifted shell's background-image to none must bypass stale local patching and update canvas cleanly.
    final hoverCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {'display': 'block', 'margin-top': '0px', 'margin-right': '0px', 'margin-bottom': '0px', 'margin-left': '0px'},
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'min-height': '100vh',
                'background-image': 'linear-gradient(180deg, rgb(20, 25, 69), rgb(56, 117, 136))',
                'background-attachment': 'fixed',
              },
              'states': {
                'e2:hover': {
                  'style': {'background-image': 'none', 'background-color': 'rgb(10, 20, 30)'},
                },
              },
              'children': [
                {'text': 'Hover shell'},
              ],
            },
          ],
        },
      ],
    }, id: 'hover_fixed_shell', stateIndex: {'e2:hover': ['e2']}, sourceShapeOnly: true);
    final hScroll = hoverCode.indexOf('SingleChildScrollView(');
    final canvasPart = hoverCode.substring(0, hScroll);
    expect(canvasPart, contains('ListenableBuilder('));
    // When e2:hover changes background-image to none, the outer canvas gradient must be removed under hover,
    // which leaves the white the browser starts the canvas with.
    expect(
      canvasPart,
      contains(
        '_divHovered.value ? const BoxDecoration(color: Color(0xFFFFFFFF)) : const BoxDecoration(gradient: LinearGradient(',
      ),
    );
    expect(hoverCode.substring(hScroll), contains('0xFF0A141E'));
    expect(hoverCode.substring(hScroll), contains('MouseRegion('));

    // (e) html solid bg + body background-image layer + 100vh fixed shell must NOT lift shell behind body's layer.
    final bodyLayerCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {
            'display': 'block',
            'margin-top': '0px',
            'margin-right': '0px',
            'margin-bottom': '0px',
            'margin-left': '0px',
            'background-image': 'linear-gradient(180deg, rgb(0, 0, 0), rgb(0, 0, 0))',
          },
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'min-height': '100vh',
                'background-image': 'linear-gradient(180deg, rgb(255, 0, 0), rgb(0, 0, 255))',
                'background-attachment': 'fixed',
              },
              'children': [
                {'text': 'Body layer'},
              ],
            },
          ],
        },
      ],
    }, id: 'html_bg_body_layer_shell');
    final blScroll = bodyLayerCode.indexOf('SingleChildScrollView(');
    expect(bodyLayerCode.substring(0, blScroll), isNot(contains('LinearGradient(')));
    expect(bodyLayerCode.substring(blScroll), contains('cff0000'));
    expect(bodyLayerCode.substring(blScroll), contains('c000000'));

    // (f) Constrained body max-width must NOT lift auto-width fixed shell onto the full viewport canvas.
    final bodyMaxWidthCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {
            'display': 'block',
            'margin-top': '0px',
            'margin-right': '0px',
            'margin-bottom': '0px',
            'margin-left': '0px',
            'max-width': '320px',
          },
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'min-height': '100vh',
                'background-image': 'linear-gradient(180deg, rgb(20, 25, 69), rgb(56, 117, 136))',
                'background-attachment': 'fixed',
              },
              'children': [
                {'text': 'Narrow body'},
              ],
            },
          ],
        },
      ],
    }, id: 'body_max_width_shell', width: 900, height: 600);
    expect(bodyMaxWidthCode.indexOf('LinearGradient('), greaterThanOrEqualTo(0));
    expect(bodyMaxWidthCode.indexOf('SingleChildScrollView('), greaterThanOrEqualTo(0));
    expect(bodyMaxWidthCode.indexOf('LinearGradient('), greaterThan(bodyMaxWidthCode.indexOf('SingleChildScrollView(')));

    // (g) calc(100vh + 1px) fills the viewport height (Len.vh is fractional, 1.0 == 100vh) and lifts onto canvas.
    final calcVhCode = _emitCode({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {'display': 'block', 'margin-top': '0px', 'margin-right': '0px', 'margin-bottom': '0px', 'margin-left': '0px'},
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'block',
                'min-height': 'calc(100vh + 1px)',
                'background-image': 'linear-gradient(180deg, rgb(20, 25, 69), rgb(56, 117, 136))',
                'background-attachment': 'fixed',
              },
              'children': [
                {'text': 'Calc vh shell'},
              ],
            },
          ],
        },
      ],
    }, id: 'calc_100vh_shell');
    expect(calcVhCode.indexOf('LinearGradient('), greaterThanOrEqualTo(0));
    expect(calcVhCode.indexOf('SingleChildScrollView('), greaterThanOrEqualTo(0));
    expect(calcVhCode.indexOf('LinearGradient('), lessThan(calcVhCode.indexOf('SingleChildScrollView(')));
  });

  test('P2 #6 & #7: nested SVG inside defs stays balanced, applies transform before translate, clips viewport, and preserves stroke-dasharray="none" under dashed <g>', () {
    final code = _emitCode({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '200px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'svg',
          'style': {'display': 'block', 'width': '200px', 'height': '100px'},
          'svg':
              '<svg viewBox="0 0 200 100" xmlns="http://www.w3.org/2000/svg">'
              '<g stroke-dasharray="4 2"><line x1="0" x2="100" y1="10" y2="10" stroke="#000" stroke-dasharray="0"/></g>'
              '<svg x="20" y="10" width="50%" height="80" transform="rotate(15)">'
              '<defs><svg width="10" height="10"><rect width="10" height="10"/></svg></defs>'
              '<rect x="10%" width="20%" y="0" height="40" fill="#087e76"/>'
              '</svg></svg>',
        },
      ],
    }, id: 'nested_svg_defs_clip');

    // Ancestor <g stroke-dasharray="4 2"> prevents stripping child stroke-dasharray="none".
    expect(code, contains('stroke-dasharray="none"'));
    // Outer transform applies before x/y viewport translation.
    expect(code, contains('transform="rotate(15) translate(20 10)"'));
    // Nested viewport clips overflowing children via generated clipPath.
    expect(code, contains('<clipPath id="_h2f_vp_0"><rect width="100" height="80"/></clipPath>'));
    expect(code, contains('clip-path="url(#_h2f_vp_0)"'));
    // Untouched <svg> inside <defs> keeps its matching </svg> closing tag.
    expect(code, contains('<defs><svg width="10" height="10"><rect width="10" height="10"/></svg></defs>'));
  });
}
