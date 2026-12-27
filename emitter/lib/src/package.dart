/// `h2f convert`: pages as an importable Flutter package.
///
/// ```
/// <out>/
///   pubspec.yaml            Flutter 3.47; css_box (^0.2.5) and flutter_svg
///   analysis_options.yaml
///   lib/<name>.dart         exports every screen
///   lib/src/<screen>.dart   one file a page, its own widgets in it
///   lib/src/tokens.dart     colours, styles and sizes the screens share
///   assets/fonts/           the faces the pages load, registered by family
///   assets/pictures/        the pictures they show
///   example/                a preview app: one screen at a time
/// ```
///
/// lib/, assets/ and test/ are written again on each conversion; what else is
/// in [out] (the preview's platform folders) is left. All of it is written
/// beside [out] first and moved in once whole, so a conversion that fails
/// leaves the package as it was.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../h2f.dart';
import 'code.dart' show str;
import 'defaults.dart' show stripDartStringsAndComments;
import 'fonts.dart' show systemFontsDir;
import 'layout_paths.dart';

/// What [writePackage] wrote.
class Converted {
  Converted(this.name, this.emitted, this.fonts, this.pictures);

  /// The package's name.
  final String name;
  final Emitted emitted;

  /// The font files and pictures copied into assets/.
  final int fonts, pictures;
}

/// Published `css_box` version constraint used when no local path override is given.
const cssBoxVersion = '^0.2.5';

/// [pages] as the Flutter package [name] in [out]. By default depends on
/// `css_box: ^0.2.5` from pub.dev; pass [cssBoxPath] to depend on a local
/// checkout instead, or [cssBox] to copy a local checkout into `packages/css_box`.
Converted writePackage(
  List<Page> pages,
  String out, {
  String? name,
  String? cssBox,
  String? cssBoxPath,
  Options options = const Options(splitStyles: true),
}) {
  final pkg = name == null ? packageNameOf(out) : _validatePackageName(name);
  _guardOutputDir(out, pages);
  final stage = _stagingDir(out);
  var stranded = false;
  try {
    final built = _buildPackage(pages, stage.path, pkg, cssBox: cssBox, cssBoxPath: cssBoxPath, options: options);
    try {
      _install(stage.path, out, [..._managed, if (cssBoxPath == null && cssBox != null) 'packages/css_box']);
    } on _RollbackError {
      stranded = true;
      rethrow;
    }
    final emitted = built.emitted;
    return Converted(
      pkg,
      Emitted(
        [for (final f in emitted.files) '$out${f.substring(stage.path.length)}'],
        emitted.emitters,
        emitted.manifest,
        emitted.pictureAssets,
        emitted.sources,
      ),
      built.fonts,
      built.pictures,
    );
  } finally {
    if (!stranded) stage.deleteSync(recursive: true);
  }
}

/// The paths of a package a conversion writes: each is replaced whole, or taken
/// away where the pages need it no more.
const _managed = [
  'lib',
  'assets',
  'test',
  'pubspec.yaml',
  'analysis_options.yaml',
  'h2f_manifest.json',
  'example/pubspec.yaml',
  'example/analysis_options.yaml',
  'example/lib/main.dart',
];

/// An empty folder beside [out], on its file system, or in it where the folder
/// above cannot be written.
Directory _stagingDir(String out) {
  final dir = Directory(out);
  final home = Directory(dir.existsSync() ? dir.resolveSymbolicLinksSync() : dir.absolute.path);
  final prefix = '${home.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => 'out')}.h2f-staging-';
  try {
    return (home.parent..createSync(recursive: true)).createTempSync(prefix);
  } on FileSystemException {
    return (home..createSync(recursive: true)).createTempSync(prefix);
  }
}

/// A package neither replaced nor put back as it was: [message] says where what
/// it held is.
class _RollbackError extends StateError {
  _RollbackError(super.message);
}

/// Moves the [managed] paths of [stage] into [out], and what they replace into
/// [stage]; where one cannot be moved, moves all back and throws.
void _install(String stage, String out, List<String> managed) {
  final replaced = '$stage/.replaced';
  final undo = <void Function()>[];
  void makeFolder(String path) {
    final missing = <Directory>[];
    for (var d = Directory(path); !d.existsSync(); d = d.parent) {
      missing.add(d);
    }
    for (final d in missing.reversed) {
      d.createSync();
      undo.add(d.deleteSync);
    }
  }

  void move(String from, String to) {
    if (FileSystemEntity.typeSync(from, followLinks: false) == FileSystemEntityType.notFound) return;
    makeFolder(File(to).parent.path);
    _move(from, to);
    undo.add(() => _move(to, from));
  }

  try {
    makeFolder(out);
    for (final path in managed) {
      move('$out/$path', '$replaced/$path');
      move('$stage/$path', '$out/$path');
    }
  } catch (e) {
    for (final back in undo.reversed) {
      try {
        back();
      } catch (e2) {
        throw _RollbackError('$out could not be written ($e) nor put back ($e2): what it held is in $replaced');
      }
    }
    rethrow;
  }
}

