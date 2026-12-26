/// What the tests of wave 26C share: pages read from HTML, the package they are
/// written to, and what Flutter lays out and paints there.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';

String get flutterBin => Platform.environment['H2F_FLUTTER'] ?? 'flutter';
String get bunBin => Platform.environment['H2F_BUN'] ?? 'bun';

/// A temporary directory, gone when [use] is done with it.
T inTempDir<T>(T Function(Directory dir) use) {
  final dir = Directory.systemTemp.createTempSync('h2f_w26c_');
  try {
    return use(dir);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// The rule for the family `Face`, of which every page of [withPages] has the
/// file: each of its glyphs is 0.54em wide.
const face = '@font-face{font-family:Face;src:url(Face.ttf)}';

Uint8List _faceFile() {
  const first = 0x20, count = 0x5F;
  final cmap = ByteData(28 + 12 * count)
    ..setUint16(2, 1)
    ..setUint32(4, 0x0003000A)
    ..setUint32(8, 12)
    ..setUint16(12, 12)
    ..setUint32(16, 16 + 12 * count)
    ..setUint32(24, count);
  for (var i = 0; i < count; i++) {
    cmap
      ..setUint32(28 + 12 * i, first + i)
      ..setUint32(32 + 12 * i, first + i)
      ..setUint32(36 + 12 * i, 1);
  }
  final tables = {
    'cmap': cmap,
    'head': ByteData(54)
      ..setUint32(0, 0x00010000)
      ..setUint16(18, 1000),
    'hhea': ByteData(36)
      ..setUint32(0, 0x00010000)
      ..setInt16(4, 800)
      ..setInt16(6, -200)
      ..setUint16(34, 2),
    'hmtx': ByteData(8)
      ..setUint16(0, 540)
      ..setUint16(4, 540),
  };
  final directory = ByteData(12 + 16 * tables.length)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, tables.length);
  var offset = directory.lengthInBytes;
  for (final (i, MapEntry(key: name, value: table)) in tables.entries.indexed) {
    for (final (k, unit) in name.codeUnits.indexed) {
      directory.setUint8(12 + 16 * i + k, unit);
    }
    directory
      ..setUint32(20 + 16 * i, offset)
      ..setUint32(24 + 16 * i, table.lengthInBytes);
    offset += table.lengthInBytes;
  }
  final out = BytesBuilder()..add(directory.buffer.asUint8List());
  for (final table in tables.values) {
    out.add(table.buffer.asUint8List());
  }
  return out.takeBytes();
}

/// The page of [body], with [css] before it, as a browser would be given it.
String htmlPage(String body, {String css = '', String html = ''}) =>
    '<!doctype html><html $html><head><style>'
    '*{box-sizing:border-box}body{margin:0;font:16px/24px Arial}p{margin:0}$css'
    '</style></head>${body.contains('<body') ? body : '<body>$body</body>'}</html>';

/// What [use] makes of the pages of [html], by name, as the reader reads them.
/// Their files are there until it is done.
T withPages<T>(Map<String, String> html, T Function(List<Page> pages) use) => inTempDir((dir) {
  File('${dir.path}/Face.ttf').writeAsBytesSync(_faceFile());
  final files = [
    for (final MapEntry(key: name, value: text) in html.entries)
      (File('${dir.path}/$name.html')..writeAsStringSync(text)).path,
  ];
  final read = Process.runSync(bunBin, [
    '${Directory.current.path}/../reader/src/cli.ts',
    ...files,
    '--viewport',
    '390x844',
    '-o',
    '${dir.path}/ir',
  ]);
  if (read.exitCode != 0) throw StateError('The reader failed: ${read.stdout}${read.stderr}');
  return use([
    for (final name in html.keys)
      Page.fromJson(
        jsonDecode(File('${dir.path}/ir/$name/page.json').readAsStringSync()) as Map<String, dynamic>,
        id: name,
      ),
  ]);
});

/// The code [pages] are written to, all of it, with no white space to speak of.
String codeOf(List<Page> pages, {LayoutPolicy policy = LayoutPolicy.chromeExact, bool verifyIr = true}) =>
    inTempDir((dir) {
      writePackage(
        pages,
        dir.path,
        name: 'w26c_code',
        options: Options(states: true, plain: true, foldRepeats: true, layoutPolicy: policy, verifyIr: verifyIr),
      );
      final files = [
        for (final f in Directory('${dir.path}/lib').listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart')) f,
      ]..sort((a, b) => a.path.compareTo(b.path));
      return [for (final f in files) f.readAsStringSync()].join('\n').replaceAll(RegExp(r'\s+'), ' ');
    });

/// How a page came out at one size.
class Drawn {
  Drawn(Map<String, dynamic> json)
    : errors = [for (final e in json['errors'] as List) '$e'],
      boxes = {
        for (final MapEntry(:key, :value) in (json['boxes'] as Map<String, dynamic>).entries)
          key: [
            for (final box in value as List) [for (final side in box as List) (side as num).toDouble()],
          ],
      },
      colors = {for (final MapEntry(:key, :value) in (json['colors'] as Map<String, dynamic>).entries) key: '$value'};

  /// What was thrown as it was laid out and painted.
  final List<String> errors;

  /// The boxes filled with each colour, 'rrggbb': left, top, width and height.
  final Map<String, List<List<double>>> boxes;

  /// The colour, 'rrggbbaa', at each point asked for, 'x,y'.
  final Map<String, String> colors;

  /// The one box of [color], in whole px.
  List<int> box(String color) => [for (final side in boxes[color]!.single) side.round()];
}

/// What Flutter makes of [pages], each at every one of [widths], in the light
/// scheme and, where [dark] asks for it, in the dark one: by name and width, as
/// 'page 390' and 'page 390 dark'. [points] are those whose colour is wanted.
Map<String, Drawn> drawPages(
  List<Page> pages, {
  LayoutPolicy policy = LayoutPolicy.chromeExact,
  List<int> widths = const [390],
  bool dark = false,
  List<(int, int)> points = const [],
}) => inTempDir((dir) {
  const name = 'w26c_live';
  writePackage(
    pages,
    dir.path,
    name: name,
    options: Options(states: true, plain: true, foldRepeats: true, layoutPolicy: policy, verifyIr: true),
  );
  final manifest = jsonDecode(File('${dir.path}/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
  final screens = [for (final s in manifest['screens'] as List) (s as Map)['className'] as String];
  File('${dir.path}/test/draw_test.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

final pages = <String, Widget Function()>{
${[for (final (i, p) in pages.indexed) "  '${p.id}': () => const ${screens[i]}(),"].join('\n')}
};
const widths = $widths;
const points = [${[for (final (x, y) in points) '($x, $y)'].join(', ')}];

String hex(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

void main() {
  testWidgets('draws', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final report = <String, Object>{};
    for (final MapEntry(key: name, value: page) in pages.entries) {
      for (final width in widths) {
        for (final dark in [false, ${dark ? 'true' : ''}]) {
          final size = Size(width.toDouble(), 844);
          tester.view.physicalSize = size;
          final errors = <String>[];
          final onError = FlutterError.onError;
          FlutterError.onError = (d) => errors.add(d.exceptionAsString());
          final shot = GlobalKey();
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: MediaQueryData(size: size, platformBrightness: dark ? Brightness.dark : Brightness.light),
                child: RepaintBoundary(key: shot, child: page()),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 20));
          FlutterError.onError = onError;
          if (tester.takeException() case final thrown?) errors.add('\$thrown');
          final boxes = <String, List<List<double>>>{};
          final colors = <String, String>{};
          if (errors.isEmpty) {
            for (final e in tester.allElements) {
              final color = switch (e.widget) {
                ColoredBox(:final color) => color,
                DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
                _ => null,
              };
              if (color == null) continue;
              final box = e.renderObject! as RenderBox, at = box.localToGlobal(Offset.zero);
              (boxes[hex(color)] ??= []).add([at.dx, at.dy, box.size.width, box.size.height]);
            }
            if (points.isNotEmpty) {
              await tester.runAsync(() async {
                final drawn = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
                final image = await drawn.toImage();
                final bytes = (await image.toByteData())!;
                for (final (x, y) in points) {
                  final rgba = bytes.getUint32((y * image.width + x) * 4);
                  colors['\$x,\$y'] = rgba.toRadixString(16).padLeft(8, '0');
                }
                image.dispose();
              });
            }
          }
          report['\$name \$width\${dark ? ' dark' : ''}'] = {'errors': errors, 'boxes': boxes, 'colors': colors};
        }
      }
    }
    File('drawn.json').writeAsStringSync(jsonEncode(report));
  });
}
''');
  final ran = Process.runSync(flutterBin, ['test', 'test/draw_test.dart'], workingDirectory: dir.path);
  final report = File('${dir.path}/drawn.json');
  if (ran.exitCode != 0 || !report.existsSync()) {
    throw StateError('flutter test failed: ${ran.stdout}${ran.stderr}');
  }
  return {
    for (final MapEntry(:key, :value) in (jsonDecode(report.readAsStringSync()) as Map<String, dynamic>).entries)
      key: Drawn(value as Map<String, dynamic>),
  };
});
