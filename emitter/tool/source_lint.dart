/// P1 Converter Source Lint (`PROCESS.md#the-converter-s-source`, `PLAN.md` rule 4).
///
/// Enforces that converter source under `h2f/emitter/lib/src/pipeline/` and
/// `h2f/reader/src/stage2/` contains zero fixture names, page IDs, site names,
/// or branches on input identity.
library;

import 'dart:io';

final _forbiddenPatterns = <(String, RegExp)>[
  ('fixture-path', RegExp(r'fixtures/(?:v2/)?(?:dev|heldout|bench|catalog|general|states|wild|tags|taffy|wpt)\b')),
  ('heldout-name', RegExp(r'\b(?:heldout|bench-heldout|wild-heldout|tags-heldout)\b', caseSensitive: false)),
  ('page-id-branch', RegExp(r'\bpage\.id\s*==|\bscreenId\s*==')),
  ('local-machine-path', RegExp(r'/Users/|/Volumes/')),
  ('example-page-name', RegExp(r'\b(?:kitebase|skylark|harbor_gallery|streaks\.html|study3-try)\b', caseSensitive: false)),
];

/// Structural AST safety checks for emitter Dart source files (excluding `code.dart`
/// itself where `Call.rebuild` and `ListX.rebuild` are defined).
final _emitterAstLintPatterns = <(String, RegExp)>[
  (
    'unsafe-listx-rebuild',
    RegExp(r'\bListX\(\[\s*for\s*\([^)]*\bin\s+[a-zA-Z_]\w*\.items\b'),
  ),
  (
    'unsafe-call-rebuild',
    RegExp(r'\bCall\([a-zA-Z_]\w*\.name,\s*pos:\s*(?:pos|newPos|c\.pos),\s*named:\s*(?:named|newNamed|nextNamed)\b'),
  ),
  (
    'catastrophic-paren-regex',
    RegExp(r'\(\?:[^)]*\[\^\(\)\]\*\|'),
  ),
];

void main(List<String> args) {
  final emitterDir = File(Platform.script.toFilePath()).parent.parent;
  final targets = args.isNotEmpty
      ? [for (final a in args) Directory(a)]
      : [
          Directory('${emitterDir.path}/lib'),
          Directory('${emitterDir.path}/bin'),
          Directory('${emitterDir.parent.path}/reader/src'),
        ];

  final violations = <String>[];
  var scanned = 0;

  for (final dir in targets) {
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.dart') && !entity.path.endsWith('.ts')) continue;
      scanned++;
      final isEmitterDart = entity.path.endsWith('.dart') && !entity.path.endsWith('/code.dart');
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        for (final (name, rx) in _forbiddenPatterns) {
          if (rx.hasMatch(line)) {
            violations.add('${entity.path}:${i + 1}: [$name] ${line.trim()}');
          }
        }
        if (isEmitterDart) {
          for (final (name, rx) in _emitterAstLintPatterns) {
            if (rx.hasMatch(line)) {
              violations.add('${entity.path}:${i + 1}: [$name] ${line.trim()}');
            }
          }
        }
      }
    }
  }

  if (violations.isNotEmpty) {
    stderr.writeln('source_lint FAILED (${violations.length} violations across $scanned files):');
    for (final v in violations) {
      stderr.writeln('  $v');
    }
    exitCode = 1;
    return;
  }

  stdout.writeln('source_lint PASSED: 0 violations across $scanned pipeline source files.');
}
