/// `dart run h2f:emit <page.json>... -o <dir> [--keys] [--each] [--no-format] [--no-names] [--stats <file>]`
///
/// Writes `<screen>.dart` for each page and `tokens.dart` for what they share.
/// With `--each` every page goes into `<dir>/<page-id>/` with its own tokens.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';

Future<void> main(List<String> args) async {
  final inputs = <String>[];
  String? out;
  var keys = false, each = false, format = true, names = true;
  String? statsPath;
  LayoutPolicy? layoutPolicy;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    switch (a) {
      case '-o' || '--out':
        out = args[++i];
      case '--keys':
        keys = true;
      case '--each':
        each = true;
      case '--no-format':
        format = false;
      case '--no-names':
        names = false;
      case '--stats':
        statsPath = args[++i];
      case '--layout-policy':
        final raw = args[++i];
        layoutPolicy = LayoutPolicy.values.asNameMap()[raw];
        if (layoutPolicy == null) {
          stderr.writeln(
            '--layout-policy expects one of ${LayoutPolicy.values.map((p) => p.name).join(', ')} (got "$raw")',
          );
          exitCode = 64;
          return;
        }
      case '-h' || '--help':
        stdout.writeln(
          'dart run h2f:emit <page.json>... -o <dir> [--keys] [--each] [--no-format] [--no-names] [--layout-policy <chromeExact|responsive>]',
        );
        return;
      default:
        inputs.add(a);
    }
  }
  if (inputs.isEmpty || out == null) {
    stderr.writeln('usage: dart run h2f:emit <page.json>... -o <dir> [--keys] [--each]');
    exitCode = 64;
    return;
  }
  final options = Options(keys: keys, names: names, layoutPolicy: layoutPolicy);
  final written = <String>[];
  final emitters = <Emitter>[];
  if (each) {
    for (final input in inputs) {
      final page = Page.read(input);
      final e = emitPages([page], '$out/${page.id}', options);
      written.addAll(e.files);
      emitters.addAll(e.emitters);
    }
  } else {
    final e = emitPages([for (final i in inputs) Page.read(i)], out, options);
    written.addAll(e.files);
    emitters.addAll(e.emitters);
  }
  if (statsPath != null) {
    // What the pages use that the emitter draws only in part, and on how
    // many elements.
    final gaps = <String, int>{};
    final pages = <String, int>{};
    for (final e in emitters) {
      for (final g in e.stats.gaps.entries) {
        gaps[g.key] = (gaps[g.key] ?? 0) + g.value;
        pages[g.key] = (pages[g.key] ?? 0) + 1;
      }
    }
    final sorted = gaps.keys.toList()..sort((a, b) => gaps[b]!.compareTo(gaps[a]!));
    File(statsPath).writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'pages': emitters.length,
        'elements': emitters.fold<int>(0, (s, e) => s + e.stats.elements),
        'placeholders': emitters.fold<int>(0, (s, e) => s + e.stats.placeholders),
        'flexLines': emitters.fold<int>(0, (s, e) => s + e.stats.flexLines),
        'plainFlex': emitters.fold<int>(0, (s, e) => s + e.stats.plainFlex),
        // Each css_box widget the code calls, by the reason it is css_box.
        'cssBox': () {
          final m = <String, int>{};
          for (final e in emitters) {
            e.stats.cssBox.forEach((k, v) => m[k] = (m[k] ?? 0) + v);
          }
          return {for (final k in m.keys.toList()..sort((a, b) => m[b]!.compareTo(m[a]!))) k: m[k]};
        }(),
        'widgets': emitters.fold<int>(0, (s, e) => s + e.stats.widgets),
        'bandForks': emitters.fold<int>(0, (s, e) => s + e.stats.bandForks),
        'bandedPages': emitters.where((e) => e.stats.bands > 1).length,
        'widgetUses': emitters.fold<int>(0, (s, e) => s + e.stats.widgetUses),
        'maxBuildDepth': emitters.fold<int>(0, (s, e) => s > e.stats.maxBuildDepth ? s : e.stats.maxBuildDepth),
        'buildDepths': {for (final e in emitters) e.page.id: e.stats.maxBuildDepth},
        // The CSS classes whose elements are widgets, and how many widgets
        // each comes to (one where the class is the unit of reuse).
        'cssClasses': emitters.fold<int>(0, (s, e) => s + e.widgetsOfClass.length),
        'widgetsPerCssClass': () {
          final n = emitters.fold<int>(0, (s, e) => s + e.widgetsOfClass.length);
          final w = emitters.fold<int>(0, (s, e) => s + e.widgetsOfClass.values.fold<int>(0, (t, v) => t + v.length));
          return n == 0 ? null : double.parse((w / n).toStringAsFixed(3));
        }(),
        'cssClassesSplit': {
          for (final e in emitters)
            for (final MapEntry(:key, :value) in e.widgetsOfClass.entries)
              if (value.length > 1) '${e.page.id} $key': value.toList(),
        },
        'copied': {
          for (final e in emitters)
            if (e.copiedIds.isNotEmpty) e.page.id: e.copiedIds,
        },
        'gaps': {
          for (final k in sorted) k: {'uses': gaps[k], 'pages': pages[k]},
        },
      }),
    );
  }
  if (format && written.isNotEmpty) {
    final r = await Process.run(Platform.resolvedExecutable, ['format', ...written.where((f) => f.endsWith('.dart'))]);
    if (r.exitCode != 0) stderr.write(r.stderr);
  }
  stdout.writeln('wrote ${written.length} files to $out');
}
