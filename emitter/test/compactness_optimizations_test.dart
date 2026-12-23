import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/components.dart';
import 'package:h2f/src/names.dart';
import 'package:test/test.dart';

void main() {
  test('hover z-index pins merge via per-variant LCS without N-way Stack forks and share one LayoutBuilder', () {
    Map<String, Object> pin(String id, String leftPct, String topPct, String price) => {
      'id': id,
      'tag': 'div',
      'attrs': {'class': 'pin'},
      'style': {
        'position': 'absolute',
        'left': leftPct,
        'top': topPct,
        'z-index': '2',
        'background-color': 'rgb(255, 255, 255)',
        'padding-left': '10px',
        'padding-right': '10px',
        'padding-top': '6px',
        'padding-bottom': '6px',
        'border-top-left-radius': '999px',
        'border-top-right-radius': '999px',
        'border-bottom-right-radius': '999px',
        'border-bottom-left-radius': '999px',
      },
      'states': {
        '$id:hover': {
          'style': {'z-index': '20'},
        },
      },
      'children': [
        {
          'id': '${id}_lbl',
          'tag': 'span',
          'style': {'display': 'inline'},
          'text': {'font-size': '13px', 'font-weight': '600', 'color': 'rgb(20, 20, 20)'},
          'children': [
            {'text': price},
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 1200,
      'height': 800,
      'stateIndex': {
        'p1:hover': ['p1'],
        'p2:hover': ['p2'],
        'p3:hover': ['p3'],
        'p4:hover': ['p4'],
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'position': 'relative', 'width': '600px', 'height': '400px'},
        'children': [
          pin('p1', '15%', '20%', '\$280'),
          pin('p2', '42%', '35%', '\$340'),
          pin('p3', '68%', '55%', '\$410'),
          pin('p4', '80%', '25%', '\$520'),
        ],
      },
    }, id: 'atlas_pins');

    final emitter = Emitter(page, Tokens(), options: const Options(plain: true, states: true))..lower();
    final code = emitter.render();

    // All 4 percentage-positioned pins collapse into a single LayoutBuilder instead of 4+ separate ones.
    expect('LayoutBuilder('.allMatches(code).length, 1);
    // Zero N-way `Stack.children` list forks (`? [`): per-variant LCS emits one flat conditional list.
    expect(code, isNot(contains('? [')));
    // Heavy inline pin body (`$520`) is hoisted once into a local and reused in both z-order slots.
    expect('\$520'.allMatches(code).length, 1);
  });

  test('zero-share percentage inset skips LayoutBuilder and adjacent percentage lines share one LayoutBuilder', () {
    Map<String, Object> line(String id, String bottomPct) => {
      'id': id,
      'tag': 'div',
      'style': {
        'position': 'absolute',
        'left': '0px',
        'right': '0px',
        'bottom': bottomPct,
        'height': '1px',
        'background-color': 'rgb(220, 220, 220)',
      },
      'children': const <Object>[],
    };

    final page = Page.fromJson({
      'width': 800,
      'height': 400,
      'root': {
        'id': 'plot',
        'tag': 'div',
        'style': {'display': 'block', 'position': 'relative', 'width': '400px', 'height': '200px'},
        'children': [
          line('l0', '0%'),
          line('l1', '33.33%'),
          line('l2', '66.67%'),
          line('l3', '100%'),
        ],
      },
    }, id: 'chart_plot');

    final emitter = Emitter(page, Tokens(), options: const Options(plain: true))..lower();
    final code = emitter.render();

    // `bottom: 0%` lowers to direct Positioned (outside LayoutBuilder), while 33%/66%/100% share 1 LayoutBuilder.
    expect('LayoutBuilder('.allMatches(code).length, 1);
    expect(code, contains('bottom: 0'));
  });

  test('BackdropFilter ColorFilter.matrix hoists into styles.dart, and blur+matrix emits CssBackdropFilter', () {
    Map<String, Object> makeGlassPage(String backdropFilter) => {
      'width': 1200,
      'height': 800,
      'root': {
        'id': 'bar',
        'tag': 'header',
        'style': {
          'display': 'block',
          'width': '1200px',
          'height': '64px',
          'background-color': 'rgba(255, 255, 255, 0.8)',
          'backdrop-filter': backdropFilter,
        },
        'children': [
          {
            'id': 'title',
            'tag': 'span',
            'style': {'display': 'inline'},
            'text': {'font-size': '16px', 'color': 'rgb(15, 23, 42)'},
            'children': [
              {'text': 'Glass Bar'},
            ],
          },
        ],
      },
    };

    // 1) Pure color-matrix backdrop (no blur) keeps BackdropFilter and hoists
    //    its ColorFilter.matrix(...) into styles.dart.
    final matrixPage = Page.fromJson(makeGlassPage('saturate(1.4)'), id: 'glass_bar_matrix');
    final matrixTokens = Tokens();
    final matrixEmitter = Emitter(matrixPage, matrixTokens, options: const Options(plain: true, splitStyles: true))
      ..lower();
    matrixTokens.frozen = true;
    final matrixCode = matrixEmitter.render();
    final matrixStyles = matrixEmitter.stylesSource ?? '';

    expect(matrixCode, isNot(contains('ColorFilter.matrix(')));
    expect(matrixStyles, contains('ColorFilter.matrix('));

    // 2) Blur + saturate backdrop collapses into a single CssBackdropFilter from css_box.
    final blurPage = Page.fromJson(makeGlassPage('blur(16px) saturate(1.4)'), id: 'glass_bar');
    final blurTokens = Tokens();
    final blurEmitter = Emitter(blurPage, blurTokens, options: const Options(plain: true, splitStyles: true))..lower();
    blurTokens.frozen = true;
    final blurCode = blurEmitter.render();

    expect(blurCode, contains("import 'package:css_box/css_box.dart';"));
    expect(blurCode, contains('CssBackdropFilter('));
    expect(blurCode, contains('sigma: 16'));
    expect(blurCode, contains('matrix:'));
    expect(blurCode, isNot(contains('ColorFilter.matrix(')));
    expect(RegExp(r'(?<!Css)BackdropFilter\(').hasMatch(blurCode), isFalse);
  });

  test('structural duplicate hoisting deduplicates repeated extracted widget calls across responsive breakpoints', () {
    Map<String, Object> card(String id, String name, String metric) => {
      'id': id,
      'tag': 'article',
      'attrs': {'class': 'svc-card'},
      'style': {
        'display': 'block',
        'background-color': 'rgb(255, 255, 255)',
        'padding-left': '16px',
        'padding-right': '16px',
        'padding-top': '14px',
        'padding-bottom': '14px',
        'border-top-left-radius': '12px',
        'border-top-right-radius': '12px',
        'border-bottom-right-radius': '12px',
        'border-bottom-left-radius': '12px',
      },
      'children': [
        {
          'id': '${id}_h',
          'tag': 'h3',
          'style': {'display': 'block', 'margin-bottom': '6px'},
          'text': {'font-size': '15px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
          'children': [
            {'text': name},
          ],
        },
        {
          'id': '${id}_m',
          'tag': 'p',
          'style': {'display': 'block'},
          'text': {'font-size': '13px', 'color': 'rgb(100, 116, 139)'},
          'children': [
            {'text': metric},
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 1200,
      'height': 800,
      'bands': [0, 600],
      'root': {
        'id': 'grid',
        'tag': 'div',
        'style': {
          'display': 'grid',
          'grid-template-columns': '1fr 1fr',
          'column-gap': '16px',
          'row-gap': '16px',
        },
        'ranges': [
          {
            'min': 0,
            'max': 599,
            'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
          },
        ],
        'children': [
          card('c1', 'Edge Gateway', '62.1k req/s · 24 ms p95 · us-east-1'),
          card('c2', 'Auth Broker', '18.4k req/s · 19 ms p95 · global-mesh'),
          card('c3', 'Billing Ledger', '4.2k req/s · 46 ms p95 · us-east-1'),
          card('c4', 'Media Pipeline', '7.1k req/s · 68 ms p95 · us-west-2'),
        ],
      },
    }, id: 'resp_cards');

    final emitter = Emitter(page, Tokens(), options: const Options(plain: true, splitStyles: true))..lower();
    final code = emitter.render();

    // Each card title appears once (hoisted local reused in both < 600 and >= 600 branches).
    expect('Edge Gateway'.allMatches(code).length, 1);
    expect('Auth Broker'.allMatches(code).length, 1);
    expect('Billing Ledger'.allMatches(code).length, 1);
    expect('Media Pipeline'.allMatches(code).length, 1);
  });

  test('per-variant LCS re-keying preserves band-specific decorations on reordered FlexLine items', () {
    final page = Page.fromJson({
      'viewport': {'width': 1024, 'height': 800},
      'root': {
        'id': 'shell',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'bar',
            'tag': 'header',
            'style': {'display': 'flex', 'flex-direction': 'column'},
            'ranges': [
              {
                'min': 0,
                'max': 640,
                'style': {'flex-direction': 'row', 'flex-wrap': 'wrap', 'gap': '10px'},
              },
              {
                'min': 641,
                'max': 959,
                'style': {'flex-direction': 'row', 'flex-wrap': 'wrap', 'gap': '18px'},
              },
            ],
            'children': [
              {
                'id': 'brand',
                'tag': 'div',
                'style': {'display': 'block', 'order': '0'},
                'children': [
                  {
                    'id': 'brand_t',
                    'tag': 'span',
                    'style': {'display': 'inline'},
                    'text': {'font-size': '16px', 'color': 'rgb(17, 18, 20)'},
                    'children': [
                      {'text': 'Kestrel'},
                    ],
                  },
                ],
              },
              {
                'id': 'nav',
                'tag': 'nav',
                'style': {'display': 'flex', 'flex-direction': 'column', 'gap': '4px', 'order': '0'},
                'ranges': [
                  {
                    'min': 0,
                    'max': 640,
                    'style': {
                      'flex-direction': 'row',
                      'order': '3',
                      'flex-basis': '100%',
                      'padding-left': '4px',
                      'padding-right': '4px',
                      'padding-top': '4px',
                      'padding-bottom': '4px',
                      'background-color': 'rgb(235, 234, 229)',
                      'border-top-left-radius': '10px',
                      'border-top-right-radius': '10px',
                      'border-bottom-right-radius': '10px',
                      'border-bottom-left-radius': '10px',
                    },
                  },
                  {
                    'min': 641,
                    'max': 959,
                    'style': {'flex-direction': 'row', 'order': '2'},
                  },
                ],
                'children': [
                  {
                    'id': 'n1',
                    'tag': 'a',
                    'style': {'display': 'block'},
                    'text': {'font-size': '13px', 'color': 'rgb(17, 18, 20)'},
                    'children': [
                      {'text': 'Overview'},
                    ],
                  },
                  {
                    'id': 'n2',
                    'tag': 'a',
                    'style': {'display': 'block'},
                    'text': {'font-size': '13px', 'color': 'rgb(17, 18, 20)'},
                    'children': [
                      {'text': 'Ledger'},
                    ],
                  },
                ],
              },
              {
                'id': 'cta',
                'tag': 'button',
                'style': {'display': 'block', 'order': '0'},
                'ranges': [
                  {
                    'min': 0,
                    'max': 640,
                    'style': {'order': '2'},
                  },
                  {
                    'min': 641,
                    'max': 959,
                    'style': {'order': '3'},
                  },
                ],
                'text': {'font-size': '13px', 'color': 'rgb(255, 255, 255)'},
                'children': [
                  {'text': 'Transfer'},
                ],
              },
            ],
          },
        ],
      },
    }, id: 'reordered_nav');

    final tokens = Tokens();
    final emitter = Emitter(page, tokens, options: const Options(plain: true, splitStyles: true))..lower();
    tokens.frozen = true;
    final code = emitter.render();
    final styles = emitter.stylesSource ?? '';

    // The `< 641` background color `0xFFEBEAE5` on the reordered `nav` must survive into generated Dart/styles.
    expect('$code\n$styles', contains('0xFFEBEAE5'));
  });

  test('mixed px+fr CSS Grid ancestors lower inner auto-margin flex rows to Row + Spacer', () {
    final page = Page.fromJson({
      'viewport': {'width': 1280, 'height': 800},
      'root': {
        'id': 'shell',
        'tag': 'div',
        'style': {
          // 290px gives 242px inner room inside side(24px)+navLink(20px)+margin(4px),
          // fitting unbundled 1.0*fontSize Ahem-safe width (~239px) for 'Discover Rooms'.
          'display': 'grid',
          'grid-template-columns': '290px minmax(0, 1fr)',
          'column-gap': '0px',
        },
        'ranges': [
          {
            'min': 0,
            'max': 959,
            'style': {'grid-template-columns': 'minmax(0, 1fr)'},
          },
        ],
        'children': [
          {
            'id': 'side',
            'tag': 'aside',
            'style': {'display': 'block', 'padding-left': '12px', 'padding-right': '12px'},
            'children': [
              {
                'id': 'navLink',
                'tag': 'a',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'column-gap': '10px',
                  'padding-left': '10px',
                  'padding-right': '10px',
                },
                'children': [
                  {
                    'id': 'dot',
                    'tag': 'span',
                    'style': {'display': 'block', 'width': '16px', 'height': '16px', 'flex-shrink': '0'},
                  },
                  {
                    'id': 'label',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '13px', 'color': 'rgb(20, 20, 20)'},
                    'children': [
                      {'text': 'Discover Rooms'},
                    ],
                  },
                  {
                    'id': 'count',
                    'tag': 'span',
                    'style': {'display': 'block', 'margin-left': 'auto'},
                    'text': {'font-size': '12px', 'color': 'rgb(100, 100, 100)'},
                    'children': [
                      {'text': '5'},
                    ],
                  },
                ],
              },
            ],
          },
          {
            'id': 'main',
            'tag': 'main',
            'style': {'display': 'block', 'padding-left': '24px', 'padding-right': '24px'},
            'children': [
              {
                'id': 'hdr',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'justify-content': 'space-between',
                  'column-gap': '12px',
                },
                'children': [
                  {
                    'id': 'title',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '18px', 'color': 'rgb(20, 20, 20)'},
                    'children': [
                      {'text': 'Portfolio Overview'},
                    ],
                  },
                  {
                    'id': 'pill',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '12px', 'color': 'rgb(10, 120, 70)'},
                    'children': [
                      {'text': '+2.4%'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'mixed_grid_flex');

    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, contains('Spacer()'));
    expect(code, contains("Text('Discover Rooms')"));
    expect(code, contains("Row(mainAxisAlignment: .spaceBetween"));
    expect(code, contains("Text('Portfolio Overview'"));

    // At 220px (172px net inner room < ~239px unbundled 1.0*fontSize Ahem-safe
    // width for 'Discover Rooms') the label may have to wrap: the side of the
    // auto margin that holds it is one `Expanded`, the same in both bands, not
    // a row for each breakpoint.
    final narrowPage = Page.fromJson({
      'viewport': {'width': 1280, 'height': 800},
      'root': {
        'id': 'shell',
        'tag': 'div',
        'style': {
          'display': 'grid',
          'grid-template-columns': '220px minmax(0, 1fr)',
          'column-gap': '0px',
        },
        'ranges': [
          {
            'min': 0,
            'max': 959,
            'style': {'grid-template-columns': 'minmax(0, 1fr)'},
          },
        ],
        'children': [
          {
            'id': 'side',
            'tag': 'aside',
            'style': {'display': 'block', 'padding-left': '12px', 'padding-right': '12px'},
            'children': [
              {
                'id': 'navLink',
                'tag': 'a',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'column-gap': '10px',
                  'padding-left': '10px',
                  'padding-right': '10px',
                },
                'children': [
                  {
                    'id': 'dot',
                    'tag': 'span',
                    'style': {'display': 'block', 'width': '16px', 'height': '16px', 'flex-shrink': '0'},
                  },
                  {
                    'id': 'label',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '13px', 'color': 'rgb(20, 20, 20)'},
                    'children': [
                      {'text': 'Discover Rooms'},
                    ],
                  },
                  {
                    'id': 'count',
                    'tag': 'span',
                    'style': {'display': 'block', 'margin-left': 'auto'},
                    'text': {'font-size': '12px', 'color': 'rgb(100, 100, 100)'},
                    'children': [
                      {'text': '5'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'mixed_grid_flex_220');
    final narrowCode = (Emitter(narrowPage, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(narrowCode, isNot(contains('AutoEdges(')));
    expect(narrowCode, contains('Expanded(child: Row('));
    expect("Text('Discover Rooms')".allMatches(narrowCode).length, 1);
  });

  test('plain mode skips sub-pixel text Transform.translate and redundant IntrinsicWidth on fixed-width nowrap', () {
    final page = Page.fromJson({
      'viewport': {'width': 600, 'height': 400},
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '400px'},
        'children': [
          {
            'id': 'lbl',
            'tag': 'div',
            'style': {'display': 'block', 'width': '240px'},
            'text': {
              'font-size': '12px',
              'line-height': '16px',
              'letter-spacing': '0.25px',
              'white-space': 'nowrap',
              'color': 'rgb(20, 20, 20)',
            },
            'children': [
              {'text': 'Holdings Summary'},
            ],
          },
          {
            'id': 'dot',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '9px',
              'height': '9px',
              'box-sizing': 'border-box',
              'border-top-width': '1px',
              'border-right-width': '1px',
              'border-bottom-width': '1px',
              'border-left-width': '1px',
              'border-top-style': 'solid',
              'border-right-style': 'solid',
              'border-bottom-style': 'solid',
              'border-left-style': 'solid',
              'border-top-color': 'rgb(200, 200, 200)',
              'border-right-color': 'rgb(200, 200, 200)',
              'border-bottom-color': 'rgb(200, 200, 200)',
              'border-left-color': 'rgb(200, 200, 200)',
            },
          },
        ],
      },
    }, id: 'text_cleanup');

    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, isNot(contains('Transform.translate(')));
    expect(code, isNot(contains('IntrinsicWidth(')));
    expect(code, contains('Container(width: 9, height: 9'));
  });

  test('fuses SizedBox around SvgPicture.string and shares KeyframeDriver in components.dart', () {
    Map<String, Object> animPage(String id) => {
      'viewport': {'width': 400, 'height': 300},
      'keyframes': {
        'pulse': [
          {'offset': 0, 'style': {'opacity': '1'}},
          {'offset': 1, 'style': {'opacity': '0.3'}},
        ],
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'icon',
            'tag': 'svg',
            'attrs': {'width': '18', 'height': '18'},
            'svg': '<svg viewBox="0 0 18 18"><circle cx="9" cy="9" r="7"/></svg>',
            'style': {'display': 'block', 'width': '18px', 'height': '18px'},
          },
          {
            'id': 'dot',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '8px',
              'height': '8px',
              'background-color': 'rgb(40, 200, 120)',
              'animation-name': 'pulse',
              'animation-duration': '2s',
              'animation-iteration-count': 'infinite',
            },
          },
          // An unrelated interactive sibling must not block sharing the animation.
          {'id': 'action', 'tag': 'button', 'style': {'display': 'block'}},
        ],
      },
    };

    final tmp = Directory.systemTemp.createTempSync('h2f_compact_kf_');
    try {
      final pages = [
        Page.fromJson(animPage('one'), id: 'one'),
        Page.fromJson(animPage('two'), id: 'two'),
      ];
      final emitted = emitPagesDetailed(pages, tmp.path, const Options(plain: true, states: true, splitStyles: true));
      expect(emitted.manifest.runtimeCapabilities.usesCssBoxRuntime, isTrue);
      final anim = emitted.manifest.components.singleWhere((c) => c.name == 'Div2Anim');
      expect(anim.hasInteractiveControls, isFalse);
      final oneSrc = File('${tmp.path}/one.dart').readAsStringSync();
      final compSrc = File('${tmp.path}/components.dart').readAsStringSync();
      expect(compSrc, contains("import 'package:css_box/runtime.dart';"));
      expect(compSrc, isNot(contains('class KeyframeDriver extends StatefulWidget')));
      expect(compSrc, contains('KeyframeDriver('));
      expect(compSrc, contains('class Div2Anim extends StatelessWidget'));
      expect(oneSrc, contains('Div2Anim('));
      expect(oneSrc, isNot(contains('class _KeyframeDriver')));
      expect(oneSrc, contains('SvgPicture.string('));
      expect(oneSrc, contains('width: 18'));
      expect(oneSrc, contains('height: 18'));
      expect(oneSrc, isNot(contains('SizedBox(width: 18, height: 18, child: SvgPicture.string(')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('paint-boundary Refs and SizedBox height changes share responsive children without duplication', () {
    final page = Page.fromJson({
      'width': 1200,
      'height': 800,
      'bands': [0, 860],
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'panel',
            'tag': 'aside',
            'attrs': {'class': 'atlas'},
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'width': '240px',
              'padding-top': '16px',
              'padding-right': '16px',
              'padding-bottom': '16px',
              'padding-left': '16px',
              'background-color': 'rgb(255, 255, 255)',
              'border-right-width': '1px',
              'border-right-style': 'solid',
              'border-right-color': 'rgb(220, 220, 220)',
            },
            'ranges': [
              {
                'min': 0,
                'max': 859,
                'style': {
                  'flex-direction': 'row',
                  'flex-wrap': 'wrap',
                  'width': 'auto',
                  'height': '280px',
                  'border-right-width': '0px',
                  'border-right-style': 'none',
                  'border-bottom-width': '1px',
                  'border-bottom-style': 'solid',
                  'border-bottom-color': 'rgb(220, 220, 220)',
                },
              },
            ],
            'children': [
              {
                'id': 'brand',
                'tag': 'div',
                'attrs': {'class': 'brand'},
                'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
                'children': [
                  {
                    'id': 'b1',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '16px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'},
                    'children': [
                      {'text': 'AtlasOps'},
                    ],
                  },
                  {
                    'id': 'b2',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '12px', 'color': 'rgb(100, 116, 139)'},
                    'children': [
                      {'text': 'prod-us-east'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'resp_panel');

    final emitter = Emitter(page, Tokens(), options: const Options(plain: true, splitStyles: true))..lower();
    final code = emitter.render();
    expect('AtlasOps'.allMatches(code).length, 1);
    expect('prod-us-east'.allMatches(code).length, 1);
  });

  test('HTML5 dl > div definition groups extract one shared widget across responsive grids', () {
    Map<String, dynamic> item(String id, String term, String val, String unit) => {
      'id': id,
      'tag': 'div',
      'style': {
        'display': 'block',
        'padding-top': '10px',
        'padding-right': '10px',
        'padding-bottom': '10px',
        'padding-left': '10px',
        'background-color': 'rgb(255, 255, 255)',
        'border-top-left-radius': '10px',
        'border-top-right-radius': '10px',
        'border-bottom-right-radius': '10px',
        'border-bottom-left-radius': '10px',
      },
      'children': [
        {
          'id': '${id}_dt',
          'tag': 'dt',
          'style': {'display': 'block'},
          'text': {'font-size': '12px', 'color': 'rgb(100, 116, 139)'},
          'children': [
            {'text': term},
          ],
        },
        {
          'id': '${id}_dd',
          'tag': 'dd',
          'style': {'display': 'block', 'margin-top': '2px'},
          'text': {'font-size': '18px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
          'children': [
            {'text': val},
            {
              'id': '${id}_u',
              'tag': 'span',
              'style': {'display': 'inline', 'margin-left': '2px'},
              'text': {'font-size': '12px', 'color': 'rgb(100, 116, 139)'},
              'children': [
                {'text': unit},
              ],
            },
          ],
        },
      ],
    };

    final page = Page.fromJson({
      'width': 1200,
      'height': 800,
      'bands': [0, 640],
      'root': {
        'id': 'dl',
        'tag': 'dl',
        'attrs': {'class': 'nutrition'},
        'style': {
          'display': 'grid',
          'grid-template-columns': 'repeat(6, 1fr)',
          'column-gap': '8px',
          'row-gap': '8px',
        },
        'ranges': [
          {
            'min': 0,
            'max': 639,
            'style': {'grid-template-columns': 'repeat(3, 1fr)'},
          },
        ],
        'children': [
          item('n1', 'Calories', '690', 'kcal'),
          item('n2', 'Fat', '41', 'g'),
          item('n3', 'Saturates', '24', 'g'),
          item('n4', 'Carbs', '72', 'g'),
          item('n5', 'Sugars', '44', 'g'),
          item('n6', 'Protein', '7', 'g'),
        ],
      },
    }, id: 'dl_grid');

    final emitter = Emitter(
      page,
      Tokens(),
      options: const Options(plain: true, splitStyles: true, foldRepeats: true, sourceShapeOnly: true),
    )..lower();
    final code = emitter.render();
    expect(code, contains('class _NutritionItem extends StatelessWidget'));
  });

  test('multi-page emitPages promotes shared dark-mode style fns and nested components bottom-up', () {
    Map<String, dynamic> pillChip(String id, String label) => {
      'id': id,
      'tag': 'div',
      'attrs': {'class': 'pill-chip'},
      'style': {
        'display': 'flex',
        'flex-direction': 'row',
        'padding-left': '10px',
        'padding-right': '10px',
        'padding-top': '4px',
        'padding-bottom': '4px',
        'background-color': 'rgb(240, 240, 236)',
        'border-top-left-radius': '999px',
        'border-top-right-radius': '999px',
        'border-bottom-right-radius': '999px',
        'border-bottom-left-radius': '999px',
      },
      'states': {
        'scheme:dark': {
          'style': {'background-color': 'rgb(42, 42, 46)'},
        },
      },
      'children': [
        {
          'id': '${id}_t',
          'tag': 'span',
          'style': {'display': 'block'},
          'text': {'font-size': '12px', 'color': 'rgb(20, 20, 22)'},
          'states': {
            'scheme:dark': {
              'text': {'color': 'rgb(240, 240, 242)'},
            },
          },
          'children': [
            {'text': label},
          ],
        },
      ],
    };

    const labels = ['Overview', 'Activity', 'Holdings', 'Transfers', 'Cards', 'Tax', 'Vault', 'Advisor', 'Settings', 'Help'];
    Map<String, dynamic> screenJson(String uniqueTitle) => {
      'width': 1200,
      'height': 800,
      'stateIndex': {
        'scheme:dark': [
          'r',
          'hdr',
          for (var i = 0; i < labels.length; i++) ...['b$i', 'b${i}_t'],
          'main_title',
        ],
      },
      'root': {
        'id': 'r',
        'tag': 'div',
        'style': {'display': 'block', 'background-color': 'rgb(248, 248, 246)'},
        'states': {
          'scheme:dark': {
            'style': {'background-color': 'rgb(15, 15, 16)'},
          },
        },
        'children': [
          {
            'id': 'hdr',
            'tag': 'header',
            'name': 'BrandBar',
            'attrs': {'class': 'brand-bar'},
            'style': {
              'display': 'flex',
              'flex-direction': 'row',
              'column-gap': '12px',
              'padding-top': '12px',
              'padding-right': '16px',
              'padding-bottom': '12px',
              'padding-left': '16px',
              'background-color': 'rgb(255, 255, 255)',
            },
            'states': {
              'scheme:dark': {
                'style': {'background-color': 'rgb(26, 26, 28)'},
              },
            },
            'children': [for (var i = 0; i < labels.length; i++) pillChip('b$i', labels[i])],
          },
          {
            'id': 'main_title',
            'tag': 'h1',
            'style': {'display': 'block'},
            'text': {'font-size': '24px', 'color': 'rgb(15, 15, 16)'},
            'states': {
              'scheme:dark': {
                'text': {'color': 'rgb(245, 245, 247)'},
              },
            },
            'children': [
              {'text': uniqueTitle},
            ],
          },
        ],
      },
    };

    final tmp = Directory.systemTemp.createTempSync('h2f_shared_dark_');
    try {
      emitPages(
        [
          Page.fromJson(screenJson('Portfolio'), id: 'portfolio'),
          Page.fromJson(screenJson('Ledger'), id: 'ledger'),
        ],
        tmp.path,
        const Options(plain: true, states: true, splitStyles: true, sourceShapeOnly: true),
      );
      final sharedStyles = File('${tmp.path}/shared_styles.dart').readAsStringSync();
      final compSrc = File('${tmp.path}/components.dart').readAsStringSync();
      final portSrc = File('${tmp.path}/portfolio.dart').readAsStringSync();
      final ledgSrc = File('${tmp.path}/ledger.dart').readAsStringSync();
      expect(sharedStyles, contains('context.isDark'));
      expect(compSrc, contains('class PillChip extends StatelessWidget'));
      expect(compSrc, contains('class BrandBar extends StatelessWidget'));
      expect(portSrc, contains('BrandBar('));
      expect(ledgSrc, contains('BrandBar('));
      expect(portSrc, isNot(contains('class _BrandBar')));
      expect(ledgSrc, isNot(contains('class _BrandBar')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('styles factor shared invariant TextStyle properties via copyWith and extract tabularNoLigatures', () {
    Map<String, dynamic> cell(String id, String text, String lightColor, String darkColor) => {
      'id': id,
      'tag': 'span',
      'style': {'display': 'block'},
      'text': {
        'font-family': 'Geist Mono',
        'font-size': '12px',
        'font-weight': '500',
        'letter-spacing': '-0.12px',
        'font-feature-settings': '"tnum" 1, "liga" 0, "clig" 0, "calt" 0, "zero" 0',
        'font-variation-settings': '"wght" 500',
        'color': lightColor,
      },
      'states': {
        'scheme:dark': {
          'text': {'color': darkColor},
        },
      },
      'children': [
        {'text': text},
      ],
    };

    final page = Page.fromJson({
      'width': 800,
      'height': 600,
      'stateIndex': {
        'scheme:dark': ['a', 'b', 'c'],
      },
      'root': {
        'id': 'r',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-family': 'Inter', 'font-size': '14px', 'color': 'rgb(10, 10, 10)'},
        'children': [
          {
            'id': 'w1',
            'tag': 'div',
            'style': {'display': 'block'},
            'children': [cell('a', '100', 'rgb(17, 18, 20)', 'rgb(245, 246, 248)')],
          },
          {
            'id': 'w2',
            'tag': 'div',
            'style': {'display': 'block'},
            'children': [cell('b', '200', 'rgb(15, 107, 74)', 'rgb(45, 212, 150)')],
          },
          {
            'id': 'w3',
            'tag': 'div',
            'style': {'display': 'block'},
            'children': [cell('c', '300', 'rgb(180, 67, 47)', 'rgb(255, 125, 105)')],
          },
          {
            'id': 'other',
            'tag': 'p',
            'style': {'display': 'block'},
            'text': {'font-family': 'Inter', 'font-size': '14px', 'color': 'rgb(10, 10, 10)'},
            'children': [
              {'text': 'Body'},
            ],
          },
        ],
      },
    }, id: 'copywith_styles');

    final tokens = Tokens();
    final e = Emitter(
      page,
      tokens,
      options: const Options(plain: true, states: true, splitStyles: true, sourceShapeOnly: true),
    )..lower();
    e.render();
    tokens.frozen = true;
    e.render();
    final st = e.stylesSource!;
    expect(st, contains('const tabularZeroNoLigatures = '));
    expect(st, contains('.copyWith(color:'));
  });

  test('staggered builder keyframe animations deduplicate into one class with delay parameter', () {
    Map<String, dynamic> bar(String id, String delay) => {
      'id': id,
      'tag': 'div',
      'attrs': {'class': 'bar'},
      'style': {
        'display': 'block',
        'width': '4px',
        'height': '20px',
        'background-color': 'rgb(200, 90, 30)',
        'animation-name': 'eq',
        'animation-duration': '900ms',
        'animation-delay': delay,
        'animation-iteration-count': 'infinite',
      },
    };
    final page = Page.fromJson({
      'width': 400,
      'height': 200,
      'keyframes': {
        'eq': [
          {
            'offset': 0,
            'style': {'opacity': '0.4'},
          },
          {
            'offset': 1,
            'style': {'opacity': '1'},
          },
        ],
      },
      'root': {
        'id': 'r',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'row'},
        'children': [bar('b1', '0ms'), bar('b2', '120ms'), bar('b3', '240ms')],
      },
    }, id: 'stagger');

    final e = Emitter(
      page,
      Tokens(),
      options: const Options(plain: true, states: true, splitStyles: true, sourceShapeOnly: true),
    )..lower();
    final code = e.render();
    final animClasses = RegExp(r'class _\w+Anim extends StatelessWidget').allMatches(code).length;
    expect(animClasses, 1);
    expect(code, contains('final Duration delay;'));
    expect(code, contains('delay: const Duration(milliseconds: 120)'));
    expect(code, contains('delay: const Duration(milliseconds: 240)'));
  });

  test('SharedComponents promotes cross-screen widgets differing only by a screen-local style tear-off', () {
    Map<String, dynamic> makeScreen(String labelColorLight, String labelColorDark) => {
      'width': 1000,
      'height': 800,
      'stateIndex': {
        'scheme:dark': ['r', 'side', 'h1', 'h2'],
      },
      'root': {
        'id': 'r',
        'tag': 'div',
        'style': {'display': 'block', 'background-color': 'rgb(250, 250, 248)'},
        'states': {
          'scheme:dark': {
            'style': {'background-color': 'rgb(16, 16, 18)'},
          },
        },
        'children': [
          {
            'id': 'side',
            'tag': 'aside',
            'attrs': {'class': 'side'},
            'style': {'display': 'block', 'width': '220px'},
            'children': [
              {
                'id': 'h1',
                'tag': 'div',
                'style': {'display': 'block', 'padding-top': '8px'},
                'text': {'font-size': '11px', 'letter-spacing': '1.2px', 'color': labelColorLight},
                'states': {
                  'scheme:dark': {
                    'text': {'color': labelColorDark},
                  },
                },
                'children': [
                  {'text': 'LISTEN'},
                ],
              },
              {
                'id': 'h2',
                'tag': 'div',
                'style': {'display': 'block', 'padding-top': '8px'},
                'text': {'font-size': '11px', 'letter-spacing': '1.2px', 'color': labelColorLight},
                'states': {
                  'scheme:dark': {
                    'text': {'color': labelColorDark},
                  },
                },
                'children': [
                  {'text': 'ROOMS'},
                ],
              },
              for (var i = 0; i < 10; i++)
                {
                  'id': 'row$i',
                  'tag': 'div',
                  'style': {
                    'display': 'flex',
                    'flex-direction': 'row',
                    'padding-left': '8px',
                    'padding-top': '4px',
                    'height': '28px',
                  },
                  'children': [
                    {
                      'id': 'row${i}_l',
                      'tag': 'span',
                      'style': {'display': 'block'},
                      'text': {'font-size': '14px', 'color': 'rgb(20, 20, 22)'},
                      'children': [
                        {'text': 'Item $i'},
                      ],
                    },
                  ],
                },
            ],
          },
        ],
      },
    };

    final tmp = Directory.systemTemp.createTempSync('h2f_param_comp_');
    try {
      emitPages(
        [
          Page.fromJson(makeScreen('rgb(159, 152, 142)', 'rgb(111, 104, 95)'), id: 'discover'),
          Page.fromJson(makeScreen('rgb(120, 115, 110)', 'rgb(150, 145, 140)'), id: 'listen'),
        ],
        tmp.path,
        const Options(plain: true, states: true, splitStyles: true, sourceShapeOnly: true),
      );
      final compSrc = File('${tmp.path}/components.dart').readAsStringSync();
      final discSrc = File('${tmp.path}/discover.dart').readAsStringSync();
      final listSrc = File('${tmp.path}/listen.dart').readAsStringSync();
      expect(compSrc, contains('class Side extends StatelessWidget'));
      expect(compSrc, contains('TextStyle Function(BuildContext)'));
      expect(discSrc, contains('Side(textStyle: styles.'));
      expect(listSrc, contains('Side(textStyle: styles.'));
      expect(discSrc, isNot(contains('class _Side')));
      expect(listSrc, isNot(contains('class _Side')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('SharedComponents skips promoting widgets referencing screen-local private top-level tables', () {
    final sc = SharedComponents(sharedStyleNames: const {});
    const decl = '''
class _Bar extends StatelessWidget {
  const _Bar();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [for (final item in _barItems) Text(item)],
    );
  }
}''';
    sc.recordDef('s0', decl);
    sc.recordDef('s1', decl);
    sc.freeze(DartNames());
    expect(sc.promotedFor('s0'), isEmpty);
    expect(sc.promotedFor('s1'), isEmpty);
  });

  test('percentage-height inline img inside fixed-height parent resolves height and omits Compressible naturalHeight', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'pictures': {
        'hero': {'width': 1024, 'height': 1024, 'ratio': 1.0},
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'card',
            'tag': 'div',
            'style': {'display': 'block', 'position': 'relative', 'height': '132px'},
            'children': [
              {
                'id': 'img1',
                'tag': 'img',
                'attrs': {'src': 'picture:hero'},
                'style': {'display': 'inline', 'width': '100%', 'height': '100%', 'object-fit': 'cover'},
              },
            ],
          },
          {
            'id': 'strip',
            'tag': 'div',
            'style': {'display': 'grid', 'grid-template-columns': '1fr 1fr', 'column-gap': '6px'},
            'children': [
              {
                'id': 'p1',
                'tag': 'img',
                'attrs': {'src': 'picture:hero'},
                'style': {'display': 'block', 'width': '100%', 'height': '112px', 'object-fit': 'cover'},
              },
              {
                'id': 'p2',
                'tag': 'img',
                'attrs': {'src': 'picture:hero'},
                'style': {'display': 'block', 'width': '100%', 'height': '112px', 'object-fit': 'cover'},
              },
            ],
          },
        ],
      },
    }, id: 'img_sizing');
    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, contains('height: 132'));
    expect(code, contains('height: 112'));
    expect(code, isNot(contains('naturalHeight:')));
  });

  test('aspect-ratio img inside min-width:auto flex:1 item keeps Compressible and fixed-width 1fr grid item aligns', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'pictures': {
        'cov': {'width': 1024, 'height': 1024, 'ratio': 1.0},
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'hdr',
            'tag': 'div',
            'style': {'display': 'grid', 'grid-template-columns': '1fr auto 1fr', 'align-items': 'center'},
            'children': [
              {
                'id': 'closeBtn',
                'tag': 'div',
                'style': {'display': 'block', 'width': '36px', 'height': '36px', 'background-color': 'rgb(255, 255, 255)'},
              },
              {
                'id': 'ttl',
                'tag': 'span',
                'style': {'display': 'block'},
                'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Title'},
                ],
              },
              {
                'id': 'cnt',
                'tag': 'span',
                'style': {'display': 'block'},
                'text': {'font-size': '13px', 'color': 'rgb(0, 0, 0)', 'text-align': 'right'},
                'children': [
                  {'text': '2/3'},
                ],
              },
            ],
          },
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            'children': [
              for (var i = 0; i < 2; i++)
                {
                  'id': 'col$i',
                  'tag': 'div',
                  'style': {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'flex-grow': '1',
                    'flex-shrink': '1',
                    'flex-basis': '0%',
                  },
                  'children': [
                    {
                      'id': 'art$i',
                      'tag': 'img',
                      'attrs': {'src': 'picture:cov'},
                      'style': {'display': 'block', 'width': '100%', 'aspect-ratio': '1 / 1', 'object-fit': 'cover'},
                    },
                  ],
                },
            ],
          },
        ],
      },
    }, id: 'flex_and_grid_sizing');
    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    // Equal flex:1 photo columns lower cleanly to stock Row + Expanded + AspectRatio
    // (no FlexLine or Compressible needed when Row passes tight width directly).
    expect(code, isNot(contains('FlexLine(')));
    expect(code, isNot(contains('Compressible(')));
    expect(code, contains('Expanded('));
    expect(code, contains('AspectRatio('));
    expect(code, contains('Align('));
    expect(code, contains('width: 36'));

    // When a min-width:auto flex row stays FlexLine (e.g. unequal padding along
    // the line), the percentage-width img inside it still keeps Compressible.
    final flexLinePage = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'pictures': {
        'cov': {'width': 1024, 'height': 1024, 'ratio': 1.0},
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
            'children': [
              {
                'id': 'col0',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'flex-grow': '1',
                  'flex-shrink': '1',
                  'flex-basis': '0%',
                  'padding-left': '8px',
                },
                'children': [
                  {
                    'id': 'art0',
                    'tag': 'img',
                    'attrs': {'src': 'picture:cov'},
                    'style': {'display': 'block', 'width': '100%', 'aspect-ratio': '1 / 1', 'object-fit': 'cover'},
                  },
                ],
              },
              {
                'id': 'col1',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'flex-grow': '1',
                  'flex-shrink': '1',
                  'flex-basis': '0%',
                },
                'children': [
                  {
                    'id': 'art1',
                    'tag': 'img',
                    'attrs': {'src': 'picture:cov'},
                    'style': {'display': 'block', 'width': '100%', 'aspect-ratio': '1 / 1', 'object-fit': 'cover'},
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'flex_line_compressible');
    final flCode = (Emitter(flexLinePage, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(flCode, contains('FlexLine('));
    expect(flCode, contains('Compressible('));
  });

  test('Blend + mask-image uses foreground DecoratedBox dstIn instead of ShaderMask', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'pictures': {
        'aura': {'width': 512, 'height': 512, 'ratio': 1.0},
      },
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px', 'height': '390px'},
        'children': [
          {
            'id': 'img1',
            'tag': 'img',
            'attrs': {'src': 'picture:aura'},
            'style': {
              'display': 'block',
              'width': '254px',
              'height': '254px',
              'object-fit': 'contain',
              'mix-blend-mode': 'screen',
              'mask-image': 'radial-gradient(circle, rgb(0, 0, 0) 56%, rgba(0, 0, 0, 0) 74%)',
            },
          },
        ],
      },
    }, id: 'blend_mask');
    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, contains('Blend('));
    expect(code, contains('BlendMode.screen'));
    expect(code, contains('DecoratedBox('));
    expect(code, contains('dstIn'));
    expect(code, isNot(contains('ShaderMask(')));
  });

  test('wrapping text-overflow ellipsis omits Flutter ellipsis; slice SVG strips root dims; conic-gradient emits SweepGradient', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '390px', 'height': '844px'},
        'children': [
          {
            'id': 'wrapTitle',
            'tag': 'div',
            'style': {
              'display': 'block',
              'overflow': 'hidden',
              'text-overflow': 'ellipsis',
              'white-space': 'normal',
            },
            'text': {'font-size': '20px', 'color': 'rgb(0, 0, 0)', 'white-space': 'normal'},
            'children': [
              {'text': 'Half Dome via Mist & John Muir Trails'},
            ],
          },
          {
            'id': 'mapSvg',
            'tag': 'svg',
            'svg': '<svg width="358" height="84" viewBox="0 0 390 260" preserveAspectRatio="xMidYMid slice" style="width:358px;height:84px;display:block"><rect width="390" height="260" fill="#222"/></svg>',
            'style': {'display': 'block', 'width': '358px', 'height': '84px'},
          },
          {
            'id': 'disc',
            'tag': 'div',
            'style': {
              'display': 'block',
              'width': '200px',
              'height': '200px',
              'background-image': 'conic-gradient(from 40deg, rgba(255, 255, 255, 0.22), rgba(0, 0, 0, 0) 50%, rgba(255, 255, 255, 0.22))',
            },
          },
          {
            'id': 'centerCol',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'align-items': 'center'},
            'children': [
              {
                'id': 'pill',
                'tag': 'div',
                'style': {'display': 'inline-flex', 'align-items': 'center', 'column-gap': '6px', 'padding-left': '12px', 'padding-right': '12px'},
                'children': [
                  {
                    'id': 'lbl',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                    'children': [
                      {'text': 'Singapore Dollar'},
                    ],
                  },
                ],
              },
            ],
          },
          {
            'id': 'gridFill',
            'tag': 'div',
            'style': {
              'display': 'grid',
              'flex-grow': '1',
              'flex-shrink': '1',
              'flex-basis': '0%',
              'grid-template-columns': '1fr 1fr',
              'row-gap': '12px',
              'column-gap': '12px',
            },
            'children': [
              for (var i = 0; i < 4; i++)
                {
                  'id': 'card$i',
                  'tag': 'div',
                  'style': {'display': 'block', 'background-color': 'rgb(20, 20, 20)'},
                  'children': [
                    {'text': 'Card $i'},
                  ],
                },
            ],
          },
        ],
      },
    }, id: 'showcase_visual_fixes');
    final tokens = Tokens();
    final e = Emitter(page, tokens, options: const Options(plain: true, splitStyles: true))..lower();
    e.render();
    tokens.frozen = true;
    final code = e.render();
    final styles = e.stylesSource ?? '';
    // Wrapping text-overflow: ellipsis without -webkit-line-clamp must not truncate to 1 line.
    expect(code, isNot(contains('ellipsis')));
    // Slice SVG strips width/height/preserveAspectRatio from markup, keeps outer SizedBox
    // (avoiding vector_graphics width override when both width+height are passed), and uses BoxFit.cover.
    expect(code, contains('SizedBox(width: 358, height: 84, child: SvgPicture.string('));
    expect(code, contains('cover'));
    expect(styles, contains('viewBox="0 0 390 260"'));
    expect(styles, isNot(contains('width="358"')));
    expect(styles, isNot(contains('preserveAspectRatio=')));
    // conic-gradient lowers to SweepGradient with GradientRotation.
    expect(styles, contains('SweepGradient('));
    expect(styles, contains('GradientRotation('));
    // Auto-width inline-flex pill does not wrap its short label in Flexible.
    expect(code, isNot(contains('Flexible(')));
    // Definite-height multi-row auto grid keeps Tracks for CSS Grid §11.5 row stretching.
    expect(code, contains('Tracks('));
  });

  test('Standard Flutter widget lowerings: BackdropFilter, WidgetSpan, LineBox, RatioBox, ShrinkWidth, net gaps', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'pictures': {
        'hero': {'width': 800, 'height': 600, 'ratio': 4 / 3},
      },
      'root': {
        'id': 'html',
        'tag': 'html',
        'style': {'display': 'block', 'width': '390px', 'height': '844px', 'overflow-x': 'hidden', 'overflow-y': 'hidden'},
        'children': [
          {
            'id': 'body',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'width': '390px',
              'height': '844px',
              'overflow-x': 'hidden',
              'overflow-y': 'hidden',
              'row-gap': '10px',
            },
            'children': [
              // 1. Sole root frame chain backdrop blur -> stock BackdropFilter (no ClippedBackdropBlur).
              {
                'id': 'blurBar',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'height': '48px',
                  'align-items': 'center',
                  'backdrop-filter': 'blur(16px)',
                  'background-color': 'rgba(255, 255, 255, 0.8)',
                },
                'children': [
                  // 2. Single-line fractional line-height inside fixed-height bar -> stock Text (no LineBox).
                  {
                    'id': 'barTitle',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'line-height': '19.6px', 'color': 'rgb(0, 0, 0)'},
                    'children': [
                      {'text': 'Overview'},
                    ],
                  },
                ],
              },
              // 3. Flex column with compensated negative top margin (`row-gap: 10px` + `margin-top: -4px` -> `SizedBox(height: 6)`).
              {
                'id': 'colGap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px'},
                'children': [
                  {
                    'id': 'topLine',
                    'tag': 'div',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                    'children': [
                      {'text': 'Header'},
                    ],
                  },
                  {
                    'id': 'compLabel',
                    'tag': 'div',
                    'style': {'display': 'block', 'margin-top': '-4px'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                    'children': [
                      // 4. Inline <svg> icon + fixed-width inline-block dot -> stock Text.rich + WidgetSpan.
                      {
                        'id': 'dot',
                        'tag': 'span',
                        'style': {
                          'display': 'inline-block',
                          'width': '8px',
                          'height': '8px',
                          'vertical-align': 'middle',
                          'background-color': 'rgb(16, 185, 129)',
                        },
                      },
                      {'text': ' Live status '},
                      {
                        'id': 'ic',
                        'tag': 'svg',
                        'svg': '<svg viewBox="0 0 12 12" width="12" height="12"><circle cx="6" cy="6" r="5"/></svg>',
                        'style': {'display': 'inline', 'width': '12px', 'height': '12px', 'vertical-align': 'middle'},
                      },
                    ],
                  },
                ],
              },
              // 5. Empty aspect-ratio box -> stock AspectRatio (no RatioBox).
              {
                'id': 'emptyAr',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '100%',
                  'aspect-ratio': '16 / 9',
                  'background-color': 'rgb(240, 240, 240)',
                },
              },
              // 6. Redundant `max-width: 100%` elided -> no FractionalConstraints.
              {
                'id': 'pctRedundant',
                'tag': 'div',
                'style': {'display': 'block', 'width': '100%', 'max-width': '100%', 'height': '20px'},
              },
              // 7. `width: fit-content` outside minIntrinsicWidth ancestor -> IntrinsicWidth (no ShrinkWidth).
              {
                'id': 'fitBox',
                'tag': 'div',
                'style': {'display': 'block', 'width': 'fit-content', 'padding-left': '8px', 'padding-right': '8px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Fit-content badge label with several words'},
                ],
              },
              // 8. Full-width + full-height clipped inline <img> -> stock Image (no InlineFlow/Compressible).
              {
                'id': 'clipWrap',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'width': '100%',
                  'height': '120px',
                  'overflow-x': 'hidden',
                  'overflow-y': 'hidden',
                },
                'children': [
                  {
                    'id': 'clipImg',
                    'tag': 'img',
                    'attrs': {'src': 'picture:hero'},
                    'style': {'display': 'inline', 'width': '100%', 'height': '100%', 'object-fit': 'cover'},
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'standard_flutter_lowerings');

    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, contains('BackdropFilter('));
    expect(code, isNot(contains('ClippedBackdropBlur(')));
    expect(code, isNot(contains('LineBox(')));
    expect(code, contains('WidgetSpan('));
    expect(code, isNot(contains('InlineFlow(')));
    expect(code, contains('AspectRatio('));
    expect(code, isNot(contains('RatioBox(')));
    expect(code, contains('FractionallySizedBox('));
    expect(code, isNot(contains('FractionalConstraints(')));
    expect(code, isNot(contains('ShrinkWidth(')));
    expect(code, isNot(contains('Compressible(')));
    expect(code, contains('SizedBox(height: 6)'));
    // Body column (with compensated negative margin) and all inner sections stay pure Flutter Column/Row.
    expect(code, contains("const Text('Header'), const SizedBox(height: 6)"));
  });

  test('Wave 2 standard-widget lowerings & nesting reductions eliminate FlexLine/Tracks/LineBox/ClipRRect/IntrinsicHeight', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'pictures': {
        'photo': {'width': 800, 'height': 600, 'ratio': 800 / 600},
      },
      'root': {
        'id': 'html',
        'tag': 'html',
        'style': {
          'display': 'block',
          'width': '390px',
          'background-color': 'rgb(20, 20, 24)',
          'overflow-x': 'hidden',
          'overflow-y': 'hidden',
        },
        'children': [
          {
            'id': 'body',
            'tag': 'body',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'width': '390px',
              'background-color': 'rgb(20, 20, 24)',
              'overflow-x': 'hidden',
              'overflow-y': 'hidden',
            },
            'children': [
              // 1. Borderless rounded card with overflow:hidden -> Container(clipBehavior: .antiAlias) (no ClipRRect).
              {
                'id': 'roundedCard',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'background-color': 'rgb(30, 32, 38)',
                  'border-top-left-radius': '16px',
                  'border-top-right-radius': '16px',
                  'border-bottom-right-radius': '16px',
                  'border-bottom-left-radius': '16px',
                  'overflow-x': 'hidden',
                  'overflow-y': 'hidden',
                  'padding-top': '12px',
                  'padding-bottom': '12px',
                  'padding-left': '14px',
                  'padding-right': '14px',
                },
                'children': [
                  // 2. HTML-attr <svg width="16"> stays rigid (no Flexible(SvgPicture.string)),
                  //    and slash text in stock Row omits arg-less LineBox.
                  {
                    'id': 'goalRow',
                    'tag': 'div',
                    'style': {
                      'display': 'flex',
                      'flex-direction': 'row',
                      'justify-content': 'space-between',
                      'align-items': 'center',
                    },
                    'children': [
                      {
                        'id': 'goalTitle',
                        'tag': 'span',
                        'style': {'display': 'block'},
                        'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)'},
                        'children': [
                          {'text': '142 / 150'},
                        ],
                      },
                      {
                        'id': 'chev',
                        'tag': 'svg',
                        'attrs': {'width': '16', 'height': '16'},
                        'svg': '<svg width="16" height="16" viewBox="0 0 16 16"><path d="M6 4l4 4-4 4"/></svg>',
                        'style': {'display': 'block'},
                      },
                    ],
                  },
                  // 3. Equal-height single-line stretch Row omits IntrinsicHeight.
                  {
                    'id': 'metaRow',
                    'tag': 'div',
                    'style': {
                      'display': 'flex',
                      'flex-direction': 'row',
                      'justify-content': 'space-between',
                      'align-items': 'stretch',
                    },
                    'children': [
                      {
                        'id': 'metaL',
                        'tag': 'span',
                        'style': {'display': 'block'},
                        'text': {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(160, 160, 170)'},
                        'children': [
                          {'text': '173 likes'},
                        ],
                      },
                      {
                        'id': 'metaR',
                        'tag': 'span',
                        'style': {'display': 'block'},
                        'text': {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(160, 160, 170)'},
                        'children': [
                          {'text': '2h ago'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 4. Non-stretched flex column item in horizontal Row -> Column(mainAxisSize: .min).
              {
                'id': 'tabRow',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'justify-content': 'space-around',
                  'align-items': 'center',
                  'height': '64px',
                },
                'children': [
                  {
                    'id': 'tabItem',
                    'tag': 'div',
                    'style': {
                      'display': 'flex',
                      'flex-direction': 'column',
                      'align-items': 'center',
                      'row-gap': '3px',
                    },
                    'children': [
                      {
                        'id': 'tabDot',
                        'tag': 'div',
                        'style': {'display': 'block', 'width': '24px', 'height': '24px', 'background-color': 'rgb(99, 102, 241)'},
                      },
                      {
                        'id': 'tabLbl',
                        'tag': 'span',
                        'style': {'display': 'block'},
                        'text': {'font-size': '11px', 'line-height': '14px', 'color': 'rgb(255, 255, 255)'},
                        'children': [
                          {'text': 'Home'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 5. Flex-wrap: wrap row with tiny pill badges -> Row(mainAxisSize: .min) (no FlexLine).
              {
                'id': 'badgeWrap',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'flex-wrap': 'wrap',
                  'column-gap': '6px',
                  'row-gap': '6px',
                },
                'children': [
                  {
                    'id': 'pill1',
                    'tag': 'div',
                    'style': {
                      'display': 'flex',
                      'flex-direction': 'row',
                      'align-items': 'center',
                      'column-gap': '6px',
                      'padding-left': '8px',
                      'padding-right': '8px',
                    },
                    'children': [
                      {
                        'id': 'pdot',
                        'tag': 'div',
                        'style': {'display': 'block', 'width': '8px', 'height': '8px', 'background-color': 'rgb(34, 197, 94)'},
                      },
                      {
                        'id': 'plbl',
                        'tag': 'span',
                        'style': {'display': 'block'},
                        'text': {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(255, 255, 255)'},
                        'children': [
                          {'text': 'Core Team'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 6. Static-position centered ring text overlay -> Column(mainAxisSize: .min) (no FlexLine).
              {
                'id': 'ringBox',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'justify-content': 'center',
                  'position': 'relative',
                  'width': '116px',
                  'height': '116px',
                },
                'children': [
                  {
                    'id': 'ringText',
                    'tag': 'div',
                    'style': {'display': 'block', 'position': 'absolute', 'text-align': 'center'},
                    'text': {'text-align': 'center', 'font-size': '12px', 'line-height': '16px', 'color': 'rgb(255, 255, 255)'},
                    'children': [
                      {
                        'id': 'r1',
                        'tag': 'div',
                        'style': {'display': 'block'},
                        'children': [
                          {'text': '89'},
                        ],
                      },
                      {
                        'id': 'r2',
                        'tag': 'div',
                        'style': {'display': 'block'},
                        'children': [
                          {'text': 'High'},
                        ],
                      },
                    ],
                  },
                ],
              },
              // 7. 1fr 1fr 0.85fr grid with monotonic z-index + fixed heights -> Row of Expanded (no Tracks/IntrinsicHeight).
              {
                'id': 'photoGrid',
                'tag': 'div',
                'style': {
                  'display': 'grid',
                  'grid-template-columns': '1fr 1fr 0.85fr',
                  'column-gap': '8px',
                  'row-gap': '8px',
                },
                'children': [
                  {
                    'id': 'g1',
                    'tag': 'img',
                    'attrs': {'src': 'picture:photo'},
                    'style': {'display': 'block', 'width': '100%', 'height': '120px', 'object-fit': 'cover'},
                  },
                  {
                    'id': 'g2',
                    'tag': 'img',
                    'attrs': {'src': 'picture:photo'},
                    'style': {'display': 'block', 'width': '100%', 'height': '120px', 'object-fit': 'cover'},
                  },
                  {
                    'id': 'g3',
                    'tag': 'div',
                    'style': {'display': 'block', 'position': 'relative', 'z-index': '1', 'height': '120px'},
                    'children': [
                      {
                        'id': 'g3ov',
                        'tag': 'div',
                        'style': {
                          'display': 'block',
                          'position': 'absolute',
                          'left': '0px',
                          'top': '0px',
                          'right': '0px',
                          'bottom': '0px',
                        },
                      },
                    ],
                  },
                ],
              },
              // 8. Cross-axis negative margin-top on align-items:flex-start fixed-height Row -> Transform.translate (no FlexLine).
              {
                'id': 'negCrossRow',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'flex-start',
                  'justify-content': 'space-around',
                  'height': '64px',
                },
                'children': [
                  {
                    'id': 'nc1',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '24px', 'height': '24px', 'flex-shrink': '0'},
                  },
                  {
                    'id': 'nc2',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'width': '30px',
                      'height': '30px',
                      'margin-top': '-4px',
                      'flex-shrink': '0',
                    },
                  },
                ],
              },
              // 9. Auto-width `margin: 0 auto` child in stretched flex column -> Align(alignment: .topCenter).
              {
                'id': 'autoCenterKid',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'margin-left': 'auto',
                  'margin-right': 'auto',
                },
                'text': {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(200, 200, 210)'},
                'children': [
                  {'text': 'Centered caption'},
                ],
              },
            ],
          },
        ],
      },
    }, id: 'wave2_std_widgets_and_nesting');

    final code = (Emitter(page, Tokens(), options: const Options(plain: true))..lower()).render();
    expect(code, isNot(contains('FlexLine(')));
    expect(code, isNot(contains('FlexCell(')));
    expect(code, isNot(contains('Tracks(')));
    expect(code, isNot(contains('TrackCell(')));
    expect(code, isNot(contains('LineBox(')));
    expect(code, isNot(contains('IntrinsicHeight(')));
    expect(code, isNot(contains('ClipRRect(')));
    expect(code, contains('clipBehavior: .antiAlias'));
    expect(code, isNot(contains('Flexible(child: SvgPicture.string')));
    expect(code, contains('Transform.translate(offset: const Offset(0, -4'));
    expect(code, contains('Align(alignment: .topCenter'));
    expect(code, contains('flex: 20'));
    expect(code, contains('flex: 17'));
  });
}