/// Moves a file, folder or link, by copying where [to] is on another file
/// system.
void _move(String from, String to) {
  final entity = switch (FileSystemEntity.typeSync(from, followLinks: false)) {
    FileSystemEntityType.directory => Directory(from),
    FileSystemEntityType.link => Link(from),
    _ => File(from),
  };
  try {
    entity.renameSync(to);
  } on FileSystemException {
    if (entity is Link) rethrow;
    if (FileSystemEntity.typeSync(to) != FileSystemEntityType.notFound) rethrow;
    if (entity is Directory) {
      Directory(to).createSync();
      _copyDir(from, to);
    } else {
      _copy(from, to);
    }
    entity.deleteSync(recursive: true);
  }
}

/// The asset name of each of the font [files]: the file's own, or
/// `<stem>_<hash>.<ext>` where files of one name hold different fonts, whatever
/// order they come in. Files that hold the same font share one.
Map<String, String> _fontAssetNames(Iterable<String> files) {
  final byName = <String, Map<String, List<String>>>{};
  for (final file in files) {
    var hash = 0x811c9dc5; // FNV-1a, stable from run to run.
    for (final byte in File(file).readAsBytesSync()) {
      hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
    }
    // Lower case: one name to a file system that tells no case apart.
    ((byName[file.split(Platform.pathSeparator).last.toLowerCase()] ??= {})[hash.toRadixString(16).padLeft(8, '0')] ??=
            [])
        .add(file);
  }
  final names = <String, String>{};
  for (final byHash in byName.values) {
    for (final MapEntry(key: hash, value: same) in byHash.entries) {
      final base = same.first.split(Platform.pathSeparator).last;
      final dot = base.lastIndexOf('.');
      final name = byHash.length == 1
          ? base
          : dot <= 0
          ? '${base}_$hash'
          : '${base.substring(0, dot)}_$hash${base.substring(dot)}';
      for (final file in same) {
        names[file] = name;
      }
    }
  }
  return names;
}

