/// Regression tests for wave 26C: how lines, columns, grids and scrolled tables
/// are laid out, most of all under [LayoutPolicy.responsive].
///
/// Every page of the first two groups threw in Flutter, or stopped the emitter,
/// before the wave; the boxes of the third are where Chrome has them.
library;

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart' show Call, Fn, ListX, Lit, X;
import 'package:h2f/src/ir_verify.dart' show IrDef, verifyIrInvariants;
import 'package:test/test.dart';

import 'wave26c_support.dart';

const _picture = '<svg viewBox="0 0 12 12" style="width:100%;height:100%"><rect width="12" height="12"></rect></svg>';
const _table = '<table style="width:100%"><tr><td>One</td><td>Two</td></tr></table>';

/// Pages that threw as Flutter laid them out, by what is in them.
final _threw = {
  // As wide as it likes, it has no end to stretch its blocks to.
  'overlay_in_a_row': htmlPage('<div style="display:flex"><div style="position:absolute">x<div></div></div></div>'),
  'overlay_with_shares': htmlPage(
    '<div style="display:grid;grid-template-columns:repeat(2,1fr);position:absolute;top:0">'
    '<input type="checkbox"></div>',
  ),
  // No width applies to an inline box, though it is drawn round a block.
  'block_in_a_wide_span': htmlPage(
    '<div style="width:40px"><span style="width:80px">'
    '<svg style="display:block" width="12" height="12"></svg>x</span></div>',
  ),
  // An `Expanded` that was left without its `Column`.
  'item_as_tall_as_its_column': htmlPage(
    '<div style="display:flex;flex-direction:column;height:200px">'
    '<div style="flex:1 0 auto;height:200px;background:#eee"><p>One</p></div></div>',
  ),
  'column_as_tall_as_its_column': htmlPage(
    '<div style="display:flex;flex-direction:column;height:200px">'
    '<div style="display:flex;flex-direction:column;flex:1 0 auto;height:200px;overflow:hidden">'
    '<div style="flex:1">One</div></div></div>',
  ),
  // `Padding` and `Container` take no margin below 0.
  'pulled_to_the_left': htmlPage(
    '<div><span style="display:inline-block;width:40px;height:20px;background:#0af;margin-left:-8px"></span></div>',
  ),
  'pulled_beside_a_float': htmlPage(
    '<div><div style="float:right;width:60px">Under</div><button style="margin:-4px">Go</button> beside it</div>',
  ),
  // A line that asks how large its items are cannot ask a `LayoutBuilder`.
  'picture_as_tall_as_its_column': htmlPage(
    '<div style="display:grid"><div style="grid-row:span 2">'
    '<div style="display:flex;flex-direction:column">$_picture x</div></div></div>',
  ),
  // The table is as wide as its scroller at the least, which has no end.
  'table_scrolled_in_a_grid': htmlPage(
    '<section style="display:grid;grid-template-columns:200px 1fr"><div></div>'
    '<div style="overflow:auto;max-height:120px">$_table</div></section>',
  ),
  'table_scrolled_in_a_row': htmlPage(
    '<section style="display:flex"><div style="flex:1;overflow:auto;height:120px">$_table</div></section>',
  ),
  'table_scrolled_in_a_fitted_box': htmlPage(
    '<div style="width:fit-content;overflow:auto;max-height:120px">$_table</div>',
  ),
};

