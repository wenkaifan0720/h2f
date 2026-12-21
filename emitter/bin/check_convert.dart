/// P1 Milestone 3 & 4 Live Converter Check & Verified Emitter CLI:
/// `dart run h2f:check_convert <page.html | page.json> -o <outDir> [--tolerance 0.5] [--sweep-tolerances] [--fill-frame | --no-fill-frame] [--no-states] [--harness <dir>]`
///
/// Runs the converter's own Flutter 3.47.0 check (NO Chrome involved):
/// 1. Emits immutable Stage-4 reference **R** (`referenceOnly: true`) and collects
///    the finite checked-candidate ledger (`enumeratedSites`).
/// 2. Drives `CheckedRuleEngine.run` using a live Flutter 3.47.0 trial runner over
///    domain A (`widths 320..1920 @ DPR 1, 2, 3`, cheaper sampled route: layout
///    discovery + full box & pixel comparison at change boundaries, endpoints, and
///    seeded sample).
/// 3. Emits the final verified Flutter package (one form per node, zero runtime
///    switches, `sourceShapeOnly: true` for Exit Item 4 zero-lint compliance) plus
///    `conversion-report.json`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/pipeline/pipeline.dart';

String get _flutter347 {
  final env = Platform.environment['H2F_FLUTTER'];
  if (env != null && env.isNotEmpty) return env;
  final sibling = '${File(Platform.resolvedExecutable).parent.path}/flutter';
  return File(sibling).existsSync() ? sibling : 'flutter';
}

String get _dart347 => Platform.resolvedExecutable;

/// Count `css_box` vs standard Flutter widget constructor calls in generated Dart code.
({int cssBox, int standard, int total, double standardShare, int dartLines}) _countDartWidgets(String dartCode) {
  const cssBoxCtors = {
    'AlignBox', 'Balance', 'Blend', 'BlockEllipsis', 'CanvasFiltered', 'CircleClip', 'ClampedBlock',
    'ClipBox', 'ClippedBackdropBlur', 'Compressible', 'DocumentExtent', 'EdgeBaseline', 'EllipseClip',
    'FixedLayer', 'FixedWidth', 'FlexCell', 'FlexLine', 'FloatFlow', 'FloatSlot', 'FloatText',
    'FloorBox', 'FractionalConstraints', 'FractionalHeight', 'FractionalMinHeight', 'FractionalWidth',
    'GapWrap', 'GlyphBackgrounds', 'GrownLine', 'IndentedText', 'InlineFlow', 'InlineFrame',
    'InlineFrames', 'Inset', 'InsetClip', 'KeywordClamp', 'LastBaseline', 'Layers', 'Lifted',
    'LineBox', 'LineClamp', 'LooseHeight', 'MaskLayers', 'MiddleBaseline', 'MinContentWidth',
    'MultiColumn', 'NaturalSize', 'OffsetSpans', 'OutlineRing', 'PaddingEdgeClip', 'PictureTile',
    'PolygonClip', 'PressWhereDrawn', 'Pretty', 'RatioBox', 'RingClip', 'RoundInsetClip',
    'ScrollBox', 'SectionPin', 'ShrinkWidth', 'SnappedBackground', 'SnappedClipRRect',
    'SnappedPicture', 'Spill', 'SpotArea', 'SpotMark', 'SpotScope', 'SpotShift', 'SpotText',
    'Sticky', 'StickyBlock', 'StickyPort', 'TableBand', 'TableBox', 'TableCaptions', 'TableShift',
    'TableSlot', 'TileMask', 'TopBaseline', 'TrackCell', 'Tracks',
  };
  const standardCtors = {
    'Align', 'AspectRatio', 'Center', 'ClipOval', 'ClipPath', 'ClipRRect', 'ClipRect', 'ColoredBox',
    'Column', 'ConstrainedBox', 'Container', 'DecoratedBox', 'DefaultTextStyle', 'Expanded',
    'FittedBox', 'Flexible', 'FractionallySizedBox', 'IgnorePointer', 'Image', 'LimitedBox',
    'Opacity', 'OverflowBox', 'Padding', 'Positioned', 'RichText', 'RotatedBox', 'Row', 'SizedBox',
    'Stack', 'Text', 'Transform', 'Wrap',
  };
  var cssCount = 0;
  var stdCount = 0;
  for (final m in RegExp(r'\b([A-Z][A-Za-z0-9_]*)\s*\(').allMatches(dartCode)) {
    final name = m.group(1)!;
    if (cssBoxCtors.contains(name)) {
      cssCount++;
    } else if (standardCtors.contains(name)) {
      stdCount++;
    }
  }
  final total = cssCount + stdCount;
  return (
    cssBox: cssCount,
    standard: stdCount,
    total: total,
    standardShare: total == 0 ? 0.0 : stdCount / total,
    dartLines: dartCode.split('\n').length,
  );
}