/// Writes the package whole into the empty folder [out].
({Emitted emitted, int fonts, int pictures}) _buildPackage(
  List<Page> pages,
  String out,
  String pkg, {
  required String? cssBox,
  required String? cssBoxPath,
  required Options options,
}) {
  final target = options.hostTarget;
  final missingArgs = target.parameters.keys.toSet().difference(target.previewArguments.keys.toSet());
  if (missingArgs.isNotEmpty) {
    throw ArgumentError('A package gallery needs HostTarget.previewArguments for ${missingArgs.join(', ')}');
  }
  final emitted = emitPages(pages, '$out/lib/src', options.forPackage(pkg));

  // The faces, by the family the screens name them by.
  final fontsJson = File('$out/lib/src/fonts.json');
  final families = <String, List<Map<String, dynamic>>>{};
  if (fontsJson.existsSync()) {
    for (final e in (jsonDecode(fontsJson.readAsStringSync()) as Map<String, dynamic>).entries) {
      families[e.key] = [for (final f in e.value as List) f as Map<String, dynamic>];
    }
    fontsJson.deleteSync();
  }
  final fontEntries = <String, List<(String, int, bool)>>{};
  final fontNames = _fontAssetNames({
    for (final faces in families.values)
      for (final f in faces)
        // The system's faces are the system's to give.
        if ('${f['file']}' case final file when !file.startsWith(systemFontsDir) && File(file).existsSync()) file,
  });
  final fontAssets = <String>{};
  for (final MapEntry(key: family, value: faces) in families.entries) {
    for (final f in faces) {
      final file = '${f['file']}';
      final name = fontNames[file];
      if (name == null) continue;
      final asset = 'assets/fonts/$name';
      if (fontAssets.add(asset)) _copy(file, '$out/$asset');
      (fontEntries[family] ??= []).add((asset, _weightOf('${f['weight']}'), '${f['style']}'.startsWith('italic')));
    }
  }

  // The pictures the screens show (using the collision-free asset table built in emitPages).
  final pictures = <String>{};
  for (final entry in emitted.pictureAssets.values) {
    final to = 'assets/pictures/${entry.assetName}';
    if (pictures.add(to)) _copy(entry.file.path, '$out/$to');
  }

  // css_box: depend on pub.dev by default; allow local path or copy override.
  String? boxPath = cssBoxPath;
  if (cssBoxPath == null && cssBox != null) {
    boxPath = 'packages/css_box';
    _copyDir('$cssBox/lib', '$out/$boxPath/lib');
    for (final f in ['pubspec.yaml', 'LICENSE', 'README.md', 'PATCHES.md', 'CHANGELOG.md']) {
      if (File('$cssBox/$f').existsSync()) _copy('$cssBox/$f', '$out/$boxPath/$f');
    }
  }

  final paths = SrcPaths(options.layout);
  final screens = [for (final e in emitted.emitters) (e.screenClass, e.relativePath, e.page.root.name ?? e.page.id)];
  final hasPlaceholders = File('$out/lib/src/${paths.placeholders}').existsSync();
  final hasRequests =
      File('$out/lib/src/${paths.htmlRequest}').existsSync() || emitted.emitters.any((e) => e.usesRequests);
  final hasNavigation =
      File('$out/lib/src/${paths.navigation}').existsSync() || emitted.emitters.any((e) => e.usesNavigation);
  final hasComponents = File('$out/lib/src/${paths.components}').existsSync();
  final splitComponentFiles = options.splitComponents
      ? ([
            for (final rel in emitted.sources.keys)
              if (rel.startsWith('${paths.componentsDir}/') && rel != paths.componentsBarrel) 'lib/src/$rel',
          ]..sort())
      : const <String>[];
  final hasSharedStyles = File('$out/lib/src/${paths.sharedStyles}').existsSync();
  final runtimeFiles = <String>[
    for (final rel in [
      paths.cssStates,
      paths.formControls,
      paths.htmlRequest,
      paths.navigation,
      paths.placeholders,
    ])
      if (File('$out/lib/src/$rel').existsSync()) 'lib/src/$rel',
  ];
  var usesCssBox = options.useCssBoxRuntime && (hasRequests || hasNavigation);
  var usesFlutterSvg = false;
  for (final entity in Directory('$out/lib').listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final src = entity.readAsStringSync();
    if (!usesCssBox && src.contains("package:css_box/")) usesCssBox = true;
    if (!usesFlutterSvg && src.contains("package:flutter_svg/")) usesFlutterSvg = true;
  }
  _write(
    '$out/pubspec.yaml',
    _pubspec(
      pkg,
      boxPath,
      fontEntries,
      pictures.isNotEmpty,
      usesCssBox: usesCssBox,
      usesFlutterSvg: usesFlutterSvg,
    ),
  );
  _write('$out/analysis_options.yaml', _analysisOptions);
  _write(
    '$out/lib/$pkg.dart',
    _library(
      screens,
      target: target,
      paths: paths,
      placeholders: hasPlaceholders,
      requests: hasRequests,
      navigation: hasNavigation,
      components: hasComponents,
      useCssBoxRuntime: options.useCssBoxRuntime,
    ),
  );
  final contracts = {for (final c in emitted.manifest.contracts) c.id: c.toJson()};
  _write(
    '$out/h2f_manifest.json',
    const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': 1,
      'contract': emitted.manifest.formatVersion,
      'package': pkg,
      'layout': options.layout.name,
      'library': 'lib/$pkg.dart',
      'tokens': 'lib/src/${paths.tokens}',
      'sharedStyles': hasSharedStyles ? 'lib/src/${paths.sharedStyles}' : null,
      'components': hasComponents ? 'lib/src/${paths.components}' : null,
      if (splitComponentFiles.isNotEmpty) 'componentFiles': splitComponentFiles,
      'runtime': runtimeFiles,
      'screens': [
        for (final e in emitted.emitters)
          {
            'id': e.page.id,
            'title': (e.page.root.name ?? e.page.id).replaceAll(RegExp(r'\s+'), ' ').trim(),
            'className': e.screenClass,
            'entry': 'lib/src/${e.relativePath}',
            'styles': e.stylesSource != null ? 'lib/src/${e.stylesRelativePath}' : null,
            'parts': [for (final p in (e.partFiles.keys.toList()..sort())) 'lib/src/$p'],
            'widths': e.page.bands,
            'pictures': e.pictureIds.toList()..sort(),
            'contract': ?contracts[e.page.id],
            if (e.stats.gaps.isNotEmpty)
              'gaps': {
                for (final k in (e.stats.gaps.keys.toList()..sort())) k: e.stats.gaps[k],
              },
          },
      ],
      'assets': {
        'fonts': fontAssets.toList()..sort(),
        'pictures': pictures.toList()..sort(),
      },
    }),
  );
  final smokeWidths = <int>{
    390,
    1440,
    for (final e in emitted.emitters) ...[
      if (e.page.width >= 320 && e.page.width <= 1920) e.page.width.round(),
      for (final b in e.page.bands)
        if (b >= 320 && b <= 1920) b,
    ],
  }.toList()
    ..sort();
  final hasDark = emitted.emitters.any((e) => e.page.stateIndex.containsKey('scheme:dark'));
  _write('$out/test/screens_test.dart', _smokeTest(pkg, fontEntries, widths: smokeWidths, hasDark: hasDark));
  _write('$out/example/pubspec.yaml', _previewPubspec(pkg));
  _write('$out/example/analysis_options.yaml', _analysisOptions);
  _write('$out/example/lib/main.dart', _preview(pkg, emitted.emitters));
  // As `dart format -l 120 .` in the package leaves it, so an edit to a page
  // changes its own lines only.
  final dartBin = _findDart();
  if (dartBin == null) {
    stderr.writeln('warning: dart executable not found; skipping dart format');
  } else {
    final format = Process.runSync(dartBin, ['format', '-l', '120', '$out/lib', '$out/test', '$out/example/lib']);
    if (format.exitCode != 0) throw StateError('dart format: ${format.stderr}');
  }
  // What pubspec.yaml registers is there: Flutter fails the build on a face
  // that is not.
  final missing = {
    for (final faces in fontEntries.values)
      for (final (asset, _, _) in faces)
        if (!File('$out/$asset').existsSync()) asset,
    for (final p in pictures)
      if (!File('$out/$p').existsSync()) p,
  };
  if (missing.isNotEmpty) throw StateError('assets not written: ${missing.join(', ')}');
  return (emitted: emitted, fonts: fontAssets.length, pictures: pictures.length);
}

