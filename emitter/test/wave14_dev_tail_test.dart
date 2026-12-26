/// Wave 14B: the dev set's visual tail. East Asian text that wraps, words kept
/// whole in fixed columns, fallback fonts beside a bundled one, weights no
/// heavier than their file, backdrops under raised boxes, legends in their
/// border, fades as CSS blends them, and lines of flex items that hold at every
/// width.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _reader = File('${Directory.current.path}/../reader/src/cli.ts').absolute.path;
final _tmp = Directory.systemTemp.createTempSync('h2f_w14_');

const _options = Options(plain: true, keys: false);
const _live = Options(plain: true, keys: false, states: true);
const _inPackage = Options(plain: true, keys: false, package: 'my_pkg');

/// A TrueType file whose glyphs, the characters in [ranges], are each [advance]
/// thousandths of an em wide; with a `wght` axis where [wght] is given.
String _font(String name, List<(int, int)> ranges, {int advance = 500, (int, int, int)? wght}) {
  final file = File('${_tmp.path}/$name');
  if (file.existsSync()) return file.path;
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, 1000);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, 800)
    ..setInt16(6, -200)
    ..setUint16(34, 2);
  final hmtx = ByteData(8)
    ..setUint16(0, advance)
    ..setUint16(4, advance);
  // Every character is glyph 1: a group of its own in a format 12 table.
  final chars = [
    for (final (from, to) in ranges)
      for (var c = from; c <= to; c++) c,
  ];
  final cmap = ByteData(12 + 16 + 12 * chars.length)
    ..setUint16(2, 1)
    ..setUint16(4, 3)
    ..setUint16(6, 10)
    ..setUint32(8, 12)
    ..setUint16(12, 12)
    ..setUint32(16, 16 + 12 * chars.length)
    ..setUint32(24, chars.length);
  for (final (i, c) in chars.indexed) {
    cmap
      ..setUint32(28 + 12 * i, c)
      ..setUint32(32 + 12 * i, c)
      ..setUint32(36 + 12 * i, 1);
  }
  final tables = {'cmap': cmap, 'head': head, 'hhea': hhea, 'hmtx': hmtx};
  if (wght case (final least, final own, final most)) {
    tables['fvar'] = ByteData(36)
      ..setUint32(0, 0x00010000)
      ..setUint16(4, 16)
      ..setUint16(8, 1)
      ..setUint16(10, 20)
      ..setUint32(16, 0x77676874)
      ..setInt32(20, least << 16)
      ..setInt32(24, own << 16)
      ..setInt32(28, most << 16);
  }
  final out = BytesBuilder();
  final directory = ByteData(12 + 16 * tables.length)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, tables.length);
  var at = directory.lengthInBytes;
  for (final (i, e) in tables.entries.indexed) {
    for (var k = 0; k < 4; k++) {
      directory.setUint8(12 + 16 * i + k, e.key.codeUnitAt(k));
    }
    directory
      ..setUint32(20 + 16 * i, at)
      ..setUint32(24 + 16 * i, e.value.lengthInBytes);
    at += e.value.lengthInBytes;
  }
  out.add(directory.buffer.asUint8List());
  for (final t in tables.values) {
    out.add(t.buffer.asUint8List());
  }
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(out.takeBytes());
  return file.path;
}

const _ascii = (0x20, 0x7E);
const _han = (0x4E00, 0x9FA5);

var _pages = 0;

/// The page of [body], read as the command line reads it.
Page _read(String body, {String css = '', int width = 390, String? id}) {
  final name = id ?? 'w14_${_pages++}';
  final file = File('${_tmp.path}/$name.html')
    ..writeAsStringSync(
      '<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box}body{margin:0;font:16px/24px Arial}'
      'p,h2{margin:0}$css</style><body>$body',
    );
  final out = '${_tmp.path}/out';
  final read = Process.runSync('bun', [_reader, file.path, '-o', out, '--viewport', '${width}x844']);
  expect(read.exitCode, 0, reason: '${read.stderr}');
  return Page.fromJson(jsonDecode(File('$out/$name/page.json').readAsStringSync()) as Map<String, dynamic>, id: name);
}

String _code(Page page, {Options options = _options}) {
  final tokens = Tokens();
  final emitter = Emitter(page, tokens, options: options)..lower();
  emitter.render();
  tokens.frozen = true;
  return emitter.render();
}