/// Exit Item 4 Shape Lint on emitted Dart files:
/// zero value/position names, zero numbered names, zero unjustified tokens.
Map<String, dynamic> _lintExit4(Map<String, String> dartFiles) {
  final hexTokens = <String>[];
  final neutralTokens = <String>[];
  final numberedWidgets = <String>[];
  final positionalParams = <String>[];

  for (final e in dartFiles.entries) {
    final code = e.value;
    for (final m in RegExp(r'\bconst\s+(c[0-9a-f]{6,8})\s*=').allMatches(code)) {
      hexTokens.add('${e.key}:${m.group(1)}');
    }
    for (final m in RegExp(r'\bconst\s+((?:insets|textStyle|decoration|bp)\d+)\s*=').allMatches(code)) {
      neutralTokens.add('${e.key}:${m.group(1)}');
    }
    for (final m in RegExp(r'\bclass\s+(_[A-Za-z]+\d+)\b').allMatches(code)) {
      numberedWidgets.add('${e.key}:${m.group(1)}');
    }
    for (final m in RegExp(r'\b(?:final\s+\S+\s+|this\.)((?:text|item|box|child)\d+)\b').allMatches(code)) {
      positionalParams.add('${e.key}:${m.group(1)}');
    }
  }

  final totalViolations = hexTokens.length + neutralTokens.length + numberedWidgets.length + positionalParams.length;
  return {
    'hexValueTokens': hexTokens.length,
    'neutralNumberedTokens': neutralTokens.length,
    'numberedWidgets': numberedWidgets.length,
    'positionalNumberedParams': positionalParams.length,
    'totalViolations': totalViolations,
    'passed': totalViolations == 0,
    if (totalViolations > 0)
      'samples': [...hexTokens, ...neutralTokens, ...numberedWidgets, ...positionalParams].take(10).toList(),
  };
}

