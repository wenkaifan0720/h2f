import 'dart:io';

import 'package:test/test.dart';

Future<ProcessResult> _runH2f(List<String> args) => Process.run(
  Platform.resolvedExecutable,
  ['--packages=.dart_tool/package_config.json', 'bin/h2f.dart', ...args],
  workingDirectory: Directory.current.path,
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('h2f_cli_test_');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('strict CLI rejects unknown flags, missing values, bad viewport/widths, and CSS-only inputs', () async {
    final css = File('${tmp.path}/only.css')..writeAsStringSync('body { color: red; }');
    final html = File('${tmp.path}/a.html')..writeAsStringSync('<p>Hi</p>');
    final out = '${tmp.path}/out';

    final unknown = await _runH2f(['convert', html.path, '--bogus-flag', '-o', out]);
    expect(unknown.exitCode, 64);
    expect(unknown.stderr.toString(), contains('unknown option: --bogus-flag'));

    final missingVal = await _runH2f(['convert', html.path, '-o']);
    expect(missingVal.exitCode, 64);
    expect(missingVal.stderr.toString(), contains('missing value'));

    final badVp = await _runH2f(['convert', html.path, '--viewport', 'wide', '-o', out]);
    expect(badVp.exitCode, 64);
    expect(badVp.stderr.toString(), contains('--viewport'));

    final badWidths = await _runH2f(['convert', html.path, '--widths', '390,-10', '-o', out]);
    expect(badWidths.exitCode, 64);
    expect(badWidths.stderr.toString(), contains('--widths'));

    final cssOnly = await _runH2f(['convert', css.path, '-o', out]);
    expect(cssOnly.exitCode, 64);
    expect(cssOnly.stderr.toString(), contains('CSS files must be passed alongside'));

    final help = await _runH2f(['convert', '--help']);
    expect(help.exitCode, 0);
    expect(help.stdout.toString(), contains('--widths'));
    expect(help.stdout.toString(), isNot(contains('--legacy')));
    expect(help.stdout.toString(), isNot(contains('--fold-repeats')));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('discovers nested HTML directory, skips build/node_modules/output/symlinks, disambiguates IDs, and resolves ../ and / CSS', () async {
    final site = Directory('${tmp.path}/site')..createSync();
    File('${site.path}/shared.css').writeAsStringSync(
      'body { background: #112233; color: #ffffff; } .card { padding: 12px; }',
    );
    File('${site.path}/index.html').writeAsStringSync(
      '<!doctype html><html><head><link rel="stylesheet" href="/shared.css"></head>'
      '<body><div class="card">Home</div></body></html>',
    );
    Directory('${site.path}/en/about').createSync(recursive: true);
    File('${site.path}/en/about/index.html').writeAsStringSync(
      '<!doctype html><html><head><link rel="stylesheet" href="../../shared.css"></head>'
      '<body><div class="card">About EN</div></body></html>',
    );
    Directory('${site.path}/fr/about').createSync(recursive: true);
    File('${site.path}/fr/about/index.html').writeAsStringSync(
      '<!doctype html><html><head><link rel="stylesheet" href="/shared.css"></head>'
      '<body><div class="card">About FR</div></body></html>',
    );
    Directory('${site.path}/pics').createSync(recursive: true);
    File('${site.path}/pics/index.html').writeAsStringSync(
      '<!doctype html><html><body><div>Gallery</div></body></html>',
    );
    // Excluded directories & symlink loop
    Directory('${site.path}/node_modules/pkg').createSync(recursive: true);
    File('${site.path}/node_modules/pkg/index.html').writeAsStringSync('<div>Ignored NM</div>');
    Directory('${site.path}/dist').createSync(recursive: true);
    File('${site.path}/dist/ignored.html').writeAsStringSync('<div>Ignored Dist</div>');
    Link('${site.path}/en/loop').createSync(site.path);

    // Output nested inside site itself should be skipped during scan.
    final out = '${site.path}/flutter_pkg';
    final res = await _runH2f(['convert', site.path, '-o', out, '--name', 'my_site', '--no-states']);
    expect(res.exitCode, 0, reason: 'stdout:\n${res.stdout}\nstderr:\n${res.stderr}');

    expect(File('$out/lib/src/index.dart').existsSync(), isTrue);
    expect(File('$out/lib/src/en_about.dart').existsSync(), isTrue);
    expect(File('$out/lib/src/fr_about.dart').existsSync(), isTrue);
    expect(File('$out/lib/src/pics_page.dart').existsSync(), isTrue);
    expect(File('$out/lib/src/pkg.dart').existsSync(), isFalse);
    expect(File('$out/lib/src/ignored.dart').existsSync(), isFalse);
    // Verify ../../shared.css and /shared.css actually resolved (#112233 -> 0xFF112233).
    final tokens = File('$out/lib/src/tokens.dart').readAsStringSync();
    final enAbout = File('$out/lib/src/en_about.dart').readAsStringSync();
    expect(tokens.contains('112233') || enAbout.contains('112233'), isTrue);

    // Explicitly passing dist/ as input root SHOULD convert dist/.
    final distOut = '${tmp.path}/dist_pkg';
    final distRes = await _runH2f(['convert', '${site.path}/dist', '-o', distOut, '--name', 'dist_pkg', '--no-states']);
    expect(distRes.exitCode, 0, reason: 'stderr:\n${distRes.stderr}');
    expect(File('$distOut/lib/src/ignored.dart').existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('applies standalone ordered CSS files to HTML inputs and preserves JSON-folder precedence', () async {
    final html = File('${tmp.path}/snippet.html')..writeAsStringSync('<div class="box">Hello</div>');
    final css1 = File('${tmp.path}/base.css')..writeAsStringSync('.box { background: #ff0000; color: #ffffff; }');
    final css2 = File('${tmp.path}/override.css')..writeAsStringSync('.box { background: #00aa55; }');

    final out = '${tmp.path}/css_pkg';
    final res = await _runH2f([
      'convert',
      html.path,
      css1.path,
      css2.path,
      '-o',
      out,
      '--name',
      'css_pkg',
      '--widths',
      '390,1024',
      '--no-states',
      '--no-split-sections',
      '--fold-repeats',
    ]);
    expect(res.exitCode, 0, reason: 'stdout:\n${res.stdout}\nstderr:\n${res.stderr}');
    final dartFiles = Directory('$out/lib/src')
        .listSync()
        .whereType<File>()
        .map((f) => f.readAsStringSync())
        .join('\n');
    expect(dartFiles.toUpperCase(), contains('00AA55'));
    expect(dartFiles.toUpperCase(), isNot(contains('FF0000')));

    // Bounded siteRoot: lone nested HTML file cannot reach sibling/parent secret.css without --site-root.
    final parent = Directory('${tmp.path}/bound')..createSync();
    File('${parent.path}/secret.css').writeAsStringSync('body { background: #123456; }');
    final sub = Directory('${parent.path}/sub')..createSync();
    final page = File('${sub.path}/alone.html')
      ..writeAsStringSync('<link rel="stylesheet" href="../secret.css"><div>Alone</div>');
    final boundOut = '${tmp.path}/bound_pkg';
    final boundRes = await _runH2f(['convert', page.path, '-o', boundOut, '--name', 'bound_pkg', '--no-states']);
    expect(boundRes.exitCode, 0, reason: 'stderr:\n${boundRes.stderr}');
    expect(boundRes.stderr.toString(), contains('stylesheet not found'));
    final boundDart = Directory('$boundOut/lib/src')
        .listSync()
        .whereType<File>()
        .map((f) => f.readAsStringSync())
        .join('\n');
    expect(boundDart.toUpperCase(), isNot(contains('123456')));

    // JSON-folder precedence: folder with page.json ignores sibling .html files.
    final jsonFolder = Directory('${tmp.path}/json_dir')..createSync();
    File('${jsonFolder.path}/page.json').writeAsStringSync(
      '{"format":2,"viewport":{"width":390,"height":844},'
      '"root":{"id":"e0","tag":"html","style":{"display":"block"},'
      '"children":[{"id":"e1","tag":"body","style":{"display":"block"},'
      '"children":[{"id":"e2","tag":"div","style":{"display":"block"},"children":[{"text":"FromJsonMarker"}]}]}]}}',
    );
    File('${jsonFolder.path}/ignored.html').writeAsStringSync('<div>FromHtmlMarker</div>');
    final jsonOut = '${tmp.path}/json_pkg';
    final jsonRes = await _runH2f(['convert', jsonFolder.path, '-o', jsonOut, '--name', 'json_pkg']);
    expect(jsonRes.exitCode, 0, reason: 'stderr:\n${jsonRes.stderr}');
    final jsonDart = File('$jsonOut/lib/src/json_dir.dart').readAsStringSync();
    expect(jsonDart, contains('FromJsonMarker'));
    expect(jsonDart, isNot(contains('FromHtmlMarker')));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
