/// Emit every page under the given folders, each on its own, and list the
/// pages whose emission throws (FORMAT v2.4: the emitter never throws on a
/// value it cannot use; it logs a gap and draws as if the declaration were
/// absent).
///
/// `dart run tool/check.dart <dir>... -o <out> [--keys]`
///
/// A page is any folder with a page.json, at any depth (the WPT corpus nests
/// them by suite). Each is written to `<out>/<its path under its dir>/`, so
/// `dart analyze <out>` in a package that has css_box and flutter_svg (the
/// harness) shows whether each compiles. The throws go to stdout and to
/// `<out>/throws.json`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';

void main(List<String> args) {
  final dirs = <String>[];
  String? out;
  var keys = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '-o' || '--out':
        out = args[++i];
      case '--keys':
        keys = true;
      default:
        dirs.add(args[i]);
    }
  }
  if (dirs.isEmpty || out == null) {
    stderr.writeln('usage: dart run tool/check.dart <dir>... -o <out> [--keys]');
    exitCode = 64;
    return;
  }
  final options = Options(keys: keys);
  final throws = <String, String>{};
  var pages = 0;
  final watch = Stopwatch()..start();
  for (final dir in dirs) {
    final root = Directory(dir);
    final jsons = root.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('/page.json')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final j in jsons) {
      final rel = j.parent.path.substring(root.path.length).replaceFirst(RegExp('^/'), '');
      final name = '${root.path.split('/').last}/$rel';
      pages++;
      try {
        emitPages([Page.read(j.path)], '$out/$name', options);
      } on Object catch (e, st) {
        final where = st.toString().split('\n').firstWhere((l) => l.contains('package:h2f'), orElse: () => '');
        throws[name] = '${'$e'.split('\n').first} ${where.trim()}';
        stdout.writeln('THROWS $name: ${throws[name]}');
      }
    }
  }
  File('$out/throws.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(throws));
  stdout.writeln('emitted $pages pages in ${watch.elapsedMilliseconds} ms; ${throws.length} threw');
}