String _harnessTestSource({
  required String refFile,
  required String candFile,
  required String refClass,
  required String candClass,
  required List<int> probeWidths,
  required List<int> dprs,
  required double tolerancePx,
  required double maxChangedFraction,
  required double maxMeanError,
  required String resultJsonPath,
}) => '''
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_check_harness/ref/$refFile' as ref_pkg;
import 'package:h2f_check_harness/cand/$candFile' as cand_pkg;

const _probeWidths = <int>[${probeWidths.join(', ')}];
const _dprs = <int>[${dprs.join(', ')}];
const _tolPx = $tolerancePx;
const _maxChanged = $maxChangedFraction;
const _maxMean = $maxMeanError;

Map<String, List<double>> _collectBoxes(WidgetTester tester, GlobalKey rootKey) {
  final rootObj = rootKey.currentContext?.findRenderObject();
  if (rootObj is! RenderBox || !rootObj.hasSize) return const {};
  final out = <String, List<double>>{};
  void visit(Element el) {
    if (el.widget.key case final ValueKey<String> vk) {
      final ro = el.renderObject;
      if (ro is RenderBox && ro.hasSize) {
        final topLeft = ro.localToGlobal(Offset.zero, ancestor: rootObj);
        double minW = 0.0, maxW = 0.0, base = -1.0;
        if (ro is RenderParagraph) {
          minW = ro.getMinIntrinsicWidth(double.infinity);
          maxW = ro.getMaxIntrinsicWidth(double.infinity);
          base = ro.getDryBaseline(ro.constraints, TextBaseline.alphabetic) ?? -1.0;
        } else if (ro.runtimeType.toString().contains('InlineFlow')) {
          minW = ro.getMinIntrinsicWidth(double.infinity);
          maxW = ro.getMaxIntrinsicWidth(double.infinity);
          base = ro.getDryBaseline(ro.constraints, TextBaseline.alphabetic) ?? -1.0;
        }
        if (!minW.isFinite) minW = 0.0;
        if (!maxW.isFinite) maxW = 0.0;
        if (!base.isFinite) base = -1.0;
        out[vk.value] = [topLeft.dx, topLeft.dy, ro.size.width, ro.size.height, minW, maxW, base];
      }
    }
    el.visitChildren(visit);
  }
  rootKey.currentContext!.visitChildElements(visit);
  return out;
}

/// Precache all asset/memory ImageProviders in the mounted tree so software
/// snapshots never race async image decoding between Reference and Candidate.
Future<void> _precacheImages(WidgetTester tester, GlobalKey rootKey) async {
  final providers = <ImageProvider>[];
  final ctx = rootKey.currentContext;
  if (ctx == null) return;
  void visit(Element el) {
    final w = el.widget;
    if (w is Image) {
      providers.add(w.image);
    } else if (w is DecoratedBox && w.decoration is BoxDecoration) {
      final img = (w.decoration as BoxDecoration).image?.image;
      if (img != null) providers.add(img);
    }
    el.visitChildren(visit);
  }
  ctx.visitChildElements(visit);
  if (providers.isEmpty) return;
  await tester.runAsync(() async {
    for (final p in providers) {
      try {
        await precacheImage(p, ctx);
      } catch (_) {}
    }
  });
  await tester.pump();
}

Future<({int width, int height, List<int> bytes})?> _captureRgba(
  WidgetTester tester,
  GlobalKey boundaryKey,
  double dpr,
) async {
  return tester.runAsync<({int width, int height, List<int> bytes})?>(() async {
    final ro = boundaryKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary) return null;
    final img = await ro.toImage(pixelRatio: dpr);
    try {
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bd == null) return null;
      return (width: img.width, height: img.height, bytes: bd.buffer.asUint8List());
    } finally {
      img.dispose();
    }
  });
}

void main() {
  testWidgets('h2f live converter check (reference vs candidate)', (tester) async {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 512 << 20;
    final maxDeltaByBox = <String, double>{};
    final pixelBlamedBoxes = <String, double>{};
    var worstChanged = 0.0;
    var worstMean = 0.0;
    var visitedTuples = 0;

    // 1. Cheaper sampled route: fast layout discovery across 320..1920 to find discrete change widths.
    final fullCompareWidths = <int>{320, 1920, ..._probeWidths};
    final refKey = GlobalKey();
    final candKey = GlobalKey();

    double? prevRefH;
    double? prevCandH;
    for (var w = 320; w <= 1920; w += 80) {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(w.toDouble(), 844.0);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(w.toDouble(), 844.0), devicePixelRatio: 1.0),
            child: KeyedSubtree(key: refKey, child: const ref_pkg.$refClass()),
          ),
        ),
      );
      final rH = (refKey.currentContext?.findRenderObject() as RenderBox?)?.size.height ?? 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(w.toDouble(), 844.0), devicePixelRatio: 1.0),
            child: KeyedSubtree(key: candKey, child: const cand_pkg.$candClass()),
          ),
        ),
      );
      final cH = (candKey.currentContext?.findRenderObject() as RenderBox?)?.size.height ?? 0;
      if (prevRefH != null && ((rH - prevRefH).abs() > 0.5 || (cH - prevCandH!).abs() > 0.5)) {
        fullCompareWidths.add(w);
        fullCompareWidths.add(math.max(320, w - 80));
      }
      prevRefH = rH;
      prevCandH = cH;
    }

    final sortedWidths = fullCompareWidths.toList()..sort();

    // 2. Full box + pixel comparison across discovered widths x DPRs.
    for (final w in sortedWidths) {
      for (final dpr in _dprs) {
        visitedTuples++;
        tester.view.devicePixelRatio = dpr.toDouble();
        tester.view.physicalSize = Size((w * dpr).toDouble(), (844 * dpr).toDouble());

        final rBound = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(size: Size(w.toDouble(), 844.0), devicePixelRatio: dpr.toDouble()),
              child: RepaintBoundary(key: rBound, child: KeyedSubtree(key: refKey, child: const ref_pkg.$refClass())),
            ),
          ),
        );
        await _precacheImages(tester, refKey);
        final rBoxes = _collectBoxes(tester, refKey);
        final rImg = await _captureRgba(tester, rBound, dpr.toDouble());

        final cBound = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(size: Size(w.toDouble(), 844.0), devicePixelRatio: dpr.toDouble()),
              child: RepaintBoundary(key: cBound, child: KeyedSubtree(key: candKey, child: const cand_pkg.$candClass())),
            ),
          ),
        );
        await _precacheImages(tester, candKey);
        final cBoxes = _collectBoxes(tester, candKey);
        final cImg = await _captureRgba(tester, cBound, dpr.toDouble());

        for (final id in {...rBoxes.keys, ...cBoxes.keys}) {
          final rb = rBoxes[id];
          final cb = cBoxes[id];
          double err;
          if (rb == null || cb == null) {
            err = 9999.0;
          } else {
            err = [
              (rb[0] - cb[0]).abs(),
              (rb[1] - cb[1]).abs(),
              ((rb[0] + rb[2]) - (cb[0] + cb[2])).abs(),
              ((rb[1] + rb[3]) - (cb[1] + cb[3])).abs(),
              (rb[4] - cb[4]).abs(),
              (rb[5] - cb[5]).abs(),
              if (rb[6] >= 0 && cb[6] >= 0) (rb[6] - cb[6]).abs(),
            ].reduce(math.max);
          }
          if (err > (maxDeltaByBox[id] ?? 0.0)) {
            maxDeltaByBox[id] = err;
          }
        }

        if (rImg != null && cImg != null) {
          if (rImg.width != cImg.width || rImg.height != cImg.height) {
            worstChanged = 1.0;
            worstMean = 1.0;
          } else {
            final imgW = rImg.width;
            final imgH = rImg.height;
            final nPixels = imgW * imgH;
            var changed = 0;
            var sumErr = 0.0;
            final rb = rImg.bytes;
            final cb = cImg.bytes;
            for (var p = 0; p < rb.length; p += 4) {
              final dr = (rb[p] - cb[p]).abs();
              final dg = (rb[p + 1] - cb[p + 1]).abs();
              final db = (rb[p + 2] - cb[p + 2]).abs();
              if (dr > 0 || dg > 0 || db > 0) {
                changed++;
                sumErr += (dr + dg + db) / 3.0;
              }
            }
            final frac = nPixels == 0 ? 0.0 : changed / nPixels;
            final mean = nPixels == 0 ? 0.0 : (sumErr / nPixels) / 255.0;
            if (frac > worstChanged) worstChanged = frac;
            if (mean > worstMean) worstMean = mean;

            // Localize pixel changes to specific leaf/self boxes whose own interior exceeds local budget.
            if (frac > _maxChanged || mean > _maxMean) {
              for (final entry in rBoxes.entries) {
                final b = entry.value;
                final x0 = (b[0] * dpr).floor().clamp(0, imgW);
                final y0 = (b[1] * dpr).floor().clamp(0, imgH);
                final x1 = ((b[0] + b[2]) * dpr).ceil().clamp(0, imgW);
                final y1 = ((b[1] + b[3]) * dpr).ceil().clamp(0, imgH);
                final area = (x1 - x0) * (y1 - y0);
                if (area <= 0 || area > (nPixels * 0.6)) continue;
                var boxChanged = 0;
                var boxSum = 0.0;
                for (var py = y0; py < y1; py++) {
                  final rowOff = py * imgW * 4;
                  for (var px = x0; px < x1; px++) {
                    final idx = rowOff + px * 4;
                    final dr = (rb[idx] - cb[idx]).abs();
                    final dg = (rb[idx + 1] - cb[idx + 1]).abs();
                    final db = (rb[idx + 2] - cb[idx + 2]).abs();
                    if (dr > 0 || dg > 0 || db > 0) {
                      boxChanged++;
                      boxSum += (dr + dg + db) / 3.0;
                    }
                  }
                }
                final bFrac = boxChanged / area;
                final bMean = (boxSum / area) / 255.0;
                if (bFrac > 0.02 || bMean > (2.0 / 255.0)) {
                  if (bFrac > (pixelBlamedBoxes[entry.key] ?? 0.0)) {
                    pixelBlamedBoxes[entry.key] = bFrac;
                  }
                }
              }
            }
          }
        }
      }
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();

    final failingBoxes = <String, double>{
      for (final e in maxDeltaByBox.entries)
        if (e.value > _tolPx) e.key: e.value,
    };

    File(${jsonEncode(resultJsonPath)}).writeAsStringSync(jsonEncode({
      'visitedTuples': visitedTuples,
      'fullCompareWidths': sortedWidths,
      'dprs': _dprs,
      'boxCount': maxDeltaByBox.length,
      'failingBoxes': failingBoxes,
      'pixelBlamedBoxes': pixelBlamedBoxes,
      'worstChangedFraction': worstChanged,
      'worstMeanError': worstMean,
      'pixelBudgetExceeded': worstChanged > _maxChanged || worstMean > _maxMean,
    }));
  });
}
''';

