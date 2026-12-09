/// The guard's batch: emit every page of a fixture set into the harness with
/// `--keys`, then run one `flutter test` that writes boxes and shots next to
/// each page.json.
///
/// `dart run tool/guard.dart --set dev [--fixtures DIR] [--harness DIR] [--only a,b] [--emit-only] [--no-states] [--no-sweep] [--base-only] [--frame-shots N]`
/// (`--base-only`: no states, no sweep, and only the base frames drawn: a
/// quick check. `--no-sweep`: not the widths of boxes.chrome.sweep.json.
/// `--frame-shots N`: at most N state and motion frames of a page shot,
/// evenly spread; their boxes are all written.)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _fixtures = Platform.environment['H2F_FIXTURES'] ?? 'scratch/fixtures';
final _lane = Platform.environment['H2F_LANE'] ?? 'scratch/E';
final _pictures = Platform.environment['H2F_PICTURES'] ?? '$_fixtures/pics';

Future<void> main(List<String> args) async {
  String? set, dir, harnessDir, logRoot;
  var only = <String>{};
  var emitOnly = false, wait = true, withStates = true, baseOnly = false, withSweep = true, appFrame = false;
  var frameShots = 0;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--set':
        set = args[++i];
      case '--fixtures':
        dir = args[++i];
      case '--harness':
        harnessDir = args[++i];
      case '--log-dir':
        logRoot = args[++i];
      case '--only':
        only = args[++i].split(',').toSet();
      case '--emit-only':
        emitOnly = true;
      case '--no-wait':
        wait = false;
      case '--no-states':
        withStates = false;
      case '--no-sweep':
        withSweep = false;
      case '--frame-shots':
        frameShots = int.parse(args[++i]);
      case '--base-only':
        withStates = false;
        withSweep = false;
        baseOnly = true;
      case '--app-frame':
        appFrame = true;
    }
  }
  set ??= 'dev';
  final root = Directory(dir ?? '$_fixtures/$set');
  final script = File(Platform.script.toFilePath());
  final emitter = script.parent.parent.path;
  // `--harness DIR`: a copy of the harness elsewhere (its pubspec's paths
  // made absolute), so a run writes nothing into the worktree.
  final harness = harnessDir ?? '$emitter/harness';
  final pagesDir = Directory('$harness/lib/pages');
  if (pagesDir.existsSync()) pagesDir.deleteSync(recursive: true);
  pagesDir.createSync(recursive: true);

  final folders = root.listSync().whereType<Directory>().where((d) => File('${d.path}/page.json').existsSync()).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final entries = <String>[];
  final imports = <String>[];
  final failed = <String, String>{};
  var i = 0;
  final watch = Stopwatch()..start();
  for (final f in folders) {
    final id = f.path.split('/').last;
    if (only.isNotEmpty && !only.contains(id)) continue;
    // What an earlier run drew goes first: a page that fails now leaves no
    // boxes to score.
    for (final old in f.listSync(recursive: true).whereType<File>()) {
      if (old.path.split('/').last.contains('.flutter.')) old.deleteSync();
    }
    try {
      final page = Page.read('${f.path}/page.json');
      final pkg = fileNameOf(id).replaceAll('.dart', '');
      final out = emitPages(
        [page],
        '${pagesDir.path}/$pkg',
        Options(
          keys: true,
          states: withStates,
          plain: !args.contains('--no-plain') && !args.contains('--reference-only'),
          referenceOnly: args.contains('--reference-only'),
          fillFrame: !args.contains('--no-fill-frame'),
          familyPerPage: true,
        ),
      );
      final e = out.emitters.single;
      imports
        ..add("import 'pages/$pkg/${e.fileName}' as p$i;")
        ..add("import 'pages/$pkg/tokens.dart' as t$i;");
      if (e.usesStates) imports.add("import 'pages/$pkg/css_states.dart' as s$i;");
      // FORMAT v2: the states and motion the oracle drew.
      final oracle = File('${f.path}/oracle.json');
      final o = oracle.existsSync() && !baseOnly
          ? jsonDecode(oracle.readAsStringSync()) as Map<String, dynamic>
          : const <String, dynamic>{};
      final states = [for (final s in (o['states'] as List? ?? const [])) _q('$s')];
      // The oracle's moments, and where a range changes the transition's
      // length, its moments at each width it drew (`msAt`).
      String times(List l) => '[${l.map((v) => '${(v as num).round()}').join(', ')}]';
      final motion = [
        for (final m in (o['motion'] as List? ?? const []))
          "(${_q('${(m as Map)['key']}')}, ${times(m['ms'] as List)}, "
              "{${[for (final e in ((m['msAt'] as Map?) ?? const {}).entries) '${e.key}: ${times(e.value as List)}'].join(', ')}})",
      ];
      // The page as Chrome drew it is past its animations' first run; the
      // longest moment of any motion is how long one takes to settle.
      var settle = 0, longest = 0;
      for (final m in (o['motion'] as List? ?? const [])) {
        for (final v in [...(m as Map)['ms'] as List, for (final l in ((m['msAt'] as Map?) ?? const {}).values) ...l as List]) {
          if ((v as num).round() > longest) longest = v.round();
        }
      }
      for (final m in (o['motion'] as List? ?? const [])) {
        if ((m as Map)['kind'] == 'animation') {
          for (final v in m['ms'] as List) {
            if ((v as num).round() > settle) settle = v.round();
          }
        }
      }
      // The page's own faces: the system's families are the platform font
      // manager's, as in an app.
      final fonts = [
        for (final face in page.fonts)
          if (!page.isSystemFamily(face)) "(${_q(page.familyKey(face))}, ${_q(face.file)})",
      ].join(', ');
      final pics = [for (final p in e.pictureIds) _q(p)].join(', ');
      // The widths the oracle drew the page at, and its viewport height.
      final widths = [
        for (final b in f.listSync())
          if (RegExp(r'boxes\.chrome\.(\d+)\.json$').firstMatch(b.path) case final m?) int.parse(m[1]!),
      ]..sort();
      if (widths.isEmpty) widths.addAll([375, 390, 430]);
      // M5 C: the widths of the oracle's sweep, measured at rest for boxes.
      final sweepFile = File('${f.path}/boxes.chrome.sweep.json');
      final sweep = withSweep && sweepFile.existsSync()
          ? [for (final w in (jsonDecode(sweepFile.readAsStringSync()) as Map)['widths'] as List) (w as num).toInt()]
          : const <int>[];
      entries.add(
        '  GuardPage(${_q(id)}, ${_q(f.path)}, () => const p$i.${e.screenClass}(), [$fonts], '
        '(f) => t$i.pictures = f, [$pics], [${widths.map((w) => '$w.0').join(', ')}], ${page.height}, '
        'states: [${states.join(', ')}], motion: [${motion.join(', ')}], settle: $settle, longest: $longest, '
        'picsDir: ${_q(page.picsDir ?? _pictures)}, sweep: [${sweep.map((w) => '$w.0').join(', ')}]'
        '${e.usesStates ? ', forced: s$i.CssStates.forced' : ''}),',
      );
      i++;
    } catch (err) {
      failed[id] = '$err'.split('\n').first;
    }
  }
  final runLogBase = logRoot ?? _lane;
  final registry = [
    '// Generated by tool/guard.dart.',
    "import 'package:flutter/widgets.dart';",
    '',
    ...imports,
    '',
    '/// One emitted page and what the guard needs to pump it.',
    'class GuardPage {',
    '  const GuardPage(this.id, this.dir, this.build, this.fonts, this.setPictures, this.pictures, this.widths, this.height, {this.states = const [], this.motion = const [], this.settle = 0, this.longest = 0, this.forced, this.picsDir = picturesDir, this.sweep = const []});',
    '  final String id, dir;',
    '  final Widget Function() build;',
    '  final List<(String, String)> fonts;',
    '  final void Function(ImageProvider Function(String id)) setPictures;',
    '  final List<String> pictures;',
    '  final List<double> widths;',
    '  final double height;',
    '',
    "  /// FORMAT v2: the state keys and the motion (key, ms, ms by width) the oracle drew,",
    "  /// the ms the page's animations take to first finish, and the keys its",
    "  /// states scope holds on from outside.",
    '  final List<String> states;',
    '  final List<(String, List<int>, Map<int, List<int>>)> motion;',
    '  final int settle;',
    '',
    "  /// The longest moment of the page's motion in the oracle, in ms.",
    '  final int longest;',
    '  final ValueNotifier<Set<String>>? forced;',
    '',
    "  /// The folder the page's picture files are in (`<id>.<ext>`).",
    '  final String picsDir;',
    '',
    "  /// M5 C: the widths of the oracle's sweep (boxes.chrome.sweep.json).",
    '  final List<double> sweep;',
    '}',
    '',
    'const picturesDir = ${_q(_pictures)};',
    'const errorLog = ${_q('$runLogBase/runs/$set/errors.json')};',
    '',
    'final guardPages = <GuardPage>[',
    ...entries,
    '];',
    '',
  ].join('\n');
  File('$harness/lib/registry.dart').writeAsStringSync(registry);
  await Process.run(Platform.resolvedExecutable, ['format', '$harness/lib']);
  stdout.writeln('emitted $i pages in ${watch.elapsedMilliseconds} ms; ${failed.length} failed');
  for (final e in failed.entries) {
    stdout.writeln('  FAIL ${e.key}: ${e.value}');
  }
  if (emitOnly) return;

  if (wait) await _waitForRoom();
  final tmp = Directory.systemTemp;
  final before = tmp.listSync().map((e) => e.path).toSet();
  watch.reset();
  // The test runs on flutter_tester as `flutter test` would start it, but
  // with the engine's own font manager, as an app has. `flutter test` always
  // passes --use-test-fonts: those fonts know none of the system's families
  // and draw a glyph the page's faces lack as a box, and the guard loaded the
  // system's faces from their files instead (emoji 3 px off Chrome,
  // helpers/I-d/round2). So it is built as a bundle and started here with
  // `flutter test`'s flags but that one.
  final log = File('$runLogBase/runs/$set/test.log')..createSync(recursive: true);
  final sink = log.openWrite();
  final bundle = '$harness/build/guard_bundle';
  final build = await Process.start(_flutter, [
    'build',
    'bundle',
    '--no-pub',
    '--debug',
    '--target-platform',
    'darwin',
    '--target',
    'test/guard_test.dart',
    '--asset-dir',
    bundle,
    if (frameShots > 0) '--dart-define=H2F_FRAME_SHOTS=$frameShots',
    if (appFrame) '--dart-define=H2F_APP_FRAME=true',
  ], workingDirectory: harness);
  final built = Future.wait([build.stdout.forEach(sink.add), build.stderr.forEach(sink.add)]);
  var code = await build.exitCode.timeout(
    const Duration(minutes: 15),
    onTimeout: () {
      build.kill(ProcessSignal.sigkill);
      return 124;
    },
  );
  await built;
  if (code == 0) {
    final engine = '${File(_flutter).parent.path}/cache/artifacts/engine/darwin-x64';
    int? ran;
    for (var attempt = 0; attempt < 2 && ran == null; attempt++) {
      if (attempt > 0) stdout.writeln('the watchdog stopped the tester; running it once more');
      ran = await _runTester(engine, bundle, harness, root, sink);
    }
    code = ran ?? 124;
  }
  await sink.close();
  // Flutter's temp dirs from this run.
  for (final e in tmp.listSync()) {
    final name = e.path.split('/').last;
    if (!before.contains(e.path) && name.startsWith('flutter') && e is Directory) {
      try {
        e.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
  stdout.writeln('flutter test exit $code in ${watch.elapsedMilliseconds} ms; log ${log.path}');
}

/// Runs the built guard on flutter_tester, writing what it prints to [sink]:
/// its exit code, or null when the watchdog stopped it. A tester that has
/// printed nothing 3 minutes after its start, or has printed nothing and
/// drawn no frame into [root] for 10 minutes, is stopped.
Future<int?> _runTester(String engine, String bundle, String harness, Directory root, IOSink sink) async {
  final test = await Process.start(
    '$engine/flutter_tester',
    [
      '--non-interactive',
      '--run-forever',
      '--disable-vm-service',
      '--enable-checked-mode',
      '--verify-entry-points',
      '--enable-software-rendering',
      '--skia-deterministic-rendering',
      '--disable-asset-fonts',
      '--icu-data-file-path=$engine/icudtl.dat',
      '--flutter-assets-dir=$bundle',
      '$bundle/kernel_blob.bin',
    ],
    workingDirectory: harness,
    // flutter_test's binding and platform as under `flutter test`.
    environment: {'FLUTTER_TEST': 'true'},
  );
  final begun = DateTime.now();
  var heard = false, stopped = false;
  var last = begun;
  void stop(String why) {
    stopped = true;
    sink.writeln('watchdog: $why');
    test.kill(ProcessSignal.sigkill);
  }

  final dog = Timer.periodic(const Duration(seconds: 30), (_) {
    final now = DateTime.now();
    if (!heard && now.difference(begun) > const Duration(minutes: 3)) return stop('no output 3 min after the start');
    if (now.difference(last) < const Duration(minutes: 10)) return;
    for (final f in root.listSync(recursive: true)) {
      if (f is File && f.path.contains('.flutter.') && f.statSync().modified.isAfter(last)) last = f.statSync().modified;
    }
    if (now.difference(last) > const Duration(minutes: 10)) stop('no output and no frame for 10 min');
  });
  // flutter_test's own runner, with no `flutter test` to report to, ends
  // with one of these lines and leaves the engine running.
  final end = RegExp(r'All tests passed!|Some tests failed\.|All tests skipped\.');
  var tail = '';
  String? result;
  await Future.wait([
    test.stdout.forEach((bytes) {
      heard = true;
      last = DateTime.now();
      sink.add(bytes);
      tail += utf8.decode(bytes, allowMalformed: true);
      if (tail.length > 400) tail = tail.substring(tail.length - 400);
      final m = result == null ? end.firstMatch(tail) : null;
      if (m != null) {
        result = m[0];
        test.kill();
      }
    }),
    test.stderr.forEach((bytes) {
      heard = true;
      last = DateTime.now();
      sink.add(bytes);
    }),
  ]);
  dog.cancel();
  final exited = await test.exitCode;
  if (stopped) return null;
  return switch (result) {
    null => exited,
    'Some tests failed.' => 1,
    _ => 0,
  };
}

String _q(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$')}'";

/// Waits for at least 25% free memory and 5 GB free on the internal disk.
Future<void> _waitForRoom() async {
  for (var tries = 0; tries < 60; tries++) {
    final mp = await Process.run('memory_pressure', []);
    final free = int.tryParse(RegExp(r'free percentage: (\d+)%').firstMatch('${mp.stdout}')?[1] ?? '') ?? 100;
    final df = await Process.run('df', ['-k', '.']);
    final kb = int.tryParse('${df.stdout}'.trim().split('\n').last.split(RegExp(r'\s+')).elementAtOrNull(3) ?? '');
    final gb = kb == null ? 100 : kb ~/ (1024 * 1024);
    if (free >= 25 && gb >= 5) return;
    stdout.writeln('waiting: memory free $free%, disk free $gb GB');
    await Future<void>.delayed(const Duration(seconds: 30));
  }
}
