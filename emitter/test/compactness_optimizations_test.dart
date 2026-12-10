import 'package:h2f/h2f.dart';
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

  test('BackdropFilter ColorFilter.matrix hoists into styles.dart', () {
    final page = Page.fromJson({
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
          'backdrop-filter': 'blur(16px) saturate(1.4)',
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
    }, id: 'glass_bar');

    final tokens = Tokens();
    final emitter = Emitter(page, tokens, options: const Options(plain: true, splitStyles: true))..lower();
    tokens.frozen = true;
    final code = emitter.render();
    final styles = emitter.stylesSource ?? '';

    expect(code, isNot(contains('ColorFilter.matrix(')));
    expect(styles, contains('ColorFilter.matrix('));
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
}
