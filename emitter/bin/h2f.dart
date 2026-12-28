/// `dart run h2f:h2f convert <html | css | page.json | dir>... -o <dir> [options]`
///
/// Converts plain HTML/CSS files, static-site folders, or pre-resolved
/// `page.json` outputs into an importable Flutter package in `<dir>`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:h2f/h2f.dart';

const _version = '0.1.0';
const _defaultReaderTimeoutSeconds = 120;

Duration _readerTimeout() {
  final raw = Platform.environment['H2F_TIMEOUT_SECONDS'];
  final parsed = raw == null ? null : int.tryParse(raw.trim());
  return Duration(seconds: (parsed != null && parsed > 0) ? parsed : _defaultReaderTimeoutSeconds);
}

Future<({int exitCode, String stdout, String stderr, bool timedOut})> _runProcessWithTimeout(
  String executable,
  List<String> args,
  Duration timeout,
) async {
  final proc = await Process.start(executable, args);
  final outFuture = proc.stdout.transform(utf8.decoder).join();
  final errFuture = proc.stderr.transform(utf8.decoder).join();
  try {
    final code = await proc.exitCode.timeout(timeout);
    final results = await Future.wait([outFuture, errFuture]);
    return (exitCode: code, stdout: results[0], stderr: results[1], timedOut: false);
  } on TimeoutException {
    proc.kill(ProcessSignal.sigkill);
    await proc.exitCode.catchError((_) => -9);
    final results = await Future.wait([
      outFuture.catchError((_) => ''),
      errFuture.catchError((_) => ''),
    ]);
    return (exitCode: 124, stdout: results[0], stderr: results[1], timedOut: true);
  }
}

String get _flutter {
  final env = Platform.environment['H2F_FLUTTER'];
  if (env != null && env.isNotEmpty) return env;
  final sibling = '${File(Platform.resolvedExecutable).parent.path}/flutter';
  return File(sibling).existsSync() ? sibling : 'flutter';
}

/// Resolves the `emitter/` directory when running from a Dart source checkout
/// (`dart run`), or returns null when running from a compiled AOT executable.
Directory? _resolveEmitterRoot() {
  try {
    final uri = Isolate.resolvePackageUriSync(Uri.parse('package:h2f/h2f.dart'));
    if (uri != null && uri.scheme == 'file') {
      final root = File.fromUri(uri).parent.parent;
      if (root.existsSync()) return root;
    }
  } catch (_) {}
  return null;
}

/// Discovers the HTML/CSS reader executable in priority order:
/// 1. Explicit `--reader` flag or `H2F_READER` environment variable.
/// 2. Sibling compiled `h2f-reader` binary next to this executable (including
///    following symlinks, e.g. `/usr/local/bin/h2f -> .../libexec/h2f/h2f`,
///    and checking `../libexec/h2f/h2f-reader`).
/// 3. `h2f-reader` on `PATH`.
/// 4. Source checkout fallback (`../reader/src/cli.ts` beside `emitter/`).
String? _resolveReaderBinary(String? explicit) {
  if (explicit != null && explicit.trim().isNotEmpty) return explicit.trim();
  final binName = Platform.isWindows ? 'h2f-reader.exe' : 'h2f-reader';
  final sep = Platform.pathSeparator;
  final dirs = <String>[];
  void addDir(String path) {
    if (!dirs.contains(path)) dirs.add(path);
  }

  final rawExe = File(Platform.resolvedExecutable);
  addDir(rawExe.parent.path);
  addDir('${rawExe.parent.parent.path}${sep}libexec${sep}h2f');
  try {
    final realExe = File(rawExe.resolveSymbolicLinksSync());
    addDir(realExe.parent.path);
    addDir('${realExe.parent.parent.path}${sep}libexec${sep}h2f');
  } catch (_) {}

  for (final d in dirs) {
    final candidate = '$d$sep$binName';
    if (File(candidate).existsSync()) return candidate;
  }

  final pathEnv = Platform.environment['PATH'];
  if (pathEnv != null && pathEnv.isNotEmpty) {
    final pathSep = Platform.isWindows ? ';' : ':';
    for (final entry in pathEnv.split(pathSep)) {
      if (entry.isEmpty) continue;
      final candidate = '$entry$sep$binName';
      if (File(candidate).existsSync()) return candidate;
    }
  }

  final emitter = _resolveEmitterRoot();
  if (emitter != null) {
    final sibling = '${emitter.parent.path}${sep}reader';
    if (Directory('$sibling${sep}node_modules').existsSync()) {
      return '$sibling${sep}src${sep}cli.ts';
    }
  }
  return null;
}

