// The guard's Flutter side: pumps every emitted page at the guard's widths
// and writes the boxes of its keyed elements and a screenshot next to the
// page's page.json (boxes.flutter.<w>.json, shot.flutter.<w>.png).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

// The guard reads an inline element's box from its flow, which css_box
// does not export.
// ignore: implementation_imports
import 'package:css_box/src/inline_flow.dart' show RenderInlineFlow;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_harness/registry.dart';

final _id = RegExp(r'^e\d+(::(before|after))?$');
const _shot = Key('h2f-shot');

/// A state key as the oracle's files name it: `:` as `_`, a space as `+`.
String _file(String key) => key.replaceAll(':', '_').replaceAll(' ', '+');

/// A grey pixel, for a picture the corpus does not have.
final _grey = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mN4+P/ffwAJdQPxcaPJxAAAAABJRU5ErkJggg==',
);

void main() {
  final loaded = <String>{};
  final errors = <String, List<String>>{};

  Future<void> loadFonts(GuardPage p) async {
    final byFamily = <String, List<String>>{};
    for (final (family, path) in p.fonts) {
      if (loaded.add('$family|$path') && File(path).existsSync()) {
        byFamily.putIfAbsent(family, () => []).add(path);
      }
    }
    for (final e in byFamily.entries) {
      final loader = FontLoader(e.key);
      for (final path in e.value) {
        loader.addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        );
      }
      await loader.load();
    }
  }

  Future<void> precache(ImageProvider provider) {
    final done = Completer<void>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (_, _) {
        if (!done.isCompleted) done.complete();
        stream.removeListener(listener);
      },
      onError: (e, _) {
        if (!done.isCompleted) done.complete();
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    return done.future;
  }

  tearDownAll(() {
    if (errorLog.isEmpty) return;
    File(errorLog)
      ..createSync(recursive: true)
      ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(errors));
  });

  for (final p in guardPages) {
    // Every width draws the page, each state, and five moments of each
    // motion: half a second a frame on top of the usual ten minutes.
    final frames = p.widths.length * (1 + p.states.length + 5 * p.motion.length) + p.sweep.length;
    testWidgets(p.id, timeout: Timeout(Duration(minutes: 10, milliseconds: 500 * frames)), (tester) async {
      // flutter_test draws shadows as solid blocks for goldens; the guard
      // compares against Chrome's blurred ones.
      // The flag is put back before the test ends (its invariants are
      // checked before the tear-downs run).
      debugDisableShadows = false;
      // Large photographic pages (25+ decoded photos) exceed Flutter's 100 MiB
      // default ImageCache and evict earlier precached hero images.
      PaintingBinding.instance.imageCache.maximumSizeBytes = 512 << 20;
      await tester.runAsync(() => loadFonts(p));
      final providers = <String, ImageProvider>{};
      ImageProvider picture(String id) => providers.putIfAbsent(id, () {
        // The extensions the resolver writes a raster as (an svg picture is
        // drawn from its markup in the page).
        final f = [
          for (final ext in const ['png', 'jpg', 'gif', 'webp']) File('${p.picsDir}/$id.$ext'),
        ].where((f) => f.existsSync()).firstOrNull;
        return MemoryImage(f?.readAsBytesSync() ?? _grey);
      });
      p.setPictures(picture);
      await tester.runAsync(() async {
        for (final id in p.pictures) {
          await precache(picture(id));
        }
      });
      final problems = <String>[];
      final height = p.height;
      final forced = p.forced ?? ValueNotifier<Set<String>>(const {});
      double r(double v) => (v * 100).roundToDouble() / 100;

      /// The page in a window [w] wide.
      Future<void> show(double w) async {
        tester.view.physicalSize = Size(w, height);
        tester.view.devicePixelRatio = 1;
        // The dark scheme is the platform's brightness while a key of it
        // is held on.
        await tester.pumpWidget(
          ValueListenableBuilder<Set<String>>(
            valueListenable: forced,
            builder: (context, keys, child) => MediaQuery(
              data: MediaQueryData(
                size: Size(w, height),
                platformBrightness: keys.any((k) => k.split(' ').contains('scheme:dark'))
                    ? Brightness.dark
                    : Brightness.light,
              ),
              child: child!,
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: RepaintBoundary(
                key: _shot,
                child: ColoredBox(
                  color: const Color(0xFFFFFFFF),
                  child: p.build(),
                ),
              ),
            ),
          ),
        );
      }

      Future<void> mount(double w) async {
        await show(w);
        // flutter_svg decodes off the frame: draw again once it has.
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(() => vg.waitForPendingDecodes());
          await tester.pump();
        }
      }

      /// A fresh page: its states, transitions and animations from the start.
      Future<void> remount(double w) async {
        await tester.pumpWidget(const SizedBox());
        forced.value = const {};
        await mount(w);
      }

      /// The boxes of the keyed elements as the page stands.
      Map<String, List<double>> collect() {
        final boxes = <String, List<double>>{};
        void visit(Element e) {
          final key = e.widget.key;
          // An inline element is no widget of its own: its flow knows its
          // fragments, and reports their union as a browser does.
          final flow = e.renderObject;
          if (flow is RenderInlineFlow &&
              flow.attached &&
              flow.hasSize &&
              e.widget.key != _shot) {
            final m = flow.getTransformTo(null);
            for (final MapEntry(key: k, value: rect) in flow.boxRects.entries) {
              if (k is ValueKey<String> && _id.hasMatch(k.value)) {
                final b = MatrixUtils.transformRect(m, rect);
                boxes[k.value] = [r(b.left), r(b.top), r(b.width), r(b.height)];
              }
            }
          }
          if (key is ValueKey<String> && _id.hasMatch(key.value)) {
            final ro = e.renderObject;
            if (ro is RenderBox && ro.attached && ro.hasSize) {
              // The bounding box of the transformed border box, as
              // getBoundingClientRect reports it.
              final b = MatrixUtils.transformRect(
                ro.getTransformTo(null),
                Offset.zero & ro.size,
              );
              boxes[key.value] = [r(b.left), r(b.top), r(b.width), r(b.height)];
            }
          }
          e.visitChildren(visit);
        }

        tester.binding.rootElement!.visitChildren(visit);
        return boxes;
      }

      void capture(double w, String name) {
        final thrown = tester.takeException();
        if (thrown != null)
          problems.add('$name: ${'$thrown'.split('\n').first}');
        _writeNew('${p.dir}/boxes.flutter.$name.json').writeAsStringSync(
          jsonEncode({
            'width': w.toInt(),
            'height': height.toInt(),
            'boxes': collect(),
          }),
        );
      }

      // The state and motion frames shot: every one, or where the oracle has
      // more than [_frameShots], that many spread evenly over them.
      final chromeFrames = _frameShots == 0
          ? 0
          : Directory(p.dir).listSync().where((e) {
              final n = e.path.split('/').last;
              return n.startsWith('shot.chrome.') && n.contains('@');
            }).length;
      final shotStride = chromeFrames > _frameShots && _frameShots > 0
          ? (chromeFrames / _frameShots).ceil()
          : 1;
      var shotFrames = 0;

      /// The page as drawn, for the frame [name] the oracle has a shot of:
      /// the rest, a state held on, a moment of a transition.
      Future<void> shoot(String name, {bool frame = false}) async {
        if (!File('${p.dir}/shot.chrome.$name.png').existsSync()) return;
        if (frame && shotFrames++ % shotStride != 0) return;
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          _writeNew('${p.dir}/shot.flutter.$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      // A transition starts on the frame after the change and runs on the
      // frames after that: three frames 2 s apart (or the oracle's longest
      // moment, where that is more) finish any of them.
      final step = Duration(milliseconds: math.max(2000, p.longest + 100));
      Future<void> settle() async {
        for (var i = 0; i < 3; i++) {
          await tester.pump(step);
        }
      }

      for (final w in p.widths) {
        await remount(w);
        if (p.settle > 0) await tester.pump(Duration(milliseconds: p.settle));
        final name = w.toInt();
        capture(w, '$name');
        await shoot('$name');

        // FORMAT v2: each state held on, its transitions finished. Where a
        // state settles depends on it alone, so one goes straight to the
        // next.
        for (final key in p.states) {
          forced.value = {key};
          await tester.pump();
          await settle();
          capture(w, '$name@${_file(key)}');
          await shoot('$name@${_file(key)}', frame: true);
          // A page with animations keeps the oracle's clock: each state
          // goes off and settles before the next, as the oracle drew them.
          if (p.settle > 0) {
            forced.value = const {};
            await settle();
          }
        }
        forced.value = const {};
        await settle();

        // Motion: a transition from the change at t=0 (`~out`: back from
        // the state), an animation from the page's start, at the oracle's ms.
        for (final (key, base, byWidth) in p.motion) {
          const at = [0, 25, 50, 75, 100];
          // Where a range changes the transition's length, the oracle drew
          // this width at its own moments.
          final ms = byWidth[w.round()] ?? base;
          final out = key.endsWith('~out');
          final state = out ? key.substring(0, key.length - 4) : key;
          // An animation runs from the page's start, so it gets a fresh
          // page, and is drawn alone, the others where they end. A
          // transition runs from the page at rest: on a page with no
          // animation, what the one before left on goes off and settles; on
          // one with animations, the page starts again, so they are where
          // the oracle had them.
          if (key.startsWith('anim:')) {
            await remount(w);
            forced.value = {key};
          } else {
            if (p.settle > 0) {
              await remount(w);
              await tester.pump(Duration(milliseconds: p.settle));
            } else {
              forced.value = const {};
              await settle();
            }
            if (out) {
              forced.value = {state};
              await tester.pump();
              await settle();
            }
            forced.value = out ? const {} : {state};
          }
          var now = 0;
          for (var i = 0; i < ms.length && i < at.length; i++) {
            await tester.pump(Duration(milliseconds: ms[i] - now));
            now = ms[i];
            capture(w, '$name@${_file(key)}@t${at[i]}');
            await shoot('$name@${_file(key)}@t${at[i]}', frame: true);
          }
        }
        forced.value = const {};
      }

      // M5 C: the oracle's width sweep, the page at rest, boxes only. The
      // page stays mounted from one width to the next, as a window that is
      // resized.
      if (p.sweep.isNotEmpty) {
        await remount(p.sweep.first);
        if (p.settle > 0) await tester.pump(Duration(milliseconds: p.settle));
        final all = <String, Map<String, List<double>>>{};
        for (final w in p.sweep) {
          await show(w);
          await tester.pump();
          final thrown = tester.takeException();
          if (thrown != null)
            problems.add('sweep ${w.toInt()}: ${'$thrown'.split('\n').first}');
          all['${w.toInt()}'] = collect();
        }
        _writeNew('${p.dir}/boxes.flutter.sweep.json').writeAsStringSync(
          jsonEncode({
            'widths': [for (final w in p.sweep) w.toInt()],
            'height': height.toInt(),
            'boxes': all,
          }),
        );
      }
      if (_appFrame) {
        // Also mount inside Drip's DesignedScreen body wrapper (unbounded vertical
        // SingleChildScrollView + minHeight) and paint a frame so layout overflows,
        // unbounded Spacer/Expanded, and paint-time NaN/Rect errors are caught.
        final savedOnError = FlutterError.onError;
        final frameErrs = <String>[];
        FlutterError.onError = (details) {
          final lines = details.toString().split('\n');
          final wIdx = lines.indexWhere((l) => l.contains('relevant error-causing widget'));
          final who = (wIdx >= 0 && wIdx + 2 < lines.length)
              ? ' @ ${lines[wIdx + 1].trim()} (${lines[wIdx + 2].trim().split('/').last})'
              : '';
          frameErrs.add('${details.exceptionAsString().split('\n').first}$who');
        };
        try {
          await tester.pumpWidget(const SizedBox());
          for (final w in p.widths) {
            frameErrs.clear();
            try {
              await tester.pumpWidget(const SizedBox());
              tester.view.physicalSize = Size(w, height);
              tester.view.devicePixelRatio = 1;
              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData(size: Size(w, height)),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: RepaintBoundary(
                      key: _shot,
                      child: ColoredBox(
                        color: const Color(0xFFFFFFFF),
                        child: SingleChildScrollView(
                          physics: const ClampingScrollPhysics(),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: height, minWidth: w, maxWidth: w),
                            child: p.build(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump();
              final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
              await tester.runAsync(() async {
                final img = await boundary.toImage(pixelRatio: 1);
                img.dispose();
              });
            } catch (e) {
              frameErrs.add('$e'.split('\n').first);
            }
            final thrown = tester.takeException();
            if (thrown != null) frameErrs.add('$thrown'.split('\n').first);
            for (final msg in frameErrs.toSet()) {
              problems.add('app-frame ${w.toInt()}: $msg');
            }
          }
          await tester.pumpWidget(const SizedBox());
        } finally {
          FlutterError.onError = savedOnError;
        }
      }
      if (problems.isNotEmpty) errors[p.id] = problems;
      debugDisableShadows = true;
      addTearDown(tester.view.reset);
    });
  }
}

/// [path] as a new file: one already there is unlinked first, so a file
/// hard-linked into another folder (the fixtures' frames are) keeps its
/// bytes there.
/// At most this many state and motion frames of a page are shot, evenly
/// spread (0: every one). A wild page has thousands; at the size of the
/// page each, all of them would be gigabytes and hours a set
/// (`guard.dart --frame-shots`).
const _frameShots = int.fromEnvironment('H2F_FRAME_SHOTS');
const _appFrame = bool.fromEnvironment('H2F_APP_FRAME');

File _writeNew(String path) {
  final f = File(path);
  if (f.existsSync()) f.deleteSync();
  return f;
}