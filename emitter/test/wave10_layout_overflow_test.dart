/// Wave 10: rows and columns that stand out of their boxes where a phone sets
/// text larger, or where a line is as wide as its items. Each layout is checked
/// as code, then drawn from 320 to 1440 at the page's own text size, beside the
/// reference lowering, and at 390 with text set 1.3 and 1.5 times as large.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _plain = Options(plain: true, states: true);
const _reference = Options(plain: true, states: true, referenceOnly: true);
const _widths = [320, 375, 390, 640, 768, 820, 1024, 1280, 1440];

Map<String, Object?> _el(String id, Map<String, String> style, {String tag = 'div', List<Object> kids = const []}) => {
  'id': id,
  'tag': tag,
  'style': {'display': 'block', 'box-sizing': 'border-box', ...style},
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Map<String, Object?> _text(
  String id,
  String text, {
  Map<String, String> style = const {},
  bool nowrap = false,
  int size = 14,
}) => {
  ..._el(id, {if (nowrap) 'text-wrap-mode': 'nowrap', ...style}, tag: 'span', kids: [text]),
  'text': {
    'font-size': '${size}px',
    'line-height': '${size + 6}px',
    'color': 'rgb(20, 20, 20)',
    'font-family': 'Arial',
    'white-space': nowrap ? 'nowrap' : 'normal',
  },
};

Map<String, Object?> _box(String id, int width, int height) => _el(id, {
  'width': '${width}px',
  'height': '${height}px',
  'flex-shrink': '0',
  'background-color': 'rgb(200, 40, 40)',
});

const _row = {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center'};
const _column = {'display': 'flex', 'flex-direction': 'column'};
const _scroller = {'overflow-x': 'auto', 'overflow-y': 'hidden'};
const _framed = {
  'background-color': 'rgb(240, 240, 240)',
  'padding-top': '8px',
  'padding-left': '8px',
  'padding-right': '8px',
  'padding-bottom': '8px',
};

Page _page(String id, List<Object> kids) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': _el('body', {'padding-left': '16px', 'padding-right': '16px'}, tag: 'body', kids: kids),
}, id: id);