const _alwaysSkipDirs = {
  '.git',
  '.hg',
  '.svn',
  'node_modules',
  '.dart_tool',
  '.next',
  '.nuxt',
  '.svelte-kit',
  '.cache',
  'vendor',
};

const _buildSkipDirs = {'dist', 'build', 'out', 'target'};

final _htmlExt = RegExp(r'\.html?$', caseSensitive: false);
final _jsxExt = RegExp(r'\.(?:jsx|tsx)$', caseSensitive: false);
final _pageExt = RegExp(r'\.(?:html?|jsx|tsx)$', caseSensitive: false);
final _cssExt = RegExp(r'\.css$', caseSensitive: false);
final _jsonExt = RegExp(r'\.json$', caseSensitive: false);
final _viewportRx = RegExp(r'^(\d+)x(\d+)$');

class _InputJob {
  _InputJob.json(this.path)
    : isHtml = false,
      rootDir = null,
      explicitDirRoot = false,
      sourcePath = null;

  _InputJob.html(this.path, {this.rootDir, this.explicitDirRoot = false})
    : isHtml = true,
      sourcePath = path;

  final String path;
  final bool isHtml;
  final String? rootDir;
  final bool explicitDirRoot;
  final String? sourcePath;
  String? id;
  String? siteRoot;
  String? jsonPath;
}

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  if (args.first == '-h' || args.first == '--help') {
    stdout.writeln(_usage);
    return;
  }
  if (args.first == '-V' || args.first == '--version') {
    stdout.writeln('h2f $_version');
    return;
  }
  if (args.first != 'convert') {
    stderr.writeln('unknown command: ${args.first}\n\n$_usage');
    exitCode = 64;
    return;
  }

  final rawInputs = <String>[];
  String? out,
      name,
      reader = Platform.environment['H2F_READER'],
      cssBoxPath,
      platforms,
      viewport,
      widths,
      siteRoot,
      fontsDir,
      harness;
  var states = true,
      tailwind = true,
      htmlOnly = false,
      referenceOnly = false,
      fillFrame = true,
      sourceShapeOnly = true,
      splitStyles = true,
      splitSections = false,
      webLinks = true,
      foldRepeats = true,
      strict = false,
      verifyIr = true,
      strictVerify = false,
      verify = false;
  var layout = PackageLayout.flat;
  LayoutPolicy? layoutPolicy;
  var tolerance = '0.5';

  var endOpts = false;
  for (var i = 1; i < args.length; i++) {
    final arg = args[i];
    if (endOpts) {
      rawInputs.add(arg);
      continue;
    }
    if (arg == '--') {
      endOpts = true;
      continue;
    }
    String? needVal() {
      if (i + 1 >= args.length) {
        stderr.writeln('$arg: missing value');
        exitCode = 64;
        return null;
      }
      return args[++i];
    }

    switch (arg) {
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      case '-o' || '--out':
        out = needVal();
        if (out == null) return;
      case '--name':
        name = needVal();
        if (name == null) return;
      case '--viewport':
        viewport = needVal();
        if (viewport == null) return;
      case '--widths':
        widths = needVal();
        if (widths == null) return;
      case '--site-root':
        siteRoot = needVal();
        if (siteRoot == null) return;
      case '--fonts-dir':
        fontsDir = needVal();
        if (fontsDir == null) return;
      case '--platforms':
        platforms = needVal();
        if (platforms == null) return;
      case '--layout':
        final rawLayout = needVal();
        if (rawLayout == null) return;
        switch (rawLayout) {
          case 'flat':
            layout = PackageLayout.flat;
          case 'modular':
            layout = PackageLayout.modular;
          default:
            stderr.writeln('--layout expects "flat" or "modular" (got "$rawLayout")');
            exitCode = 64;
            return;
        }
      case '--layout-policy':
        final rawPolicy = needVal();
        if (rawPolicy == null) return;
        final parsedPolicy = LayoutPolicy.values.asNameMap()[rawPolicy];
        if (parsedPolicy == null) {
          stderr.writeln(
            '--layout-policy expects one of ${LayoutPolicy.values.map((p) => p.name).join(', ')} (got "$rawPolicy")',
          );
          exitCode = 64;
          return;
        }
        layoutPolicy = parsedPolicy;
      case '--no-states':
        states = false;
      case '--no-tailwind':
        tailwind = false;
      case '--html-only':
        htmlOnly = true;
      case '--no-web-links':
        webLinks = false;
      case '--strict':
        strict = true;
      // Advanced & legacy/compatibility aliases (accepted silently; omitted from public --help).
      case '--reader':
        reader = needVal();
        if (reader == null) return;
      case '--css-box':
        cssBoxPath = needVal();
        if (cssBoxPath == null) return;
      case '--inline-styles':
        splitStyles = false;
      case '--split-styles':
        splitStyles = true;
      case '--split-sections':
        splitSections = true;
      case '--no-split-sections':
        splitSections = false;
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
      case '--no-verify-ir':
        verifyIr = false;
      case '--strict-verify':
        strictVerify = true;
      case '--verify':
        verify = true;
      case '--tolerance':
        final v = needVal();
        if (v == null) return;
        tolerance = v;
      case '--harness':
        harness = needVal();
        if (harness == null) return;
      default:
        if (arg.startsWith('-') && arg != '-') {
          stderr.writeln('unknown option: $arg\n\n$_usage');
          exitCode = 64;
          return;
        }
        rawInputs.add(arg);
    }
  }

  if (rawInputs.isEmpty || out == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  if (viewport != null) {
    final m = _viewportRx.firstMatch(viewport);
    if (m == null || int.parse(m.group(1)!) <= 0 || int.parse(m.group(2)!) <= 0) {
      stderr.writeln('--viewport expects WxH with positive integers (got "$viewport")');
      exitCode = 64;
      return;
    }
  }
  if (widths != null) {
    final parts = widths.split(',');
    final ok = parts.isNotEmpty && parts.every((p) {
      final n = num.tryParse(p.trim());
      return n != null && n.isFinite && n > 0;
    });
    if (!ok) {
      stderr.writeln('--widths expects positive comma-separated numbers (got "$widths")');
      exitCode = 64;
      return;
    }
  }
  if (siteRoot != null && !Directory(siteRoot).existsSync()) {
    stderr.writeln('--site-root does not exist: $siteRoot');
    exitCode = 64;
    return;
  }
  if (fontsDir != null && !Directory(fontsDir).existsSync()) {
    stderr.writeln('--fonts-dir does not exist: $fontsDir');
    exitCode = 64;
    return;
  }

  if (verify) {
    if (rawInputs.length != 1) {
      stderr.writeln('--verify currently accepts a single input page');
      exitCode = 64;
      return;
    }
    final emitterRoot = _resolveEmitterRoot();
    if (emitterRoot == null) {
      stderr.writeln('--verify requires an h2f source checkout (`dart run bin/h2f.dart convert --verify ...`)');
      exitCode = 64;
      return;
    }
    final checkArgs = buildVerifyCheckArgs(
      emitterRootPath: emitterRoot.path,
      input: rawInputs.single,
      out: out,
      tolerance: tolerance,
      viewport: viewport,
      widths: widths,
      tailwind: tailwind,
      fillFrame: fillFrame,
      states: states,
      splitStyles: splitStyles,
      siteRoot: siteRoot,
      fontsDir: fontsDir,
      harness: harness,
    );
    final dartBin = RegExp(r'(^|[\\/])dart(\.exe)?$').hasMatch(Platform.resolvedExecutable)
        ? Platform.resolvedExecutable
        : 'dart';
    final proc = await Process.start(dartBin, checkArgs, workingDirectory: emitterRoot.path);
    await stdout.addStream(proc.stdout);
    await stderr.addStream(proc.stderr);
    exitCode = await proc.exitCode;
    return;
  }

  reader = _resolveReaderBinary(reader);
  final discovered = await _discoverInputs(
    rawInputs,
    out,
    siteRoot: siteRoot,
    htmlOnly: htmlOnly,
    reader: reader,
  );
  if (discovered == null) {
    exitCode = 64;
    return;
  }
  final jobs = discovered.jobs;
  final extraCss = discovered.extraCss;
  final htmlJobs = [for (final j in jobs) if (j.isHtml) j];
  if (jobs.isEmpty) {
    if (extraCss.isNotEmpty) {
      stderr.writeln('CSS files must be passed alongside at least one HTML file or directory');
    } else {
      stderr.writeln('no convertible inputs found');
    }
    exitCode = 64;
    return;
  }
  if (extraCss.isNotEmpty && htmlJobs.isEmpty) {
    stderr.writeln('warning: extra CSS files are ignored when all inputs are pre-resolved page.json files');
  }
  if (!_assignSiteRoots(htmlJobs, siteRoot)) {
    exitCode = 64;
    return;
  }
  _assignHtmlIds(htmlJobs);

  final watch = Stopwatch()..start();
  final tmp = Directory.systemTemp.createTempSync('h2f_convert_');
  try {
    final readerExit = await _resolveHtmlJobs(
      htmlJobs,
      extraCss: extraCss,
      reader: reader,
      viewport: viewport,
      widths: widths,
      states: states,
      tailwind: tailwind,
      fontsDir: fontsDir,
      tmp: tmp,
    );
    if (readerExit != 0) {
      exitCode = readerExit;
      return;
    }
    final pages = [
      for (final j in jobs) Page.read(j.jsonPath ?? j.path, source: j.sourcePath),
    ];
    final read = watch.elapsedMilliseconds;
    final Converted c;
    try {
      Converted build() => writePackage(
        pages,
        out!,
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
          verifyIr: verifyIr || strictVerify,
          layout: layout,
          layoutPolicy: layoutPolicy,
        ),
      );
      c = strictVerify ? withStrictIrVerification(build) : build();
    } on ArgumentError catch (e) {
      stderr.writeln(e.message ?? e.toString());
      exitCode = 64;
      return;
    } on StateError catch (e) {
      stderr.writeln(e.message);
      exitCode = 64;
      return;
    }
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
      // Always restore the preview app's main.dart and pubspec.yaml.
      File('$out/example/lib/main.dart').writeAsStringSync(savedMain);
      File('$out/example/pubspec.yaml').writeAsStringSync(savedPubspec);
      if (r.exitCode != 0) {
        stderr.writeln('flutter create failed (exit ${r.exitCode}): ${r.stderr}');
        exitCode = r.exitCode;
        return;
      }
      final t = File('$out/example/test/widget_test.dart');
      if (t.existsSync()) t.deleteSync();
    }
    stdout.writeln(
      'package:${c.name} in $out: ${c.emitted.emitters.length} screens, ${c.fonts} font files, '
      '${c.pictures} pictures; read $read ms, written ${watch.elapsedMilliseconds - read} ms',
    );
    final allGaps = <String, int>{};
    for (final e in c.emitted.emitters) {
      for (final g in e.stats.gaps.entries) {
        allGaps[g.key] = (allGaps[g.key] ?? 0) + g.value;
      }
    }
    if (allGaps.isNotEmpty) {
      final sorted = allGaps.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final summary = sorted.take(12).map((e) => '${e.key} (${e.value})').join(', ');
      final more = sorted.length > 12 ? ' (+${sorted.length - 12} more)' : '';
      stderr.writeln('diagnostics: ${allGaps.length} lowering gap kind(s): $summary$more');
      if (strict) {
        exitCode = 2;
      }
    }
  } finally {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  }
}