/// Locates a runnable `dart` executable for `dart format`, supporting both
/// `dart run` and standalone AOT `h2f` binaries (checking `H2F_DART`, sibling
/// `H2F_FLUTTER`, and `PATH`). Returns null if Dart is not installed.
String? _findDart() {
  final exe = Platform.resolvedExecutable;
  if (RegExp(r'(^|[\\/])dart(\.exe)?$').hasMatch(exe)) return exe;

  final dartName = Platform.isWindows ? 'dart.exe' : 'dart';
  final flutterName = Platform.isWindows ? 'flutter.bat' : 'flutter';
  final sep = Platform.pathSeparator;

  final envDart = Platform.environment['H2F_DART'];
  if (envDart != null && envDart.isNotEmpty && File(envDart).existsSync()) return envDart;

  final envFlutter = Platform.environment['H2F_FLUTTER'];
  if (envFlutter != null && envFlutter.isNotEmpty) {
    final sibling = '${File(envFlutter).parent.path}$sep$dartName';
    if (File(sibling).existsSync()) return sibling;
  }

  final pathEnv = Platform.environment['PATH'];
  if (pathEnv != null && pathEnv.isNotEmpty) {
    final pathSep = Platform.isWindows ? ';' : ':';
    for (final dir in pathEnv.split(pathSep)) {
      if (dir.isEmpty) continue;
      final d = '$dir$sep$dartName';
      if (File(d).existsSync()) return d;
    }
    for (final dir in pathEnv.split(pathSep)) {
      if (dir.isEmpty) continue;
      final f = '$dir$sep$flutterName';
      if (File(f).existsSync()) {
        try {
          final realF = File(f).resolveSymbolicLinksSync();
          final sibling = '${File(realF).parent.path}$sep$dartName';
          if (File(sibling).existsSync()) return sibling;
        } catch (_) {}
      }
    }
  }
  return null;
}

/// A package name from a folder name: lower case words joined by `_`.
String packageNameOf(String dir) {
  final base = Directory(dir).absolute.uri.pathSegments.where((s) => s.isNotEmpty).last;
  var s = base.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '').toLowerCase();
  if (s.isEmpty || RegExp(r'^[0-9]').hasMatch(s)) s = 'screens_$s';
  return _reserved.contains(s) ? '${s}_screens' : s;
}

const _reserved = {
  'flutter',
  'flutter_test',
  'flutter_lints',
  'flutter_localizations',
  'css_box',
  'flutter_svg',
  'test',
  'h2f',
  'dart',
  'main',
  'meta',
  'collection',
  'vector_math',
  'characters',
  'material_color_utilities',
  // The words that Dart keeps to itself, which pub takes for no package's name.
  ...{'assert', 'await', 'break', 'case', 'catch', 'class', 'const', 'continue', 'default', 'do', 'else', 'enum'},
  ...{'extends', 'false', 'final', 'finally', 'for', 'if', 'in', 'is', 'new', 'null', 'rethrow', 'return', 'super'},
  ...{'switch', 'this', 'throw', 'true', 'try', 'var', 'void', 'while', 'with', 'yield'},
};

