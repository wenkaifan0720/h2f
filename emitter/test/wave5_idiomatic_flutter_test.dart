import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emit(
  Map<String, Object?> root, {
  String id = 'w5',
  Options options = const Options(plain: true, states: true),
}) {
  final page = Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    'root': root,
  }, id: id);
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

void main() {
  group('Wave 5: Idiomatic Flutter code-quality upgrades', () {
    test('W5.1: single-line fractional labels emit plain Text and avoid InlineFlow baseline cascade', () {
      final code = _emit({
        'id': 'hdr',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'baseline',
          'justify-content': 'space-between',
          'width': '358px',
        },
        'children': [
          {
            'id': 'title',
            'tag': 'h2',
            'style': {'display': 'block', 'font-size': '20px', 'line-height': '24px'},
            'text': {'font-size': '20px', 'line-height': '24px', 'color': 'rgb(20, 20, 20)'},
            'children': [
              {'text': 'Active Orders'},
            ],
          },
          {
            'id': 'count',
            'tag': 'span',
            'style': {'display': 'block', 'font-size': '13px', 'line-height': '19.5px'},
            'text': {'font-size': '13px', 'line-height': '19.5px', 'color': 'rgb(100, 100, 100)'},
            'children': [
              {'text': '3 in queue'},
            ],
          },
        ],
      });
      expect(code, isNot(contains('LineBox(')));
      expect(code, isNot(contains('InlineFlow(')));
      expect(code, contains("'Active Orders'"));
      expect(code, contains("'3 in queue'"));

      // Multi-line wrapping paragraph with fractional line-height STILL keeps LineBox.
      final multi = _emit({
        'id': 'wrap_p',
        'tag': 'p',
        'style': {'display': 'block', 'width': '180px', 'font-size': '13px', 'line-height': '19.5px'},
        'text': {'font-size': '13px', 'line-height': '19.5px', 'color': 'rgb(20, 20, 20)'},
        'children': [
          {'text': 'Fresh sourdough pastries baked every morning before sunrise with stone-milled flour and cultured butter.'},
        ],
      });
      expect(multi, contains('LineBox('));
    });

    test('W5.2: omits redundant ClipRect around self-clipping truncate / line-clamp Text', () {
      final code = _emit({
        'id': 'box',
        'tag': 'div',
        'style': {'display': 'block', 'width': '240px'},
        'children': [
          {
            'id': 'trunc',
            'tag': 'div',
            'style': {
              'display': 'block',
              'overflow': 'hidden',
              'text-overflow': 'ellipsis',
              'white-space': 'nowrap',
            },
            'text': {
              'font-size': '16px',
              'line-height': '20px',
              'white-space': 'nowrap',
              'text-overflow': 'ellipsis',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'Cardamom Croissant Supreme'},
            ],
          },
          {
            'id': 'fixed_h_clip',
            'tag': 'div',
            'style': {
              'display': 'block',
              'height': '16px',
              'overflow': 'hidden',
              'white-space': 'nowrap',
              'text-overflow': 'ellipsis',
            },
            'text': {
              'font-size': '16px',
              'line-height': '24px',
              'white-space': 'nowrap',
              'text-overflow': 'ellipsis',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'Vertically clipped'},
            ],
          },
        ],
      });
      // Unconstrained height truncate text drops ClipRect; fixed height keeps ClipRect.
      expect(RegExp(r'ClipRect\(').allMatches(code).length, equals(1));
      expect(code, contains("'Cardamom Croissant Supreme'"));
      expect(code, contains('.ellipsis'));
    });

    test('W5.3: drops no-op FractionalConstraints(maxFactor: 1) on w-full / bounded-px <img> and unwraps 1-child flex hero', () {
      final code = _emit({
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'card',
            'tag': 'div',
            'style': {'display': 'block', 'width': '358px'},
            'children': [
              {
                'id': 'hero_wrap',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'row'},
                'children': [
                  {
                    'id': 'hero_img',
                    'tag': 'img',
                    'attrs': {'src': 'hero.jpg'},
                    'size': {'width': 1024, 'height': 768},
                    'style': {
                      'display': 'block',
                      'width': '100%',
                      'max-width': '100%',
                      'height': '268px',
                      'object-fit': 'cover',
                    },
                    'children': const [],
                  },
                ],
              },
              {
                'id': 'avatar',
                'tag': 'img',
                'attrs': {'src': 'avatar.jpg'},
                'size': {'width': 400, 'height': 400},
                'style': {
                  'display': 'block',
                  'width': '48px',
                  'max-width': '100%',
                  'height': '48px',
                  'object-fit': 'cover',
                },
                'children': const [],
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, isNot(contains('FlexCell(')));
      expect(code, isNot(contains('Compressible(')));
      expect(code, isNot(contains('FractionalConstraints(')));

      // An auto-width picture wider than its line is still held to it, by its cell alone.
      final autoCode = _emit({
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'auto_img',
            'tag': 'img',
            'attrs': {'src': 'wide.jpg'},
            'size': {'width': 1024, 'height': 400},
            'style': {
              'display': 'block',
              'max-width': '100%',
            },
            'children': const [],
          },
        ],
      });
      expect(autoCode, contains('crossMaxFraction: 1'));
      expect(autoCode, isNot(contains('FractionalConstraints(')));
    });

    test('W5.4: keeps single-use light/dark BoxDecoration arms inline inside one style function instead of 3 decls', () {
      final page = Page.fromJson({
        'width': 390,
        'height': 844,
        'stateIndex': {
          'scheme:dark': ['dock'],
        },
        'root': {
          'id': 'body',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'dock',
              'tag': 'div',
              'attrs': {'class': 'dock'},
              'style': {
                'display': 'block',
                'background-color': 'rgb(255, 255, 255)',
                'border-top-width': '1px',
                'border-top-style': 'solid',
                'border-top-color': 'rgb(232, 226, 217)',
                'box-shadow': '0px -4px 12px 0px rgba(28, 25, 23, 0.05)',
                'padding': '12px',
              },
              'states': {
                'scheme:dark': {
                  'style': {
                    'background-color': 'rgb(30, 27, 24)',
                    'border-top-width': '1px',
                    'border-top-style': 'solid',
                    'border-top-color': 'rgba(255, 255, 255, 0.1)',
                    'box-shadow': '0px -4px 12px 0px rgba(0, 0, 0, 0.3)',
                  },
                },
              },
              'children': [
                {
                  'id': 'txt',
                  'tag': 'span',
                  'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
                  'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(20, 20, 20)'},
                  'children': [
                    {'text': 'Dock'},
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'dock_screen');

      final tmp = Directory.systemTemp.createTempSync('h2f_w5_styles_');
      try {
        writePackage(
          [page],
          tmp.path,
          name: 'w5_styles_pkg',
          options: const Options(plain: true, states: true, splitStyles: true),
        );
        final stylesCode = File('${tmp.path}/lib/src/dock_screen_styles.dart').readAsStringSync();
        // Should emit ONE `dockSurface(BuildContext context)` function instead of `dockSurface` + `dockSurfaceAlt` + `dockSurfaceB`.
        expect(stylesCode, contains('BoxDecoration dockSurface(BuildContext context)'));
        expect(stylesCode, isNot(contains('dockSurfaceAlt')));
        expect(stylesCode, isNot(contains('dockSurfaceB')));
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('W5.4 regression: repeated dark-mode cards with interactive hover/focus Sel never crash with empty role RangeError', () {
      Map<String, Object?> card(String id, String title) => {
        'id': id,
        'tag': 'button',
        'attrs': {'class': 'drop-card'},
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'padding': '12px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(228, 228, 231)',
          'border-radius': '12px',
        },
        'states': {
          'scheme:dark': {
            'style': {
              'background-color': 'rgb(24, 24, 27)',
              'border-top-color': 'rgb(63, 63, 70)',
            },
          },
          'hover': {
            'style': {
              'background-color': 'rgb(244, 244, 245)',
            },
          },
          'hover+scheme:dark': {
            'style': {
              'background-color': 'rgb(39, 39, 42)',
            },
          },
        },
        'children': [
          {
            'id': '${id}_t',
            'tag': 'span',
            'style': {'display': 'block', 'font-size': '15px', 'line-height': '20px'},
            'text': {'font-size': '15px', 'line-height': '20px', 'color': 'rgb(20, 20, 20)'},
            'states': {
              'scheme:dark': {
                'text': {'color': 'rgb(245, 245, 245)'},
              },
            },
            'children': [
              {'text': title},
            ],
          },
        ],
      };

      final page = Page.fromJson({
        'width': 390,
        'height': 844,
        'stateIndex': {
          'scheme:dark': ['c1', 'c2', 'c3', 'c1_t', 'c2_t', 'c3_t'],
          'hover': ['c1', 'c2', 'c3'],
          'hover+scheme:dark': ['c1', 'c2', 'c3'],
        },
        'root': {
          'id': 'body',
          'tag': 'body',
          'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
          'children': [
            card('c1', 'Air Pulse 01'),
            card('c2', 'Air Pulse 02'),
            card('c3', 'Air Pulse 03'),
          ],
        },
      }, id: 'drops');

      final code = (Emitter(page, Tokens(), options: const Options(plain: true, states: true))..lower()).render();
      expect(code, contains('Air Pulse 01'));
      expect(code, contains('Air Pulse 03'));
    });

    test('W5.1 stacking guard: preserves LineBox when vertical flow accumulates >= 0.75px fractional line-height drift', () {
      // Stacked single-column cards with fractional line-heights (11px * 1.5 = 16.5px)
      // accumulate +0.5px/item in Skia -> keep LineBox to prevent multi-pixel vertical drift.
      final stacked = _emit({
        'id': 'col',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '358px'},
        'children': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'row_$i',
              'tag': 'p',
              'style': {'display': 'block', 'font-size': '11px', 'line-height': '16.5px'},
              'text': {'font-size': '11px', 'line-height': '16.5px', 'color': 'rgb(20, 20, 20)'},
              'children': [
                {'text': 'Metric $i'},
              ],
            },
        ],
      });
      expect(stacked, isNot(contains('LineBox(')));
      expect(stacked, contains('ConstrainedBox('));
      expect(stacked, contains('minHeight: 16.5'));

      // Fixed-height bar (up to depth 4) absorbs ±0.5px internally -> still emits plain Text.
      final fixedBar = _emit({
        'id': 'page',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '358px'},
        'children': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'bar_$i',
              'tag': 'header',
              'style': {'display': 'flex', 'flex-direction': 'row', 'height': '60px', 'align-items': 'center'},
              'children': [
                {
                  'id': 'inner_$i',
                  'tag': 'div',
                  'style': {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center'},
                  'children': [
                    {
                      'id': 'brand_$i',
                      'tag': 'strong',
                      'style': {'display': 'block', 'font-size': '23px', 'line-height': '34.5px'},
                      'text': {'font-size': '23px', 'line-height': '34.5px', 'color': 'rgb(20, 20, 20)'},
                      'children': [
                        {'text': 'Brand $i'},
                      ],
                    },
                  ],
                },
              ],
            },
        ],
      });
      expect(fixedBar, isNot(contains('LineBox(')));

      // Horizontal non-wrapping row where taller icon/box dominates fractional label -> plain Text.
      final dominated = _emit({
        'id': 'list',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '358px'},
        'children': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'item_$i',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center'},
              'children': [
                {
                  'id': 'av_$i',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '40px', 'height': '40px'},
                },
                {
                  'id': 'lbl_$i',
                  'tag': 'span',
                  'style': {'display': 'block', 'font-size': '11px', 'line-height': '16.5px'},
                  'text': {'font-size': '11px', 'line-height': '16.5px', 'color': 'rgb(20, 20, 20)'},
                  'children': [
                    {'text': 'Row $i'},
                  ],
                },
              ],
            },
        ],
      });
      expect(dominated, isNot(contains('LineBox(')));

      // Single-row multi-column grid places siblings side-by-side (max, not sum) -> plain Text.
      final gridRow = _emit({
        'id': 'grid',
        'tag': 'div',
        'style': {'display': 'grid', 'grid-template-columns': 'repeat(3, 1fr)', 'width': '900px'},
        'children': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'cell_$i',
              'tag': 'div',
              'style': {'display': 'block', 'font-size': '11px', 'line-height': '16.5px'},
              'text': {'font-size': '11px', 'line-height': '16.5px', 'color': 'rgb(20, 20, 20)'},
              'children': [
                {'text': 'KPI $i'},
              ],
            },
        ],
      });
      expect(gridRow, isNot(contains('LineBox(')));
    });
  });
}
