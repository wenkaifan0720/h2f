import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Page page(String id) => Page.fromJson({
  'tokens': {'--screens': '#123456'},
  'stateIndex': {
    'scheme:dark': ['e1'],
  },
  'root': {
    'id': 'e1',
    'tag': 'body',
    'style': {'display': 'block', 'background-color': 'rgb(18, 52, 86)'},
    'children': [
      if (id == 'icon-slot')
        {
          'id': 'e2',
          'tag': 'icon',
          'attrs': {'name': 'home'},
          'style': {'display': 'block'},
        },
    ],
    'states': {
      'scheme:dark': {
        'style': {'background-color': 'rgb(2, 3, 4)'},
      },
    },
  },
}, id: id);

void main() {
  test('screens, extensions, components and tokens occupy distinct package names', () {
    // 1. Legacy standalone runtime (`useCssBoxRuntime: false`): DarkScheme extension
    //    lives in tokens.dart and renames around colliding screens.
    final legacyDir = Directory.systemTemp.createTempSync('h2f_package_names_legacy_');
    addTearDown(() => legacyDir.deleteSync(recursive: true));
    final legacyOutput = writePackage(
      [
        for (final id in ['dark-scheme', 'dark-scheme-context', 'dark_scheme', 'icon-slot', 'tokens']) page(id),
      ],
      legacyDir.path,
      name: 'name_test',
      cssBox: '.',
      cssBoxPath: '.',
      options: const Options(sourceShapeOnly: false, useCssBoxRuntime: false),
    );
    final legacyScreens = legacyOutput.emitted.emitters;
    expect(legacyScreens.map((e) => e.screenClass), [
      'DarkScheme',
      'DarkSchemeContext',
      'DarkSchemeScreen',
      'IconSlotScreen',
      'Tokens',
    ]);
    expect(legacyScreens.map((e) => e.fileName).toSet().length, 5);
    expect(legacyScreens.last.fileName, isNot('tokens.dart'));
    final legacyLib = File('${legacyDir.path}/lib/name_test.dart').readAsStringSync();
    expect(legacyLib, contains("export 'src/placeholders.dart';"));
    for (final e in legacyScreens) {
      expect(legacyLib, contains("export 'src/${e.fileName}';"));
      expect(
        File('${legacyDir.path}/lib/src/${e.fileName}').readAsStringSync(),
        contains('class ${e.screenClass} extends StatelessWidget'),
      );
    }
    final legacyTokens = File('${legacyDir.path}/lib/src/tokens.dart').readAsStringSync();
    expect(legacyTokens, contains('extension DarkSchemeContext2 on BuildContext'));
    expect(legacyTokens, contains('const screens2 = Color('));
    for (final consumer in ['test/screens_test.dart', 'example/lib/main.dart']) {
      expect(
        File('${legacyDir.path}/$consumer').readAsStringSync(),
        contains("import 'package:name_test/name_test.dart' show screens;"),
      );
    }

    // 2. Default css_box runtime (`useCssBoxRuntime: true`): DarkScheme comes from
    //    package:css_box/runtime.dart and is reserved so screens never shadow it.
    final dir = Directory.systemTemp.createTempSync('h2f_package_names_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final output = writePackage(
      [
        for (final id in ['dark-scheme', 'dark-scheme-context', 'dark_scheme', 'icon-slot', 'tokens']) page(id),
      ],
      dir.path,
      name: 'name_test',
      cssBox: '.',
      cssBoxPath: '.',
      options: const Options(sourceShapeOnly: false),
    );
    final screens = output.emitted.emitters;
    expect(screens.map((e) => e.screenClass), [
      'DarkSchemeScreen',
      'DarkSchemeContext',
      'DarkSchemeScreen2',
      'IconSlotScreen',
      'Tokens',
    ]);
    expect(screens.map((e) => e.fileName).toSet().length, 5);
    expect(screens.last.fileName, isNot('tokens.dart'));
    final tokens = File('${dir.path}/lib/src/tokens.dart').readAsStringSync();
    expect(tokens, isNot(contains('extension DarkScheme')));
    expect(tokens, contains('const screens2 = Color('));
  });
}
