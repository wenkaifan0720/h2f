// Render only the development manifests supplied by the frozen-baseline analysis.
import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';

void main(List<String> args) {
  final entries = jsonDecode(File(args[0]).readAsStringSync()) as List;
  final target = Directory(args[1])..createSync(recursive: true);
  for (final entry in entries) {
    final tokens = Tokens();
    final emitter = Emitter(
      Page.read(entry['fixture']),
      tokens,
      options: const Options(
        keys: true,
        states: false,
        plain: true,
        familyPerPage: true,
      ),
    );
    emitter.lower();
    emitter.render();
    tokens.frozen = true;
    final out = File(
      '${target.path}/${entry['module']}/${entry['id']}.dart.gz',
    );
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(gzip.encode(utf8.encode(emitter.render())));
  }
  stdout.writeln(
    'Recorded emitted code for ${entries.length} static development failures.',
  );
}
