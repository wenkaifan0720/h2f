/// Decision 9 typed navigation, download, fragment-anchor, and form-submission
/// tests (including live Flutter 3.47.0 `flutter analyze` and `flutter test`).
library;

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
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _buildNavPage() => Page.fromJson(
  {
    'viewport': {'width': 390, 'height': 844},
    'fonts': const [],
    'root': _el(
      'body',
      id: 'root',
      style: const {'display': 'flex', 'flex-direction': 'column'},
      kids: [
        _el(
          'a',
          id: 'link_ext',
          attrs: const {
            'href': 'https://example.com/docs',
            'target': '_blank',
            'referrerpolicy': 'no-referrer',
            'aria-label': 'External docs',
          },
          style: const {'display': 'block', 'height': '40px'},
          text: const {'font-size': '16px', 'color': 'rgb(0, 80, 200)'},
          kids: const ['External'],
        ),
        _el(
          'a',
          id: 'link_self',
          attrs: const {
            'href': 'https://example.com/docs',
            'target': '_self',
            'aria-label': 'Same Window',
          },
          style: const {'display': 'block', 'height': '40px'},
          text: const {'font-size': '16px', 'color': 'rgb(0, 80, 200)'},
          kids: const ['Same Window'],
        ),
        _el(
          'a',
          id: 'link_dl',
          attrs: const {
            'href': '/files/report.pdf',
            'download': 'q4.pdf',
            'aria-label': 'Download PDF',
          },
          style: const {'display': 'block', 'height': '40px'},
          text: const {'font-size': '16px', 'color': 'rgb(0, 80, 200)'},
          kids: const ['Download PDF'],
        ),
        _el(
          'a',
          id: 'link_frag',
          attrs: const {'href': '#details', 'aria-label': 'Jump to Details'},
          style: const {'display': 'block', 'height': '40px'},
          text: const {'font-size': '16px', 'color': 'rgb(0, 80, 200)'},
          kids: const ['Jump to Details'],
        ),
        _el(
          'form',
          id: 'search_form',
          attrs: const {
            'action': '/search',
            'method': 'post',
            'target': '_top',
          },
          style: const {'display': 'flex', 'flex-direction': 'column'},
          kids: [
            _el(
              'input',
              id: 'q_input',
              attrs: const {'type': 'text', 'name': 'q', 'value': 'flutter'},
              style: const {'display': 'block', 'height': '32px'},
            ),
            _el(
              'input',
              id: 'mode_input',
              attrs: const {'type': 'hidden', 'name': 'mode', 'value': 'docs'},
              style: const {'display': 'none'},
            ),
            _el(
              'button',
              id: 'submit_btn',
              attrs: const {'type': 'submit', 'name': 'go', 'value': '1', 'aria-label': 'Search Submit'},
              style: const {'display': 'block', 'height': '40px'},
              text: const {'font-size': '16px', 'color': 'rgb(20, 20, 20)'},
              kids: const ['Search Submit'],
            ),
          ],
        ),
        _el(
          'section',
          id: 'details_sec',
          attrs: const {'id': 'details'},
          style: const {'display': 'block', 'margin-top': '1000px', 'height': '80px'},
          text: const {'font-size': '16px', 'color': 'rgb(20, 20, 20)'},
          kids: const ['Details Section'],
        ),
      ],
    ),
  },
  id: 'nav_demo',
);

void main() {
  test('pages without links or forms omit html_request.dart and onRequest', () {
    final page = Page.fromJson(
      {
        'viewport': {'width': 390, 'height': 844},
        'fonts': const [],
        'root': _el(
          'body',
          id: 'root',
          style: const {'display': 'block'},
          text: const {'font-size': '16px', 'color': 'rgb(0, 0, 0)'},
          kids: const ['Plain text only'],
        ),
      },
      id: 'plain_only',
    );
    final dir = Directory.systemTemp.createTempSync('h2f_no_req_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final em = emitPages([page], dir.path, const Options());
    expect(em.emitters.single.usesRequests, isFalse);
    expect(File('${dir.path}/html_request.dart').existsSync(), isFalse);
    final src = File('${dir.path}/plain_only.dart').readAsStringSync();
    expect(src, isNot(contains('onRequest')));
    expect(src, isNot(contains('html_request.dart')));
  });

  test('typed HtmlRequest links, downloads, fragments, and forms pass Flutter 3.47 analyze & widget test', () {
    final dir = Directory.systemTemp.createTempSync('h2f_html_req_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cssBoxPath = Directory('${Directory.current.parent.path}/third_party/css_box').absolute.path;

    writePackage(
      [_buildNavPage()],
      dir.path,
      name: 'nav_pkg',
      cssBox: cssBoxPath,
      cssBoxPath: cssBoxPath,
    );

    expect(File('${dir.path}/lib/src/html_request.dart').existsSync(), isTrue);
    final barrel = File('${dir.path}/lib/nav_pkg.dart').readAsStringSync();
    expect(barrel.replaceAll(RegExp(r'\s+'), ' '), contains("export 'src/html_request.dart' show HtmlRequest, HtmlRequestHandler, HtmlRequestKind;"));

    File('${dir.path}/test/request_test.dart').writeAsStringSync(r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nav_pkg/nav_pkg.dart';

void main() {
  testWidgets('null handler stays focusable, semantic, and inert', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(data: MediaQueryData(size: Size(390, 844)), child: NavDemo()),
        ),
      );

      expect(find.bySemanticsLabel('External docs'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('External docs'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('onRequest receives distinct typed link, download, and form requests; #fragment scrolls internally', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final received = <HtmlRequest>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: NavDemo(onRequest: received.add),
        ),
      ),
    );

    await tester.tap(find.bySemanticsLabel('External docs').first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Same Window').first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Download PDF').first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Search Submit').first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Jump to Details').first);
    await tester.pumpAndSettle();

    // Fragment link handled internally -> NOT sent to onRequest.
    expect(received.length, 4);

    // Same URI with different target -> distinct HtmlRequests.
    expect(received[0], const HtmlRequest.link(
      uri: 'https://example.com/docs',
      target: '_blank',
      referrerPolicy: 'no-referrer',
    ));
    expect(received[1], const HtmlRequest.link(
      uri: 'https://example.com/docs',
      target: '_self',
    ));
    expect(received[0], isNot(equals(received[1])));

    // Download link carries kind == download and filename.
    expect(received[2].kind, HtmlRequestKind.download);
    expect(received[2].uri, '/files/report.pdf');
    expect(received[2].download, 'q4.pdf');

    // Form submission carries action, method, target, and fields.
    expect(received[3].kind, HtmlRequestKind.form);
    expect(received[3].uri, '/search');
    expect(received[3].method, 'POST');
    expect(received[3].target, '_top');
    expect(received[3].fields, const {'q': 'flutter', 'mode': 'docs', 'go': '1'});
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: dir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: dir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

    final testRun = Process.runSync(_flutter, ['test', 'test/request_test.dart'], workingDirectory: dir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 90)));
}
