/// Track 3: Skia painted-baseline alignment (`round((effLh + metricDiff) / 2)`
/// accounting for `RenderLineBox._box` shift) and `rowHeldLine` safeguards.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

const _plain = Options(plain: true, states: true);
const _reference = Options(plain: true, states: true, referenceOnly: true);

/// Minimal valid SFNT TTF containing `head` + `hhea` tables for deterministic
/// unit tests independent of host system fonts.
File _writeMetricFont(Directory dir, String name, {required int upem, required int ascent, required int descent}) {
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, upem);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, ascent)
    ..setInt16(6, descent)
    ..setInt16(8, 0);
  const headerLen = 12 + 2 * 16;
  const headOff = headerLen;
  const hheaOff = headOff + 56;
  final out = BytesBuilder();
  final dirHdr = ByteData(headerLen)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, 2);
  void writeEntry(int off, String tag, int tableOff, int len) {
    for (var i = 0; i < 4; i++) {
      dirHdr.setUint8(off + i, tag.codeUnitAt(i));
    }
    dirHdr
      ..setUint32(off + 8, tableOff)
      ..setUint32(off + 12, len);
  }

  writeEntry(12, 'head', headOff, 54);
  writeEntry(28, 'hhea', hheaOff, 36);
  out
    ..add(dirHdr.buffer.asUint8List())
    ..add(head.buffer.asUint8List())
    ..add(const [0, 0])
    ..add(hhea.buffer.asUint8List());
  final f = File('${dir.path}/$name.ttf')..writeAsBytesSync(out.toBytes());
  return f;
}

String _emit(
  List<Object> kids, {
  required List<Map<String, Object?>> fonts,
  Options options = _plain,
  int width = 390,
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': 844},
    'fonts': fonts,
    'root': {
      'id': 'body',
      'tag': 'body',
      'style': {'display': 'block'},
      'children': kids,
    },
  }, id: 't3');
  return (Emitter(page, Tokens(), options: options)..lower()).render();
}

void main() {
  late Directory tmp;
  late File serifFont;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('h2f_track3_');
    // Georgia-like metrics: upem=2048, ascent=1878, descent=-449.
    serifFont = _writeMetricFont(tmp, 'SerifMetric', upem: 2048, ascent: 1878, descent: -449);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  List<Map<String, Object?>> fonts() => [
    {'family': 'SerifMetric', 'file': serifFont.path, 'weight': '400', 'style': 'normal'},
  ];

  test('down-rounded fractional LineBox compensates residual painted baseline shift', () {
    // fs=18, lh=24.48: pa0=17, pd0=4 -> blinkAscent=18.
    // asc = (24.48 + 18 * 1429 / 2048) / 2 = 18.52 -> skiaPainted = 19.0.
    // skiaReported = 18.52 + (24 - 24.48) = 18.04 -> LineBox shifts -0.04.
    // residual = 18 - (19.0 - 0.04) = -0.96.
    final code = _emit([
      {
        'id': 'p1',
        'tag': 'p',
        'style': {'display': 'block', 'width': '300px'},
        'text': {'font-family': 'SerifMetric', 'font-size': '18px', 'line-height': '24.48px'},
        'children': [
          {'text': 'Along the inland sea, a railway built for another century offers a different measure.'},
        ],
      },
    ], fonts: fonts());
    expect(code, contains('LineBox('));
    expect(code, contains('Transform.translate('));
    expect(code, contains(RegExp(r'Offset\(0, -0\.9[56]\d*,?\)')));
  });

  test('large editorial text (fs >= 18) with near-integer lh compensates 1px Skia baseline shift', () {
    // fs=22, lh=29.92 (lhFrac=0.08 -> no LineBox): blinkAscent=22, asc=22.64 -> skiaPainted=23 -> dy=-1.
    final code = _emit(
      [
        {
          'id': 'p2',
          'tag': 'p',
          'style': {'display': 'block', 'width': '710px'},
          'text': {'font-family': 'SerifMetric', 'font-size': '22px', 'line-height': '29.92px'},
          'children': [
            {'text': 'Along the inland sea, a railway built for another century.'},
          ],
        },
      ],
      fonts: fonts(),
      width: 1440,
    );
    expect(code, isNot(contains('LineBox(')));
    expect(code, contains('Transform.translate('));
    expect(code, contains(RegExp(r'Offset\(0, -1(?:\.0)?,?\)')));
  });

  test('ordinary body text (fs < 18, no dxX, no LineBox) stays plain Text without Transform.translate', () {
    // fs=16, lh=24 (integer -> no LineBox, no letter-spacing -> no dxX, fs < 18): no widget bloat.
    final code = _emit([
      {
        'id': 'p3',
        'tag': 'p',
        'style': {'display': 'block', 'width': '350px'},
        'text': {'font-family': 'SerifMetric', 'font-size': '16px', 'line-height': '24px'},
        'children': [
          {'text': 'Plain body paragraph.'},
        ],
      },
    ], fonts: fonts());
    expect(code, isNot(contains('Transform.translate(')));
    expect(code, isNot(contains('LineBox(')));
  });

  test('referenceOnly mode never emits Track 3 paint-only baseline Transform.translate', () {
    final code = _emit(
      [
        {
          'id': 'p4',
          'tag': 'p',
          'style': {'display': 'block', 'width': '710px'},
          'text': {'font-family': 'SerifMetric', 'font-size': '22px', 'line-height': '29.92px'},
          'children': [
            {'text': 'Reference mode stays completely isolated.'},
          ],
        },
      ],
      fonts: fonts(),
      options: _reference,
      width: 1440,
    );
    expect(code, isNot(contains('Transform.translate(')));
  });
}
