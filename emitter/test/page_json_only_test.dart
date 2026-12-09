/// The emitter decides from `page.json` alone (M1): emitting from a folder
/// that holds only `page.json` and its pictures writes the same code, byte
/// for byte, as emitting once the saved answers (`boxes.*`, `oracle.json`,
/// screenshots) lie beside it.
///
/// The hand-made page always runs. Fixture pages run where `H2F_FIXTURES`
/// names a fixtures folder (`fixtures/v2`, with its `pics`), for the sets in
/// `H2F_FIXTURE_SETS` (comma-separated; `bench` by default).
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('a hand-made page', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_page_only_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final dir = Directory('${tmp.path}/set/strip')..createSync(recursive: true);
    File('${dir.path}/page.json').writeAsStringSync(jsonEncode(_page));
    // Saved answers that would change the code if anything read them.
    _same(tmp, dir, (into) {
      File('$into/boxes.chrome.390.json').writeAsStringSync('{"e1": [0, 0, 999, 999], "e2": [0, 0, 1, 1]}');
      File('$into/boxes.chrome.sweep.json').writeAsStringSync('{"390": {"e1": [0, 0, 1, 1]}}');
      File('$into/oracle.json').writeAsStringSync('{"e1": {"width": 1, "height": 1}}');
    });
  });

  final root = Platform.environment['H2F_FIXTURES'];
  final sets = (Platform.environment['H2F_FIXTURE_SETS'] ?? 'bench').split(',').where((s) => s.isNotEmpty);
  test(
    'fixture pages',
    () {
      final pics = Directory('$root/pics');
      final names = pics.existsSync() ? [for (final f in pics.listSync().whereType<File>()) _base(f.path)] : <String>[];
      var pages = 0;
      for (final set in sets) {
        final folders = Directory('$root/$set').listSync().whereType<Directory>().toList()
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final from in folders) {
          final pageJson = File('${from.path}/page.json');
          if (!pageJson.existsSync()) continue;
          final tmp = Directory.systemTemp.createTempSync('h2f_page_only_');
          try {
            final dir = Directory('${tmp.path}/$set/${_base(from.path)}')..createSync(recursive: true);
            final text = pageJson.readAsStringSync();
            pageJson.copySync('${dir.path}/page.json');
            // Its pictures: those whose name the page gives.
            final into = Directory('${tmp.path}/pics')..createSync();
            for (final n in names) {
              if (text.contains(n.split('.').first)) File('${pics.path}/$n').copySync('${into.path}/$n');
            }
            _same(tmp, dir, (to) {
              for (final f in from.listSync().whereType<File>()) {
                if (_base(f.path) != 'page.json') f.copySync('$to/${_base(f.path)}');
              }
            }, label: '$set/${_base(from.path)}');
            pages++;
          } finally {
            tmp.deleteSync(recursive: true);
          }
        }
      }
      expect(pages, greaterThan(0), reason: 'no page.json under $root for $sets');
    },
    skip: root == null ? 'H2F_FIXTURES not set' : false,
    timeout: const Timeout(Duration(minutes: 60)),
  );
}

/// Emits the page in [dir], adds the saved answers ([addAnswers]), emits it
/// again, and expects the same files with the same bytes.
void _same(Directory tmp, Directory dir, void Function(String dir) addAnswers, {String? label}) {
  Map<String, List<int>> emit(String out) {
    emitPages([Page.read('${dir.path}/page.json')], out, const Options());
    final base = Directory(out);
    return {
      for (final f in base.listSync(recursive: true).whereType<File>())
        f.path.substring(base.path.length): f.readAsBytesSync(),
    };
  }

  final only = emit('${tmp.path}/out-page-only');
  expect(dir.listSync().map((f) => _base(f.path)), ['page.json']);
  addAnswers(dir.path);
  final all = emit('${tmp.path}/out-with-answers');
  expect(all.keys.toSet(), only.keys.toSet(), reason: label);
  for (final k in only.keys) {
    expect(
      utf8.decode(all[k]!, allowMalformed: true),
      utf8.decode(only[k]!, allowMalformed: true),
      reason: '$label $k',
    );
    expect(all[k], only[k], reason: '$label $k');
  }
}

String _base(String path) => path.split(Platform.pathSeparator).last;

/// Two rows: a fixed square, a label that may shrink and a grower (a
/// FlexLine), then a fixed square and a grower (a Row).
final _page = {
  'format': 'h2f.page/2',
  'viewport': {'width': 390, 'height': 844},
  'frame': 'e0',
  'fonts': <Object>[],
  'tokens': <String, Object>{},
  'stateIndex': <String, Object>{},
  'keyframes': <String, Object>{},
  'root': {
    'id': 'e0',
    'tag': 'div',
    'attrs': <String, Object>{},
    'style': {'display': 'block', 'width': '390px', 'height': '844px'},
    'children': [
      {
        'id': 'e1',
        'tag': 'div',
        'attrs': <String, Object>{},
        'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '8px', 'padding-left': '16px'},
        'children': [
          {
            'id': 'e2',
            'tag': 'div',
            'attrs': <String, Object>{},
            'style': {
              'display': 'block',
              'width': '36px',
              'height': '36px',
              'flex-shrink': '0',
              'background-color': 'rgb(0, 0, 255)',
            },
            'children': <Object>[],
          },
          {
            'id': 'e3',
            'tag': 'span',
            'attrs': <String, Object>{},
            'style': {'display': 'block'},
            'text': {'font-size': '16px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'Label'},
            ],
          },
          {
            'id': 'e4',
            'tag': 'div',
            'attrs': <String, Object>{},
            'style': {
              'display': 'block',
              'flex-grow': '1',
              'flex-basis': '0%',
              'height': '4px',
              'background-color': 'rgb(255, 0, 0)',
            },
            'children': <Object>[],
          },
        ],
      },
      {
        'id': 'e5',
        'tag': 'div',
        'attrs': <String, Object>{},
        'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '12px'},
        'children': [
          {
            'id': 'e6',
            'tag': 'div',
            'attrs': <String, Object>{},
            'style': {
              'display': 'block',
              'width': '36px',
              'height': '36px',
              'flex-shrink': '0',
              'background-color': 'rgb(0, 128, 0)',
            },
            'children': <Object>[],
          },
          {
            'id': 'e7',
            'tag': 'div',
            'attrs': <String, Object>{},
            'style': {
              'display': 'block',
              'flex-grow': '1',
              'flex-basis': '0%',
              'height': '8px',
              'background-color': 'rgb(255, 0, 0)',
            },
            'children': <Object>[],
          },
        ],
      },
    ],
  },
};
