/// PROCESS.md Change-File Validator and Per-Case Diff Tool.
///
/// Supports the five approved change kinds (PLAN.md + Decision 7):
/// `row`, `rule`, `shape`, `frame`, `cases`.
///
/// Usage:
///   `dart run tool/change_check.dart --validate change.json`
///   `dart run tool/change_check.dart --diff base_cases.json head_cases.json`
library;

import 'dart:convert';
import 'dart:io';

const allowedChangeKinds = {'row', 'rule', 'shape', 'frame', 'cases'};

class CaseDiffResult {
  const CaseDiffResult({
    required this.gained,
    required this.lost,
    required this.missing,
    required this.worsened,
    required this.totalBase,
    required this.totalHead,
  });

  final List<String> gained;
  final List<String> lost;
  final List<String> missing;
  final List<String> worsened;
  final int totalBase;
  final int totalHead;

  bool get passed => lost.isEmpty && missing.isEmpty;

  Map<String, dynamic> toJson() => {
        'passed': passed,
        'totalBase': totalBase,
        'totalHead': totalHead,
        'gained': gained,
        'lost': lost,
        'missing': missing,
        'worsened': worsened,
      };
}

/// Compare base and head case result maps (`caseId -> {passed: bool, error?: num}`).
/// PROCESS.md: per case, never in total. Every base case must appear at head;
/// any missing, skipped, or regressed case stops the merge.
CaseDiffResult diffCases(
  Map<String, Map<String, dynamic>> base,
  Map<String, Map<String, dynamic>> head,
) {
  final gained = <String>[];
  final lost = <String>[];
  final missing = <String>[];
  final worsened = <String>[];

  final baseIds = base.keys.toList()..sort();
  for (final id in baseIds) {
    final b = base[id]!;
    final h = head[id];
    if (h == null || h['skipped'] == true) {
      missing.add(id);
      continue;
    }
    final bPass = b['passed'] == true;
    final hPass = h['passed'] == true;
    if (bPass && !hPass) {
      lost.add(id);
    } else if (!bPass && hPass) {
      gained.add(id);
    } else if (!bPass && !hPass) {
      final bErr = (b['error'] as num?)?.toDouble();
      final hErr = (h['error'] as num?)?.toDouble();
      if (bErr != null && hErr != null && hErr > bErr + 1e-9) {
        worsened.add('$id:${bErr.toStringAsFixed(3)}->${hErr.toStringAsFixed(3)}');
      }
    }
  }

  final headIds = head.keys.toList()..sort();
  for (final id in headIds) {
    if (!base.containsKey(id) && head[id]!['passed'] == true) {
      gained.add(id);
    }
  }

  return CaseDiffResult(
    gained: gained,
    lost: lost,
    missing: missing,
    worsened: worsened,
    totalBase: base.length,
    totalHead: head.length,
  );
}

/// Validate a PROCESS.md change declaration JSON map.
List<String> validateChange(Map<String, dynamic> doc) {
  final errors = <String>[];
  final kind = doc['kind'];
  if (kind is! String || !allowedChangeKinds.contains(kind)) {
    errors.add('invalid kind "$kind"; expected one of ${allowedChangeKinds.join(", ")}');
  }

  final ids = doc['ids'];
  if (ids is! List || ids.isEmpty || ids.any((e) => e is! String || e.trim().isEmpty)) {
    errors.add('ids must be a non-empty list of non-empty row/rule/layer-test IDs');
  }

  if (kind == 'frame') {
    final layerTest = doc['layerTest'];
    if (layerTest is! String || layerTest.trim().isEmpty) {
      errors.add('frame change must declare a failing-before/passing-after layerTest');
    }
  }

  if (kind == 'cases' && doc['touchesConverterCode'] == true) {
    errors.add('cases change may not touch converter code');
  }

  final hashes = doc['hashes'];
  if (hashes is! Map) {
    errors.add('hashes map is required (matrix, cases, pins)');
  } else {
    for (final req in const ['matrix', 'cases', 'pins']) {
      if (hashes[req] is! String || (hashes[req] as String).trim().isEmpty) {
        errors.add('hashes.$req must be a non-empty digest string');
      }
    }
  }

  final suites = doc['suites'];
  if (suites is! List || suites.isEmpty) {
    errors.add('suites must be a non-empty list of executed suite records');
  } else {
    for (var i = 0; i < suites.length; i++) {
      final s = suites[i];
      if (s is! Map) {
        errors.add('suites[$i] must be an object');
        continue;
      }
      if (s['name'] is! String || (s['name'] as String).trim().isEmpty) {
        errors.add('suites[$i].name is required');
      }
      final lost = s['lost'];
      final missing = s['missing'];
      if (lost is! List) {
        errors.add('suites[$i].lost must be a list of case IDs');
      } else if (lost.isNotEmpty) {
        errors.add('suites[${s['name']}] has ${lost.length} lost case(s): ${lost.take(5).join(", ")}');
      }
      if (missing is List && missing.isNotEmpty) {
        errors.add('suites[${s['name']}] has ${missing.length} missing/skipped case(s): ${missing.take(5).join(", ")}');
      }
    }
  }

  return errors;
}

void main(List<String> args) {
  if (args.length == 2 && args[0] == '--validate') {
    final doc = jsonDecode(File(args[1]).readAsStringSync()) as Map<String, dynamic>;
    final errs = validateChange(doc);
    if (errs.isEmpty) {
      stdout.writeln('change_check: PASS (${doc['kind']} -> ${(doc['ids'] as List).join(", ")})');
      return;
    }
    for (final e in errs) {
      stderr.writeln('change_check FAIL: $e');
    }
    exitCode = 1;
    return;
  }

  if (args.length == 3 && args[0] == '--diff') {
    final baseRaw = (jsonDecode(File(args[1]).readAsStringSync()) as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, (v as Map).cast<String, dynamic>()),
    );
    final headRaw = (jsonDecode(File(args[2]).readAsStringSync()) as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, (v as Map).cast<String, dynamic>()),
    );
    final diff = diffCases(baseRaw, headRaw);
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(diff.toJson()));
    if (!diff.passed) exitCode = 1;
    return;
  }

  stderr.writeln('usage: dart run tool/change_check.dart --validate <change.json> | --diff <base.json> <head.json>');
  exitCode = 64;
}
