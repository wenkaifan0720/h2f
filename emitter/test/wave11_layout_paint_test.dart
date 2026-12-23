/// Wave 11: text set in vertical lines, a ratio beside a sibling in a stretched
/// row, a backdrop filter under a Backdrop Root, chips on a line squeezed by a
/// hair, and a page of fonts the machine does not have. Each layout is checked
/// as code, then drawn by Flutter and measured.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _plain = Options(plain: true, states: true, verifyIr: true);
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
  Map<String, String> type = const {},
}) => {
  ..._el(id, style, tag: 'span', kids: [text]),
  'text': {
    'font-size': '14px',
    'line-height': '20px',
    'color': 'rgb(20, 20, 20)',
    'font-family': 'Arial',
    'white-space': 'normal',
    ...type,
  },
};

const _row = {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center'};

/// How each rail is set: its writing mode, whether it is turned about as well,
/// and the quarter turns that make it.
const _rails = [
  ('vertical-rl', false, 1),
  ('vertical-rl', true, 1),
  ('vertical-lr', false, 1),
  ('vertical-lr', true, 1),
  ('sideways-lr', false, 3),
  ('sideways-lr', true, 3),
];

const _chips = ['Cedar sauna', 'Dark-sky deck', 'Acoustic insulation', 'Mineral soak', 'EV charger'];

const _blue = 'rgb(100, 120, 180)';
const _frost = {'backdrop-filter': 'blur(8px) saturate(160%)', 'border-radius': '12px', 'height': '60px'};

Map<String, Object?> _scene(List<Object> kids) => _el('scene', {
  'background-color': _blue,
  'height': '100px',
  for (final side in const ['top', 'left', 'right', 'bottom']) 'padding-$side': '20px',
}, kids: kids);

final Map<String, List<Object>> _layouts = {
  'rails': [
    _el(
      'line',
      {'display': 'flex', 'flex-direction': 'row', 'align-items': 'flex-start', 'column-gap': '4px'},
      kids: [
        for (final (i, (mode, turned, _)) in _rails.indexed)
          _text(
            'rail$i',
            'Issue $i dispatch',
            style: {if (turned) 'transform': 'rotate(180deg)'},
            type: {'writing-mode': mode, 'white-space': 'nowrap'},
          ),
        _text('rest', 'What is beside the rails', style: {'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'}),
      ],
    ),
  ],
  'ratio': [
    _el(
      'line',
      {'display': 'flex', 'flex-direction': 'row', 'align-items': 'stretch'},
      kids: [
        _el(
          'share',
          {'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
          kids: [
            _el('picture', {'aspect-ratio': '2 / 1', 'background-color': 'rgb(40, 40, 200)'}),
          ],
        ),
        _el('side', {'width': '100px', 'flex-shrink': '0', 'background-color': 'rgb(200, 40, 40)'}),
      ],
    ),
  ],
  // The clip path is a Backdrop Root, and nothing is drawn in it under the card.
  'glass-rooted': [
    _scene([
      _el(
        'shell',
        {'clip-path': 'inset(0px round 12px)', 'overflow-x': 'hidden', 'overflow-y': 'hidden', 'border-radius': '12px'},
        kids: [_el('card', _frost)],
      ),
    ]),
  ],
  'glass-open': [
    _scene([_el('card', _frost)]),
  ],
  // A box with a backdrop filter is a Backdrop Root for the one in it.
  'glass-nested': [
    _scene([
      _el(
        'card',
        {'backdrop-filter': 'blur(4px)', 'border-radius': '12px', 'height': '60px'},
        kids: [_el('pill', _frost)],
      ),
    ]),
  ],
  'chips': [
    _el(
      'bar',
      {..._row, 'column-gap': '12px', 'justify-content': 'space-between'},
      kids: [
        _el(
          'group',
          {..._row, 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
          kids: [
            for (final (i, label) in _chips.indexed)
              _el(
                'chip$i',
                {
                  ..._row,
                  'column-gap': '6.4px',
                  'padding-left': '13.12px',
                  'padding-right': '13.12px',
                  'padding-top': '6.72px',
                  'padding-bottom': '6.72px',
                  'background-color': 'rgb(240, 232, 220)',
                },
                kids: [
                  _el('mark$i', {'width': '14px', 'height': '14px', 'flex-shrink': '0', 'background-color': _blue}),
                  _text('label$i', label),
                ],
              ),
          ],
        ),
        _text('dates', 'Oct 17 to Oct 20'),
      ],
    ),
  ],
  'fonts': [
    for (final (i, family) in const ['Courier', 'Helvetica', 'AppleGothic', 'Bundled Sans'].indexed)
      _el(
        'row$i',
        {..._row, 'column-gap': '8px', 'justify-content': 'space-between'},
        kids: [
          _text('name$i', 'Set in $family, or in what there is', type: {'font-family': '"$family", sans-serif'}),
          _text('size$i', '14px', type: {'font-family': '"$family", monospace', 'white-space': 'nowrap'}),
        ],
      ),
  ],
};

/// A font that comes with Flutter, for a page that brings its own.
final _roboto = () {
  final sdk = File(Platform.resolvedExecutable).parent.parent.parent;
  return File('${sdk.path}/artifacts/material_fonts/Roboto-Regular.ttf');
}();

Page _page(String id) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'fonts': [
    if (id == 'fonts' && _roboto.existsSync())
      {'family': 'Bundled Sans', 'file': _roboto.path, 'weight': '400', 'style': 'normal'},
  ],
  'root': _el(
    'body',
    {
      if (!id.startsWith('glass')) ...{'padding-left': '16px', 'padding-right': '16px'},
    },
    tag: 'body',
    kids: _layouts[id]!,
  ),
}, id: id);

final _codes = <String, String>{};
String _code(String id) => _codes[id] ??= (Emitter(_page(id), Tokens(), options: _plain)..lower()).render();

String _className(String id) => id.split('-').map((w) => w[0].toUpperCase() + w.substring(1)).join();

void main() {
  group('as code', () {
    test('vertical text is a RotatedBox, turned as its writing mode turns it', () {
      final turns = [for (final m in RegExp(r'quarterTurns: (\d)').allMatches(_code('rails'))) int.parse(m[1]!)];
      expect(turns, [for (final (_, _, turns) in _rails) turns]);
      expect(RegExp(r'Transform\.rotate\(').allMatches(_code('rails')), hasLength(3));
    });

    test('a stretched row with a ratio in a share of it is a FlexLine', () {
      expect(_code('ratio'), contains('FlexLine('));
      expect(_code('ratio'), contains(RegExp(r'\b(AspectRatio|RatioBox)\(')));
      expect(_code('ratio'), isNot(contains('IntrinsicHeight(')));
    });

    test('a backdrop filter with nothing behind it in its Backdrop Root filters nothing', () {
      expect(_code('glass-open'), contains('BackdropFilter('));
      expect(_code('glass-rooted'), isNot(contains('BackdropFilter(')));
      expect(_code('glass-rooted'), isNot(contains('ClippedBackdropBlur(')));
    });

    test('a chip on a line that wraps is no narrower than its words', () {
      expect(_code('chips'), contains('minKeyword: FlexKeyword.fitContent'));
    });
  });

  group('drawn', () {
    late Directory tmp;
    late String dir;
    late Map<String, dynamic> drawn;

    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('h2f_wave11_');
      dir = '${tmp.path}/wave11_app';
      writePackage([for (final id in _layouts.keys) _page(id)], dir, name: 'wave11_app', options: _plain);
      var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
      if (pub.exitCode != 0) pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      File('$dir/test/wave11_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(_drawing);
      final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave11_test.dart'], workingDirectory: dir);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      drawn = jsonDecode(File('$dir/drawn.json').readAsStringSync()) as Map<String, dynamic>;
    });
    tearDownAll(() => tmp.deleteSync(recursive: true));

    test('nothing throws and nothing overflows, larger text or not, with no font of the machine', () {
      final errors = drawn['errors'] as Map<String, dynamic>;
      expect(errors, hasLength(_layouts.length * (_widths.length + 2)));
      for (final MapEntry(key: at, value: found) in errors.entries) {
        expect(found, isEmpty, reason: at);
      }
    });

    test('a vertical rail is as wide as its line is high, and as tall as its words are long', () {
      final rails = drawn['rails'] as List;
      expect(rails, hasLength(_rails.length));
      for (final (i, rail) in rails.indexed) {
        final [num width, num height] = rail as List;
        expect(width, closeTo(20, 1), reason: '${_rails[i]}');
        expect(height, greaterThan(80), reason: '${_rails[i]}');
      }
    });

    test('a ratio is as tall as its share of the row makes it', () {
      for (final [num row, num height, num picture] in (drawn['ratio'] as List).cast<List<dynamic>>()) {
        expect(picture, closeTo(row - 100, 0.01));
        expect(height, closeTo((row - 100) / 2, 0.01), reason: 'a row of $row');
      }
    });

    test('a backdrop filter colours what is behind it in its Backdrop Root, and no more', () {
      final colors = drawn['glass'] as Map<String, dynamic>;
      void isColor(String id, List<int> want) {
        for (final (i, channel) in (colors[id] as List).cast<int>().indexed) {
          expect(channel, closeTo(want[i], 3), reason: '$id: ${colors[id]}');
        }
      }

      isColor('glass-rooted', [100, 120, 180]);
      isColor('glass-nested', [100, 120, 180]);
      // The saturate(160%) matrix of Filter Effects 1 over the same blue.
      isColor('glass-open', [88, 120, 216]);
    });

    test('chips keep their words on one line where the line is a hair too short', () {
      final lines = (drawn['chips'] as Map<String, dynamic>);
      expect(lines, isNotEmpty);
      for (final MapEntry(key: short, value: heights) in lines.entries) {
        expect(heights, everyElement(closeTo(20, 0.5)), reason: 'short by $short');
      }
    });

    test('the package has no analyzer issue', () async {
      final run = await Process.run(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
        'lib',
      ], workingDirectory: dir);
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
    });
  }, timeout: const Timeout(Duration(minutes: 4)));
}

