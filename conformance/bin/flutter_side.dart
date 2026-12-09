// C1's Flutter side: emits corpus pages into lane I's copy of the guard
// harness (lane E's test/guard_test.dart, verbatim) and runs one
// `flutter test` per batch; the harness writes boxes.flutter.<w>.json and
// shot.flutter.<w>.png beside each page.json. This is tool/guard.dart's
// batch with its lane paths as arguments, plus what a corpus needs: batches,
// a page that does not compile dropped and its batch run again, timings.
// 
//   dart run bin/flutter_side.dart --dirs <file: page folders, one a line>
//       --harness <dir> --pictures <dir> --log <dir> [--batch 150]
//       [--from N] [--limit N] [--emit-only] [--force]
// 
// Logs `<log>/emit.jsonl` (each page: emit ms, emitter gaps, error) and
// `<log>/flutter.jsonl` (each batch: pages, compile drops, test ms, exit).
// A page with boxes.flutter.<w>.json newer than its page.json is skipped
// unless --force. Before each flutter test: / has 5 GB free and
// memory_pressure 25 % free and the 1-minute load under 60, else it waits.

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Future<void> main(List<String> args) async {
  String? opt(String k) {
    final i = args.indexOf(k);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final dirsFile = opt('--dirs'), harness = opt('--harness'), pictures = opt('--pictures'), logDir = opt('--log');
  if (dirsFile == null || harness == null || pictures == null || logDir == null) {
    stderr.writeln('usage: flutter_side --dirs <file> --harness <dir> --pictures <dir> --log <dir> [--batch 150]');
    exit(64);
  }
  final batchSize = int.parse(opt('--batch') ?? '150');
  final from = int.parse(opt('--from') ?? '0'), limit = int.parse(opt('--limit') ?? '1000000');
  final force = args.contains('--force');
  Directory(logDir).createSync(recursive: true);
  final emitLog = File('$logDir/emit.jsonl').openSync(mode: FileMode.append);
  final testLog = File('$logDir/flutter.jsonl').openSync(mode: FileMode.append);
  var dirs = File(dirsFile).readAsLinesSync().map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  dirs = dirs.skip(from).take(limit).toList();
  if (!force) {
    dirs = dirs.where((d) {
      final pj = File('$d/page.json');
      if (!pj.existsSync()) return false;
      final done = Directory(d).listSync().whereType<File>().where((f) => RegExp(r'boxes\.flutter\.\d+\.json$').hasMatch(f.path));
      return done.isEmpty || done.any((f) => f.lastModifiedSync().isBefore(pj.lastModifiedSync()));
    }).toList();
  }
  stdout.writeln('${dirs.length} pages to draw, batches of $batchSize');
  final all = Stopwatch()..start();
  for (var b = 0; b < dirs.length; b += batchSize) {
    final batch = dirs.skip(b).take(batchSize).toList();
    var dropped = <String>{};
    for (var attempt = 0; attempt < 4; attempt++) {
      final pages = batch.where((d) => !dropped.contains(d)).toList();
      final emitted = _emit(pages, harness, pictures, logDir, attempt == 0 ? emitLog : null);
      if (emitted.isEmpty) break;
      if (args.contains('--emit-only')) break;
      await _waitForRoom();
      final t = Stopwatch()..start();
      final (code, log) = await _test(harness, logDir, b ~/ batchSize, attempt);
      final bad = _uncompiled(log, emitted);
      final passed = RegExp(r'\+(\d+)').allMatches(log).lastOrNull?.group(1);
      final failed = RegExp(r'-(\d+): ').allMatches(log).lastOrNull?.group(1);
      testLog.writeStringSync('${jsonEncode({'batch': b ~/ batchSize, 'attempt': attempt, 'pages': emitted.length, 'ms': t.elapsedMilliseconds, 'exit': code, 'passed': passed, 'failed': failed, 'dropped': bad.toList(), 'at': DateTime.now().toIso8601String()})}\n');
      stdout.writeln('batch ${b ~/ batchSize} attempt $attempt: ${emitted.length} pages, exit $code, ${t.elapsedMilliseconds} ms, ${bad.length} not compiled; ${all.elapsed.inSeconds} s so far');
      if (bad.isEmpty) break;
      dropped = {...dropped, ...bad};
      for (final d in bad) {
        emitLog.writeStringSync('${jsonEncode({'dir': d, 'compile': false, 'error': _errorsOf(log, emitted, d)})}\n');
      }
    }
  }
  emitLog.closeSync();
  testLog.closeSync();
  stdout.writeln('done in ${all.elapsed.inSeconds} s');
}

/// The batch's pages emitted into the harness (lib/pages/, lib/registry.dart): folder -> its package dir name.
Map<String, String> _emit(List<String> dirs, String harness, String pictures, String logDir, RandomAccessFile? log) {
  final pagesDir = Directory('$harness/lib/pages');
  if (pagesDir.existsSync()) pagesDir.deleteSync(recursive: true);
  pagesDir.createSync(recursive: true);
  final entries = <String>[], imports = <String>[];
  final out = <String, String>{};
  var i = 0;
  for (final d in dirs) {
    final id = d.split('/').last;
    final pkg = 'p$i';
    final t = Stopwatch()..start();
    try {
      final page = Page.read('$d/page.json');
      final em = emitPages([page], '${pagesDir.path}/$pkg', Options(keys: true, states: false, plain: true, familyPerPage: true));
      final e = em.emitters.single;
      final ms = t.elapsedMilliseconds;
      imports
        ..add("import 'pages/$pkg/${e.fileName}' as p$i;")
        ..add("import 'pages/$pkg/tokens.dart' as t$i;");
      final fonts = [for (final face in page.fonts) "(${_q(page.familyKey(face))}, ${_q(face.file)})"].join(', ');
      final pics = [for (final p in e.pictureIds) _q(p)].join(', ');
      final widths = [
        for (final b in Directory(d).listSync())
          if (RegExp(r'boxes\.chrome\.(\d+)\.json$').firstMatch(b.path) case final m?) int.parse(m[1]!),
      ]..sort();
      entries.add(
        '  GuardPage(${_q(id)}, ${_q(d)}, () => const p$i.${e.screenClass}(), [$fonts], '
        '(f) => t$i.pictures = f, [$pics], [${widths.map((w) => '$w.0').join(', ')}], ${page.height}, '
        'picsDir: ${_q(page.picsDir ?? pictures)}),',
      );
      out[d] = pkg;
      log?.writeStringSync('${jsonEncode({'dir': d, 'id': id, 'emitMs': ms, 'gaps': e.stats.gaps})}\n');
    } catch (err) {
      log?.writeStringSync('${jsonEncode({'dir': d, 'id': id, 'emitMs': t.elapsedMilliseconds, 'error': '$err'.split('\n').first})}\n');
    }
    i++;
  }
  File('$harness/lib/registry.dart').writeAsStringSync([
    '// Generated by h2f/conformance/bin/flutter_side.dart.',
    "import 'package:flutter/widgets.dart';",
    '',
    ...imports,
    '',
    'class GuardPage {',
    '  const GuardPage(this.id, this.dir, this.build, this.fonts, this.setPictures, this.pictures, this.widths, this.height, {this.states = const [], this.motion = const [], this.settle = 0, this.forced, this.picsDir = picturesDir});',
    '  final String id, dir;',
    '  final Widget Function() build;',
    '  final List<(String, String)> fonts;',
    '  final void Function(ImageProvider Function(String id)) setPictures;',
    '  final List<String> pictures;',
    '  final List<double> widths;',
    '  final double height;',
    '  final List<String> states;',
    '  final List<(String, List<int>)> motion;',
    '  final int settle;',
    '  final ValueNotifier<Set<String>>? forced;',
    "  /// The folder the page's picture files are in (`<id>.<ext>`).",
    '  final String picsDir;',
    '}',
    '',
    'const picturesDir = ${_q(pictures)};',
    "const errorLog = ${_q('$logDir/errors.json')};",
    '',
    'final guardPages = <GuardPage>[',
    ...entries,
    '];',
    '',
  ].join('\n'));
  return out;
}

Future<(int, String)> _test(String harness, String logDir, int batch, int attempt) async {
  final tmp = Directory.systemTemp;
  final before = tmp.listSync().map((e) => e.path).toSet();
  final p = await Process.start('nice', ['-n', '19', _flutter, 'test', 'test/guard_test.dart', '--no-pub', '-r', 'compact'], workingDirectory: harness);
  final buf = StringBuffer();
  await Future.wait([p.stdout.transform(utf8.decoder).forEach(buf.write), p.stderr.transform(utf8.decoder).forEach(buf.write)]);
  final code = await p.exitCode;
  File('$logDir/test.$batch.$attempt.log').writeAsStringSync(buf.toString());
  for (final e in tmp.listSync()) {
    final name = e.path.split('/').last;
    if (!before.contains(e.path) && name.startsWith('flutter') && e is Directory) {
      try {
        e.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
  return (code, buf.toString());
}

/// The batch's pages whose files the compiler refused.
Set<String> _uncompiled(String log, Map<String, String> emitted) {
  final bad = <String>{};
  final byPkg = {for (final e in emitted.entries) e.value: e.key};
  for (final m in RegExp(r'lib/pages/(p\d+)/[\w.]+\.dart:\d+:\d+: Error').allMatches(log)) {
    final d = byPkg[m[1]];
    if (d != null) bad.add(d);
  }
  return bad;
}

String _errorsOf(String log, Map<String, String> emitted, String dir) {
  final pkg = emitted[dir];
  return RegExp('lib/pages/$pkg/[\\w.]+\\.dart:\\d+:\\d+: Error: [^\\n]*').allMatches(log).take(3).map((m) => m[0]).join(' | ');
}

String _q(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$')}'";

Future<void> _waitForRoom() async {
  for (;;) {
    final mp = await Process.run('memory_pressure', []);
    final free = int.tryParse(RegExp(r'free percentage: (\d+)%').firstMatch('${mp.stdout}')?[1] ?? '') ?? 100;
    final df = await Process.run('df', ['-k', '/']);
    final cols = '${df.stdout}'.trim().split('\n').last.split(RegExp(r'\s+'));
    final gb = (int.tryParse(cols.length > 3 ? cols[3] : '') ?? 0) / 1024 / 1024;
    final up = await Process.run('uptime', []);
    final load = double.tryParse(RegExp(r'load averages?:\s*([\d.]+)').firstMatch('${up.stdout}')?[1] ?? '') ?? 0;
    if (free >= 25 && gb >= 5 && load < 60) return;
    stdout.writeln('waiting: memory $free% free, disk ${gb.toStringAsFixed(1)} GB, load $load');
    await Future<void>.delayed(const Duration(seconds: 30));
  }
}