final _validPackageName = RegExp(r'^[a-z][a-z0-9_]*$');

String _validatePackageName(String raw) {
  final name = raw.trim();
  if (!_validPackageName.hasMatch(name) || _reserved.contains(name)) {
    throw ArgumentError.value(raw, 'name', 'must be a valid non-reserved Dart package identifier (lowercase_with_underscores)');
  }
  return name;
}

/// Refuses to overwrite an existing non-h2f directory (e.g., if a user
/// accidentally passes `-o .` inside a real project) or an output directory
/// that overlaps any input page's source or picture folder.
void _guardOutputDir(String out, List<Page> pages) {
  final outDir = Directory(out);
  if (!outDir.existsSync()) return;
  final outReal = outDir.resolveSymbolicLinksSync();
  for (final p in pages) {
    for (final raw in [p.source, p.picsDir]) {
      if (raw == null || raw.isEmpty) continue;
      final entity = FileSystemEntity.isDirectorySync(raw) ? Directory(raw) : File(raw).parent;
      if (!entity.existsSync()) continue;
      final inReal = entity.resolveSymbolicLinksSync();
      if (inReal == outReal || inReal.startsWith('$outReal${Platform.pathSeparator}')) {
        throw ArgumentError.value(out, 'out', 'output directory overlaps input path: $raw');
      }
    }
  }
  final ownedPaths = <String>[
    for (final d in const ['lib', 'assets', 'test', 'example'])
      if (Directory('$out/$d').existsSync()) d,
    for (final f in const ['pubspec.yaml', 'analysis_options.yaml'])
      if (File('$out/$f').existsSync()) f,
  ];
  if (ownedPaths.isEmpty) return;
  if (_looksLikeH2fOutput(outDir)) return;
  throw StateError(
    'Refusing to overwrite existing non-h2f directory "$out" (found ${ownedPaths.join(', ')} without h2f markers). '
    'Pass a fresh output directory or remove the existing files first.',
  );
}

bool _looksLikeH2fOutput(Directory outDir) {
  if (File('${outDir.path}/h2f_manifest.json').existsSync()) return true;
  final smoke = File('${outDir.path}/test/screens_test.dart');
  if (smoke.existsSync() && smoke.readAsStringSync().startsWith('// Generated by h2f')) return true;
  final preview = File('${outDir.path}/example/lib/main.dart');
  if (preview.existsSync() && preview.readAsStringSync().startsWith('// Generated by h2f')) return true;
  final lib = Directory('${outDir.path}/lib');
  if (lib.existsSync()) {
    for (final e in lib.listSync(recursive: true, followLinks: false)) {
      if (e is File && e.path.endsWith('.dart')) {
        final head = e.readAsStringSync();
        if (head.startsWith('// Generated by h2f')) return true;
      }
    }
  }
  return false;
}

/// A face's weight as pubspec states it: a multiple of 100, the middle of a
/// range.
int _weightOf(String w) {
  final ns = [
    for (final p in w.trim().split(RegExp(r'\s+')))
      switch (p) {
        'normal' => 400.0,
        'bold' => 700.0,
        _ => double.tryParse(p) ?? 400,
      },
  ];
  final lo = ns.reduce(math.min);
  final hi = ns.reduce(math.max);
  // A single variable font spanning regular through bold (e.g. `1 1000` or
  // `100 900`) registers as weight 400 in pubspec.yaml so Flutter selects it
  // naturally while applying `FontVariation('wght', ...)`.
  if (lo <= 400 && hi >= 700) return 400;
  // A narrow range's face is drawn from its lower end up: 651 to 1000 is bold.
  return ((lo / 100).ceil() * 100).clamp(100, 900);
}

