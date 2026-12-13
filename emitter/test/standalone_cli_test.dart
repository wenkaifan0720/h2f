/// End-to-end verification of the compiled standalone `h2f` + `h2f-reader`
/// native binaries running from an isolated directory outside the repository.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

String _findFlutter() {
  final env = Platform.environment['H2F_FLUTTER'];
  if (env != null && env.isNotEmpty && File(env).existsSync()) return env;
  final home = Platform.environment['HOME'];
  if (home != null) {
    final fvm = '$home/fvm/versions/3.47.0/bin/flutter';
    if (File(fvm).existsSync()) return fvm;
  }
  return 'flutter';
}

String? _findBun() {
  final env = Platform.environment['BUN'];
  if (env != null && env.isNotEmpty && File(env).existsSync()) return env;
  final home = Platform.environment['HOME'];
  if (home != null) {
    final local = '$home/.bun/bin/bun';
    if (File(local).existsSync()) return local;
  }
  final which = Process.runSync('which', ['bun']);
  if (which.exitCode == 0) {
    final p = (which.stdout as String).trim();
    if (p.isNotEmpty && File(p).existsSync()) return p;
  }
  return null;
}

void main() {
  final repoRoot = Directory.current.parent.path;
  final buildScript = '$repoRoot/scripts/build-cli.sh';

  test('standalone compiled binaries convert multi-page responsive site outside repo', () async {
    final bunBin = _findBun();
    expect(bunBin, isNotNull, reason: 'bun is required to compile h2f-reader');
    expect(File(buildScript).existsSync(), isTrue, reason: 'missing $buildScript');

    final tmp = Directory.systemTemp.createTempSync('h2f_standalone_e2e_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final buildOut = '${tmp.path}/dist';
    final installPrefix = '${tmp.path}/prefix';
    final archivePath = '${tmp.path}/h2f-standalone.tar.gz';
    final flutterBin = _findFlutter();
    final dartDir = File(Platform.resolvedExecutable).parent.path;

    // 1. Build standalone binaries + symlinked prefix install + portable archive.
    final buildRes = await Process.run(
      'bash',
      [buildScript, '--out', buildOut, '--install', installPrefix, '--archive', archivePath],
      workingDirectory: repoRoot,
      environment: {
        ...Platform.environment,
        'PATH': '$dartDir:${File(bunBin!).parent.path}:${Platform.environment['PATH'] ?? ''}',
        'H2F_DART': Platform.resolvedExecutable,
        'BUN': bunBin,
      },
    );
    expect(buildRes.exitCode, 0, reason: 'build-cli.sh failed:\n${buildRes.stdout}\n${buildRes.stderr}');
    expect(File('$installPrefix/bin/h2f').existsSync(), isTrue);
    expect(File('$installPrefix/libexec/h2f/h2f-reader').existsSync(), isTrue);
    expect(File(archivePath).existsSync(), isTrue);

    final h2fBin = '$installPrefix/bin/h2f';
    // Strip H2F_READER so the standalone binary MUST discover sibling h2f-reader on its own.
    final cleanEnv = Map<String, String>.from(Platform.environment)
      ..remove('H2F_READER')
      ..['PATH'] = '$dartDir:${Platform.environment['PATH'] ?? ''}';

    // 2. Verify --version and --verify guard from outside the repo.
    final verRes = await Process.run(
      h2fBin,
      ['--version'],
      workingDirectory: tmp.path,
      environment: cleanEnv,
      includeParentEnvironment: false,
    );
    expect(verRes.exitCode, 0);
    expect((verRes.stdout as String).trim(), matches(RegExp(r'^h2f \d+\.\d+\.\d+$')));

    final verifyGuard = await Process.run(
      h2fBin,
      ['convert', 'missing.html', '-o', '${tmp.path}/vout', '--verify'],
      workingDirectory: tmp.path,
      environment: cleanEnv,
      includeParentEnvironment: false,
    );
    expect(verifyGuard.exitCode, 64);
    expect(verifyGuard.stderr as String, contains('--verify requires an h2f source checkout'));

    // 3. Create an isolated multi-page responsive HTML/CSS/SVG/dark-mode site outside the repo.
    final siteDir = Directory('${tmp.path}/site')..createSync(recursive: true);
    File('${siteDir.path}/theme.css').writeAsStringSync('''
      :root { --bg: #f8fafc; --fg: #0f172a; --card: #ffffff; }
      @media (prefers-color-scheme: dark) {
        :root { --bg: #0f172a; --fg: #f8fafc; --card: #1e293b; }
      }
      body { margin: 0; font-family: system-ui, sans-serif; background: var(--bg); color: var(--fg); }
      .shell { max-width: 1120px; margin: 0 auto; padding: 24px; display: grid; grid-template-columns: 1fr; gap: 16px; }
      @media (min-width: 768px) { .shell { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
      .card { background: var(--card); border-radius: 12px; padding: 20px; border: 1px solid #cbd5e1; }
      fieldset { border: 0; padding: 0; margin: 0; display: flex; flex-direction: column; gap: 10px; }
      legend { font-weight: 700; margin-bottom: 8px; }
      textarea { width: 100%; box-sizing: border-box; padding: 8px; border: 1px solid #94a3b8; border-radius: 8px; }
    ''');
    File('${siteDir.path}/icons.svg').writeAsStringSync('''
      <svg xmlns="http://www.w3.org/2000/svg">
        <symbol id="spark" viewBox="0 0 24 24">
          <path d="M12 2L14.5 9.5L22 12L14.5 14.5L12 22L9.5 14.5L2 12L9.5 9.5Z" fill="currentColor"/>
        </symbol>
      </svg>
    ''');
    File('${siteDir.path}/index.html').writeAsStringSync('''
      <!doctype html>
      <html>
      <head>
        <meta charset="utf-8">
        <title>Standalone Home</title>
        <link rel="stylesheet" href="theme.css">
      </head>
      <body>
        <main class="shell">
          <section class="card">
            <svg width="20" height="20"><use href="icons.svg#spark"/></svg>
            <h1>Home Overview</h1>
            <p>Responsive card grid built purely by standalone h2f.</p>
            <a href="settings/index.html">Go to Settings</a>
          </section>
          <section class="card">
            <fieldset>
              <legend>Quick Note</legend>
              <textarea rows="3" placeholder="Write a quick note..."></textarea>
            </fieldset>
          </section>
        </main>
      </body>
      </html>
    ''');
    Directory('${siteDir.path}/settings').createSync(recursive: true);
    File('${siteDir.path}/settings/index.html').writeAsStringSync('''
      <!doctype html>
      <html>
      <head>
        <meta charset="utf-8">
        <title>Settings</title>
        <link rel="stylesheet" href="../theme.css">
      </head>
      <body>
        <main class="shell">
          <section class="card">
            <h1>Settings</h1>
            <p>Nested route resolved from standalone binary.</p>
          </section>
        </main>
      </body>
      </html>
    ''');

    // 4. Convert using the symlinked standalone `h2f` from outside the repo.
    final outDir = '${tmp.path}/out_pkg';
    final convRes = await Process.run(
      h2fBin,
      ['convert', siteDir.path, '--layout', 'modular', '--widths', '390,768,1440', '--name', 'standalone_demo', '-o', outDir],
      workingDirectory: tmp.path,
      environment: cleanEnv,
      includeParentEnvironment: false,
    );
    expect(convRes.exitCode, 0, reason: 'standalone convert failed:\n${convRes.stdout}\n${convRes.stderr}');
    expect(File('$outDir/h2f_manifest.json').existsSync(), isTrue);
    final manifest = jsonDecode(File('$outDir/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
    expect(manifest['layout'], 'modular');
    expect((manifest['screens'] as List).length, 2);

    // 5. Verify graceful warning when `dart` is absent from PATH.
    final noDartOut = '${tmp.path}/out_no_dart';
    final noDartEnv = <String, String>{
      'PATH': '/usr/bin:/bin',
      if (Platform.environment['HOME'] != null) 'HOME': Platform.environment['HOME']!,
    };
    final noDartRes = await Process.run(
      h2fBin,
      ['convert', '${siteDir.path}/index.html', '-o', noDartOut],
      workingDirectory: tmp.path,
      environment: noDartEnv,
      includeParentEnvironment: false,
    );
    expect(noDartRes.exitCode, 0, reason: 'no-dart standalone convert failed:\n${noDartRes.stderr}');
    expect(noDartRes.stderr as String, contains('skipping dart format'));
    expect(File('$noDartOut/h2f_manifest.json').existsSync(), isTrue);

    // 6. Verify converted modular package passes strict flutter analyze + flutter test.
    final flutterEnv = {
      ...Platform.environment,
      'PATH': '${File(flutterBin).parent.path}:${Platform.environment['PATH'] ?? ''}',
    };
    final pubGet = await Process.run(flutterBin, ['pub', 'get'], workingDirectory: outDir, environment: flutterEnv);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

    final analyze = await Process.run(
      flutterBin,
      ['analyze', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: outDir,
      environment: flutterEnv,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

    final testRun = await Process.run(flutterBin, ['test'], workingDirectory: outDir, environment: flutterEnv);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  });
}