String _resolveCallerPath(String p, {String? baseDir}) {
  final file = File(p);
  final raw = file.isAbsolute || baseDir == null ? file.absolute.path : '$baseDir${Platform.pathSeparator}$p';
  return Uri.file(raw).normalizePath().toFilePath(windows: Platform.isWindows);
}

List<String> buildVerifyCheckArgs({
  required String emitterRootPath,
  required String input,
  required String out,
  required String tolerance,
  String? viewport,
  String? widths,
  bool tailwind = true,
  bool fillFrame = true,
  bool states = true,
  bool splitStyles = true,
  String? siteRoot,
  String? fontsDir,
  String? harness,
  String? callerCwd,
}) {
  final absInput = _resolveCallerPath(input, baseDir: callerCwd);
  final absOut = _resolveCallerPath(out, baseDir: callerCwd);
  final absSiteRoot = siteRoot != null ? _resolveCallerPath(siteRoot, baseDir: callerCwd) : null;
  final absFontsDir = fontsDir != null ? _resolveCallerPath(fontsDir, baseDir: callerCwd) : null;
  final absHarness = harness != null ? _resolveCallerPath(harness, baseDir: callerCwd) : null;
  return [
    'run',
    '$emitterRootPath/bin/check_convert.dart',
    absInput,
    '-o',
    absOut,
    '--tolerance',
    tolerance,
    if (viewport != null) ...['--viewport', viewport],
    if (widths != null) ...['--widths', widths],
    if (!tailwind) '--no-tailwind',
    if (fillFrame) '--fill-frame' else '--no-fill-frame',
    if (states) '--states' else '--no-states',
    if (splitStyles) '--split-styles' else '--inline-styles',
    if (absSiteRoot != null) ...['--site-root', absSiteRoot],
    if (absFontsDir != null) ...['--fonts-dir', absFontsDir],
    if (absHarness != null) ...['--harness', absHarness],
  ];
}