String _pubspec(
  String pkg,
  String? cssBoxPath,
  Map<String, List<(String, int, bool)>> fonts,
  bool pictures, {
  bool usesCssBox = true,
  bool usesFlutterSvg = true,
}) {
  final b = StringBuffer()
    ..writeln('name: $pkg')
    ..writeln('description: Screens converted from HTML by h2f.')
    ..writeln('version: 0.1.0')
    ..writeln('publish_to: none')
    ..writeln()
    ..writeln('environment:')
    ..writeln('  sdk: ^3.10.0')
    ..writeln('  flutter: ">=3.47.0"')
    ..writeln()
    ..writeln('dependencies:')
    ..writeln('  flutter:')
    ..writeln('    sdk: flutter');
  if (usesCssBox) {
    if (cssBoxPath != null) {
      b
        ..writeln('  css_box:')
        ..writeln('    path: $cssBoxPath');
    } else {
      b.writeln('  css_box: $cssBoxVersion');
    }
  }
  if (usesFlutterSvg) {
    b.writeln('  flutter_svg: ^2.2.0');
  }
  b
    ..writeln()
    ..writeln('dev_dependencies:')
    ..writeln('  flutter_lints: ^5.0.0')
    ..writeln('  flutter_test:')
    ..writeln('    sdk: flutter')
    ..writeln()
    ..writeln('flutter:')
    ..writeln('  uses-material-design: false');
  if (pictures) {
    b
      ..writeln('  assets:')
      ..writeln('    - assets/pictures/');
  }
  if (fonts.isNotEmpty) {
    b.writeln('  fonts:');
    for (final MapEntry(key: family, value: faces) in fonts.entries) {
      b
        ..writeln('    - family: ${_yaml(family)}')
        ..writeln('      fonts:');
      final seen = <String>{};
      for (final (asset, weight, italic) in faces) {
        if (!seen.add('$asset|$weight|$italic')) continue;
        b.writeln('        - asset: ${_yaml(asset)}');
        if (weight != 400) b.writeln('          weight: $weight');
        if (italic) b.writeln('          style: italic');
      }
    }
  }
  return b.toString();
}

String _previewPubspec(String pkg) =>
    '''
name: ${pkg}_preview
description: A preview of the screens in package:$pkg.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.10.0
  flutter: ">=3.47.0"

dependencies:
  flutter:
    sdk: flutter
  $pkg:
    path: ..

dev_dependencies:
  flutter_lints: ^5.0.0

flutter:
  uses-material-design: false
''';

/// The package's library: every screen, and the list of them.
String _previewArgs(HostTarget target) => [
  for (final name in target.parameters.keys) '$name: ${target.previewArguments[name]!.render()}',
].join(', ');

String _library(
  List<(String, String, String)> screens, {
  required HostTarget target,
  required SrcPaths paths,
  required bool placeholders,
  bool requests = false,
  bool navigation = false,
  bool components = false,
  bool useCssBoxRuntime = true,
}) {
  final args = _previewArgs(target);
  final runtimeExports = useCssBoxRuntime
      ? ([
          if (requests) ...const ['HtmlRequest', 'HtmlRequestHandler', 'HtmlRequestKind', 'HtmlRequestScope'],
          if (navigation) 'RouteHandler',
        ]..sort())
      : const <String>[];
  return [
    '/// Screens converted from HTML by h2f.',
    'library;',
    '',
    "import 'package:flutter/widgets.dart' show Widget;",
    ...target.importsFor(stripDartStringsAndComments(args)),
    '',
    for (final (_, file, _) in screens) "import 'src/$file';",
    '',
    if (runtimeExports.isNotEmpty) "export 'package:css_box/runtime.dart' show ${runtimeExports.join(', ')};",
    if (runtimeExports.isNotEmpty) '',
    for (final (_, file, _) in screens) "export 'src/$file';",
    "export 'src/${paths.tokens}';",
    if (components) "export 'src/${paths.components}';",
    if (placeholders) "export 'src/${paths.placeholders}';",
    if (!useCssBoxRuntime && requests)
      "export 'src/${paths.htmlRequest}' show HtmlRequest, HtmlRequestHandler, HtmlRequestKind;",
    if (!useCssBoxRuntime && navigation) "export 'src/${paths.navigation}' show RouteHandler;",
    '',
    "/// Every screen in the package, with its page's title.",
    "${args.isEmpty ? 'const' : 'final'} screens = <(String, Widget)>[",
    for (final (cls, _, title) in screens) '  (${_quote(title.replaceAll(RegExp(r'\s+'), ' ').trim())}, $cls($args)),',
    '];',
    '',
  ].join('\n');
}

