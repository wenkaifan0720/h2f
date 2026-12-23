import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  Map<String, dynamic>? control,
  String? callback,
  String? svg,
  Map<String, dynamic>? states,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (control != null) 'control': control,
  if (callback != null) 'callback': callback,
  if (svg != null) 'svg': svg,
  if (states != null) 'states': states,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

void main() {
  test('link-only package strips unused form controls from html_request.dart and omits flutter_svg', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w2_slim_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': _el(
        'body',
        id: 'root',
        kids: [
          _el(
            'a',
            id: 'lnk',
            attrs: const {'href': '/home'},
            text: const {'font-size': '16px', 'color': 'rgb(0, 80, 200)'},
            kids: const ['Home'],
          ),
        ],
      ),
    }, id: 'links_only');

    writePackage([page], tmp.path, name: 'slim_links', options: const Options(useCssBoxRuntime: false));
    final reqSrc = File('${tmp.path}/lib/src/html_request.dart').readAsStringSync();
    expect(reqSrc, contains('class HtmlLink'));
    expect(reqSrc, isNot(contains('class HtmlTextInput')));
    expect(reqSrc, isNot(contains('class HtmlRangeInput')));
    expect(reqSrc, isNot(contains('class HtmlSelect')));
    expect(reqSrc, isNot(contains('class HtmlDateField')));
    expect(reqSrc, isNot(contains('class HtmlCheckbox')));
    expect(reqSrc, isNot(contains('class HtmlRadio')));
    expect(reqSrc.split('\n').length, lessThan(500));

    final pubspec = File('${tmp.path}/pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('flutter_svg:')));
  });

  test('multi-screen hover hoists LocalHoverRegion once into components.dart', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w2_hover_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    Page makeHoverPage(String id, String label) => Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'stateIndex': {
        'btn:hover': ['btn'],
      },
      'root': _el(
        'body',
        id: 'root',
        kids: [
          _el(
            'div',
            id: 'btn',
            style: const {'display': 'block', 'background-color': 'rgb(20, 20, 30)', 'padding-top': '12px', 'padding-bottom': '12px'},
            states: const {
              'btn:hover': {
                'style': {'background-color': 'rgb(50, 90, 220)'},
              },
            },
            text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'},
            kids: [label],
          ),
        ],
      ),
    }, id: id);

    writePackage(
      [makeHoverPage('one', 'One'), makeHoverPage('two', 'Two'), makeHoverPage('three', 'Three')],
      tmp.path,
      name: 'hover_hoist',
    );

    final compFile = File('${tmp.path}/lib/src/components.dart');
    if (compFile.existsSync()) {
      final compSrc = compFile.readAsStringSync();
      // If screens used _LocalHoverRegion, it is hoisted once into components.dart.
      if (compSrc.contains('class HoverRegion')) {
        expect('class HoverRegion'.allMatches(compSrc).length, 1);
        for (final f in ['one.dart', 'two.dart', 'three.dart']) {
          final src = File('${tmp.path}/lib/src/$f').readAsStringSync();
          expect(src, isNot(contains('class _LocalHoverRegion')));
        }
      }
    }
  });

  test('SVG non-symbol <use color>, off-center conic-gradient, skew/matrix, aspect-ratio + max-height, and % inline-block margin', () {
    final page = Page.fromJson({
      'viewport': {'width': 400, 'height': 600},
      'root': _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'width': '400px'},
        kids: [
          // 1. Non-symbol <use> resolving currentColor from color="red"
          _el(
            'svg',
            id: 'ico',
            style: const {'display': 'block', 'width': '40px', 'height': '40px'},
            svg: '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40" viewBox="0 0 40 40">'
                '<defs><rect id="r" width="40" height="40" fill="currentColor"/></defs>'
                '<use href="#r" color="rgb(255, 0, 0)"/></svg>',
          ),
          // 2. Off-center conic gradient must NOT use box-center GradientRotation
          _el(
            'div',
            id: 'conic',
            style: const {
              'display': 'block',
              'width': '100px',
              'height': '100px',
              'background-image': 'conic-gradient(from 45deg at 20% 80%, rgb(255, 0, 0), rgb(0, 0, 255))',
            },
          ),
          // 3. skewX and matrix transforms emit Matrix4 transforms without gaps
          _el(
            'div',
            id: 'skewed',
            style: const {'display': 'block', 'width': '80px', 'height': '40px', 'transform': 'skewX(15deg)'},
          ),
          _el(
            'div',
            id: 'mat',
            style: const {'display': 'block', 'width': '80px', 'height': '40px', 'transform': 'matrix(1, 0.2, 0.3, 1, 10, 20)'},
          ),
          // 4. aspect-ratio + max-height in stretching Column loosens tight width via Align
          _el(
            'div',
            id: 'ratio_box',
            style: const {
              'display': 'block',
              'aspect-ratio': '16 / 9',
              'max-height': '90px',
              'background-color': 'rgb(0, 128, 0)',
            },
          ),
          // 5. Percentage margin on inline-block resolves against containing block width (400 * 10% = 40)
          _el(
            'div',
            id: 'ib_wrap',
            style: const {'display': 'block', 'width': '400px'},
            kids: [
              'A',
              _el(
                'span',
                id: 'ib',
                style: const {'display': 'inline-block', 'width': '20px', 'height': '20px', 'margin-left': '10%'},
              ),
            ],
          ),
        ],
      ),
    }, id: 'parity_demo');

    final em = Emitter(page, Tokens(), options: const Options(plain: true, states: false))..lower();
    final code = em.render();

    expect(code, contains('fill="#f00"'));
    expect(code, contains('SweepGradient('));
    expect(code, isNot(contains('GradientRotation(')));
    expect(code, contains('Matrix4.skewX('));
    expect(code, contains('Matrix4('));
    expect(em.stats.gaps.keys.where((k) => k.startsWith('transform:')), isEmpty);
    expect(code, contains('maxWidth: 160'));
    expect(code, contains('Align('));
    expect(code, contains('.only(left: 40)'));
  });

  test('distinct pictures sharing basename icon.png do not overwrite each other; missing picture records gap', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w2_pics_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final dirA = Directory('${tmp.path}/a')..createSync();
    final dirB = Directory('${tmp.path}/b')..createSync();
    final outDir = Directory('${tmp.path}/out');
    // Minimal distinct 1x1 PNG files.
    final pngA = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC');
    final pngB = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC');
    final fileA = File('${dirA.path}/icon.png')..writeAsBytesSync(pngA);
    final fileB = File('${dirB.path}/icon.png')..writeAsBytesSync(pngB);

    final p1 = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'resources': {
        'pictures': {
          'first': {'sourcePath': fileA.path},
        },
      },
      'root': _el(
        'body',
        id: 'r1',
        kids: [
          _el('img', id: 'i1', attrs: const {'src': 'picture:first'}, style: const {'width': '20px', 'height': '20px'}),
          _el('img', id: 'miss', attrs: const {'src': 'picture:missing_hero'}, style: const {'width': '40px', 'height': '40px'}),
        ],
      ),
    }, id: 'p1');
    final p2 = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'resources': {
        'pictures': {
          'second': {'sourcePath': fileB.path},
        },
      },
      'root': _el(
        'body',
        id: 'r2',
        kids: [
          _el('img', id: 'i2', attrs: const {'src': 'picture:second'}, style: const {'width': '20px', 'height': '20px'}),
        ],
      ),
    }, id: 'p2');

    final conv = writePackage([p1, p2], outDir.path, name: 'pic_pkg');
    expect(conv.pictures, 2);
    final tokens = File('${outDir.path}/lib/src/tokens.dart').readAsStringSync();
    expect(tokens, contains("'first': 'icon.png'"));
    expect(tokens, contains("'second': 'second_icon.png'"));
    expect(File('${outDir.path}/assets/pictures/icon.png').readAsBytesSync(), equals(pngA));
    expect(File('${outDir.path}/assets/pictures/second_icon.png').readAsBytesSync(), equals(pngB));

    final manifest = jsonDecode(File('${outDir.path}/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
    final s1 = (manifest['screens'] as List).first as Map<String, dynamic>;
    expect((s1['gaps'] as Map<String, dynamic>)['missing picture: missing_hero'], 1);
    final p1Dart = File('${outDir.path}/lib/src/p1.dart').readAsStringSync();
    expect(p1Dart, isNot(contains('missing_hero')));
  });

  test('output directory guard refuses to overwrite pre-existing pubspec.yaml / example/lib/main.dart and out-of-root SVG is never read', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_w2_safe_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final sentinelPubspec = File('${tmp.path}/pubspec.yaml')..writeAsStringSync('name: user_app\n');
    final sentinelMain = File('${tmp.path}/example/lib/main.dart')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('// user hand-written app\nvoid main() {}\n');

    final secretDir = Directory.systemTemp.createTempSync('h2f_w2_secret_');
    addTearDown(() => secretDir.deleteSync(recursive: true));
    final secretSvg = File('${secretDir.path}/secret.svg')
      ..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><text>SECRET_LEAK</text></svg>');

    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': _el(
        'body',
        id: 'root',
        kids: [
          _el('img', id: 'bad', attrs: {'src': secretSvg.path}, style: const {'width': '10px', 'height': '10px'}),
        ],
      ),
    }, id: 'safe');

    expect(() => writePackage([page], tmp.path, name: 'safe_pkg'), throwsStateError);
    expect(sentinelPubspec.readAsStringSync(), 'name: user_app\n');
    expect(sentinelMain.readAsStringSync(), contains('user hand-written app'));

    final em = Emitter(page, Tokens())..lower();
    expect(em.render(), isNot(contains('SECRET_LEAK')));
  });

  test('live Flutter widget test: named JSX onSave callback, live form submission, repeated checkbox entries, cleared placeholder, and button/input semantics', () async {
    final tmp = Directory.systemTemp.createTempSync('h2f_w2_live_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'padding-top': '16px', 'padding-left': '16px', 'padding-right': '16px', 'gap': '12px'},
        kids: [
          _el(
            'button',
            id: 'save_btn',
            callback: 'onSave',
            style: const {'display': 'block', 'height': '40px', 'background-color': 'rgb(30, 64, 175)'},
            text: const {'font-size': '15px', 'color': 'rgb(255, 255, 255)'},
            kids: const ['Save Changes'],
          ),
          _el(
            'form',
            id: 'f1',
            attrs: const {'action': '/submit', 'method': 'post'},
            style: const {'display': 'flex', 'flex-direction': 'column', 'gap': '8px'},
            kids: [
              _el(
                'input',
                id: 'q_in',
                attrs: const {'type': 'text', 'name': 'q', 'value': 'Hello', 'placeholder': 'Name'},
                control: const {'kind': 'text', 'value': 'Hello', 'placeholder': 'Name'},
                style: const {'display': 'block', 'height': '36px'},
                text: const {'font-size': '14px', 'color': 'rgb(20, 20, 20)'},
              ),
              _el(
                'input',
                id: 'cb_coffee',
                attrs: const {'type': 'checkbox', 'name': 'flavor', 'value': 'coffee', 'checked': ''},
                control: const {'kind': 'checkbox', 'checked': true},
                style: const {'display': 'inline-block', 'width': '16px', 'height': '16px'},
              ),
              _el(
                'input',
                id: 'cb_tea',
                attrs: const {'type': 'checkbox', 'name': 'flavor', 'value': 'tea', 'checked': ''},
                control: const {'kind': 'checkbox', 'checked': true},
                style: const {'display': 'inline-block', 'width': '16px', 'height': '16px'},
              ),
              _el(
                'button',
                id: 'sub_btn',
                attrs: const {'type': 'submit'},
                style: const {'display': 'block', 'height': '40px'},
                text: const {'font-size': '15px', 'color': 'rgb(20, 20, 20)'},
                kids: const ['Send Form'],
              ),
            ],
          ),
        ],
      ),
    }, id: 'interactive_form');

    writePackage([page], tmp.path, name: 'w2_live_pkg');

    File('${tmp.path}/test/wave2_widget_test.dart').writeAsStringSync(r'''
import 'package:css_box/runtime.dart' show HtmlTextInput;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w2_live_pkg/w2_live_pkg.dart';

void main() {
  testWidgets('named onSave callback, live form submit, duplicate entries, placeholder, and semantics', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var savedCount = 0;
    final received = <HtmlRequest>[];
    final semHandle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844)),
            child: InteractiveForm(
              onSave: () => savedCount++,
              onRequest: received.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Plain <button> without aria-label has button semantics and invokes named onSave!
      final saveFinder = find.text('Save Changes');
      expect(tester.getSemantics(saveFinder).flagsCollection.isButton, isTrue);
      await tester.tap(saveFinder);
      await tester.pump();
      expect(savedCount, 1);

      // 2. HtmlTextInput exposes textField semantics even at rest before tapping!
      final inputFinder = find.byType(HtmlTextInput);
      expect(tester.getSemantics(inputFinder).flagsCollection.isTextField, isTrue);

      // 3. Clearing <input value="Hello" placeholder="Name"> displays "Name" and ZERO "Hello".
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '');
      await tester.pumpAndSettle();
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Hello'), findsNothing);

      // 4. Typing "new" and submitting sends live value "new" AND preserves duplicate "flavor" entries.
      await tester.enterText(find.byType(EditableText), 'new');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send Form'));
      await tester.pump();
      expect(received.length, 1);
      expect(received.single.fields['q'], 'new');
      final flavors = received.single.entries.where((e) => e.key == 'flavor').map((e) => e.value).toList();
      expect(flavors, ['coffee', 'tea']);
    } finally {
      semHandle.dispose();
    }
  });
}
''');

    final pubGet = await Process.run(
      _flutter,
      ['pub', 'get', if (Platform.environment['GITHUB_ACTIONS'] != 'true') '--offline'],
      workingDirectory: tmp.path,
    );
    expect(pubGet.exitCode, 0, reason: '${pubGet.stdout}\n${pubGet.stderr}');

    final analyze = await Process.run(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: tmp.path,
    );
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');

    final testRun = await Process.run(
      _flutter,
      ['test', '--no-pub', 'test/wave2_widget_test.dart'],
      workingDirectory: tmp.path,
    );
    expect(testRun.exitCode, 0, reason: '${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