String _canonicalPath(String p) {
  final abs = File(p).absolute.path;
  try {
    return File(abs).resolveSymbolicLinksSync();
  } catch (_) {
    try {
      return Directory(abs).resolveSymbolicLinksSync();
    } catch (_) {
      return Uri.file(abs).normalizePath().toFilePath(windows: Platform.isWindows);
    }
  }
}

bool _isInsideDir(String child, String dir) {
  final sep = Platform.pathSeparator;
  final cleanDir = dir.endsWith(sep) && dir.length > 1 ? dir.substring(0, dir.length - 1) : dir;
  return child == cleanDir || child.startsWith('$cleanDir$sep');
}

Future<({List<_InputJob> jobs, List<String> extraCss})?> _discoverInputs(
  List<String> rawInputs,
  String outDir, {
  String? siteRoot,
  bool htmlOnly = false,
  String? reader,
}) async {
  final jobs = <_InputJob>[];
  final extraCss = <String>[];
  final seenJobs = <String>{};
  final seenCss = <String>{};
  final outReal = _canonicalPath(outDir);
  final explicitRootReal = siteRoot != null ? _canonicalPath(siteRoot) : null;

  for (final input in rawInputs) {
    final type = FileSystemEntity.typeSync(input, followLinks: true);
    if (type == FileSystemEntityType.notFound) {
      stderr.writeln('$input: file or directory not found');
      return null;
    }
    if (type == FileSystemEntityType.directory) {
      final dirReal = _canonicalPath(input);
      if (FileSystemEntity.typeSync(dirReal, followLinks: false) != FileSystemEntityType.directory) {
        stderr.writeln('$input: not a directory');
        return null;
      }
      final confineRoot = explicitRootReal ?? dirReal;
      if (!_isInsideDir(dirReal, confineRoot)) {
        stderr.writeln('$input: outside --site-root $confineRoot');
        return null;
      }
      // Preserve JSON-folder precedence unless `--html-only` explicitly restricts discovery to HTML sources.
      final jsonFile = File('$dirReal${Platform.pathSeparator}page.json');
      if (!htmlOnly && jsonFile.existsSync()) {
        final realJson = _canonicalPath(jsonFile.path);
        if (FileSystemEntity.typeSync(realJson, followLinks: false) != FileSystemEntityType.file ||
            !_isInsideDir(realJson, confineRoot)) {
          stderr.writeln('${jsonFile.path}: resolves outside $confineRoot');
          return null;
        }
        if (seenJobs.add(realJson)) jobs.add(_InputJob.json(realJson));
        continue;
      }
      final found = <String>[];
      final visited = <String>{};
      String? confinementError;
      void scan(Directory dir, {required bool isRoot}) {
        if (confinementError != null) return;
        final real = _canonicalPath(dir.path);
        if (FileSystemEntity.typeSync(real, followLinks: false) != FileSystemEntityType.directory) return;
        if (!isRoot && (!_isInsideDir(real, dirReal) || !_isInsideDir(real, confineRoot))) {
          confinementError = '${dir.path}: resolves outside $confineRoot';
          return;
        }
        if (!visited.add(real)) return;
        if (!isRoot && _isInsideDir(real, outReal)) return;
        List<FileSystemEntity> entries;
        try {
          entries = dir.listSync(followLinks: false);
        } on FileSystemException {
          return;
        }
        final htmlHere = <File>[];
        final subDirs = <Directory>[];
        for (final e in entries) {
          final base = e.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
          if (base.isEmpty) continue;
          final eType = FileSystemEntity.typeSync(e.path, followLinks: true);
          if (eType == FileSystemEntityType.directory) {
            if (_alwaysSkipDirs.contains(base) || _buildSkipDirs.contains(base)) continue;
            final subReal = _canonicalPath(e.path);
            // Skip symlinked directories escaping the scanned directory or site root
            // without walking into them or reading outside files.
            if (!_isInsideDir(subReal, dirReal) || !_isInsideDir(subReal, confineRoot)) {
              continue;
            }
            subDirs.add(Directory(subReal));
          } else if (eType == FileSystemEntityType.file &&
              (_htmlExt.hasMatch(base) || (!htmlOnly && _jsxExt.hasMatch(base)))) {
            final fileReal = _canonicalPath(e.path);
            if (FileSystemEntity.typeSync(fileReal, followLinks: false) != FileSystemEntityType.file ||
                !_isInsideDir(fileReal, dirReal) ||
                !_isInsideDir(fileReal, confineRoot)) {
              confinementError = '${e.path}: resolves outside $confineRoot';
              return;
            }
            // Enforce extension filtering against the canonical target too so an
            // in-root symlink like `fallback.html -> client.tsx` is skipped under --html-only.
            if (htmlOnly && !_htmlExt.hasMatch(fileReal)) continue;
            if (!htmlOnly && !_htmlExt.hasMatch(fileReal) && !_jsxExt.hasMatch(fileReal)) continue;
            htmlHere.add(File(fileReal));
          }
        }
        htmlHere.sort((a, b) {
          final na = a.uri.pathSegments.last.toLowerCase();
          final nb = b.uri.pathSegments.last.toLowerCase();
          final ia = na == 'index.html' || na == 'index.htm' || na == 'index.tsx' || na == 'index.jsx';
          final ib = nb == 'index.html' || nb == 'index.htm' || nb == 'index.tsx' || nb == 'index.jsx';
          if (ia != ib) return ia ? -1 : 1;
          return na.compareTo(nb);
        });
        subDirs.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
        for (final f in htmlHere) {
          final rf = f.path;
          if (_isInsideDir(rf, outReal)) continue;
          found.add(rf);
        }
        for (final d in subDirs) {
          scan(d, isRoot: false);
          if (confinementError != null) return;
        }
      }

      scan(Directory(dirReal), isRoot: true);
      if (confinementError != null) {
        stderr.writeln(confinementError);
        return null;
      }
      // When scanning a directory containing Pure UI-JSX files, delegate to the
      // reader's Babel runtime import/re-export graph to skip imported helper
      // modules (including through `.ts`/`.js` barrels) and diagnose cycles.
      final importedHelpers = <String>{};
      final jsxFound = [for (final rf in found) if (_jsxExt.hasMatch(rf)) rf];
      if (jsxFound.isNotEmpty) {
        if (reader == null) {
          stderr.writeln(
            '${jsxFound.first}: HTML/CSS reader not found (place h2f-reader beside h2f or on PATH, run `bun install` in h2f/reader, or set H2F_READER)',
          );
          return null;
        }
        final command = _command(reader);
        final timeout = _readerTimeout();
        final r = await _runProcessWithTimeout(command.first, [
          ...command.skip(1),
          '--jsx-roots',
          '--site-root',
          confineRoot,
          ...jsxFound,
        ], timeout);
        if (r.timedOut) {
          stderr.writeln('$input: JSX root discovery timed out after ${timeout.inSeconds}s');
          return null;
        }
        if (r.exitCode != 0) {
          stderr.write(r.stderr);
          return null;
        }
        try {
          final parsed = jsonDecode(r.stdout) as Map<String, dynamic>;
          for (final h in (parsed['helpers'] as List<dynamic>? ?? const [])) {
            importedHelpers.add(_canonicalPath(h as String));
          }
        } catch (e) {
          stderr.writeln('$input: failed to parse JSX root discovery output: $e');
          return null;
        }
      }
      final filtered = [for (final rf in found) if (!importedHelpers.contains(rf)) rf];
      if (filtered.isEmpty) {
        stderr.writeln('$input: no page.json, .html${htmlOnly ? '' : ', or .jsx/.tsx'} files found');
        return null;
      }
      for (final rf in filtered) {
        if (seenJobs.add(rf)) jobs.add(_InputJob.html(rf, rootDir: dirReal, explicitDirRoot: true));
      }
      continue;
    }

    final realFile = _canonicalPath(input);
    if (FileSystemEntity.typeSync(realFile, followLinks: false) != FileSystemEntityType.file) {
      stderr.writeln('$input: not a regular file');
      return null;
    }
    if (explicitRootReal != null &&
        (_htmlExt.hasMatch(realFile) || _jsxExt.hasMatch(realFile)) &&
        !_isInsideDir(realFile, explicitRootReal)) {
      stderr.writeln('$realFile: outside --site-root $explicitRootReal');
      return null;
    }
    if (_jsonExt.hasMatch(realFile)) {
      if (seenJobs.add(realFile)) jobs.add(_InputJob.json(realFile));
    } else if (_cssExt.hasMatch(realFile)) {
      if (seenCss.add(realFile)) extraCss.add(realFile);
    } else if (_htmlExt.hasMatch(realFile) || _jsxExt.hasMatch(realFile)) {
      if (seenJobs.add(realFile)) jobs.add(_InputJob.html(realFile));
    } else {
      stderr.writeln('$input: expected an .html/.htm, .jsx/.tsx, .css, page.json, or directory');
      return null;
    }
  }
  return (jobs: jobs, extraCss: extraCss);
}