/// Two uses of one widget, the paddings of the second none: its parameters, two
/// of them round one another.
Page _eventCards() {
  Map<String, Object?> node(String id, String tag, {Map<String, String>? style, String? color, List<Object>? kids}) => {
    'id': id,
    'tag': tag,
    'style': ?style,
    'text': ?(color == null ? null : {'color': color}),
    'children': ?kids,
  };
  Map<String, Object?> card(String id, String color, List<Object> kids) => {
    ...node(
      id,
      'article',
      style: {
        'border-left-style': 'solid',
        for (final corner in ['top-left', 'top-right', 'bottom-right', 'bottom-left']) 'border-$corner-radius': '8px',
        'height': '100px',
        'color': color,
      },
      kids: kids,
    ),
    'component': {'name': 'EventCard'},
  };
  const violet = 'rgb(113, 57, 156)', brown = 'rgb(154, 76, 23)', ink = 'rgb(28, 37, 64)';
  return Page.fromJson({
    'format': 'h2f.page/3',
    'viewport': {'width': 390, 'height': 844},
    'root': node(
      'e0',
      'html',
      kids: [
        node('e1', 'div', color: ink),
        card('e2', violet, [
          {'text': 'x'},
          node(
            'e3',
            'div',
            style: {'padding-right': '16px', 'margin-top': '4px', 'display': 'flex'},
            kids: [
              node(
                'e4',
                'span',
                color: violet,
                kids: [
                  {'text': 'One'},
                ],
              ),
            ],
          ),
          node(
            'e5',
            'div',
            style: {'margin-top': '8px'},
            color: violet,
            kids: [
              {'text': 'x'},
            ],
          ),
        ]),
        node('e6', 'div', color: ink),
        card('e7', brown, [
          node('e8', 'h3'),
          node(
            'e9',
            'div',
            kids: [
              node(
                'e10',
                'span',
                color: brown,
                kids: [
                  {'text': 'Two'},
                ],
              ),
            ],
          ),
          node(
            'e11',
            'div',
            color: brown,
            kids: [
              node('e12', 'svg'),
              {'text': 'Olive'},
            ],
          ),
        ]),
      ],
    ),
  }, id: 'event_cards');
}

/// Pages whose boxes, each of a colour of its own, are where Chrome has them.
final _placed = {
  // Rows of `auto` share what a grid is deeper than them (css-grid-1 11.8), be
  // that its own height or its cell's.
  'deep_grid': htmlPage('''
<div style="display:grid;grid-template-columns:1fr 1fr;width:200px;min-height:300px">
  <div style="background:#110000">One</div>
  <div style="background:#120000">Two</div>
  <div style="background:#130000">Three</div>
</div>'''),
  'grid_in_a_deep_cell': htmlPage('''
<div style="display:grid;grid-template-columns:1fr 1fr;width:300px">
  <div style="display:grid;gap:8px">
    <div style="background:#140000">One</div>
    <div style="background:#150000">Two</div>
  </div>
  <div style="height:200px"></div>
</div>'''),
  // And columns of `auto` what it is wider than them.
  'wide_grid': htmlPage('''
<div style="display:grid;grid-template-columns:auto auto;width:300px">
  <div style="background:#210000"><div style="width:50px;height:40px"></div></div>
  <div style="background:#220000"><div style="width:100px;height:40px"></div></div>
</div>'''),
  // A height that is stated is not stretched to the row's (css-align-3 6.1).
  'stated_heights': htmlPage('''
<div style="display:flex;width:300px">
  <div style="height:40px;width:100px;background:#310000">Hi</div>
  <div style="height:90px;width:100px;background:#320000"></div>
</div>
<div style="display:grid;grid-template-columns:100px 100px">
  <div style="height:40px;background:#330000">Hi</div>
  <div style="height:90px;background:#340000"></div>
</div>'''),
  // A word stands out of its item before it is broken (css-text-3 5.1).
  'long_word': htmlPage(
    '<div style="display:flex;width:300px;font-family:Face"><div style="flex:1 1 0;min-width:0">'
    '<h1 style="margin:0;background:#510000;font:40px/48px Face">QUARTERLY LETTERS</h1></div>'
    '<button style="flex:none;width:180px;height:40px"></button></div>',
    css: face,
  ),
  // Nor does it lose the middle for growing with its words.
  'centred_in_a_stated_height': htmlPage('''
<div style="display:flex;width:300px">
  <div style="flex:1;height:48px;display:flex;flex-direction:column;align-items:center;justify-content:center">
    <div style="width:20px;height:10px;background:#410000"></div>
    <span style="font-size:10px;line-height:18px">Hi</span>
  </div>
  <div style="flex:1;height:48px"></div>
</div>'''),
};