String _preview(String pkg, List<Emitter> emitters) {
  final hasRouter = emitters.length >= 2 && emitters.any((e) => e.usesNavigation || e.usesRequests);
  if (!hasRouter) {
    return '''
// Generated by h2f: a preview of the screens in package:$pkg.
import 'package:flutter/widgets.dart';
import 'package:$pkg/$pkg.dart' show screens;

void main() => runApp(const Preview());

/// The package's screens, one at a time; the bar below the screen steps
/// through them.
class Preview extends StatefulWidget {
  const Preview({super.key});

  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  var _at = 0;

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => Column(
        children: [
          Expanded(child: screens[_at].\$2),
          if (screens.length > 1)
            DefaultTextStyle(
              style: const TextStyle(fontSize: 14, color: Color(0xFFFFFFFF)),
              child: ColoredBox(
                color: const Color(0xFF222222),
                child: Row(
                  children: [
                    _step('<', -1),
                    Expanded(child: Center(child: Text(screens[_at].\$1))),
                    _step('>', 1),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _step(String label, int by) => GestureDetector(
    onTap: () => setState(() => _at = (_at + by) % screens.length),
    child: Padding(padding: const EdgeInsets.all(12), child: Text(label)),
  );
}
''';
  }

  final routeMap = <String, int>{};
  void addRoute(String key, int idx) => routeMap.putIfAbsent(key.toLowerCase(), () => idx);
  for (var i = 0; i < emitters.length; i++) {
    final e = emitters[i];
    final id = e.page.id;
    final stem = e.fileName.replaceFirst(RegExp(r'\.dart$'), '');
    for (final alias in [
      '/$stem',
      '/$stem.html',
      '$stem.html',
      './$stem.html',
      stem,
      '/$id',
      '/$id.html',
      '$id.html',
      id,
    ]) {
      addRoute(alias, i);
    }
    if (stem == 'index' || stem == 'home') {
      for (final rootAlias in const ['/', '/index', '/index.html', 'index.html', './index.html']) {
        addRoute(rootAlias, i);
      }
    }
  }
  addRoute('/', 0);
  addRoute('/index.html', 0);

  final target = emitters.first.options.hostTarget;
  final preview = _previewArgs(target);
  final fallback = preview.isEmpty ? 'const ${emitters.first.screenClass}()' : '${emitters.first.screenClass}($preview)';
  final screenCases = [
    for (var i = 0; i < emitters.length; i++)
      () {
        final e = emitters[i];
        final args = [
          if (preview.isNotEmpty) preview,
          if (e.usesNavigation) 'onNavigate: _navigate',
          if (e.usesRequests) 'onRequest: (r) => _navigate(r.uri)',
        ].join(', ');
        final ctor = args.isEmpty ? 'const ${e.screenClass}()' : '${e.screenClass}($args)';
        return '      $i => $ctor,';
      }(),
  ];
  final titles = [for (final e in emitters) _quote((e.page.root.name ?? e.page.id).replaceAll(RegExp(r'\s+'), ' ').trim())];
  final routeEntries = [for (final entry in routeMap.entries) '    ${_quote(entry.key)}: ${entry.value},'];

  return '''
// Generated by h2f: live multi-page preview router for package:$pkg.
import 'package:flutter/widgets.dart';
import 'package:$pkg/$pkg.dart';
${target.importsFor(stripDartStringsAndComments(preview)).join('\n')}
void main() => runApp(const Preview());

/// Preview app with live inter-page routing across all screens in package:$pkg.
class Preview extends StatefulWidget {
  const Preview({super.key});

  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  static const _titles = <String>[${titles.join(', ')}];
  static const _routes = <String, int>{
${routeEntries.join('\n')}
  };

  var _at = 0;

  void _navigate(String raw) {
    final clean = raw.split(RegExp(r'[?#]')).first.trim().toLowerCase();
    final trimmed = clean.length > 1 && clean.endsWith('/') ? clean.substring(0, clean.length - 1) : clean;
    final seg = trimmed.contains('/') ? trimmed.split('/').last : trimmed;
    final next = _routes[trimmed] ?? _routes['/\$seg'] ?? _routes[seg];
    if (next != null && next != _at) {
      setState(() => _at = next);
    }
  }

  Widget _buildScreen(int index) => switch (index) {
${screenCases.join('\n')}
      _ => $fallback,
    };

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => Column(
        children: [
          Expanded(child: _buildScreen(_at)),
          DefaultTextStyle(
            style: const TextStyle(fontSize: 14, color: Color(0xFFFFFFFF)),
            child: ColoredBox(
              color: const Color(0xFF222222),
              child: Row(
                children: [
                  _step('<', -1),
                  Expanded(child: Center(child: Text(_titles[_at]))),
                  _step('>', 1),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _step(String label, int by) => GestureDetector(
    onTap: () => setState(() => _at = (_at + by) % _titles.length),
    child: Padding(padding: const EdgeInsets.all(12), child: Text(label)),
  );
}
''';
}