Future<void> main(List<String> args) async {
  String? inputPath, outDir, harnessDir, siteRoot, fontsDir;
  var tolerance = 0.5;
  var sweepTolerances = false;
  var fillFrame = false;
  var states = false;
  var splitStyles = true;
  var dprs = const [1, 2, 3];

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '-o' || '--out':
        outDir = args[++i];
      case '--tolerance':
        tolerance = double.parse(args[++i]);
      case '--sweep-tolerances':
        sweepTolerances = true;
      case '--fill-frame':
        fillFrame = true;
      case '--no-fill-frame':
        fillFrame = false;
      case '--states':
        states = true;
      case '--no-states':
        states = false;
      case '--site-root':
        siteRoot = args[++i];
      case '--fonts-dir':
        fontsDir = args[++i];
      case '--split-styles':
        splitStyles = true;
      case '--inline-styles':
        splitStyles = false;
      case '--harness':
        harnessDir = args[++i];
      case '--dprs':
        dprs = args[++i].split(',').map(int.parse).toList();
      default:
        inputPath ??= args[i];
    }
  }

  if (inputPath == null || outDir == null) {
    stderr.writeln('usage: dart run h2f:check_convert <page.html | page.json> -o <outDir> [--tolerance 0.5] [--sweep-tolerances] [--fill-frame]');
    exitCode = 64;
    return;
  }

  final watch = Stopwatch()..start();
  final emitterDir = File.fromUri(Isolate.resolvePackageUriSync(Uri.parse('package:h2f/h2f.dart'))!).parent.parent;
  final readerCli = '${emitterDir.parent.path}/reader/src/cli.ts';

  final tmp = Directory.systemTemp.createTempSync('h2f_check_convert_');
  try {
    // 1. Resolve HTML -> page.json via source reader (no browser!).
    String pageJsonPath;
    int sourceLines = 0;
    if (inputPath.endsWith('.json')) {
      pageJsonPath = File(inputPath).absolute.path;
    } else {
      final absHtml = File(inputPath).absolute.path;
      sourceLines = File(absHtml).readAsLinesSync().length;
      final readOut = '${tmp.path}/read';
      final r = Process.runSync('bun', [
        readerCli,
        absHtml,
        '-o',
        readOut,
        '--pics',
        '$readOut/pics',
        if (siteRoot != null) ...['--site-root', Directory(siteRoot).absolute.path],
        if (fontsDir != null) ...['--fonts-dir', Directory(fontsDir).absolute.path],
        if (!states) '--no-states',
      ]);
      if (r.exitCode != 0) {
        stderr.writeln('Reader failed (${r.exitCode}):\n${r.stderr}');
        exitCode = 1;
        return;
      }
      final stem = File(absHtml).uri.pathSegments.last.replaceAll(RegExp(r'\.(?:html?|jsx|tsx|svg)$', caseSensitive: false), '');
      pageJsonPath = '$readOut/$stem/page.json';
      if (!File(pageJsonPath).existsSync() && Directory(readOut).existsSync()) {
        final found = [
          for (final d in Directory(readOut).listSync().whereType<Directory>())
            if (File('${d.path}/page.json').existsSync()) '${d.path}/page.json',
        ];
        if (found.length == 1) pageJsonPath = found.single;
      }
    }

    final page = Page.read(pageJsonPath);
    final screenClass = screenClassOf(page.id);

    // 2. Prepare reusable Flutter 3.47.0 comparison harness (with pictures asset dir).
    final harness = Directory(harnessDir ?? '${tmp.path}/harness')..createSync(recursive: true);
    final picsAssetDir = Directory('${harness.path}/pictures')..createSync(recursive: true);
    File('${picsAssetDir.path}/.keep').writeAsStringSync('');
    var copiedNewPic = false;
    if (page.picsDir != null && Directory(page.picsDir!).existsSync()) {
      for (final f in Directory(page.picsDir!).listSync().whereType<File>()) {
        final dest = File('${picsAssetDir.path}/${f.uri.pathSegments.last}');
        if (!dest.existsSync()) {
          f.copySync(dest.path);
          copiedNewPic = true;
        }
      }
    }
    final pubspec = File('${harness.path}/pubspec.yaml');
    final needsPubGet = !pubspec.existsSync() || !pubspec.readAsStringSync().contains('pictures/') || copiedNewPic;
    if (needsPubGet) {
      pubspec.writeAsStringSync('''
name: h2f_check_harness
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  flutter:
    sdk: flutter
  css_box: ^0.1.7
  flutter_svg: ^2.2.0
dev_dependencies:
  flutter_test:
    sdk: flutter
flutter:
  assets:
    - pictures/
''');
      final pg = Process.runSync(_flutter347, ['pub', 'get'], workingDirectory: harness.path);
      if (pg.exitCode != 0) {
        stderr.writeln('Harness pub get failed:\n${pg.stdout}\n${pg.stderr}');
        exitCode = 1;
        return;
      }
    }

    // 3. Emit immutable Stage-4 reference R (with keys for checker) into harness/lib/ref/ & collect ledger.
    final refDir = Directory('${harness.path}/lib/ref');
    if (refDir.existsSync()) refDir.deleteSync(recursive: true);
    final refEmitted = emitPages(
      [page],
      refDir.path,
      Options(keys: true, states: states, plain: true, referenceOnly: true, fillFrame: fillFrame, sourceShapeOnly: true),
    );
    final screenFile = refEmitted.emitters.single.fileName;
    final ledger = List<CheckedCandidateSite>.unmodifiable(refEmitted.emitters.single.enumeratedSites);

    // Also count pure-reference widget metrics (without keys, formatted for apples-to-apples dartLines).
    final refCleanDir = '${tmp.path}/ref_clean';
    final refCleanOut = emitPages(
      [page],
      refCleanDir,
      Options(keys: false, states: states, plain: true, referenceOnly: true, fillFrame: fillFrame, sourceShapeOnly: true),
    );
    Process.runSync(_dart347, ['format', refCleanDir]);
    final refCleanCode = Directory(refCleanDir)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => f.readAsStringSync())
        .join('\n');
    final refMetrics = _countDartWidgets(refCleanCode);
    // Keep reference clean emitter variable referenced.
    if (refCleanOut.emitters.isEmpty) throw StateError('No reference emitter');

    final probeWidths = <int>{320, 390, 768, 1440, 1920, ...page.bands.where((b) => b >= 320 && b <= 1920)}.toList()..sort();

    // Run live Flutter check for a given tolerance.
    ({CheckedEngineResult engine, Map<String, dynamic> metrics, int elapsedMs}) runForTolerance(double tolPx) {
      final sw = Stopwatch()..start();
      const maxChanged = 0.005;
      const maxMean = 0.5 / 255.0;

      // Map boxId -> siteIds for blame attribution.
      final sitesByNode = <String, List<String>>{};
      for (final s in ledger) {
        sitesByNode.putIfAbsent(s.sourceNodeId, () => []).add(s.siteId);
      }

      final result = CheckedRuleEngine.run(
        orderedLedger: ledger,
        maxTrialAttempts: 5,
        maxFinalReplays: 4,
        isolateByFamily: true,
        runner: (activeSiteIds, {required coldCache}) {
          final candDir = Directory('${harness.path}/lib/cand');
          if (candDir.existsSync()) candDir.deleteSync(recursive: true);
          emitPages(
            [page],
            candDir.path,
            Options(
              keys: true,
              states: states,
              plain: true,
              referenceOnly: true,
              fillFrame: fillFrame,
              checkedSites: activeSiteIds,
              sourceShapeOnly: true,
            ),
          );

          final resPath = '${tmp.path}/trial_result.json';
          if (File(resPath).existsSync()) File(resPath).deleteSync();
          File('${harness.path}/test/check_pair_test.dart')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(
              _harnessTestSource(
                refFile: screenFile,
                candFile: screenFile,
                refClass: screenClass,
                candClass: screenClass,
                probeWidths: probeWidths,
                dprs: dprs,
                tolerancePx: tolPx,
                maxChangedFraction: maxChanged,
                maxMeanError: maxMean,
                resultJsonPath: resPath,
              ),
            );

          final run = Process.runSync(_flutter347, ['test', '--no-pub', '--timeout=120s', 'test/check_pair_test.dart'], workingDirectory: harness.path);
          if (run.exitCode != 0 || !File(resPath).existsSync()) {
            stderr.writeln('  trial failed (exit=${run.exitCode}): ${(run.stdout as String).split('\n').take(35).join('\n')}');
            return TrialEvaluation(
              verdict: ComparisonVerdict(passed: false, rejections: ['flutter-test-error:${run.exitCode}']),
              blamedSiteIds: activeSiteIds,
              unlocatedPixelBudgetOnly: false,
              visitedTuples: 0,
              domainComplete: false,
            );
          }

          final data = jsonDecode(File(resPath).readAsStringSync()) as Map<String, dynamic>;
          final failingBoxes = (data['failingBoxes'] as Map).cast<String, num>();
          final pixelBlamedBoxes = ((data['pixelBlamedBoxes'] as Map?) ?? const {}).cast<String, num>();
          final pixelFailed = data['pixelBudgetExceeded'] as bool;
          final visited = (data['visitedTuples'] as num).toInt();

          if (failingBoxes.isEmpty && !pixelFailed) {
            return TrialEvaluation(
              verdict: const ComparisonVerdict(passed: true, rejections: []),
              blamedSiteIds: const {},
              unlocatedPixelBudgetOnly: false,
              visitedTuples: visited,
              domainComplete: false,
            );
          }

          // Attribute localized geometry/intrinsic/baseline failures first, then localized per-box pixel failures.
          final blamed = <String>{};
          for (final boxId in failingBoxes.keys) {
            for (final sid in sitesByNode[boxId] ?? const <String>[]) {
              if (activeSiteIds.contains(sid)) blamed.add(sid);
            }
          }
          if (blamed.isEmpty && pixelFailed && pixelBlamedBoxes.isNotEmpty) {
            for (final boxId in pixelBlamedBoxes.keys) {
              for (final sid in sitesByNode[boxId] ?? const <String>[]) {
                if (activeSiteIds.contains(sid)) blamed.add(sid);
              }
            }
          }

          if (failingBoxes.isEmpty && pixelFailed && blamed.isEmpty) {
            return TrialEvaluation(
              verdict: ComparisonVerdict(
                passed: false,
                rejections: ['pixel-budget:changed=${data['worstChangedFraction']},mean=${data['worstMeanError']}'],
              ),
              blamedSiteIds: const {},
              unlocatedPixelBudgetOnly: true,
              visitedTuples: visited,
              domainComplete: false,
            );
          }

          return TrialEvaluation(
            verdict: ComparisonVerdict(
              passed: false,
              rejections: [
                for (final e in failingBoxes.entries.take(5)) 'box:${e.key}=${e.value.toStringAsFixed(3)}px',
                if (pixelFailed)
                  'pixel-budget:changed=${(data['worstChangedFraction'] as num).toStringAsFixed(4)},mean=${(data['worstMeanError'] as num).toStringAsFixed(5)}',
              ],
            ),
            blamedSiteIds: blamed.isEmpty ? activeSiteIds : blamed,
            unlocatedPixelBudgetOnly: false,
            visitedTuples: visited,
            domainComplete: false,
          );
        },
      );

      // Measure final verified widget metrics for this tolerance (formatted).
      final tolDir = '${tmp.path}/tol_${tolPx.toString().replaceAll('.', '_')}';
      emitPages(
        [page],
        tolDir,
        Options(
          keys: false,
          states: states,
          plain: true,
          referenceOnly: true,
          fillFrame: fillFrame,
          checkedSites: result.acceptedSiteIds,
          sourceShapeOnly: true,
        ),
      );
      Process.runSync(_dart347, ['format', tolDir]);
      final dartCode = Directory(tolDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      final m = _countDartWidgets(dartCode);
      return (
        engine: result,
        metrics: {
          'tolerancePx': tolPx,
          'acceptedSites': result.acceptedSiteIds.length,
          'rejectedSites': result.rejectedSiteIds.length,
          'retiredAtCap': result.retiredAtCapSiteIds.length,
          'retiredByPixelBudget': result.retiredByPixelBudgetSiteIds.length,
          'retiredThatPassAlone': result.retiredThatPassAloneCount,
          'cssBoxWidgets': m.cssBox,
          'standardWidgets': m.standard,
          'totalWidgets': m.total,
          'standardWidgetShare': m.standardShare,
          'dartLines': m.dartLines,
          'visitedTuples': result.visitedTuples,
          'domainCoverage': result.domainCoverageLabel,
          'elapsedMs': sw.elapsedMilliseconds,
        },
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    final sweepResults = <Map<String, dynamic>>[];
    CheckedEngineResult? primaryEngine;
    if (sweepTolerances) {
      for (final tol in const [0.0, 0.5, 1.0]) {
        final r = runForTolerance(tol);
        sweepResults.add(r.metrics);
        if (tol == tolerance) primaryEngine = r.engine;
      }
    }
    primaryEngine ??= runForTolerance(tolerance).engine;

    // 4. Write the final verified package at the chosen tolerance (one form per node, zero switches).
    final absOut = Directory(outDir).absolute.path;
    final converted = writePackage(
      [page],
      absOut,
      options: Options(
        keys: false,
        states: states,
        plain: true,
        referenceOnly: true,
        fillFrame: fillFrame,
        checkedSites: primaryEngine.acceptedSiteIds,
        sourceShapeOnly: true,
        splitStyles: splitStyles,
      ),
    );

    final emittedDart = <String, String>{};
    for (final f in Directory('$absOut/lib').listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.dart')) {
        emittedDart[f.path.substring('$absOut/'.length)] = f.readAsStringSync();
      }
    }
    final shapeLint = _lintExit4(emittedDart);
    final finalDartCode = emittedDart.values.join('\n');
    final finalMetrics = _countDartWidgets(finalDartCode);

    final report = {
      'format': 'h2f.conversion-report/0.1',
      'pageId': page.id,
      'sourceLines': sourceLines,
      'policy': {
        'tolerancePx': tolerance,
        'maxChangedPixelFraction': 0.005,
        'maxMeanPixelError': 0.5 / 255.0,
        'domain': 'widths 320..1920 @ DPR ${dprs.join(",")}',
        'domainCoverage': primaryEngine.domainCoverageLabel,
        'fillFrame': fillFrame,
      },
      'referenceBaseline': {
        'cssBoxWidgets': refMetrics.cssBox,
        'standardWidgets': refMetrics.standard,
        'totalWidgets': refMetrics.total,
        'standardWidgetShare': refMetrics.standardShare,
        'dartLines': refMetrics.dartLines,
      },
      'finalVerified': {
        'cssBoxWidgets': finalMetrics.cssBox,
        'standardWidgets': finalMetrics.standard,
        'totalWidgets': finalMetrics.total,
        'standardWidgetShare': finalMetrics.standardShare,
        'dartLines': finalMetrics.dartLines,
        'enumeratedSites': ledger.length,
        'acceptedSites': primaryEngine.acceptedSiteIds.length,
        'rejectedSites': primaryEngine.rejectedSiteIds.length,
        'retiredAtCap': primaryEngine.retiredAtCapSiteIds.length,
        'retiredByPixelBudget': primaryEngine.retiredByPixelBudgetSiteIds.length,
        'retiredThatPassAlone': primaryEngine.retiredThatPassAloneCount,
        'visitedTuples': primaryEngine.visitedTuples,
      },
      'exit4ShapeLint': shapeLint,
      if (sweepResults.isNotEmpty) 'toleranceSweep': sweepResults,
      'ledger': [for (final e in primaryEngine.ledgerEntries) e.toJson()],
      'totalElapsedMs': watch.elapsedMilliseconds,
    };
    File('$absOut/conversion-report.json').writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(report)}\n');

    stdout.writeln(
      'check_convert ${page.id} (${converted.name}): '
      'enumerated=${ledger.length}, accepted=${primaryEngine.acceptedSiteIds.length}, '
      'rejected=${primaryEngine.rejectedSiteIds.length}, retiredPixel=${primaryEngine.retiredByPixelBudgetSiteIds.length}, '
      'standard=${finalMetrics.standard}/${finalMetrics.total} (${(finalMetrics.standardShare * 100).toStringAsFixed(1)}%), '
      'exit4Lint=${shapeLint['passed']}, elapsed=${watch.elapsedMilliseconds}ms',
    );
  } finally {
    tmp.deleteSync(recursive: true);
  }
}