/// Lines of two texts of [face] that both have room on them, and little to
/// spare: each text and its size, the space between them and the line's width.
const _tightLines = [
  (first: ('Late March orders late late', 15), second: ('The trips', 12), gap: 8, width: 291.3),
  (first: ('Late Quarterly the orders and', 16), second: ('The trips', 14), gap: 0, width: 324.92),
  (first: ('Late open orders orders', 14), second: ('Teams open', 14), gap: 10, width: 261.66),
  (first: ('Plan teams Quarterly of', 16), second: ('The plan', 11), gap: 16, width: 266.72),
  (first: ('Teams trips', 14), second: ('Of March of orders', 14), gap: 16, width: 237.13),
  (first: ('Orders trips of of of and late', 15), second: ('Late the trips', 11), gap: 12, width: 339.85),
];

/// The width the `Row` in [code] leaves each of [texts], which ask for [widths],
/// where it has [room] px for them all.
List<double> _shares(String code, List<String> texts, List<double> widths, double room) {
  final flex = [
    for (final text in texts)
      switch (RegExp("(Flexible\\( ?(?:flex: (\\d+), )?child: )?Text\\( ?'$text'").firstMatch(code)!) {
        final m => m[1] == null ? 0 : int.parse(m[2] ?? '1'),
      },
  ];
  final all = flex.fold(0, (a, f) => a + f);
  expect(all, greaterThan(0), reason: 'one of $texts gives way where there is less room');
  final free = [
    for (final (i, w) in widths.indexed)
      if (flex[i] == 0) w,
  ].fold(room, (a, w) => a - w);
  return [for (final (i, w) in widths.indexed) flex[i] == 0 ? w : free * flex[i] / all];
}

