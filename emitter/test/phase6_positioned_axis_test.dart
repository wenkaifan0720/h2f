import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';
final _readerCli = File('${Directory.current.path}/../reader/src/cli.ts').absolute.path;

Page _readHtml(String html, {required String id, List<int> widths = const [390]}) {
  final tmp = Directory.systemTemp.createTempSync('h2f_p6_pos_axis_');
  try {
    final htmlFile = File('${tmp.path}/$id.html')..writeAsStringSync(html);
    final irDir = Directory('${tmp.path}/ir')..createSync(recursive: true);
    final res = Process.runSync(_bun, [
      _readerCli,
      htmlFile.path,
      '--viewport',
      '${widths.first}x800',
      '-o',
      irDir.path,
    ]);
    if (res.exitCode != 0) {
      fail('reader failed (${res.exitCode}):\n${res.stderr}\n${res.stdout}');
    }
    final pageFile = File('${irDir.path}/$id/page.json');
    final json = jsonDecode(pageFile.readAsStringSync()) as Map<String, dynamic>;
    return Page.fromJson(json, id: id);
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

final class _PositionedTripleChecker extends RecursiveAstVisitor<void> {
  final List<String> violations = [];
  int count = 0;

  void _checkArgs(String name, ArgumentList args) {
    if (name != 'Positioned') return;
    count++;
    final named = <String>{
      for (final a in args.arguments)
        if (a is NamedArgument) a.name.lexeme,
    };
    if (named.contains('left') && named.contains('right') && named.contains('width')) {
      violations.add('horizontal triple: $named');
    }
    if (named.contains('top') && named.contains('bottom') && named.contains('height')) {
      violations.add('vertical triple: $named');
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target == null) _checkArgs(node.methodName.name, node.argumentList);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.toSource() == 'Positioned') {
      _checkArgs('Positioned', node.argumentList);
    }
    super.visitInstanceCreationExpression(node);
  }
}

void main() {
  test('RTL over-constrained percentage Positioned drops left and satisfies invariant', () {
    const html = '''
<!doctype html>
<html>
<head><style>
  body { margin: 0; }
  .cb { position: relative; direction: rtl; width: 200px; height: 100px; }
  .kid { position: absolute; left: 10px; right: 20px; width: 40%; height: 30px; background: #ef4444; }
</style></head>
<body><div class="cb"><div class="kid"></div></div></body>
</html>
''';
    final page = _readHtml(html, id: 'rtl_overconstrained');
    final tmp = Directory.systemTemp.createTempSync('h2f_p6_pos_rtl_');
    try {
      final emitted = emitPages(
        [page],
        tmp.path,
        const Options(plain: true, splitStyles: false, states: false, verifyIr: true),
      );
      final screenFile = emitted.files.firstWhere((f) => f.endsWith('rtl_overconstrained.dart'));
      final code = File(screenFile).readAsStringSync();
      final parsed = parseString(content: code, throwIfDiagnostics: false);
      expect(parsed.errors, isEmpty, reason: code);
      final checker = _PositionedTripleChecker();
      parsed.unit.accept(checker);
      expect(checker.count, greaterThan(0), reason: code);
      expect(checker.violations, isEmpty, reason: code);
      // RTL over-constrained horizontal axis drops `left`, keeping `right: 20` and `width: 0.4 * box.maxWidth`.
      expect(code, contains('right: 20'));
      expect(code, isNot(contains('left: 10')));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('live Flutter geometry: overflowing centered flex absolute children (150%x50%, fixed 160px, mixed auto-height, padded CB)', () async {
    const overflowPctHtml = '''
<!doctype html>
<html>
<head><style>
  body { margin: 0; }
  .wrap { padding: 40px; }
  .cb {
    position: relative;
    display: flex;
    justify-content: center;
    align-items: center;
    width: 100px;
    height: 100px;
    background: #1e293b;
  }
  .abs {
    position: absolute;
    width: 150%;
    height: 50%;
    background: #ef4444;
  }
</style></head>
<body><div class="wrap"><div class="cb"><div class="abs">OVER_PCT</div></div></div></body>
</html>
''';

    const overflowPxHtml = '''
<!doctype html>
<html>
<head><style>
  body { margin: 0; }
  .wrap { padding: 40px; }
  .cb {
    position: relative;
    display: flex;
    justify-content: center;
    align-items: center;
    width: 100px;
    height: 100px;
    background: #1e293b;
  }
  .abs {
    position: absolute;
    width: 160px;
    height: 40px;
    background: #22c55e;
  }
</style></head>
<body><div class="wrap"><div class="cb"><div class="abs">OVER_PX</div></div></div></body>
</html>
''';

    const mixedAutoHHtml = '''
<!doctype html>
<html>
<head><style>
  body { margin: 0; }
  .wrap { padding: 40px; }
  .cb {
    position: relative;
    display: flex;
    justify-content: center;
    align-items: center;
    width: 100px;
    height: 100px;
    background: #1e293b;
  }
  .abs {
    position: absolute;
    width: 150%;
    background: #3b82f6;
    color: #ffffff;
    font-size: 14px;
    line-height: 20px;
  }
</style></head>
<body><div class="wrap"><div class="cb"><div class="abs">MIXED_AUTO</div></div></div></body>
</html>
''';

    const paddedCbHtml = '''
<!doctype html>
<html>
<head><style>
  body { margin: 0; }
  .wrap { padding: 40px; }
  .cb {
    position: relative;
    display: flex;
    justify-content: center;
    align-items: center;
    box-sizing: border-box;
    width: 100px;
    height: 100px;
    padding-left: 20px;
    background: #1e293b;
  }
  .abs {
    position: absolute;
    width: 150%;
    height: 50%;
    background: #a855f7;
  }
</style></head>
<body><div class="wrap"><div class="cb"><div class="abs">PADDED_PCT</div></div></div></body>
</html>
''';

    final pages = [
      _readHtml(overflowPctHtml, id: 'over_pct'),
      _readHtml(overflowPxHtml, id: 'over_px'),
      _readHtml(mixedAutoHHtml, id: 'mixed_auto'),
      _readHtml(paddedCbHtml, id: 'padded_pct'),
    ];

    final tmp = Directory.systemTemp.createTempSync('h2f_p6_pos_live_');
    try {
      writePackage(
        pages,
        tmp.path,
        name: 'pos_axis_demo',
        options: const Options(plain: true, splitStyles: false, states: false, verifyIr: true),
      );

      for (final entity in Directory('${tmp.path}/lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final src = entity.readAsStringSync();
        final parsed = parseString(content: src, throwIfDiagnostics: false);
        expect(parsed.errors, isEmpty, reason: 'Parse error in ${entity.path}');
        final checker = _PositionedTripleChecker();
        parsed.unit.accept(checker);
        expect(checker.violations, isEmpty, reason: 'Positioned triple in ${entity.path}:\n$src');
      }

      File('${tmp.path}/test/positioned_axis_geometry_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_axis_demo/pos_axis_demo.dart';

Future<void> _mount(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: Size(390, 600)),
      child: Directionality(textDirection: TextDirection.ltr, child: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('150% x 50% centered flex abs child overflows symmetrically at (-25, 25, 150, 50)', (tester) async {
    await _mount(tester, const ${screenClassOf('over_pct')}());
    final textRect = tester.getRect(find.text('OVER_PCT'));
    // Wrap has 40px padding, CB is at (40, 40) 100x100.
    // Child border box is 150x50 centered in [40..140, 40..140] -> left = 40 - 25 = 15, top = 40 + 25 = 65.
    expect(textRect.left, closeTo(15.0, 1.0));
    expect(textRect.top, closeTo(65.0, 1.0));
    expect(textRect.width, closeTo(150.0, 1.0));
    expect(textRect.height, closeTo(50.0, 1.0));
  });

  testWidgets('160px x 40px centered flex abs child overflows symmetrically at (-30, 30, 160, 40)', (tester) async {
    await _mount(tester, const ${screenClassOf('over_px')}());
    final textRect = tester.getRect(find.text('OVER_PX'));
    // CB is at (40, 40) 100x100 -> left = 40 - 30 = 10, top = 40 + 30 = 70.
    expect(textRect.left, closeTo(10.0, 1.0));
    expect(textRect.top, closeTo(70.0, 1.0));
    expect(textRect.width, closeTo(160.0, 1.0));
    expect(textRect.height, closeTo(40.0, 1.0));
  });

  testWidgets('150% width + auto height centered flex abs child keeps 150px width and centers vertically', (tester) async {
    await _mount(tester, const ${screenClassOf('mixed_auto')}());
    final textRect = tester.getRect(find.text('MIXED_AUTO'));
    expect(textRect.left, closeTo(15.0, 1.0));
    expect(textRect.width, closeTo(150.0, 1.0));
    // Vertically centered around CB center Y = 40 + 50 = 90.
    expect(textRect.center.dy, closeTo(90.0, 1.5));
  });

  testWidgets('150% x 50% centered flex abs child respects CB padding-left: 20px', (tester) async {
    await _mount(tester, const ${screenClassOf('padded_pct')}());
    final textRect = tester.getRect(find.text('PADDED_PCT'));
    // CB padding box is [40..140], width 100 -> child width = 150.
    // Content box is [60..140] (center X = 100) -> child left = 100 - 75 = 25.
    expect(textRect.left, closeTo(25.0, 1.0));
    expect(textRect.top, closeTo(65.0, 1.0));
    expect(textRect.width, closeTo(150.0, 1.0));
    expect(textRect.height, closeTo(50.0, 1.0));
  });
}
''');

      final pubGet = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      expect(pubGet.exitCode, 0, reason: '${pubGet.stdout}\n${pubGet.stderr}');

      final analyze = await Process.run(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: tmp.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');

      final testRes = await Process.run(_flutter, [
        'test',
        '--no-pub',
        'test/positioned_axis_geometry_test.dart',
      ], workingDirectory: tmp.path);
      expect(testRes.exitCode, 0, reason: '${testRes.stdout}\n${testRes.stderr}');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
