import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Page _makePage(String id, List<Face> faces) {
  return Page.fromJson({
    'source': '$id.html',
    'viewport': {'width': 390, 'height': 844},
    'fonts': [
      for (final f in faces)
        {
          'family': f.family,
          'file': f.file,
          'weight': f.weight,
          'style': f.style,
          'stretch': f.stretch,
        },
    ],
    'root': {
      'id': 'n1',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px', 'height': '844px'},
      'children': [
        {
          'id': 'n2',
          'tag': 'p',
          'style': {
            'font-family': 'SF Pro',
            'font-size': '16px',
            'font-weight': '400',
            'color': 'rgb(0, 0, 0)',
          },
          'children': [
            {'text': 'Hello'},
          ],
        },
      ],
    },
  }, id: id);
}

void main() {
  test('familyKey is deterministic across different staging directories for identical bytes', () {
    final tmp = Directory.systemTemp.createTempSync('h2f-font-key-');
    try {
      final dirA = Directory('${tmp.path}/stage-a')..createSync();
      final dirB = Directory('${tmp.path}/stage-b')..createSync();
      final fontA = File('${dirA.path}/NativeInter-400.ttf')..writeAsBytesSync(List.filled(128, 42));
      final fontB = File('${dirB.path}/NativeInter-400.ttf')..writeAsBytesSync(List.filled(128, 42));
      final pA = _makePage('a', [Face('SF Pro', fontA.path, '400', 'normal')]);
      final pB = _makePage('b', [Face('SF Pro', fontB.path, '400', 'normal')]);
      expect(pA.familyKey(pA.fonts.first), equals(pB.familyKey(pB.fonts.first)));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('emitPages does not split a family across pages that use different weight subsets', () {
    final tmp = Directory.systemTemp.createTempSync('h2f-font-subset-');
    try {
      final f400 = File('${tmp.path}/NativeInter-400.ttf')..writeAsBytesSync(List.filled(64, 1));
      final f700 = File('${tmp.path}/NativeInter-700.ttf')..writeAsBytesSync(List.filled(64, 2));
      final outDir = Directory('${tmp.path}/out')..createSync();

      final p1 = _makePage('home', [Face('SF Pro', f400.path, '400', 'normal')]);
      final p2 = _makePage('detail', [
        Face('SF Pro', f400.path, '400', 'normal'),
        Face('SF Pro', f700.path, '700', 'normal'),
      ]);

      emitPages([p1, p2], outDir.path, const Options());
      final fontsJson = jsonDecode(File('${outDir.path}/fonts.json').readAsStringSync()) as Map<String, dynamic>;
      expect(fontsJson.keys.toList(), equals(['SF Pro']));
      expect((fontsJson['SF Pro'] as List).length, equals(2));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('emitPages splits a family when two pages bind the same weight slot to different bytes', () {
    final tmp = Directory.systemTemp.createTempSync('h2f-font-clash-');
    try {
      final dirA = Directory('${tmp.path}/a')..createSync();
      final dirB = Directory('${tmp.path}/b')..createSync();
      final fA = File('${dirA.path}/Custom.ttf')..writeAsBytesSync(List.filled(64, 10));
      final fB = File('${dirB.path}/Custom.ttf')..writeAsBytesSync(List.filled(64, 20));
      final outDir = Directory('${tmp.path}/out')..createSync();

      final p1 = _makePage('a', [Face('SF Pro', fA.path, '400', 'normal')]);
      final p2 = _makePage('b', [Face('SF Pro', fB.path, '400', 'normal')]);

      emitPages([p1, p2], outDir.path, const Options());
      final fontsJson = jsonDecode(File('${outDir.path}/fonts.json').readAsStringSync()) as Map<String, dynamic>;
      expect(fontsJson.keys.length, equals(2));
      expect(fontsJson.keys.every((k) => k.startsWith('SF Pro#')), isTrue);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
