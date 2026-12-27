/// Regression tests for phase 7B: what a page's states, floats, grids, controls,
/// tables and disabled links come to once Flutter runs them.
@Timeout(Duration(minutes: 15))
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart'
    show
        TableColumnAsk,
        TableSpanAsk,
        laidColumns,
        mostColumnSpan,
        mostRowSpan,
        mostSpannedColumns,
        spannedColumns,
        tableSpan;
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

import 'wave26c_support.dart';

/// A page to run, and what is done to it there, one step after another:
/// ['tap', x, y], ['hover', x, y] or ['type', text], into the first field.
typedef _Run = ({String html, List<List<Object>> steps, List<int> widths, List<double> scales});

_Run _run(
  String body, {
  String css = '',
  List<List<Object>> steps = const [],
  List<int> widths = const [390],
  List<double> scales = const [1],
}) => (html: htmlPage(body, css: css), steps: steps, widths: widths, scales: scales);

/// What a page looks like at one moment, by the colour of its fills, borders and
/// texts, 'rrggbb', and what it has asked for since the step before.
class _Look {
  _Look(Map<String, dynamic> json)
    : fills = _boxes(json['fills']),
      borders = _boxes(json['borders']),
      pictures = _boxes(json['pictures'])['picture'] ?? const [],
      words = (json['words'] as Map).cast(),
      requests = (json['requests'] as List).cast();

  static Map<String, List<List<int>>> _boxes(Object? json) => {
    for (final MapEntry(:key, :value) in (json! as Map<String, dynamic>).entries)
      key: [
        for (final box in value as List) [for (final side in box as List) (side as num).round()],
      ],
  };

  /// Left, top, width and height of each, in whole px.
  final Map<String, List<List<int>>> fills, borders;
  final List<List<int>> pictures;

  /// The colour of each text.
  final Map<String, String> words;
  final List<String> requests;

  List<List<int>> fill(String color) => fills[color] ?? const [];
}

/// A page before the first step and after each, and all that was thrown.
typedef _Played = ({List<_Look> looks, List<String> errors});