final _drawing =
    '''
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave11_app/wave11_app.dart';

final drawn = <String, Object>{};
final layouts = <String, Widget Function()>{
${[for (final id in _layouts.keys) "  '$id': ${_className(id)}.new,"].join('\n')}
};

Future<List<String>> pump(WidgetTester tester, String id, double width, [double scale = 1]) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final errors = <String>[];
  final was = FlutterError.onError;
  FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\\n').first);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => RepaintBoundary(child: layouts[id]!())),
  );
  await tester.pump();
  FlutterError.onError = was;
  return errors;
}

Iterable<RenderBox> boxes(WidgetTester tester, String type) sync* {
  for (final e in find.byWidgetPredicate((w) => w.runtimeType.toString() == type).evaluate()) {
    yield e.renderObject! as RenderBox;
  }
}

void main() {
  tearDownAll(() => File('drawn.json').writeAsStringSync(jsonEncode(drawn)));

  // Drawn first, with no font but the ones the page brings: `flutter test`
  // sees none of the machine's, as a container has none.
  final errors = <String, Object>{};
  drawn['errors'] = errors;
  for (final id in layouts.keys) {
    for (final (width, scale) in [for (final w in $_widths) (w, 1.0), (390, 1.3), (390, 1.5)]) {
      testWidgets('\$id \$width \$scale', (tester) async {
        errors['\$id \$width \$scale'] = await pump(tester, id, width.toDouble(), scale);
      });
    }
  }

  // The harness draws in a font as wide as it is high.
  testWidgets('a font of ordinary widths', (tester) async {
    final font = File('\${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
    final bytes = font.readAsBytesSync();
    await tester.runAsync(
      () => (FontLoader('Arial')..addFont(Future.value(ByteData.sublistView(bytes)))).load(),
    );
  });

  testWidgets('rails', (tester) async {
    await pump(tester, 'rails', 390);
    drawn['rails'] = [
      for (final box in boxes(tester, 'RotatedBox')) [box.size.width, box.size.height],
    ];
  });

  testWidgets('ratio', (tester) async {
    drawn['ratio'] = [
      for (final width in [390.0, 820.0, 1440.0])
        await () async {
          await pump(tester, 'ratio', width);
          final line = boxes(tester, 'FlexLine').first.size, ratio = boxes(tester, 'AspectRatio').followedBy(boxes(tester, 'RatioBox')).first.size;
          return [line.width, line.height, ratio.width];
        }(),
    ];
  });

  testWidgets('glass', (tester) async {
    final colors = <String, Object>{};
    for (final id in layouts.keys.where((id) => id.startsWith('glass'))) {
      await pump(tester, id, 390);
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
      colors[id] = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final at = (50 * image.width + 150) * 4;
        image.dispose();
        return [for (var i = 0; i < 3; i++) data.getUint8(at + i)];
      }))!;
    }
    drawn['glass'] = colors;
  });

  testWidgets('chips', (tester) async {
    await pump(tester, 'chips', 2000);
    double end(String text) => tester.getRect(find.text(text)).right;
    final group = end('EV charger') + 13.12 - 16;
    final dates = tester.getSize(find.text('Oct 17 to Oct 20')).width;
    final whole = 16 + group + 12 + dates + 16;
    final lines = <String, Object>{};
    for (var short = 0.0; short < 0.08; short += 0.004) {
      await pump(tester, 'chips', whole - short);
      lines[short.toStringAsFixed(3)] = [
        for (final label in const ${jsonEncode(_chips)}) tester.getSize(find.text(label)).height,
      ];
    }
    drawn['chips'] = lines;
  });
}
''';