String _emit(String body, {String css = '', int width = 390}) => _code(_read(body, css: css, width: width));

/// The code of one paragraph set in [text]'s style.
String _paragraph(
  String said,
  Map<String, String> text, {
  required List<Map<String, String>> fonts,
  Options options = _inPackage,
}) => _code(
  Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    'resources': <String, dynamic>{},
    'fonts': fonts,
    'root': {
      'id': 'e0',
      'tag': 'p',
      'style': {'display': 'block'},
      'text': {'font-size': '16px', 'color': 'rgb(0, 0, 0)', ...text},
      'children': [
        {'text': said},
      ],
    },
  }, id: 'w14_text'),
  options: options,
);

Map<String, String> _face(String family, String file, {String weight = '400'}) => {
  'family': family,
  'file': file,
  'weight': weight,
  'style': 'normal',
};

/// A line of shares with a gap: segments as wide as a share of the box.
const _shares =
    '<div style="display:flex;align-items:center;gap:10px;width:50%;min-width:150px;flex-shrink:0">'
    '<p style="width:30%">One</p><p style="width:40%">Two</p></div>';
const _measured = '<div style="display:flex;align-items:center;height:100px">$_shares<p>Next</p></div>';

const _ticker = '<div style="display:flex;gap:8px;width:160px"><p>香港・上海クリアリング稼働中</p><p>SYNC</p></div>';

const _fieldset =
    '<fieldset style="margin:0;padding:12px;border:1px solid #cccccc;background:#ffffff;width:300px">'
    '<legend style="padding:0 4px;font-size:12px;line-height:16px">Media Format</legend><p>Photo Essay</p></fieldset>';

const _hero =
    '<section style="position:relative;width:300px">'
    '<div style="position:absolute;inset:0;background:#112233"></div>'
    '<div aria-hidden="true" style="height:80px"></div>'
    '<div style="position:relative;z-index:10;height:40px;background:#ffffff">Search</div></section>';

const _words = {
  'rethrow': '#101010',
  'operator': '#202020',
  'factory': '#303030',
  'get': '#404040',
  'static': '#505050',
  'late': '#606060',
  'required': '#707070',
  'hash-code': '#808080',
  'runtime-type': '#909090',
  'to-string': '#a0a0a0',
  'math': '#b0b0b0',
  'styles': '#c0c0c0',
  'pictures': '#d0d0d0',
};
final _named = [for (final w in _words.keys) '<p style="color:var(--$w)">$w</p>'].join();
final _namedCss = ':root{${[for (final e in _words.entries) '--${e.key}:${e.value}'].join(';')}}';

/// A modal dialog at least [min] wide and at most [max].
String _dialog({String min = '300px', String max = '60%'}) =>
    '<button commandfor="d" command="show-modal">Open</button>'
    '<dialog id="d" style="border:0;padding:16px;min-width:$min;max-width:$max;min-height:50%;max-height:40%">'
    '<p>Hello</p></dialog>';