/// Assigns a bounded `siteRoot` to each HTML job:
/// 1. Explicit `--site-root` (every HTML input must lie inside it).
/// 2. Explicit directory input root (for pages discovered from a directory).
/// 3. For loose HTML files: the shallowest parent directory of any explicitly
///    passed loose HTML file that contains this file (never widening above an
///    explicitly passed input's own directory).
bool _assignSiteRoots(List<_InputJob> htmlJobs, String? explicitSiteRoot) {
  if (htmlJobs.isEmpty) return true;
  if (explicitSiteRoot != null) {
    final rootReal = _canonicalPath(explicitSiteRoot);
    for (final j in htmlJobs) {
      if (!_isInsideDir(j.path, rootReal)) {
        stderr.writeln('${j.path}: outside --site-root $rootReal');
        return false;
      }
      j.siteRoot = rootReal;
    }
    return true;
  }
  final looseParents = <String>[
    for (final j in htmlJobs)
      if (!j.explicitDirRoot) _canonicalPath(File(j.path).parent.path),
  ]..sort((a, b) => a.length.compareTo(b.length));
  for (final j in htmlJobs) {
    if (j.explicitDirRoot && j.rootDir != null) {
      j.siteRoot = j.rootDir;
      continue;
    }
    final ownParent = _canonicalPath(File(j.path).parent.path);
    String chosen = ownParent;
    for (final candidate in looseParents) {
      if (_isInsideDir(j.path, candidate)) {
        chosen = candidate;
        break;
      }
    }
    j.siteRoot = chosen;
  }
  return true;
}