String _smokeTest(
  String pkg,
  Map<String, List<(String, int, bool)>> fonts, {
  List<int> widths = const [390, 1440],
  bool hasDark = false,
}) {
  final uniqueFonts = <String, List<String>>{};
  for (final MapEntry(key: family, value: faces) in fonts.entries) {
    final assets = <String>[];
    final seen = <String>{};
    for (final (asset, _, _) in faces) {
      if (seen.add(asset)) assets.add(asset);
    }
    if (assets.isNotEmpty) uniqueFonts[family] = assets;
  }
  final sortedWidths = ({390, 1440, ...widths}.toList()..sort());
  final b = StringBuffer()
    ..writeln('// Generated by h2f: each screen builds and lays out across mobile, breakpoint, and desktop widths.');
  if (uniqueFonts.isNotEmpty) {
    b
      ..writeln("import 'dart:io';")
      ..writeln()
      ..writeln("import 'package:flutter/services.dart' show ByteData, FontLoader;");
  }
  b
    ..writeln("import 'package:flutter/widgets.dart';")
    ..writeln("import 'package:flutter_test/flutter_test.dart';")
    ..writeln("import 'package:$pkg/$pkg.dart' show screens;")
    ..writeln();
  if (uniqueFonts.isNotEmpty) {
    b
      ..writeln('Future<void> _loadFonts() async {')
      ..writeln('  TestWidgetsFlutterBinding.ensureInitialized();')
      ..writeln('  const families = <String, List<String>>{');
    for (final MapEntry(key: family, value: assets) in uniqueFonts.entries) {
      final list = assets.map(_quote).join(', ');
      b.writeln('    ${_quote(family)}: [$list],');
    }
    b
      ..writeln('  };')
      ..writeln('  for (final MapEntry(:key, :value) in families.entries) {')
      ..writeln("    for (final name in [key, 'packages/$pkg/\$key']) {")
      ..writeln('      final loader = FontLoader(name);')
      ..writeln('      for (final path in value) {')
      ..writeln('        final file = File(path);')
      ..writeln('        if (file.existsSync()) {')
      ..writeln('          loader.addFont(Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())));')
      ..writeln('        }')
      ..writeln('      }')
      ..writeln('      await loader.load();')
      ..writeln('    }')
      ..writeln('  }')
      ..writeln('}')
      ..writeln();
  }
  b.writeln('const _viewports = <Size>[');
  for (final w in sortedWidths) {
    final h = w >= 900 ? 900 : 844;
    b.writeln('  Size($w, $h),');
  }
  b
    ..writeln('];')
    ..writeln();
  if (hasDark) {
    b
      ..writeln('const _brightnesses = <Brightness>[Brightness.light, Brightness.dark];')
      ..writeln();
  }
  b.writeln('void main() {');
  if (uniqueFonts.isNotEmpty) {
    b.writeln('  setUpAll(_loadFonts);');
  }
  b
    ..writeln('  for (final (title, screen) in screens) {')
    ..writeln('    testWidgets(title, (tester) async {')
    ..writeln('      addTearDown(tester.view.reset);')
    ..writeln('      tester.view.devicePixelRatio = 1;')
    ..writeln('      for (final size in _viewports) {')
    ..writeln('        tester.view.physicalSize = size;');
  if (hasDark) {
    b
      ..writeln('        for (final brightness in _brightnesses) {')
      ..writeln('          await tester.pumpWidget(')
      ..writeln('            Directionality(')
      ..writeln('              textDirection: TextDirection.ltr,')
      ..writeln('              child: MediaQuery(')
      ..writeln('                data: MediaQueryData(size: size, platformBrightness: brightness),')
      ..writeln('                child: screen,')
      ..writeln('              ),')
      ..writeln('            ),')
      ..writeln('          );')
      ..writeln(r"          expect(tester.takeException(), isNull, reason: '${size.width.toInt()}x${size.height.toInt()} $brightness');")
      ..writeln('        }');
  } else {
    b
      ..writeln('        await tester.pumpWidget(')
      ..writeln('          Directionality(')
      ..writeln('            textDirection: TextDirection.ltr,')
      ..writeln('            child: MediaQuery(data: MediaQueryData(size: size), child: screen),')
      ..writeln('          ),')
      ..writeln('        );')
      ..writeln(r"        expect(tester.takeException(), isNull, reason: '${size.width.toInt()}x${size.height.toInt()}');");
  }
  b
    ..writeln('      }')
    ..writeln('    });')
    ..writeln('  }')
    ..writeln('}');
  return b.toString();
}

String _quote(String s) => str(s);

const _analysisOptions = '''
include: package:flutter_lints/flutter.yaml

formatter:
  page_width: 120

analyzer:
  exclude:
    - build/**
    - packages/**
    - example/**
    - android/**
    - ios/**
    - linux/**
    - macos/**
    - web/**
    - windows/**
''';

String _yaml(String s) => RegExp(r'^[A-Za-z0-9_./ -]+$').hasMatch(s) && !s.startsWith(' ') ? s : jsonEncode(s);

void _write(String path, String text) {
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);
}

void _copy(String from, String to) {
  File(to).parent.createSync(recursive: true);
  File(from).copySync(to);
}

void _copyDir(String from, String to) {
  for (final e in Directory(from).listSync(recursive: true)) {
    if (e is! File) continue;
    _copy(e.path, '$to${e.path.substring(from.length)}');
  }
}