/// A bordered card of a [padding] of its own, holding enough elements one in
/// another that what is inside the border is made a widget.
Map<String, Object?> _card(String id, int padding, String title, String detail) => {
  ..._el(
    id,
    {
      'background-color': 'rgb(226, 238, 255)',
      for (final side in const ['top', 'left', 'right', 'bottom']) ...{
        'padding-$side': '${padding}px',
        'border-$side-width': '1px',
        'border-$side-style': 'solid',
      },
    },
    kids: [
      _el(
        '${id}l',
        {},
        kids: [
          _el(
            '${id}w',
            {},
            kids: [
              _el(
                '${id}g',
                {},
                kids: [
                  _el('${id}t', {}, kids: [title]),
                  _el('${id}d', {}, kids: [detail]),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  'component': {'name': 'DeviceCard'},
};

/// Four prices side by side, each a name and a figure on a line of their own.
List<Object> _prices({Map<String, String> last = const {}}) => [
  for (final (i, name) in const ['Postpartum doula', 'Elder mobility', 'Pediatric nurse', 'Respite care'].indexed)
    _el(
      'p$i',
      {..._row, 'column-gap': '8px', if (i == 3) ...last},
      kids: [_text('p${i}n', name, nowrap: true), _text('p${i}v', '\$${46 + i}/hr', nowrap: true)],
    ),
];

final Map<String, List<Object>> _layouts = {
  // A line as wide as its items, in a box that scrolls sideways.
  'ticker': [
    _el(
      'port',
      _scroller,
      kids: [
        _el('line', {..._row, 'min-width': 'max-content', 'column-gap': '20px'}, kids: _prices()),
      ],
    ),
  ],
  'tabs': [
    _el(
      'port',
      _scroller,
      kids: [
        _el('line', {
          ..._row,
          'display': 'inline-flex',
          'min-width': 'max-content',
          'column-gap': '4px',
        }, kids: _prices()),
      ],
    ),
  ],
  'ticker-grows': [
    _el(
      'port',
      _scroller,
      kids: [
        _el('line', {
          ..._row,
          'min-width': 'max-content',
          'column-gap': '20px',
        }, kids: _prices(last: {'flex-grow': '1'})),
      ],
    ),
  ],
  // An item that shrinks, and what is in it that does as well.
  'held': [
    _el(
      'line',
      {..._row, 'column-gap': '12px', 'justify-content': 'space-between'},
      kids: [
        _el(
          'who',
          {..._row, 'column-gap': '8px'},
          kids: [_box('dot', 24, 24), _text('name', 'Rosewater Family Pharmacy and Clinic')],
        ),
        _el('pill', {..._framed, 'flex-shrink': '0'}, kids: [_text('open', 'Open now', nowrap: true)]),
      ],
    ),
  ],
  // Words that wrap, beside a label of more than one word.
  'chapters': [
    _el(
      'line',
      {..._row, 'column-gap': '12px', 'justify-content': 'space-between'},
      kids: [_text('title', 'The long way home, part two of three', size: 18), _text('count', '5 chapters', size: 18)],
    ),
  ],
  // Labels that fit side by side until text is set larger.
  'chips': [
    _el(
      'line',
      {..._row, 'column-gap': '8px'},
      kids: [
        for (final (i, label) in const ['Free returns', 'Same day', 'Verified', 'New'].indexed)
          _el('chip$i', {..._framed, 'flex-shrink': '0'}, kids: [_text('label$i', label, nowrap: true)]),
      ],
    ),
  ],
  'cut-beside-price': [
    _el(
      'line',
      {..._row, 'width': '110px', 'column-gap': '4px', 'justify-content': 'space-between'},
      kids: [
        _text(
          'name',
          'Morning coffee rush',
          nowrap: true,
          style: {'overflow-x': 'hidden', 'overflow-y': 'hidden', 'text-overflow': 'ellipsis'},
        ),
        _text('price', '\$1,480.00', nowrap: true, style: {'flex-shrink': '0'}),
      ],
    ),
  ],
  // Columns no taller than they are told to be.
  'swatch': [
    _el(
      'card',
      {..._column, ..._framed, 'height': '64px', 'justify-content': 'space-between'},
      kids: [_text('name', 'Clip orange'), _text('code', 'F76B15')],
    ),
  ],
  'tight-cell': [
    _el(
      'shell',
      {..._column, 'height': '260px', 'row-gap': '8px'},
      kids: [
        _box('head', 200, 100),
        _el(
          'cell',
          {..._column, ..._framed, 'row-gap': '4px', 'flex-grow': '1', 'flex-basis': '0px', 'min-height': '0px'},
          kids: [for (var i = 0; i < 5; i++) _text('t$i', 'Line $i')],
        ),
      ],
    ),
  ],
  // Cards of a stated width, side by side in a box that scrolls sideways.
  'cards': [
    _el(
      'port',
      _scroller,
      kids: [
        _el(
          'line',
          {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'align-items': 'stretch'},
          kids: [
            for (var i = 0; i < 3; i++)
              _el(
                'card$i',
                {
                  ..._row,
                  ..._framed,
                  'align-items': 'stretch',
                  'width': '180px',
                  'flex-shrink': '0',
                  'column-gap': '8px',
                },
                kids: [
                  _el('mark$i', {'width': '4px', 'flex-shrink': '0', 'background-color': 'rgb(40, 40, 200)'}),
                  _text(
                    'words$i',
                    'A quiet room over the garden with its own door',
                    style: {'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
                  ),
                ],
              ),
          ],
        ),
      ],
    ),
  ],
};

String _emitted(String id, [Options options = _plain]) {
  final dir = Directory.systemTemp.createTempSync('h2f_w10_');
  try {
    emitPages([_page(id, _layouts[id]!)], dir.path, options);
    return [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) f.readAsStringSync(),
    ].join('\n');
  } finally {
    dir.deleteSync(recursive: true);
  }
}

final _codes = <String, String>{};
String _code(String id) => _codes[id] ??= _emitted(id);

String _className(String id) => id.split('-').map((w) => w[0].toUpperCase() + w.substring(1)).join();

final _shares = RegExp(r'\b(Expanded|Flexible|Spacer)\(');

void main() {
  group('a line as wide as its items', () {
    test('is a Row that shares nothing out', () {
      for (final id in const ['ticker', 'tabs']) {
        expect(_code(id), isNot(contains('FlexLine(')), reason: id);
        expect(_code(id), isNot(contains(_shares)), reason: id);
        expect(_code(id), contains('mainAxisSize: .min'), reason: id);
      }
    });

    test('keeps its FlexLine where an item grows', () {
      expect(_code('ticker-grows'), contains('FlexLine('));
      expect(_code('ticker-grows'), isNot(contains(_shares)));
    });
  });

  test('what is in an item that shrinks shrinks with it', () {
    expect(_code('held'), contains('Flexible('));
  });

  test('labels of a stated width stand out of their line once larger', () {
    expect(_code('chips'), anyOf(contains('OverflowBox('), contains('FlexLine(')));
  });

  test('columns held to a height leave larger text the room below them', () {
    for (final id in const ['swatch', 'tight-cell']) {
      final code = _code(id);
      if (code.contains('FlexLine(')) continue;
      expect(code, contains('maxHeight: double.infinity'), reason: id);
    }
  });

  test('no IntrinsicHeight asks a box of a stated width how deep it is', () {
    for (final id in _layouts.keys) {
      expect(_code(id), isNot(contains(RegExp(r'IntrinsicHeight\(\s*child: SizedBox\(\s*width:'))), reason: id);
    }
  });

  test('cards that share a widget each keep a padding of their own', () {
    final page = _page('cards', [_card('a', 12, 'Locks', 'Gates'), _card('b', 14, 'Channel', 'Keys')]);
    const options = Options(plain: true, states: true, sourceShapeOnly: false);
    final code = (Emitter(page, Tokens(), options: options)..lower()).render();
    final uses = RegExp(r'_DeviceCard\(\s*padding: (?:const )?EdgeInsets\.all\((\d+)\)').allMatches(code);
    expect([for (final use in uses) use[1]], anyOf(equals(['12', '14']), equals(['13', '15'])));
    final card = code.substring(code.indexOf('class _DeviceCard '));
    expect(card, contains('final EdgeInsets padding;'));
    expect(card.substring(card.indexOf('Widget build(')), contains('padding: padding'));
  });

  test('the reference lowering is as it was', () {
    for (final id in const ['ticker', 'tabs', 'held', 'chips', 'swatch', 'tight-cell']) {
      expect(_emitted(id, _reference), isNot(contains('OverflowBox(')), reason: id);
    }
    expect(_emitted('ticker', _reference), contains('FlexLine('));
  });

  test('nothing overflows, larger text or not, and the page is laid out as it was', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_wave10_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    Future<Map<String, dynamic>> draw(String name, Options options) async {
      final dir = '${tmp.path}/$name';
      writePackage([for (final e in _layouts.entries) _page(e.key, e.value)], dir, name: name, options: options);
      File('$dir/test/wave10_test.dart').writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

void main() {
  // The font the test harness draws in is as wide as it is high.
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    final font = File('\$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
    if (!font.existsSync()) return;
    final bytes = font.readAsBytesSync();
    await (FontLoader('Arial')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  final drawn = <String, Object>{};
  tearDownAll(() => File('drawn.json').writeAsStringSync(jsonEncode(drawn)));
  final layouts = <String, Widget Function()>{
${[for (final id in _layouts.keys) "    '$id': ${_className(id)}.new,"].join('\n')}
  };
  for (final MapEntry(key: id, value: build) in layouts.entries) {
    for (final (width, scale) in [for (final w in $_widths) (w, 1.0), (390, 1.3), (390, 1.5)]) {
      testWidgets('\$id \$width \$scale', (tester) async {
        tester.view.physicalSize = Size(width.toDouble(), 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final errors = <String>[];
        final was = FlutterError.onError;
        FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\\n').first);
        await tester.pumpWidget(WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => build()));
        await tester.pump();
        FlutterError.onError = was;
        final boxes = <Object>[];
        void visit(RenderObject o) {
          if (o is RenderParagraph || (o is RenderBox && o.runtimeType.toString() == 'RenderInlineFlow')) {
            final at = (o as RenderBox).localToGlobal(Offset.zero);
            boxes.add([at.dx, at.dy, o.size.height]);
            return;
          }
          o.visitChildren(visit);
        }

        visit(tester.renderObject(find.byType(WidgetsApp)));
        drawn['\$id \$width \$scale'] = {'errors': errors, 'boxes': boxes};
      });
    }
  }
}
''');
      var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
      if (pub.exitCode != 0) pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave10_test.dart'], workingDirectory: dir);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      return jsonDecode(File('$dir/drawn.json').readAsStringSync()) as Map<String, dynamic>;
    }

    final stock = await draw('wave10_stock', _plain);
    final css = await draw('wave10_css', _reference);
    expect(stock, hasLength(_layouts.length * (_widths.length + 2)));
    for (final MapEntry(key: at, value: drawn) in stock.entries) {
      expect(drawn['errors'], isEmpty, reason: at);
      // The reference draws the line of tabs as one box of text.
      if (!at.endsWith(' 1.0') || at.startsWith('tabs ')) continue;
      final boxes = drawn['boxes'] as List, want = css[at]['boxes'] as List;
      expect(boxes, hasLength(want.length), reason: at);
      for (final (i, box) in boxes.indexed) {
        for (final j in const [0, 1, 2]) {
          expect(box[j] as num, closeTo(want[i][j] as num, 0.5), reason: '$at: text $i');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