String _sanitizeId(String raw) {
  var s = raw
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^[_-]+|[_-]+$'), '');
  if (s.isEmpty || s == '.' || s == '..') s = 'page';
  if (s.toLowerCase() == 'pics') s = 'pics_page';
  return s;
}

List<String> _relSegments(String filePath, String? rootDir) {
  final sep = Platform.pathSeparator;
  if (rootDir != null && _isInsideDir(filePath, rootDir)) {
    final prefix = rootDir.endsWith(sep) ? rootDir : '$rootDir$sep';
    final rel = filePath.startsWith(prefix) ? filePath.substring(prefix.length) : filePath;
    final parts = rel.split(sep).where((p) => p.isNotEmpty).toList();
    if (parts.isNotEmpty) return parts;
  }
  final segs = File(filePath).uri.pathSegments.where((s) => s.isNotEmpty).toList();
  return segs;
}

void _assignHtmlIds(List<_InputJob> htmlJobs) {
  if (htmlJobs.isEmpty) return;

  final stems = <String>[];
  final dirSegs = <List<String>>[];
  for (final j in htmlJobs) {
    final segs = _relSegments(j.path, j.rootDir ?? j.siteRoot);
    final file = segs.isNotEmpty ? segs.last : 'page.html';
    stems.add(file.replaceAll(_pageExt, ''));
    final dirs = segs.length > 1 ? segs.sublist(0, segs.length - 1) : const <String>[];
    dirSegs.add(dirs);
  }

  final stemCounts = <String, int>{};
  for (final s in stems) {
    final k = s.toLowerCase();
    stemCounts[k] = (stemCounts[k] ?? 0) + 1;
  }

  // Build clean human-readable base IDs before deduplication.
  final candidates = <String>[];
  for (var i = 0; i < htmlJobs.length; i++) {
    final j = htmlJobs[i];
    final stem = stems[i];
    final lowerStem = stem.toLowerCase();
    final dirs = dirSegs[i];
    if (lowerStem == 'index') {
      if (dirs.isNotEmpty) {
        candidates.add(dirs.join('_'));
      } else if (!j.explicitDirRoot) {
        final parentName = File(j.path).parent.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? 'index';
        candidates.add(parentName);
      } else {
        candidates.add('index');
      }
    } else if ((stemCounts[lowerStem] ?? 0) > 1) {
      if (dirs.isNotEmpty) {
        candidates.add(lowerStem == 'screen' ? dirs.join('_') : '${dirs.join('_')}_$stem');
      } else {
        final parentName = File(j.path).parent.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
        candidates.add(parentName != null && parentName.isNotEmpty
            ? (lowerStem == 'screen' ? parentName : '${parentName}_$stem')
            : stem);
      }
    } else {
      candidates.add(stem);
    }
  }

  final usedLowerIds = <String>{'pics'};
  final usedDartStems = <String>{};
  for (var i = 0; i < htmlJobs.length; i++) {
    final base = _sanitizeId(candidates[i]);
    var id = base;
    for (var n = 2; ; n++) {
      final low = id.toLowerCase();
      final dartStem = fileNameOf(id);
      if (!usedLowerIds.contains(low) && !usedDartStems.contains(dartStem)) {
        usedLowerIds.add(low);
        usedDartStems.add(dartStem);
        break;
      }
      id = '${base}_$n';
    }
    htmlJobs[i].id = id;
  }
}

