/// `dart run h2f:h2f convert <page.html | page.json | folder>... -o <dir> [--name <package>] [--reader <command>] [--viewport WxH] [--site-root <dir>] [--css-box <path>] [--platforms <list>] [--no-states]`
///
/// Writes the pages as an importable Flutter package in `<dir>`
/// (lib/src/package.dart). A page.json (or a folder holding one) is read as
/// it is. The HTML files go through the source reader first, all in one run:
/// `--reader`, or `H2F_READER`, lane R's CLI (`h2f/reader/src/cli.ts`, run
/// with bun, the default once `bun install` ran there; or a command) as
/// `<reader> --pages <list> -o <dir> [--viewport WxH]`,
/// each page read to `<dir>/<id>/page.json` and
/// `messages.json`, the id the file's name without `.html`. What the reader
/// could not read as Chrome does is printed with its source location.
/// `--site-root`: where the pages' root-relative addresses resolve, and
/// `../` stops (the reader's; default each page's folder).
/// `--css-box`: optional local path override for `css_box` (defaults to pub.dev `^0.1.5`).
/// `--platforms macos,web`: `flutter create` the preview app's platform
/// folders, so `flutter run` works in `<dir>/example`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:h2f/h2f.dart';

String get _flutter {
  final env = Platform.environment['H2F_FLUTTER'];
  if (env != null && env.isNotEmpty) return env;
  final sibling = '${File(Platform.resolvedExecutable).parent.path}/flutter';
  return File(sibling).existsSync() ? sibling : 'flutter';
}

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first != 'convert') {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  final inputs = <String>[];
  String? out, name, reader = Platform.environment['H2F_READER'], cssBoxPath, platforms, viewport, siteRoot, fontsDir, harness;
  var states = true,
      referenceOnly = false,
      fillFrame = true,
      sourceShapeOnly = true,
      splitStyles = true,
      splitSections = false,
      webLinks = true,
      foldRepeats = false,
      verify = false;
  var tolerance = '0.5';
  for (var i = 1; i < args.length; i++) {
    switch (args[i]) {
      case '-o' || '--out':
        out = args[++i];
      case '--name':
        name = args[++i];
      case '--reader':
        reader = args[++i];
      case '--viewport':
        viewport = args[++i];
      case '--site-root':
        siteRoot = args[++i];
      case '--fonts-dir':
        fontsDir = args[++i];
      case '--css-box':
        cssBoxPath = args[++i];
      case '--platforms':
        platforms = args[++i];
      case '--no-states':
        states = false;
      case '--inline-styles':
        splitStyles = false;
      case '--split-styles':
        splitStyles = true;
      case '--split-sections':
        splitSections = true;
      case '--no-split-sections':
        splitSections = false;
      case '--no-web-links':
        webLinks = false;
      case '--web-links':
        webLinks = true;
      case '--fold-repeats':
        foldRepeats = true;
      case '--no-fold-repeats':
        foldRepeats = false;
      case '--app-scaffold':
        splitStyles = true;
        splitSections = true;
        webLinks = false;
      case '--reference-only':
        referenceOnly = true;
      case '--plain':
        referenceOnly = false;
      case '--no-fill-frame':
        fillFrame = false;
      case '--fill-frame':
        fillFrame = true;
      case '--source-shape':
        sourceShapeOnly = true;
      case '--no-source-shape':
        sourceShapeOnly = false;
      case '--legacy':
        referenceOnly = false;
        sourceShapeOnly = false;
      case '--verify':
        verify = true;
      case '--tolerance':
        tolerance = args[++i];
      case '--harness':
        harness = args[++i];
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      default:
        inputs.add(args[i]);
    }
  }
  if (inputs.isEmpty || out == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  if (verify) {
    if (inputs.length != 1) {
      stderr.writeln('--verify currently accepts a single input page');
      exitCode = 64;
      return;
    }
    final emitterRoot = File.fromUri(Isolate.resolvePackageUriSync(Uri.parse('package:h2f/h2f.dart'))!).parent.parent;
    final checkArgs = [
      'run',
      '${emitterRoot.path}/bin/check_convert.dart',
      inputs.single,
      '-o',
      out,
      '--tolerance',
      tolerance,
      if (fillFrame) '--fill-frame' else '--no-fill-frame',
      if (states) '--states' else '--no-states',
      if (splitStyles) '--split-styles' else '--inline-styles',
      if (siteRoot != null) ...['--site-root', siteRoot],
      if (fontsDir != null) ...['--fonts-dir', fontsDir],
      if (harness != null) ...['--harness', harness],
    ];
    final proc = await Process.start(Platform.resolvedExecutable, checkArgs, workingDirectory: emitterRoot.path);
    await stdout.addStream(proc.stdout);
    await stderr.addStream(proc.stderr);
    exitCode = await proc.exitCode;
    return;
  }
  final watch = Stopwatch()..start();
  final tmp = Directory.systemTemp.createTempSync('h2f_convert_');
  try {
    final emitter = File.fromUri(Isolate.resolvePackageUriSync(Uri.parse('package:h2f/h2f.dart'))!).parent.parent;
    // The reader beside the emitter (h2f/reader), where its packages are in.
    final sibling = '${emitter.parent.path}/reader';
    reader ??= Directory('$sibling/node_modules').existsSync() ? '$sibling/src/cli.ts' : null;
    final jsons = await _pageJsons(inputs, reader, viewport, siteRoot, fontsDir, tmp);
    if (jsons == null) {
      exitCode = 65;
      return;
    }
    final pages = [
      for (final (i, json) in jsons.indexed) Page.read(json, source: json.startsWith(tmp.path) ? inputs[i] : null),
    ];
    final read = watch.elapsedMilliseconds;
    final c = writePackage(
      pages,
      out,
      name: name,
      cssBoxPath: cssBoxPath,
      options: Options(
        states: states,
        plain: !referenceOnly,
        referenceOnly: referenceOnly,
        fillFrame: fillFrame,
        sourceShapeOnly: sourceShapeOnly,
        splitStyles: splitStyles,
        splitSections: splitSections,
        webLinks: webLinks,
        foldRepeats: foldRepeats,
      ),
    );
    if (platforms != null) {
      final savedMain = File('$out/example/lib/main.dart').readAsStringSync();
      final savedPubspec = File('$out/example/pubspec.yaml').readAsStringSync();
      final r = await Process.run(_flutter, [
        'create',
        '--no-pub',
        '--platforms=$platforms',
        '--project-name',
        '${c.name}_preview',
        '.',
      ], workingDirectory: '$out/example');
      if (r.exitCode != 0) stderr.writeln('flutter create: ${r.stderr}');
      // flutter create's own main.dart, pubspec and test give way to the preview's.
      File('$out/example/lib/main.dart').writeAsStringSync(savedMain);
      File('$out/example/pubspec.yaml').writeAsStringSync(savedPubspec);
      final t = File('$out/example/test/widget_test.dart');
      if (t.existsSync()) t.deleteSync();
    }
    stdout.writeln(
      'package:${c.name} in $out: ${c.emitted.emitters.length} screens, ${c.fonts} font files, '
      '${c.pictures} pictures; read $read ms, written ${watch.elapsedMilliseconds - read} ms',
    );
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

/// The page.json of each input, in order: itself, the one in a folder, or
/// what the source reader writes for an HTML file. Null where one is
/// missing, said on stderr.
Future<List<String>?> _pageJsons(
  List<String> inputs,
  String? reader,
  String? viewport,
  String? siteRoot,
  String? fontsDir,
  Directory tmp,
) async {
  final jsons = <String?>[];
  final html = <int, String>{}; // input's index: its id
  final ids = <String>{};
  for (final (i, input) in inputs.indexed) {
    if (input.endsWith('.json')) {
      jsons.add(input);
    } else if (FileSystemEntity.isDirectorySync(input)) {
      final p = '$input/page.json';
      if (!File(p).existsSync()) {
        stderr.writeln('$input: no page.json in it');
        return null;
      }
      jsons.add(p);
    } else if (RegExp(r'\.html?$').hasMatch(input)) {
      html[i] = '';
      jsons.add(null);
    } else {
      stderr.writeln('$input: an HTML file, a page.json or a folder holding one');
      return null;
    }
  }
  if (html.isEmpty) return jsons.cast<String>();
  // A page's id (its screen's name) is the file's name without .html; its
  // folder's where that is index.html or another input's name too
  // (bench-raw's <id>/screen.html).
  String stem(String path) => File(path).uri.pathSegments.last.replaceAll(RegExp(r'\.html?$'), '');
  String folder(String path) => File(path).absolute.parent.uri.pathSegments.where((s) => s.isNotEmpty).last;
  final stems = [for (final i in html.keys) stem(inputs[i])];
  for (final i in html.keys) {
    final s = stem(inputs[i]);
    final base = s == 'index' || stems.where((t) => t == s).length > 1 ? folder(inputs[i]) : s;
    var id = base;
    for (var n = 2; !ids.add(id); n++) {
      id = '${base}_$n';
    }
    html[i] = id;
  }
  if (reader == null) {
    stderr.writeln(
      '${inputs[html.keys.first]}: the source reader is not set (--reader, H2F_READER, or bun install in h2f/reader)',
    );
    return null;
  }
  final rawList = File('${tmp.path}/pages_raw.txt')
    ..writeAsStringSync([
      for (final e in html.entries)
        '${e.value}\t${File(inputs[e.key]).absolute.path}${siteRoot != null ? '\t${Directory(siteRoot).absolute.path}' : ''}\n',
    ].join());
  final listPath = rawList.path;
  final dir = '${tmp.path}/read';
  final command = _command(reader);
  final r = await Process.run(command.first, [
    ...command.skip(1),
    '--pages',
    listPath,
    '-o',
    dir,
    // Beside the pages' folders, where Page.read looks for them.
    '--pics',
    '$dir/pics',
    if (viewport != null) ...['--viewport', viewport],
    if (siteRoot != null) ...['--site-root', siteRoot],
    if (fontsDir != null) ...['--fonts-dir', fontsDir],
  ]);
  stderr.write(r.stderr);
  var missing = false, messages = 0;
  for (final MapEntry(key: i, value: id) in html.entries) {
    final json = '$dir/$id/page.json';
    if (!File(json).existsSync()) {
      stderr.writeln('${inputs[i]}: the reader wrote no page.json (exit ${r.exitCode})');
      missing = true;
      continue;
    }
    jsons[i] = json;
    final m = File('$dir/$id/messages.json');
    if (m.existsSync()) {
      for (final e in jsonDecode(m.readAsStringSync()) as List) {
        stderr.writeln('${(e as Map)['at']}: warning: ${e['what']}');
        messages++;
      }
    }
  }
  if (messages > 0) stderr.writeln('$messages reader warnings: what the reader could not read as Chrome does');
  return missing ? null : jsons.cast<String>();
}

/// The reader as a command: a TypeScript file runs with bun, another file
/// as it is, else the words of a command line.
List<String> _command(String reader) {
  if (File(reader).existsSync()) return reader.endsWith('.ts') ? ['bun', reader] : [reader];
  return reader.split(' ').where((p) => p.isNotEmpty).toList();
}

const _usage =
    'dart run h2f:h2f convert <page.html | page.json | folder>... -o <dir> '
    '[--name <package>] [--reader <command>] [--viewport WxH] [--site-root <dir>] '
    '[--fonts-dir <dir>] [--inline-styles | --split-styles] [--split-sections] '
    '[--no-web-links] [--app-scaffold] '
    '[--css-box <path>] [--platforms <list>] [--no-states] [--fill-frame | --no-fill-frame] '
    '[--verify [--tolerance 0.5] [--harness <dir>]] [--legacy]';
