import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/components.dart';
import 'package:h2f/src/names.dart';
import 'package:test/test.dart';

/// Round 1 production safety & caller contract tests:
/// - Guards `writePackage` against invalid package names, unrelated existing
///   directories, and input/output overlap.
/// - Locks the flat `emitPages` caller contract required by Drip's adapter
///   (`style_bundler.dart`).
void main() {
  Map<String, Object?> sampleJson() => {
    'viewport': {'width': 390, 'height': 844},
    'root': {
      'id': 'e0',
      'tag': 'body',
      'style': {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
      'children': [
        {
          'id': 'h1',
          'tag': 'h1',
          'style': {'display': 'block'},
          'text': {'font-size': '20px', 'font-weight': '700', 'color': 'rgb(17, 24, 39)'},
          'children': [
            {'text': 'Hello world'},
          ],
        },
      ],
    },
  };

  Page samplePage({String id = 'home'}) => Page.fromJson(sampleJson(), id: id);

  test('writePackage rejects invalid or reserved package names before touching disk', () {
    final dir = Directory.systemTemp.createTempSync('h2f_bad_name_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sentinel = File('${dir.path}/lib/user_code.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('// hand-written app code\n');

    for (final bad in ['BadName', '123app', 'my-app', 'foo/bar', 'flutter', 'css_box', 'dart', '']) {
      expect(
        () => writePackage([samplePage()], dir.path, name: bad),
        throwsA(isA<ArgumentError>()),
        reason: 'expected ArgumentError for invalid name "$bad"',
      );
    }
    expect(sentinel.existsSync(), isTrue, reason: 'existing user file must remain untouched');
  });

  test('writePackage refuses to wipe an existing non-h2f project directory', () {
    final dir = Directory.systemTemp.createTempSync('h2f_unrelated_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final userFile = File('${dir.path}/lib/main.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('void main() {}\n');

    expect(
      () => writePackage([samplePage()], dir.path, name: 'my_app'),
      throwsA(isA<StateError>()),
    );
    expect(userFile.existsSync(), isTrue);
  });

  test('writePackage refuses output overlapping input source directory', () {
    final dir = Directory.systemTemp.createTempSync('h2f_overlap_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final html = File('${dir.path}/site/index.html')
      ..createSync(recursive: true)
      ..writeAsStringSync('<h1>Hi</h1>');
    final jsonFile = File('${dir.path}/tmp/home/page.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(sampleJson()));

    expect(
      () => writePackage([Page.read(jsonFile.path, source: html.path)], dir.path, name: 'my_app'),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('writePackage allows overwriting an existing h2f-generated package cleanly', () {
    final dir = Directory.systemTemp.createTempSync('h2f_reemit_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final first = writePackage([samplePage(id: 'home')], dir.path, name: 'my_screens');
    expect(first.name, 'my_screens');
    expect(File('${dir.path}/lib/my_screens.dart').existsSync(), isTrue);

    final second = writePackage([samplePage(id: 'home'), samplePage(id: 'about')], dir.path, name: 'my_screens');
    expect(second.emitted.emitters.length, 2);
    expect(File('${dir.path}/lib/src/about.dart').existsSync(), isTrue);
  });

  test('emitPages preserves flat Drip adapter contract (fileName, stylesFileName, tokens.dart)', () {
    final dir = Directory.systemTemp.createTempSync('h2f_adapter_contract_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final emitted = emitPages(
      [samplePage(id: 'home'), samplePage(id: 'settings')],
      dir.path,
      const Options(
        plain: true,
        states: true,
        names: true,
        splitStyles: true,
        splitSections: false,
        webLinks: false,
        foldRepeats: true,
      ),
    );
    expect(emitted.emitters.length, 2);
    expect(emitted.emitters[0].fileName, 'home.dart');
    expect(emitted.emitters[0].stylesFileName, 'home_styles.dart');
    expect(emitted.emitters[1].fileName, 'settings.dart');
    expect(File('${dir.path}/home.dart').existsSync(), isTrue);
    expect(File('${dir.path}/settings.dart').existsSync(), isTrue);
    expect(File('${dir.path}/tokens.dart').existsSync(), isTrue);
  });

  test('SharedComponents never lifts local style refs inside const record-typed list literals', () {
    final sc = SharedComponents(sharedStyleNames: const {'sharedSvg'}, tokenNames: const {});
    const decl = '''
class _TabBar extends StatelessWidget {
  const _TabBar();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final item in const <({String text, TextStyle style})>[
          (text: 'One', style: styles.activeTabText),
          (text: 'Two', style: styles.idleTabText),
        ])
          Text(item.text, style: item.style),
      ],
    );
  }
}''';
    sc.recordDef('screen_a', decl, nullableStyleNames: const {});
    sc.recordDef('screen_b', decl, nullableStyleNames: const {});
    sc.freeze(DartNames());
    expect(sc.promotedFor('screen_a'), isEmpty);
    expect(sc.promotedFor('screen_b'), isEmpty);
  });
}