Future<int> _resolveHtmlJobs(
  List<_InputJob> htmlJobs, {
  required List<String> extraCss,
  required String? reader,
  required String? viewport,
  required String? widths,
  required bool states,
  required bool tailwind,
  required String? fontsDir,
  required Directory tmp,
}) async {
  if (htmlJobs.isEmpty) return 0;
  if (reader == null) {
    stderr.writeln(
      '${htmlJobs.first.path}: HTML/CSS reader not found (place h2f-reader beside h2f or on PATH, run `bun install` in h2f/reader, or set H2F_READER)',
    );
    return 65;
  }
  final rawList = File('${tmp.path}/pages_raw.txt')
    ..writeAsStringSync([
      for (final j in htmlJobs) '${j.id}\t${j.path}\t${j.siteRoot}\n',
    ].join());
  final dir = '${tmp.path}/read';
  final command = _command(reader);
  final timeout = _readerTimeout();
  final r = await _runProcessWithTimeout(command.first, [
    ...command.skip(1),
    '--pages',
    rawList.path,
    '-o',
    dir,
    '--pics',
    '$dir/pics',
    if (viewport != null) ...['--viewport', viewport],
    if (widths != null) ...['--widths', widths],
    if (!states) '--no-states',
    if (!tailwind) '--no-tailwind',
    if (fontsDir != null) ...['--fonts-dir', fontsDir],
    for (final css in extraCss) ...['--extra-css', css],
  ], timeout);
  stderr.write(r.stderr);
  if (r.timedOut) {
    stderr.writeln('${htmlJobs.first.path}: reader timed out after ${timeout.inSeconds}s');
    return 124;
  }
  var missing = false, messages = 0;
  for (final j in htmlJobs) {
    final json = '$dir/${j.id}/page.json';
    if (!File(json).existsSync()) {
      stderr.writeln('${j.path}: the reader wrote no page.json (exit ${r.exitCode})');
      missing = true;
      continue;
    }
    j.jsonPath = json;
    final m = File('$dir/${j.id}/messages.json');
    if (m.existsSync()) {
      for (final e in jsonDecode(m.readAsStringSync()) as List) {
        stderr.writeln('${(e as Map)['at']}: warning: ${e['what']}');
        messages++;
      }
    }
  }
  if (messages > 0) stderr.writeln('$messages reader warnings: what the reader could not read as Chrome does');
  if (r.exitCode != 0) return r.exitCode;
  return missing ? 65 : 0;
}