void main() {
  group('every page is laid out', () {
    for (final policy in LayoutPolicy.values) {
      late final Map<String, Drawn> drawn;
      setUpAll(() => drawn = withPages(_threw, (pages) => drawPages(pages, policy: policy, widths: [390, 820, 1440])));
      for (final name in _threw.keys) {
        test('${policy.name}: $name', () {
          for (final width in [390, 820, 1440]) {
            expect(drawn['$name $width']!.errors, isEmpty, reason: '$width px wide');
          }
        });
      }
    }
  });

  group('every page is written', () {
    for (final policy in LayoutPolicy.values) {
      test('${policy.name}: a span of a stated height round a block', () {
        final page = htmlPage('<span style="height:20px"><div>Inside</div></span>');
        expect(withPages({'tall_span': page}, (pages) => codeOf(pages, policy: policy)), contains("'Inside'"));
      });

      test('${policy.name}: paddings that are parameters are not added up', () {
        final code = codeOf([_eventCards()], policy: policy);
        expect(code, allOf(contains("'One'"), contains("'Two'"), contains("'Olive'")));
      });
    }
  });

  group('boxes are where Chrome has them', () {
    for (final policy in LayoutPolicy.values) {
      late final Map<String, Drawn> drawn;
      setUpAll(() => drawn = withPages(_placed, (pages) => drawPages(pages, policy: policy)));
      Drawn page(String name) => drawn['$name 390']!;

      test('${policy.name}: rows share what a grid is deeper than them', () {
        final grid = page('deep_grid');
        expect(grid.box('110000'), [0, 0, 100, 150]);
        expect(grid.box('120000'), [100, 0, 100, 150]);
        expect(grid.box('130000'), [0, 150, 100, 150]);
        final inner = page('grid_in_a_deep_cell');
        expect(inner.box('140000'), [0, 0, 150, 96]);
        expect(inner.box('150000'), [0, 104, 150, 96]);
      });

      test('${policy.name}: columns share what a grid is wider than them', () {
        final grid = page('wide_grid');
        expect(grid.box('210000'), [0, 0, 125, 40]);
        expect(grid.box('220000'), [125, 0, 175, 40]);
      });

      test('${policy.name}: a stated height is not stretched', () {
        final row = page('stated_heights');
        expect(row.box('310000'), [0, 0, 100, 40]);
        expect(row.box('320000'), [100, 0, 100, 90]);
        expect(row.box('330000'), [0, 90, 100, 40]);
        expect(row.box('340000'), [100, 90, 100, 90]);
      });

      test('${policy.name}: a word longer than its item is on one line', () {
        expect(page('long_word').box('510000'), [0, 0, 120, 96]);
      });

      test('${policy.name}: what is centred in a stated height stays so', () {
        expect(page('centred_in_a_stated_height').box('410000'), [65, 10, 20, 10]);
      });
    }
  });

  test('responsive: a line with room for its texts leaves each its width', () {
    final pages = {
      for (final (i, line) in _tightLines.indexed)
        'line_$i': htmlPage(
          '<section style="padding:0 ${(390 - line.width) / 2}px"><div style="display:flex;gap:${line.gap}px;'
          'align-items:center;justify-content:space-between">'
          '<h2 style="margin:0;font:${line.first.$2}px/24px Face">${line.first.$1}</h2>'
          '<span style="font:${line.second.$2}px/16px Face">${line.second.$1}</span></div></section>',
          css: face,
        ),
    };
    withPages(pages, (read) {
      for (final (i, line) in _tightLines.indexed) {
        final texts = [line.first, line.second], widths = [for (final (text, size) in texts) text.length * size * 0.54];
        final shares = _shares(
          codeOf([read[i]], policy: LayoutPolicy.responsive),
          [for (final (text, _) in texts) text],
          widths,
          line.width - line.gap,
        );
        for (final (j, width) in widths.indexed) {
          expect(shares[j], greaterThanOrEqualTo(width - 0.01), reason: texts[j].$1);
        }
      }
    });
  });

  for (final policy in LayoutPolicy.values) {
    test('${policy.name}: a background is transparent by its alpha alone', () {
      // The last channel of each but the last is 0, and not its alpha.
      const marks = ['rgb(255, 255, 0)', 'rgb(255, 0, 0)', 'rgb(0, 128, 0)', 'rgba(9, 9, 9, 0)'];
      final page = htmlPage('<p>${[for (final m in marks) 'A <mark style="background:$m">mark</mark>'].join(' ')}</p>');
      final code = withPages({'marks': page}, (pages) => codeOf(pages, policy: policy));
      expect(code, allOf(contains('Color(0xFFFFFF00)'), contains('Color(0xFFFF0000)'), contains('Color(0xFF008000)')));
      expect(code, isNot(contains('090909')));
    });
  }

  group('the verifier tells of', () {
    List<String> found(X tree) => [for (final v in verifyIrInvariants(tree: tree)) '${v.invariant} ${v.message}'];
    Matcher only(String part) => allOf(isNotEmpty, everyElement(startsWith('I7 ')), contains(contains(part)));
    final text = Call('Text', pos: [const Lit("'a'")]);
    X items(String name, List<X> children, {Map<String, X> args = const {}}) =>
        Call(name, named: {...args, 'children': ListX(children)});
    X box(String name, X child, [Map<String, X> args = const {}]) => Call(name, named: {...args, 'child': child});
    X scroll(X child, {bool across = false}) =>
        box('SingleChildScrollView', child, {if (across) 'scrollDirection': const Lit('Axis.horizontal')});
    X spill(X child) => box('Spill', child, const {'axis': Lit('Axis.horizontal')});

    test('an item of a line in anything else', () {
      for (final (item, line) in [('Expanded', 'Row'), ('Flexible', 'Column'), ('Positioned', 'Stack')]) {
        final child = box(item, text);
        expect(found(items(line, [child])), isEmpty, reason: '$item in $line');
        expect(found(items(line, [box('Builder', child)])), isEmpty, reason: 'through what makes no box');
        for (final other in ['Padding', 'SizedBox', 'DecoratedBox', 'Align']) {
          expect(found(items(line, [box(other, child)])), only('$item in $other, which is no '));
        }
      }
      expect(found(items('Row', [box('Positioned', text)])), only('Positioned in Row, which is no Stack'));
      expect(found(items('Wrap', [box('Flexible', text)])), only('Flexible in Wrap, which is no Flex'));
      expect(found(items('Row', [box('FlexCell', text)])), only('FlexCell in Row, which is no FlexLine'));
      expect(found(items('FlexLine', [box('TrackCell', text)])), only('TrackCell in FlexLine, which is no Tracks'));
    });

    test('a line stretched to no end', () {
      const stretch = {'crossAxisAlignment': Lit('.stretch')};
      expect(found(items('Row', [text], args: stretch)), isEmpty);
      expect(found(scroll(items('Row', [text], args: stretch))), only('a Row stretched along a height without end'));
      expect(found(scroll(items('Column', [text], args: stretch))), isEmpty);
      expect(
        found(scroll(items('Column', [text], args: stretch), across: true)),
        only('a Column stretched along a width without end'),
      );
      expect(
        found(spill(items('Column', [text], args: stretch))),
        only('a Column stretched along a width without end'),
      );
    });

    test('a box as wide or as high as what has no end', () {
      const wide = {'width': Lit('double.infinity')}, high = {'height': Lit('double.infinity')};
      expect(found(scroll(box('SizedBox', text, wide))), isEmpty);
      expect(found(scroll(box('SizedBox', text, high))), only('SizedBox of height double.infinity, which has no end'));
      expect(
        found(scroll(box('SizedBox', text, wide), across: true)),
        only('SizedBox of width double.infinity, which has no end'),
      );
      expect(found(spill(box('Container', text, wide))), only('Container of width double.infinity, which has no end'));
      expect(found(scroll(box('SizedBox.expand', text))), only('a SizedBox.expand as large as an axis without end'));
      final ratio = box('AspectRatio', text, const {'aspectRatio': Lit('2')});
      expect(found(scroll(ratio)), isEmpty);
      expect(found(scroll(scroll(ratio, across: true))), only('an AspectRatio of two axes without end'));
    });

    final flexed = items('Row', [box('Expanded', text)]);
    X either(String test, X on, X off) => Call('?', pos: [Lit(test), on, off]);
    // Of its layout alone: no page declares the flags.
    List<String> laidOut(X tree, [List<IrDef> defs = const []]) => [
      for (final v in verifyIrInvariants(tree: tree, defs: defs))
        if (v.invariant == 'I7') 'I7 ${v.message}',
    ];

    test('what a builder is given, where the builder puts it', () {
      X built(X Function(X) round) =>
          Call('ListenableBuilder', named: {'builder': Fn('context, child', round(const Lit('child'))), 'child': flexed});
      final width = either('_aHovered.value || _bHovered.value', const Lit('null'), const Lit('176'));
      expect(laidOut(built(spill)), only('Expanded of flex 1 in a Row whose width has no end'));
      expect(laidOut(spill(built((child) => child))), only('Expanded of flex 1 in a Row whose width has no end'));
      expect(laidOut(spill(built((child) => box('SizedBox', child, const {'width': Lit('176')})))), isEmpty);
      // Of a stated width where it is in what has no end.
      final cell = built((child) => box('SizedBox', child, {'width': width}));
      X lone(X off) => either('_aHovered.value', cell, either('_bHovered.value', cell, off));
      expect(laidOut(lone(spill(cell))), isEmpty);
      expect(laidOut(either('_aHovered.value', cell, spill(cell))), isNotEmpty);
    });

    test("a page's flag by both its names, and the pointer on one of two elements", () {
      String own(String name) => '_PageStateScope.of(context).$name.value';
      final cell = IrDef('_Cell', either(own('aHovered'), flexed, text)), made = Call('_Cell');
      List<String> of(X tree) => laidOut(tree, [cell]);
      expect(of(either('_state.aHovered.value', made, spill(made))), isEmpty);
      expect(of(either('_state.aHovered.value', spill(made), made)), only('Expanded of flex 1 in a Row'));
      // A sibling's: never up along with its own.
      expect(of(either('_state.bHovered.value', spill(made), either('_state.aHovered.value', made, spill(made)))), isEmpty);
      // What it is in: up whenever its own is.
      final inside = box('_LocalHoverRegion', spill(made), const {'notifier': Lit('_state.bHovered')});
      expect(of(either('_state.bHovered.value', inside, text)), only('Expanded of flex 1 in a Row'));
      expect(of(either('_state.bFocused.value', spill(made), text)), only('Expanded of flex 1 in a Row'));
    });

    test('a side below 0', () {
      expect(found(box('SizedBox', text, const {'width': Lit('-5')})), only('SizedBox of width -5'));
      expect(found(box('SizedBox', text, const {'width': Lit('5')})), isEmpty);
      for (final (name, side) in [('Padding', 'padding'), ('Container', 'margin'), ('Container', 'padding')]) {
        X of(String inset) => box(name, text, {side: Lit('const .only(left: $inset)')});
        expect(found(of('-4')), only('$name of a $side below 0'));
        expect(found(of('4')), isEmpty);
      }
    });
  });
}