void main() {
  tearDownAll(() => _tmp.deleteSync(recursive: true));

  group('East Asian text', () {
    test('wraps where it has no spaces, and gives way to what is beside it', () {
      final code = _emit(_ticker);
      expect(code, isNot(contains('softWrap: false')));
      expect(code, contains("Flexible(child: Text('香港・上海クリアリング稼働中'))"));
    });

    test('is one word under word-break: keep-all, as a long Latin word is', () {
      expect(_emit(_ticker.replaceFirst('<p>', '<p style="word-break:keep-all">')), contains('softWrap: false'));
      expect(_emit(_ticker.replaceFirst('香港・上海クリアリング稼働中', 'Donaudampfschifffahrt')), contains('softWrap: false'));
    });
  });

  test('a custom property named as a Dart word, a member of Object or an import is not named so in Dart', () {
    final dir = '${_tmp.path}/named';
    writePackage(
      [_read(_named, css: _namedCss)],
      dir,
      name: 'w14_named',
      options: _options,
    );
    final code = [
      for (final f in Directory('$dir/lib').listSync(recursive: true))
        if (f is File) f.readAsStringSync(),
    ].join('\n');
    for (final word in const [
      'rethrow', 'operator', 'factory', 'get', 'static', 'late', 'required', //
      'hashCode', 'runtimeType', 'toString', 'math', 'styles', 'pictures',
    ]) {
      expect(
        code,
        isNot(matches(RegExp('\\bColor (get )?$word\\b|\\bconst $word =|color: (\\w+\\.)?$word\\b'))),
        reason: word,
      );
    }
  });

  group('fallback fonts beside a bundled face', () {
    final latin = _font('Latin.ttf', [_ascii]);
    final han = _font('Han.ttf', [_han], advance: 1000);

    test('the page\'s bundled face for the script is one, though the list does not name it', () {
      final code = _paragraph(
        'KISSA 喫茶',
        {'font-family': 'Latin, sans-serif'},
        fonts: [_face('Latin', latin), _face('Song', han)],
      );
      expect(code, contains("fontFamily: 'Latin', package: 'my_pkg'"));
      expect(code, contains("fontFamilyFallback: ['Song']"));
    });

    test('with the system\'s among them, every bundled one is named in full and no package is stated', () {
      final code = _paragraph(
        'KISSA 喫茶 한',
        {'font-family': "Latin, Song, 'Apple SD Gothic Neo', sans-serif"},
        fonts: [_face('Latin', latin), _face('Song', han)],
      );
      final own = code.substring(code.indexOf("Text('KISSA"), code.indexOf('strutStyle:'));
      expect(own, contains("fontFamily: 'packages/my_pkg/Latin'"));
      expect(own, contains("fontFamilyFallback: ['packages/my_pkg/Song', 'Apple SD Gothic Neo',]"));
      expect(own, isNot(contains('package:')));
    });

    test('emoji are drawn by the system beside a bundled face', () {
      final code = _paragraph('Done \u{1F600}', {'font-family': 'Latin'}, fonts: [_face('Latin', latin)]);
      expect(code, contains("fontFamily: 'packages/my_pkg/Latin'"));
      expect(code, contains("'Apple Color Emoji'"));
    });

    test('text its own face has is set as before', () {
      final code = _paragraph(
        'Direct Drive',
        {'font-family': "Latin, Song, 'Hiragino Sans', sans-serif"},
        fonts: [_face('Latin', latin), _face('Song', han), _face('Other', han)],
      );
      expect(code, contains("fontFamily: 'Latin', package: 'my_pkg'"));
      expect(code, contains("fontFamilyFallback: ['Song']"));
      expect(code, isNot(contains('Other')));
    });

    test('a generic family is the system face the reader wrote out, bundled', () {
      final courier = _font('sys/Courier.ttf', [_ascii], advance: 600);
      final code = _paragraph('33 RPM', {'font-family': 'monospace'}, fonts: [_face('Courier', courier)]);
      expect(code, contains("fontFamily: 'Courier', package: 'my_pkg'"));
    });
  });

  group('a weight', () {
    String weighed(String file, String declared, String asked, {List<Map<String, String>> more = const []}) =>
        _paragraph(
          'Viewfinder',
          {'font-family': 'Face', 'font-weight': asked},
          fonts: [
            _face('Face', file, weight: declared),
            ...more,
          ],
        );

    test('no file has is not asked for, which would thicken its heaviest', () {
      final code = weighed(_font('To700.ttf', [_ascii], wght: (300, 400, 700)), '100 900', '900');
      expect(code, contains('fontWeight: .w700'));
      expect(code, contains("FontVariation('wght', 900"));
    });

    test('of a file of one weight declared to have them all is the file\'s own', () {
      final code = weighed(_font('One.ttf', [_ascii]), '100 900', '700');
      expect(code, isNot(contains('fontWeight')));
      expect(code, isNot(contains('FontVariation')));
    });

    test('its axis has is asked for both ways', () {
      final code = weighed(_font('Full.ttf', [_ascii], wght: (100, 400, 900)), '100 900', '700');
      expect(code, contains('fontWeight: .w700'));
      expect(code, contains("FontVariation('wght', 700"));
    });

    test('with a file of its own is asked for', () {
      final code = weighed(
        _font('Regular.ttf', [_ascii]),
        '400',
        '700',
        more: [
          _face('Face', _font('Bold.ttf', [_ascii], advance: 550), weight: '700'),
        ],
      );
      expect(code, contains('fontWeight: .w700'));
      expect(code, isNot(contains('FontVariation')));
    });
  });

  group('a word wider than its column is kept whole', () {
    test('in seven narrow tracks', () {
      // Each letter is 4.5px and each track 13.5px: three letters fill one.
      final code = _emit(
        '<div style="width:94.5px;display:grid;grid-template-columns:repeat(7,minmax(0,1fr));font:9px/24px Even">'
        '<p>Mon</p><p>Tue</p><p>Wed</p><p>Thu</p><p>Fr</p><p>Sat</p><p>Sun</p></div>',
        css: "@font-face{font-family:Even;src:url('${_font('Even.ttf', [_ascii]).split('/').last}')}",
      );
      for (final day in const ['Mon', 'Tue', 'Wed', 'Thu', 'Sat', 'Sun']) {
        expect(code, contains("LineBox(child: Text('$day'))"));
      }
      expect(code, contains("Expanded(child: Text('Fr'))"));
    });

    String table(String layout, int column) => _emit(
      '<table style="table-layout:$layout;width:300px;border-collapse:collapse"><tr>'
      '<th style="width:${column}px;padding:0 8px;letter-spacing:1px">BLOCKS</th><th>TITLE</th></tr>'
      '<tr><td>42</td><td>Kyoto</td></tr></table>',
    );
    final kept = matches(RegExp(r"LineBox\(child: Text\('BLOCKS'"));

    test('in a cell of a fixed table, and only where it is wider', () {
      expect(table('fixed', 60), kept);
      expect(table('fixed', 140), isNot(kept));
      expect(table('auto', 60), isNot(kept));
    });
  });

  group('a backdrop written first', () {
    test('is under what is raised over it, with an empty spacer between them', () {
      final code = _emit(_hero);
      expect(code.indexOf('0xFF112233'), lessThan(code.indexOf("Text('Search')")));
    });

    test('is over a box of the flow that paints and is not raised', () {
      final code = _emit(_hero.replaceFirst('height:80px', 'height:80px;background:#ff0000'));
      expect(code.indexOf('0xFF112233'), greaterThan(code.indexOf('0xFFFF0000')));
    });
  });

  test('a dialog is never asked to be at most less than it is at least', () {
    final code = _code(_read(_dialog()), options: _live);
    expect(code, matches(RegExp(r'maxWidth: math\.max<double>\((\(?300|300)')));
    expect(code, contains('maxHeight: math.max<double>('));
    expect(_code(_read(_dialog(min: '20%')), options: _live), isNot(contains('maxWidth: math.max<double>(')));
  });

  test('a legend stands in the top border of its fieldset', () {
    final code = _emit(_fieldset);
    expect(code, contains('Stack('));
    expect(code, contains('margin: const .only(top: 7.5)'));
    expect(code, matches(RegExp(r"Positioned\(left: 13, top: 0, child: .*Text\('Media Format'\)")));
    for (final plain in [
      _fieldset.replaceFirst('border:1px solid #cccccc', 'border:0'),
      _fieldset.replaceFirst(RegExp('<legend.*</legend>'), '<p>Media Format</p>'),
    ]) {
      expect(_emit(plain), isNot(contains('Stack(')));
    }
  });

  group('a gradient between colours of two alphas', () {
    String fade(String from, String to) =>
        _emit('<div style="height:50px;background:linear-gradient(90deg,$from,$to)"></div>');

    test('has the colours CSS blends between them, and few', () {
      final code = fade('rgba(255,255,255,.9)', 'rgba(0,0,255,.1)');
      // Halfway, white is nine parts to blue's one: 230 of 255, at half alpha.
      expect(code, matches(RegExp('Color\\(0x80E[56]E[56]FF\\)')));
      expect(RegExp('Color\\(0x').allMatches(code).length, inInclusiveRange(4, 9));
    });

    test('is two stops where they are one colour, or one alpha', () {
      for (final code in [fade('rgba(0,0,255,.9)', 'rgba(0,0,255,.1)'), fade('rgba(255,0,0,.5)', 'rgba(0,0,255,.5)')]) {
        final stops = RegExp(r'colors: \[(.*?)\]').firstMatch(code)!.group(1)!;
        expect(RegExp('Color\\(0x').allMatches(stops).length, 2);
      }
    });
  });

  group('a line of flex items', () {
    final css =
        "@font-face{font-family:Vary;src:url('${_font('Vary.ttf', [_ascii], wght: (100, 400, 900)).split('/').last}');"
        'font-weight:100 900}.l{display:flex;gap:16px;font-family:Vary}';
    // A price beside its unit, on a line of its own in a line that shares room.
    const price =
        '<div style="display:flex;align-items:baseline;justify-content:space-between;gap:4px">'
        '<div style="display:flex;min-width:0;align-items:baseline;gap:4px">'
        '<span style="font-weight:800">\$68.00</span><span style="font-size:12px">/hr</span></div></div>';
    final priceGives = matches(RegExp(r"Flexible\(child: (const )?Text\('\\\$68\.00'\)"));

    test('that bold type fills gives way in each item', () {
      // A file set at 300 whose advances at 700 are wider than those it lists.
      final light =
          "@font-face{font-family:Light;src:url('${_font('Light.ttf', [_ascii], wght: (300, 300, 900)).split('/').last}');"
          'font-weight:300 900}.l{display:flex;gap:16px;font-family:Light;font-weight:700}';
      final code = _emit(
        '<div class="l" style="width:290px"><p>Portfolio</p><p>Statement</p><p>Transfers</p></div>',
        css: light,
      );
      expect('Flexible('.allMatches(code), hasLength(3));
    });

    test('with next to nothing to spare keeps an item that gives way', () {
      expect(_emit('<div style="width:146px">$price</div>', css: css), priceGives);
      expect(_emit('<div style="width:200px">$price</div>', css: css), isNot(priceGives));
    });

    test('is reckoned at the narrowest of a wider band too', () {
      // 100px at 768, where 3vw each side takes 46 of what the px alone leave.
      final code = _emit(
        '<div class="o"><div>$price</div></div>',
        css: '$css.o{padding:0 16px}@media(min-width:768px){.o{padding:0 3vw}.o>div{padding-right:622px}}',
        width: 1024,
      );
      expect(code, priceGives);
    });

    test('keeps a badge whole and leaves its label the rest', () {
      final code = _emit(
        '<div style="padding:16px"><div style="display:flex;align-items:center;justify-content:space-between;gap:8px">'
        '<div style="min-width:0"><p style="font-size:11px">PANE 1</p><h2 style="font-size:18px">Unified Ops Stream</h2>'
        '</div><div style="font-size:11px;padding:4px 10px;background:#eeeeee">6 active</div></div></div>',
      );
      expect('Flexible('.allMatches(code), hasLength(1));
      expect(code.indexOf('Flexible('), lessThan(code.indexOf("'Unified Ops Stream'")));
      expect(code, isNot(contains('flex: ')));
    });

    test('does not measure an item built by its constraints', () {
      final code = _emit(_measured);
      expect(code, contains('LayoutBuilder('));
      expect(code, isNot(contains('IntrinsicHeight(')));
      expect(code, isNot(contains('IntrinsicWidth(')));
    });
  });

  test('drawn in Flutter, each holds at every width', () async {
    final dir = '${_tmp.path}/live';
    final pages = {
      'ticker': _read(_ticker, id: 'ticker'),
      'measured': _read(_measured, id: 'measured'),
      'fieldset': _read(_fieldset, id: 'fieldset'),
      'hero': _read(_hero, id: 'hero'),
      'named': _read(_named, css: _namedCss, id: 'named'),
      'dialog': _read(_dialog(), id: 'dialog'),
    };
    writePackage(pages.values.toList(), dir, name: 'w14_live', options: _live);
    File('$dir/test/wave14_test.dart').writeAsStringSync(r'''
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w14_live/w14_live.dart';

void main() {
  for (final (name, screen) in screens) {
    for (final width in const [320.0, 390.0, 768.0, 1440.0]) {
      testWidgets('$name at $width', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(WidgetsApp(color: const Color(0xFFFFFFFF), builder: (_, _) => screen));
        await tester.pump();
        expect(tester.takeException(), isNull);
        Rect at(String text) => tester.getRect(find.text(text));
        if (find.text('Media Format').evaluate().isNotEmpty) {
          // Where Chrome sets them: the legend over the border, its line
          // through the legend's middle, the content 12px under the legend.
          expect(at('Media Format').topLeft, const Offset(17, 0));
          expect(at('Photo Essay').topLeft, const Offset(13, 28));
        }
        if (find.text('Open').evaluate().isNotEmpty) {
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          // At most 60% of the window, but no less than 300: centred.
          expect(at('Hello').left, closeTo((width - 300) / 2 + 16, 1));
        }
      });
    }
  }
}
''');
    var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir);
    if (pub.exitCode != 0) pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: dir);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    final run = await Process.run(_flutter, ['test', '--no-pub', 'test/wave14_test.dart'], workingDirectory: dir);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