/// The reader as a command: a TypeScript file runs with bun, another file
/// as it is, else the words of a command line.
List<String> _command(String reader) {
  if (File(reader).existsSync()) return reader.endsWith('.ts') ? ['bun', reader] : [reader];
  return reader.split(' ').where((p) => p.isNotEmpty).toList();
}

const _usage = '''
Usage: h2f convert <html | jsx | tsx | css | page.json | dir>... -o <dir> [options]

Inputs:
  <file.html>     HTML page (multiple files and nested folders supported)
  <file.jsx|tsx>  Pure UI-JSX/TSX screen or Paper snippet (zero-logic subset + Tailwind v4)
  <file.css>      Standalone stylesheet applied in order to HTML/JSX inputs
  <dir>           Directory of HTML or Pure UI-JSX pages (or a folder containing page.json)
  <page.json>     Pre-resolved page.json

Options:
  -o, --out <dir>         Output Flutter package directory (required)
      --name <pkg>        Dart package name (snake_case)
      --viewport <WxH>    Base viewport size (default: 390x844)
      --widths <W,W,...>  Sample widths for responsive media ranges (default: 390,768,1440)
      --site-root <dir>   Project root for resolving /... and ../ asset URLs
      --fonts-dir <dir>   Local font cache directory
      --no-verify-ir      Disable default output verification
      --strict-verify     Fail on the first invalid output (also H2F_VERIFY_IR=1)
      --no-states         Skip interactive CSS states (:hover, :checked, etc.)
      --no-tailwind       Disable in-process Tailwind CSS compilation for JSX/TSX inputs
      --html-only         Scan directories for .html/.htm files only (skip .jsx/.tsx)
      --no-web-links      Disable external URL launcher links
      --layout <mode>        Output layout: flat (default) or modular (theme/components/screens/runtime)
      --layout-policy <pol>  Layout policy: chromeExact (default) or responsive (also H2F_LAYOUT_POLICY)
      --platforms <list>     Generate preview app platforms via flutter create (e.g. web,macos)
  -V, --version           Print h2f version
  -h, --help              Show this help''';