/// Runs every one of [runs] as the package it is written to, all in one Flutter
/// test: by name, width and text scale, as 'name 390 1.0'.
Map<String, _Played> _play(Map<String, _Run> runs, LayoutPolicy policy) => inTempDir((dir) {
  final files = [
    for (final MapEntry(key: name, value: run) in runs.entries)
      (File('${dir.path}/$name.html')..writeAsStringSync(run.html)).path,
  ];
  final read = Process.runSync(bunBin, [
    '${Directory.current.path}/../reader/src/cli.ts',
    ...files,
    '--viewport',
    '390x844',
    '--pics',
    '${dir.path}/pics',
    '-o',
    '${dir.path}/ir',
  ]);
  if (read.exitCode != 0) throw StateError('The reader failed: ${read.stdout}${read.stderr}');
  final screens = <String, String>{};
  for (final name in runs.keys) {
    final json = jsonDecode(File('${dir.path}/ir/$name/page.json').readAsStringSync()) as Map<String, dynamic>;
    final out = '${dir.path}/$name';
    writePackage(
      [Page.fromJson(json, id: name, picsDir: '${dir.path}/pics')],
      out,
      name: name,
      options: Options(states: true, plain: true, foldRepeats: true, layoutPolicy: policy, verifyIr: true),
    );
    final manifest = jsonDecode(File('$out/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
    final screen = ((manifest['screens'] as List).single as Map)['className'] as String;
    final asks = Directory('$out/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .any((f) => f.readAsStringSync().contains('this.onRequest'));
    screens[name] = '$name.$screen(${asks ? 'onRequest: (r) => requests.add(r.uri)' : ''})';
  }
  final host = '${dir.path}/host';
  File('$host/pubspec.yaml')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
name: host
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  flutter:
    sdk: flutter
${[for (final name in runs.keys) '  $name:\n    path: ../$name'].join('\n')}
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
  File('$host/test/play_test.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
${[for (final name in runs.keys) "import 'package:$name/$name.dart' as $name;"].join('\n')}

final requests = <String>[];
final runs = <String, (Widget Function(), List<List<Object>>, List<int>, List<double>)>{
${[for (final MapEntry(key: name, value: run) in runs.entries) "  '$name': (() => ${screens[name]}, ${jsonEncode(run.steps)}, ${run.widths}, ${run.scales}),"].join('\n')}
};
$_player''');
  final ran = Process.runSync(flutterBin, ['test', 'test/play_test.dart'], workingDirectory: host);
  final report = File('$host/played.json');
  if (ran.exitCode != 0 || !report.existsSync()) {
    throw StateError('flutter test failed: ${ran.stdout}${ran.stderr}');
  }
  return {
    for (final MapEntry(:key, :value) in (jsonDecode(report.readAsStringSync()) as Map<String, dynamic>).entries)
      key: (
        looks: [for (final look in (value as Map)['looks'] as List) _Look(look as Map<String, dynamic>)],
        errors: (value['errors'] as List).cast<String>(),
      ),
  };
});

const _player = r'''

String hex(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

Map<String, Object> look(WidgetTester tester) {
  final fills = <String, List<List<double>>>{}, borders = <String, List<List<double>>>{};
  final pictures = <String, List<List<double>>>{}, words = <String, String>{};
  // What is off stage is laid out and not seen.
  final shown = find.byWidgetPredicate((_) => true).evaluate();
  for (final e in shown) {
    void add(Map<String, List<List<double>>> to, String key) {
      final box = e.renderObject! as RenderBox, at = box.localToGlobal(Offset.zero);
      (to[key] ??= []).add([at.dx, at.dy, box.size.width, box.size.height]);
    }

    switch (e.widget) {
      case ColoredBox(:final color):
        add(fills, hex(color));
      case DecoratedBox(decoration: BoxDecoration(:final color, :final border)):
        if (color != null) add(fills, hex(color));
        if (border is Border) {
          final sides = [border.top, border.right, border.bottom, border.left];
          for (final c in {for (final s in sides) if (s.width > 0 && s.style != BorderStyle.none) hex(s.color)}) {
            add(borders, c);
          }
        }
      case Image():
        add(pictures, 'picture');
      case RichText(:final text):
        text.visitChildren((span) {
          if (span is TextSpan && span.text != null) {
            words[span.text!.trim()] = hex(span.style?.color ?? text.style?.color ?? const Color(0xFF000000));
          }
          return true;
        });
    }
  }
  final asked = [...requests];
  requests.clear();
  return {'fills': fills, 'borders': borders, 'pictures': pictures, 'words': words, 'requests': asked};
}

void main() {
  testWidgets('plays', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final report = <String, Object>{};
    for (final MapEntry(key: name, value: (page, steps, widths, scales)) in runs.entries) {
      for (final width in widths) {
        for (final scale in scales) {
          final errors = <String>[], onError = FlutterError.onError;
          FlutterError.onError = (d) => errors.add(d.exceptionAsString());
          tester.view.physicalSize = Size(width.toDouble(), 844);
          requests.clear();
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              home: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                  child: Material(child: page()),
                ),
              ),
            ),
          );
          // A change of focus is seen a frame after the one it is made in.
          Future<void> settle() async {
            await tester.pump(const Duration(milliseconds: 200));
            await tester.pump(const Duration(milliseconds: 200));
          }

          await settle();
          final looks = <Object>[];
          TestGesture? mouse;
          if (errors.isEmpty) looks.add(look(tester));
          for (final step in steps) {
            if (errors.isNotEmpty) break;
            Offset at() => Offset((step[1] as num).toDouble(), (step[2] as num).toDouble());
            switch (step.first) {
              case 'tap':
                await tester.tapAt(at());
              case 'hover':
                if (mouse == null) {
                  mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
                  await mouse.addPointer(location: at());
                } else {
                  await mouse.moveTo(at());
                }
              case 'type':
                await tester.enterText(find.byType(EditableText).first, step[1] as String);
            }
            await settle();
            if (errors.isEmpty) looks.add(look(tester));
          }
          await mouse?.removePointer();
          await tester.pumpWidget(const SizedBox());
          FlutterError.onError = onError;
          if (tester.takeException() case final thrown?) errors.add('$thrown');
          report['$name $width $scale'] = {'looks': looks, 'errors': errors};
        }
      }
    }
    File('played.json').writeAsStringSync(jsonEncode(report));
  });
}
''';

/// A picture of 120 by 80.
const _picture =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAHgAAABQCAIAAABd+SbeAAAAp0lEQVR4nO3QAQkAIADAMKMY1ebaQuEOHuBszLV1of'
    'H84JNAg24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBb'
    'gQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINut'
    'UB/wrOBWP76eUAAAAASUVORK5CYII=';

const _go = 'display:block;background:red;width:100px;height:56px;color:#000';
String _link([String style = '']) => '<a href="/go" style="$_go;$style">go</a>';

/// A link that takes no pointer, round a box in a line of text.
const _inLine =
    'Here <a href="/go" style="pointer-events:none;color:red">'
    '<span style="display:inline-block;width:80px;height:44px;background:red">go</span></a> now';

/// Each way of disabling a link, or an ancestor of one, and whether a tap on it
/// still follows it.
const _links = {
  'link_on': true,
  'link_off': false,
  'link_off_contents': false,
  'link_off_row': false,
  'link_off_collapsed_row': false,
  'link_off_cell': false,
  'link_off_in_line': false,
  'link_off_by_float': false,
  'link_back_on_contents': true,
  'link_back_on_row': true,
  'link_back_on_by_float': true,
};

/// What makes a box that floats cannot reach out of, round one.
const _rounds = {
  'float_sticky': '<div style="position:sticky;top:0">',
  'float_percent': '<div style="padding:5%">',
  'float_fit': '<div style="width:fit-content">',
  'float_ratio': '<div style="aspect-ratio:16/9">',
  'float_details': '<details open><summary>More</summary>',
  'float_filter': '<div style="filter:grayscale(1)">',
  'float_blend': '<div style="mix-blend-mode:multiply">',
};

const _controls = {
  // In a box of 60px, and in one as high as what it holds.
  'share_of_height': ('<div style="height:60px"><input type=checkbox style="height:50%;margin:0"></div>', 30),
  'share_of_height_radio': ('<div style="height:60px"><input type=radio style="height:75%;margin:0"></div>', 45),
  'share_of_label': ('<div style="height:60px"><label><input type=checkbox style="height:50%"> on</label></div>', 30),
  'share_of_auto': ('<div><input type=checkbox style="height:100%"></div>', 13),
  'share_of_auto_radio': ('<div><input type=radio style="height:50%"></div>', 13),
  'share_of_least': ('<div style="min-height:100px"><input type=checkbox style="height:50%"></div>', 13),
  'share_of_most': ('<div style="max-height:100px"><input type=checkbox style="height:50%"></div>', 13),
  'share_of_column': (
    '<div style="display:flex;flex-direction:column"><input type=checkbox style="height:50%"><p>x</p></div>',
    13,
  ),
  'share_of_cell': ('<table><tr><td><input type=checkbox style="height:50%"></td></tr></table>', 13),
};

String _grid(String css) =>
    '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));$css">'
    '<div style="background:#221111">item A</div><div style="background:#331111">item B<br>of two lines</div>'
    '<div style="background:#441111">item C</div></div>';
const _gridColors = ['221111', '331111', '441111'];
const _gridWidths = [320, 390, 439, 440, 820, 1440], _gridScales = [1.0, 1.3, 1.5];
const _grids = {
  'grid_centred': 'justify-items:center',
  'grid_stretched': '',
  'grid_gaps': 'gap:16px;justify-items:end',
  'grid_top': 'align-items:start',
};

/// A field under its label.
String _field(String name) => '<div class=f><input placeholder=" "><label>$name</label></div>';
const _fieldCss =
    '.f{position:relative;margin:8px}.f input{display:block;width:200px;height:40px}'
    '.f label{position:absolute;left:4px;top:8px;color:#888888}.f input:focus+label{color:#0000ff}'
    '.f input:not(:placeholder-shown)+label{color:#00aa00}';

/// Cards round a hidden radio, each 40px high and green where it is chosen.
String _cards(List<String> names, {String? chosen}) => [
  for (final name in names)
    '<label class=c><input type=radio name=plan ${name == chosen ? 'checked' : ''}><span>$name</span></label>',
].join();
const _cardCss =
    '.c{display:block;padding:8px;background:#eeeeee}.c input{position:absolute;opacity:0}'
    '.c:has(input:checked){background:#00aa00}';

/// A card that hovering changes, with a switch in it.
String _switchCard(String name, {bool on = false}) =>
    '<div class=card><p>$name</p><label class=sw><input type=checkbox ${on ? 'checked' : ''}><i></i></label></div>';
const _switchCss =
    '.card{padding:8px;background:#eeeeee}.card:hover{background:#dddddd}.sw{display:block;height:20px}'
    '.sw input{position:absolute;opacity:0}.sw i{display:block;width:40px;height:20px;background:#aaaaaa}'
    '.sw input:checked+i{background:#00aa00}';

/// A box of 10px in a label round a hidden checkbox.
const _held = '<label class=c><input type=checkbox><i></i></label>';
String _heldCss(String at, String hovered, String checked) =>
    '.c{display:block;$at;background:#eeeeee}.c input{position:absolute;opacity:0}'
    '.c i{display:block;width:10px;height:10px;background:#123456}'
    '.c:hover{$hovered}.c:has(input:checked){$checked}';
const _hoverCheckLeave = [
  ['hover', 100, 20],
  ['tap', 100, 20],
  ['hover', 300, 700],
];

final _runs = <String, _Run>{
  'labels': _run(
    '${_field('Name')}<h3 style="margin:0;height:40px">or</h3>${_field('Mail')}',
    css: _fieldCss,
    steps: [
      ['tap', 180, 28],
      ['type', 'Ada'],
      ['tap', 180, 124],
    ],
  ),
  'labels_alike': _run(
    '${_field('Name')}${_field('Mail')}',
    css: _fieldCss,
    steps: [
      ['tap', 180, 28],
      ['type', 'Ada'],
      ['tap', 180, 76],
    ],
  ),
  'switches': _run(
    '${_switchCard('One')}${_switchCard('Two', on: true)}${_switchCard('Three')}',
    css: _switchCss,
    steps: [
      ['tap', 28, 42],
      ['tap', 28, 102],
      ['tap', 28, 162],
      ['tap', 28, 42],
    ],
  ),
  'cards': _run(
    _cards(['Free', 'Pro', 'Team']),
    css: _cardCss,
    steps: [
      ['tap', 200, 60],
      ['tap', 200, 100],
      ['tap', 200, 20],
    ],
  ),
  'cards_chosen': _run(
    _cards(['Free', 'Pro', 'Team'], chosen: 'Pro'),
    css: _cardCss,
    steps: [
      ['tap', 200, 100],
      ['tap', 200, 60],
    ],
  ),
  'cards_apart': _run(
    '<div>${_cards(['Free'])}</div><h3 style="margin:0;height:40px">or</h3><div>${_cards(['Pro', 'Team'])}</div>',
    css: _cardCss,
    steps: [
      ['tap', 200, 20],
      ['tap', 200, 100],
    ],
  ),
  'radios': _run(
    _cards(['Free', 'Pro', 'Team']),
    css: '.c{display:block;padding:8px}',
    steps: [
      ['tap', 200, 60],
      ['tap', 200, 100],
    ],
  ),
  'field': _run(
    '<input class=i>',
    css:
        '.i{display:block;width:200px;height:40px;background:#fafafa;border:2px solid #cccccc}'
        '.i:hover{background:#eeeeff}.i:focus{border-color:#0000ff}',
    steps: _hoverCheckLeave,
  ),
  'sides': _run(_held, css: _heldCss('padding:8px', 'padding-left:20px', 'padding-top:30px'), steps: _hoverCheckLeave),
  'margins': _run(
    _held,
    css: _heldCss('padding:8px;margin:0', 'margin-left:20px', 'margin-top:10px'),
    steps: [
      ['hover', 100, 20],
      ['tap', 100, 20],
    ],
  ),
  'edges': _run(
    _held,
    css: _heldCss('padding:8px', 'border-top:3px solid #0000ff', 'border-bottom:5px solid #ff0000'),
    steps: _hoverCheckLeave,
  ),
  for (final MapEntry(key: name, value: css) in _grids.entries)
    name: _run(_grid(css), widths: _gridWidths, scales: _gridScales),
  'picture_right': _run(
    '<div style="position:relative;height:300px"><div style="position:absolute;right:0;bottom:0">'
    '<img src="$_picture" style="display:block;width:100%"></div></div>',
    widths: [390, 820],
  ),
  'picture_left': _run(
    '<div style="position:relative;height:300px"><div style="position:absolute;left:0;top:0">'
    '<img src="$_picture" style="display:block;width:100%;height:auto"></div></div>',
    widths: [390, 820],
  ),
  for (final MapEntry(key: name, value: open) in _rounds.entries)
    name: _run(
      '$open<i style="float:left;width:60px;height:30px;background:#ff0000"></i><p>Text beside the box, long enough '
      'to go on to a line of its own under it, and to one more after that.</p>${open.startsWith('<details') ? '</details>' : '</div>'}<p>After</p>',
      widths: [390, 820],
    ),
  'float_details_closed': _run(
    '<details><summary>One<i style="float:right;width:16px;height:16px;background:#ff0000"></i></summary>'
    '<div><i style="float:left;width:30px;height:30px;background:#00ff00"></i><p>Answer</p></div></details>',
    steps: [
      ['tap', 100, 12],
    ],
  ),
  'float_filter_hovered': _run(
    '<div class=h><i style="float:left;width:60px;height:30px;background:#ff0000"></i><p>Text</p></div><p>After</p>',
    css: '.h:hover{filter:grayscale(1)}',
    steps: [
      ['hover', 200, 10],
    ],
  ),
  'float_sticky_wide': _run(
    '<div class=h><i style="float:left;width:60px;height:30px;background:#ff0000"></i><p>Text</p></div><p>After</p>',
    css: '@media(min-width:600px){.h{position:sticky;top:0}}',
    widths: [390, 820],
  ),
  for (final MapEntry(key: name, value: (html, _)) in _controls.entries) name: _run(html, widths: [390, 820]),
  for (final MapEntry(key: name, value: (html, x, y)) in {
    'link_on': (_link(), 50, 28),
    'link_off': ('<div style="pointer-events:none">${_link()}</div>', 50, 28),
    'link_off_contents': ('<div style="pointer-events:none;display:contents">${_link()}</div>', 50, 28),
    'link_off_row': (
      '<table cellspacing=0 cellpadding=0><tr style="pointer-events:none"><td>${_link()}</td></tr></table>',
      50,
      28,
    ),
    'link_off_collapsed_row': (
      '<table style="border-collapse:collapse"><tr style="pointer-events:none">'
          '<td style="border:1px solid #000;padding:0">${_link()}</td><td style="border:1px solid #000">x</td></tr></table>',
      50,
      28,
    ),
    'link_off_cell': (
      '<table cellspacing=0 cellpadding=0><tr><td style="pointer-events:none">${_link()}</td></tr></table>',
      50,
      28,
    ),
    'link_off_in_line': ('<p>$_inLine</p>', 90, 24),
    'link_off_by_float': ('<div style="float:left;width:40px;height:40px;background:#000"></div>$_inLine', 130, 24),
    'link_back_on_contents': (
      '<div style="pointer-events:none;display:contents">${_link('pointer-events:auto')}</div>',
      50,
      28,
    ),
    'link_back_on_row': (
      '<table cellspacing=0 cellpadding=0><tr style="pointer-events:none"><td>${_link('pointer-events:auto')}</td></tr></table>',
      50,
      28,
    ),
    'link_back_on_by_float': (
      '<div style="float:left;width:40px;height:40px;background:#000"></div>'
          '${_inLine.replaceFirst('<span style="', '<span style="pointer-events:auto;')}',
      130,
      24,
    ),
    'link_under': (
      '<div style="position:relative;height:80px"><a href="/under" style="position:absolute;left:0;top:0;width:100px;'
          'height:56px;background:blue"></a><div style="pointer-events:none;display:contents">'
          '${_link('position:absolute;left:0;top:0')}</div></div>',
      50,
      28,
    ),
  }.entries)
    name: _run(
      html,
      steps: [
        ['tap', x, y],
      ],
    ),
  'spans': _run(
    '<table cellspacing=0 cellpadding=0><tr><td colspan=100000000 rowspan=100000000>'
    '<div style="width:50px;height:10px;background:#0000ff"></div></td></tr>'
    '<tr><td><div style="width:60px;height:10px;background:#00ff00"></div></td></tr></table>',
  ),
};

// The synthetic flags and breakpoints have no enclosing Dart library.
List<String> _violations(X tree) => [
  for (final v in verifyIrInvariants(tree: tree, defs: const [], sources: const {})) '${v.invariant} ${v.message}',
];

void main() {
  for (final policy in LayoutPolicy.values) {
    group('run in Flutter, ${policy.name}:', () {
      late final Map<String, _Played> played;
      setUpAll(() => played = _play(_runs, policy));

      /// The page before the first step and after each, with nothing thrown.
      List<_Look> looks(String name, {int width = 390, double scale = 1}) {
        final (:looks, :errors) = played['$name $width $scale']!;
        expect(errors, isEmpty, reason: '$name at $width, text of $scale');
        return looks;
      }

      test('no page throws', () {
        expect({
          for (final MapEntry(:key, :value) in played.entries)
            if (value.errors.isNotEmpty) key: value.errors.first,
        }, isEmpty);
      });

      test('a floating label follows its own field', () {
        for (final name in ['labels', 'labels_alike']) {
          expect(
            [for (final look in looks(name)) (look.words['Name'], look.words['Mail'])],
            [('888888', '888888'), ('0000ff', '888888'), ('00aa00', '888888'), ('00aa00', '0000ff')],
            reason: name,
          );
        }
      });

      test('a checkbox in a card that hovering changes is its own', () {
        expect(
          [
            for (final look in looks('switches')) [for (final box in look.fill('00aa00')) box[1]],
          ],
          [
            [92],
            [32, 92],
            [32],
            [32, 152],
            [152],
          ],
        );
      });

      test('one radio card is chosen at a time', () {
        List<List<int>> chosen(String name) => [
          for (final look in looks(name)) [for (final box in look.fill('00aa00')) box[1]],
        ];
        expect(chosen('cards'), [
          <int>[],
          [40],
          [80],
          [0],
        ]);
        expect(chosen('cards_chosen'), [
          [40],
          [80],
          [40],
        ]);
        expect(chosen('cards_apart'), [
          <int>[],
          [0],
          [80],
        ]);
      });

      test('one radio of its own look is chosen at a time', () {
        final chosen = [for (final look in looks('radios')) look.borders['767676']!.length];
        expect(chosen, [3, 2, 2]);
      });

      test('states that hold together each keep what they set', () {
        expect(
          [
            for (final look in looks('field'))
              (look.fill('eeeeff').length, look.borders['0000ff']?.length ?? 0, look.fill('fafafa').length),
          ],
          [(0, 0, 1), (1, 0, 0), (1, 1, 0), (0, 1, 1)],
        );
        List<List<int>> at(String name) => [for (final look in looks(name)) look.fill('123456').single.sublist(0, 2)];
        expect(at('sides'), [
          [8, 8],
          [20, 8],
          [20, 30],
          [8, 30],
        ]);
        expect(at('margins'), [
          [8, 8],
          [28, 8],
          [28, 18],
        ]);
        expect(at('edges'), [
          [8, 8],
          [8, 11],
          [8, 11],
          [8, 8],
        ]);
        expect([for (final look in looks('edges')) look.fill('eeeeee').single[3]], [26, 29, 34, 31]);
      });

      test('an auto-fit grid has the columns its width has room for', () {
        for (final name in _grids.keys) {
          for (final width in _gridWidths) {
            for (final scale in _gridScales) {
              final look = looks(name, width: width, scale: scale).single;
              final tops = {for (final c in _gridColors) look.fill(c).single[1]};
              final columns = name == 'grid_gaps' ? (width + 16) ~/ 236 : width ~/ 220;
              expect(
                tops,
                hasLength(
                  columns == 1
                      ? 3
                      : columns == 2
                      ? 2
                      : 1,
                ),
                reason: '$name at $width, text of $scale',
              );
            }
          }
        }
      });

      test('a picture as wide as a box that is as wide as it keeps its own width', () {
        for (final width in [390, 820]) {
          expect(looks('picture_right', width: width).single.pictures, [
            [width - 120, 220, 120, 80],
          ]);
          expect(looks('picture_left', width: width).single.pictures, [
            [0, 0, 120, 80],
          ]);
        }
      });

      test('floats in a box that keeps them in stay there', () {
        for (final width in [390, 820]) {
          for (final name in _rounds.keys) {
            final inset = name == 'float_percent' ? (width * 0.05).round() : 0;
            expect(looks(name, width: width).single.fill('ff0000'), [
              [inset, name == 'float_details' ? 24 : inset, 60, 30],
            ], reason: '$name at $width');
          }
          expect(looks('float_sticky_wide', width: width).single.fill('ff0000'), [
            [0, 0, 60, 30],
          ]);
        }
        for (final look in looks('float_filter_hovered')) {
          expect(look.fill('ff0000'), [
            [0, 0, 60, 30],
          ]);
        }
        final [closed, open] = looks('float_details_closed');
        expect(closed.fill('00ff00'), isEmpty);
        expect(open.fill('00ff00'), [
          [0, 24, 30, 30],
        ]);
      });

      test('the share of a height that a control asks for is one of a height that is known', () {
        for (final width in [390, 820]) {
          for (final MapEntry(key: name, value: (_, height)) in _controls.entries) {
            expect(looks(name, width: width).single.borders['767676']!.single[3], height, reason: '$name at $width');
          }
        }
      });

      for (final MapEntry(key: name, value: follows) in _links.entries) {
        test('$name: a tap ${follows ? 'follows the link' : 'does nothing'}', () {
          expect(looks(name).last.requests, follows ? ['/go'] : isEmpty);
        });
      }

      test('a tap goes through a link that takes none', () {
        expect(looks('link_under').last.requests, ['/under']);
      });

      test('a cell of more columns and rows than there are takes those there are', () {
        final look = looks('spans').single;
        expect(look.fill('0000ff').single.first, 0);
        expect(look.fill('00ff00').single.first, 50);
      });
    });
  }

  group('a function called where it is written', () {
    Call made(String code, List<X> given) => Call(code, pos: [ListX(given)], ctorConst: false);

    test('is read whatever its first dot and angle bracket are part of', () {
      const code = '((List items) { final list = List<Widget>.from(items); return list.first; })';
      expect(_violations(made(code, [Call('SizedBox')])), isEmpty);
    });

    test('is laid out as what it returns', () {
      const high = Call.new;
      final item = high('SizedBox', named: {'height': const Lit('double.infinity')});
      const column =
          '((List items) { final list = items.cast<Widget>().toList(); '
          'if (cols == 1) { return Column(children: list); } return const SizedBox(); })';
      expect(
        _violations(
          Call(
            'SingleChildScrollView',
            named: {
              'child': made(column, [item]),
            },
          ),
        ),
        contains(startsWith('I7 ')),
      );
      const row =
          '((List items) { final list = items.cast<Widget>().toList(); return IntrinsicHeight(child: list.first); })';
      expect(
        _violations(
          Call(
            'SingleChildScrollView',
            named: {
              'child': made(row, [item]),
            },
          ),
        ),
        isEmpty,
      );
    });
  });

  group('the columns and rows that a table spans', () {
    test('are read as HTML does, within its bounds', () {
      int columns(String? value) => tableSpan(value, mostColumnSpan);
      int rows(String? value) => tableSpan(value, mostRowSpan, zero: 7);
      expect([null, '', 'x', '-3', '0', '1'].map(columns), everyElement(1));
      expect(['3', ' 3', '+3', '3px', '3.9'].map(columns), everyElement(3));
      expect(['1000', '1001', '100000000', '9' * 40].map(columns), everyElement(1000));
      expect(['0', '2', '65534', '65535', '9' * 40].map(rows), [7, 2, 65534, 65534, 65534]);
    });

    test('are laid out where a cell starts, and no more than a bound of the rest', () {
      expect(laidColumns({0, 5000000}, const []), [0, 5000000]);
      expect(laidColumns({0, 2}, const [(at: 1, columns: 3)]), [0, 1, 2, 3]);
      final most = laidColumns({0}, [for (var i = 0; i < 5000; i++) (at: i * 1000, columns: 1000)]);
      expect(most, hasLength(1 + mostSpannedColumns));
      expect(most.last, mostSpannedColumns);
    });

    test('share out the width of many cells', () {
      final columns = List<TableColumnAsk>.filled(1000, (min: 1.0, max: 1.0, stated: null));
      final spans = <TableSpanAsk>[for (var i = 0; i < 1000; i++) (at: 0, columns: 1000, min: 2000.0, max: 2000.0)];
      expect(spannedColumns(columns, spans), everyElement(closeTo(2, 0.05)));
    });

    test('do not add to the code of a table, however many they are', () {
      String table(int columns, int rows, {String style = ''}) =>
          '<table style="$style"><colgroup span=$columns></colgroup><col span=$columns>'
          '${'<tr>${'<td colspan=$columns rowspan=$rows>x</td>' * 20}</tr>' * 20}</table>';
      withPages(
        {
          'narrow': htmlPage(table(2, 2)),
          'wide': htmlPage(table(100000000, 100000000)),
          'fixed': htmlPage(table(100000000, 100000000, style: 'table-layout:fixed;width:300px')),
        },
        (pages) {
          final [narrow, wide, fixed] = [
            for (final page in pages) codeOf([page]),
          ];
          expect(wide.length, lessThan(2 * narrow.length));
          expect(fixed.length, lessThan(2 * narrow.length));
          expect([
            for (final m in RegExp(r'(?:column|colSpan|columns): (\d+)').allMatches(wide + fixed)) int.parse(m[1]!),
          ], everyElement(lessThanOrEqualTo(2 * mostSpannedColumns)));
        },
      );
    });
  });
}
