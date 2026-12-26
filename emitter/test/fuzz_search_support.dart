/// Wave 25B shared fuzz search harness:
/// - Reproducible / randomized seed resolution (`H2F_FUZZ_SEED`) and per-harness seed derivation.
/// - Delta-debugging (`ddmin`) minimal shrinker for both IR `Node`/`Page` JSON trees and HTML pages.
/// - Shared 3-text-scale (`1.0`, `1.3`, `1.5`) live overflow test harness with positive broken-row and
///   broken-column control assertions (`__control_row_overflow`, `__control_col_overflow`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:h2f/h2f.dart';

/// Environment variable that overrides fixed regression seeds across fuzz harnesses.
const String defaultFuzzSeedEnvKey = 'H2F_FUZZ_SEED';

/// Standard 3-text-scale accessibility matrix (`1.0x`, `1.3x`, `1.5x`).
const List<double> defaultFuzzTextScales = [1.0, 1.3, 1.5];

/// Builds a `(width, height, scale)` matrix by crossing [viewports] with [scales].
List<(double, double, double)> buildViewportScaleMatrix({
  required List<(double, double)> viewports,
  List<double> scales = defaultFuzzTextScales,
}) => [
  for (final scale in scales)
    for (final (width, height) in viewports) (width, height, scale),
];

// ---------------------------------------------------------------------------
// Seed Resolution & Derivation
// ---------------------------------------------------------------------------

final Map<String, int> _processRandomSeeds = <String, int>{};
int _randomNonce = 0;

/// Derives a fresh 31-bit non-negative seed from [Random.secure] and wall-clock microseconds.
int generateRandomFuzzSeed() {
  final secure = Random.secure().nextInt(0x7FFFFFFF);
  final micros = DateTime.now().microsecondsSinceEpoch & 0x7FFFFFFF;
  _randomNonce = (_randomNonce + 0x9e3779b9) & 0xFFFFFFFF;
  final mixed = deriveHarnessSeed(secure ^ micros, 'rand_$_randomNonce');
  return mixed;
}

/// Deterministically derives a 31-bit non-negative harness-specific seed from [baseSeed] and [harnessTag].
///
/// Using this ensures multiple fuzz harnesses running under a single `H2F_FUZZ_SEED`
/// receive distinct PRNG streams while staying 100% reproducible.
int deriveHarnessSeed(int baseSeed, String harnessTag) {
  var h = (baseSeed ^ 0x811c9dc5) & 0xFFFFFFFF;
  h = (h * 0x01000193) & 0xFFFFFFFF;
  for (final unit in harnessTag.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xFFFFFFFF;
  }
  // Murmur3 / SplitMix32 avalanche finalizer.
  h ^= h >>> 16;
  h = (h * 0x85ebca6b) & 0xFFFFFFFF;
  h ^= h >>> 13;
  h = (h * 0xc2b2ae35) & 0xFFFFFFFF;
  h ^= h >>> 16;
  final out = h & 0x7FFFFFFF;
  return out == 0 ? 1 : out;
}

/// Parses a CLI or environment seed string (`<decimal>`, `0x<hex>`, or `'random'`).
int parseFuzzSeedString(String raw, {String sourceName = defaultFuzzSeedEnvKey}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw FormatException('Empty seed value for $sourceName');
  }
  if (trimmed.toLowerCase() == 'random') {
    return generateRandomFuzzSeed();
  }
  final parsed = int.tryParse(trimmed);
  if (parsed == null || parsed < 0) {
    throw FormatException(
      'Invalid $sourceName="$raw": expected non-negative integer (decimal or 0x... hex) or "random"',
    );
  }
  return parsed;
}

/// Resolves the active seed for a fuzz harness.
///
/// - When [envKey] is unset or empty, returns [defaultSeed] unchanged so CI stays 100% deterministic.
/// - When set to `'random'`, derives a fresh 31-bit non-negative seed and logs the exact seed so any
///   failure can be reproduced with `$envKey=<seed>`.
/// - When set to a decimal or `0x...` hex integer, parses it (and mixes via [deriveHarnessSeed] if
///   [harnessTag] is supplied so multiple harnesses get distinct streams from one override).
int resolveFuzzSeed(
  int defaultSeed, {
  String envKey = defaultFuzzSeedEnvKey,
  Map<String, String>? environment,
  String? harnessTag,
  void Function(String)? log,
}) {
  final env = environment ?? Platform.environment;
  final raw = env[envKey]?.trim();
  if (raw == null || raw.isEmpty) {
    return defaultSeed;
  }
  final emitLog = log ?? stderr.writeln;
  if (raw.toLowerCase() == 'random') {
    final baseSeed = environment == null
        ? _processRandomSeeds.putIfAbsent(envKey, generateRandomFuzzSeed)
        : generateRandomFuzzSeed();
    final resolved = harnessTag == null ? baseSeed : deriveHarnessSeed(baseSeed, harnessTag);
    if (harnessTag == null) {
      emitLog('[fuzz] $envKey=random -> seed=$resolved (reproduce with $envKey=$resolved)');
    } else {
      emitLog(
        '[fuzz] $envKey=random -> baseSeed=$baseSeed harness=$harnessTag seed=$resolved '
        '(reproduce with $envKey=$baseSeed)',
      );
    }
    return resolved;
  }
  final baseSeed = parseFuzzSeedString(raw, sourceName: envKey);
  final resolved = harnessTag == null ? baseSeed : deriveHarnessSeed(baseSeed, harnessTag);
  if (harnessTag == null) {
    emitLog('[fuzz] $envKey=$raw -> seed=$resolved');
  } else {
    emitLog('[fuzz] $envKey=$raw (base=$baseSeed) -> harness=$harnessTag seed=$resolved');
  }
  return resolved;
}

// ---------------------------------------------------------------------------
// Automatic Minimal Shrinker (IR Node/Page Trees & Multi-Section HTML)
// ---------------------------------------------------------------------------

/// Result returned by [shrinkNodeTree], [shrinkPageJson], and [shrinkHtmlSections].
class ShrinkResult<T> {
  const ShrinkResult({
    required this.originalSize,
    required this.shrunkSize,
    required this.steps,
    required this.minimalValue,
    this.budgetExhausted = false,
  });

  final int originalSize;
  final int shrunkSize;
  final int steps;
  final T minimalValue;
  final bool budgetExhausted;

  @override
  String toString() =>
      'ShrinkResult(originalSize: $originalSize, shrunkSize: $shrunkSize, steps: $steps, '
      'budgetExhausted: $budgetExhausted)';
}

class _ShrinkBudget {
  _ShrinkBudget({required this.maxSteps, required this.maxDuration}) : watch = Stopwatch()..start();

  final int maxSteps;
  final Duration maxDuration;
  final Stopwatch watch;
  int steps = 0;
  bool budgetExhausted = false;

  bool get exhausted {
    if (budgetExhausted) return true;
    if (steps >= maxSteps || watch.elapsed >= maxDuration) {
      budgetExhausted = true;
      return true;
    }
    return false;
  }

  bool probeSync(bool Function() fn) {
    if (exhausted) return false;
    steps++;
    return fn();
  }

  Future<bool> probeAsync(Future<bool> Function() fn) async {
    if (exhausted) return false;
    steps++;
    return fn();
  }
}

List<List<E>> _partition<E>(List<E> items, int n) {
  final chunks = <List<E>>[];
  final len = items.length;
  for (var i = 0; i < n; i++) {
    final start = (i * len) ~/ n;
    final end = ((i + 1) * len) ~/ n;
    if (end > start) {
      chunks.add(items.sublist(start, end));
    }
  }
  return chunks;
}

List<E> _ddminSync<E>(List<E> items, bool Function(List<E> subset) test, _ShrinkBudget budget, {bool tryEmpty = true}) {
  if (items.isEmpty || budget.exhausted) return items;
  if (tryEmpty && budget.probeSync(() => test(const []))) return const [];
  if (items.length == 1 || budget.exhausted) return items;

  var current = List<E>.of(items);
  var n = 2;

  while (current.length >= 2 && !budget.exhausted) {
    final len = current.length;
    final chunks = _partition(current, n);
    var reduced = false;

    for (final chunk in chunks) {
      if (budget.exhausted) break;
      if (budget.probeSync(() => test(chunk))) {
        current = chunk;
        n = 2;
        reduced = true;
        break;
      }
    }
    if (reduced) continue;

    // For n == 2, complements are identical to the two chunks just tested.
    if (n > 2 && !budget.exhausted) {
      for (var i = 0; i < chunks.length; i++) {
        if (budget.exhausted) break;
        final complement = <E>[
          for (var j = 0; j < chunks.length; j++)
            if (j != i) ...chunks[j],
        ];
        if (budget.probeSync(() => test(complement))) {
          current = complement;
          n = max(n - 1, 2);
          reduced = true;
          break;
        }
      }
      if (reduced) continue;
    }

    if (n >= len) break;
    n = min(len, n * 2);
  }
  return current;
}

Future<List<E>> _ddminAsync<E>(
  List<E> items,
  Future<bool> Function(List<E> subset) test,
  _ShrinkBudget budget, {
  bool tryEmpty = true,
}) async {
  if (items.isEmpty || budget.exhausted) return items;
  if (tryEmpty && await budget.probeAsync(() => test(const []))) return const [];
  if (items.length == 1 || budget.exhausted) return items;

  var current = List<E>.of(items);
  var n = 2;

  while (current.length >= 2 && !budget.exhausted) {
    final len = current.length;
    final chunks = _partition(current, n);
    var reduced = false;

    for (final chunk in chunks) {
      if (budget.exhausted) break;
      if (await budget.probeAsync(() => test(chunk))) {
        current = chunk;
        n = 2;
        reduced = true;
        break;
      }
    }
    if (reduced) continue;

    if (n > 2 && !budget.exhausted) {
      for (var i = 0; i < chunks.length; i++) {
        if (budget.exhausted) break;
        final complement = <E>[
          for (var j = 0; j < chunks.length; j++)
            if (j != i) ...chunks[j],
        ];
        if (await budget.probeAsync(() => test(complement))) {
          current = complement;
          n = max(n - 1, 2);
          reduced = true;
          break;
        }
      }
      if (reduced) continue;
    }

    if (n >= len) break;
    n = min(len, n * 2);
  }
  return current;
}

/// Deep-clones a JSON-like structure (`Map`, `List`, primitives).
Object? deepCloneJson(Object? value) {
  if (value is Map) {
    return <String, dynamic>{for (final e in value.entries) '${e.key}': deepCloneJson(e.value)};
  }
  if (value is List) {
    return <dynamic>[for (final item in value) deepCloneJson(item)];
  }
  return value;
}

bool _isElementNodeMap(Object? node) {
  if (node is! Map) return false;
  // Exclude bare text runs (`{'text': 'hello'}`).
  if (node.length == 1 && node.containsKey('text') && node['text'] is String) return false;
  return true;
}

/// Counts element nodes in an IR `Node` JSON map tree (excluding bare text runs).
int countNodeTreeElements(Object? node) {
  if (!_isElementNodeMap(node)) return 0;
  final map = node as Map;
  var count = 1;
  final children = map['children'];
  if (children is List) {
    for (final child in children) {
      count += countNodeTreeElements(child);
    }
  }
  return count;
}

Map<String, dynamic>? _nodeAtPath(Map<String, dynamic> root, List<int> path) {
  Object? cur = root;
  for (final idx in path) {
    if (cur is! Map) return null;
    final children = cur['children'];
    if (children is! List || idx < 0 || idx >= children.length) return null;
    cur = children[idx];
  }
  return cur is Map<String, dynamic> ? cur : null;
}

Map<String, dynamic> _replaceAtPath(Map<String, dynamic> root, List<int> path, Map<String, dynamic> replacement) {
  if (path.isEmpty) {
    return deepCloneJson(replacement) as Map<String, dynamic>;
  }
  final cloned = deepCloneJson(root) as Map<String, dynamic>;
  Map<String, dynamic> cur = cloned;
  for (var i = 0; i < path.length - 1; i++) {
    final children = cur['children'] as List;
    cur = children[path[i]] as Map<String, dynamic>;
  }
  final children = cur['children'] as List;
  children[path.last] = deepCloneJson(replacement);
  return cloned;
}

Map<String, dynamic> _withField(Map<String, dynamic> node, String key, Object? value) {
  final copy = deepCloneJson(node) as Map<String, dynamic>;
  copy[key] = value;
  return copy;
}

const List<String> _prunableMapFields = ['style', 'text', 'attrs', 'vars', 'states'];

/// Shrinks an IR DOM `Node` JSON tree ([Map<String, dynamic>]) while [fails] remains true.
///
/// Strategy:
/// 1. Top-down delta-debugging (`ddmin`) over `children` lists (binary chunk deletion then single deletion).
/// 2. Property pruning (`ddmin`) over `style` (plus `text`, `attrs`, `vars`, `states`, `ranges` when present).
/// 3. Bottom-up child hoisting (replacing a wrapper `Node` with a failing child).
///
/// Always terminates within [maxSteps] predicate evaluations and [maxDuration].
ShrinkResult<Map<String, dynamic>> shrinkNodeTree(
  Map<String, dynamic> root,
  bool Function(Map<String, dynamic> candidate) fails, {
  int maxSteps = 200,
  Duration maxDuration = const Duration(seconds: 10),
}) {
  final originalSize = countNodeTreeElements(root);
  var current = deepCloneJson(root) as Map<String, dynamic>;
  final budget = _ShrinkBudget(maxSteps: maxSteps, maxDuration: maxDuration);

  if (!budget.probeSync(() => fails(deepCloneJson(current) as Map<String, dynamic>))) {
    return ShrinkResult<Map<String, dynamic>>(
      originalSize: originalSize,
      shrunkSize: originalSize,
      steps: budget.steps,
      minimalValue: current,
      budgetExhausted: budget.budgetExhausted,
    );
  }

  // Stage 1: Top-down ddmin over children lists.
  void shrinkChildrenAt(List<int> path) {
    if (budget.exhausted) return;
    final node = _nodeAtPath(current, path);
    if (node == null) return;
    final rawChildren = node['children'];
    if (rawChildren is List && rawChildren.isNotEmpty) {
      final kept = _ddminSync<dynamic>(rawChildren, (subset) {
        final updated = _withField(node, 'children', subset);
        final candidate = _replaceAtPath(current, path, updated);
        return fails(candidate);
      }, budget);
      current = _replaceAtPath(current, path, _withField(node, 'children', kept));
    }
    final refreshed = _nodeAtPath(current, path);
    final surviving = refreshed?['children'];
    if (surviving is List) {
      for (var i = 0; i < surviving.length; i++) {
        if (budget.exhausted) break;
        if (_isElementNodeMap(surviving[i])) {
          shrinkChildrenAt([...path, i]);
        }
      }
    }
  }

  shrinkChildrenAt(const []);

  // Stage 2: Style and metadata property pruning over surviving nodes.
  void prunePropsAt(List<int> path) {
    if (budget.exhausted) return;
    final node = _nodeAtPath(current, path);
    if (node == null) return;

    for (final field in _prunableMapFields) {
      if (budget.exhausted) return;
      final refreshed = _nodeAtPath(current, path)!;
      final rawMap = refreshed[field];
      if (rawMap is Map && rawMap.isNotEmpty) {
        final entries = [for (final e in rawMap.entries) MapEntry<String, dynamic>('${e.key}', e.value)];
        final kept = _ddminSync<MapEntry<String, dynamic>>(entries, (subset) {
          final nextMap = <String, dynamic>{for (final e in subset) e.key: e.value};
          final candidate = _replaceAtPath(current, path, _withField(refreshed, field, nextMap));
          return fails(candidate);
        }, budget);
        final nextMap = <String, dynamic>{for (final e in kept) e.key: e.value};
        current = _replaceAtPath(current, path, _withField(refreshed, field, nextMap));
      }
    }

    if (!budget.exhausted) {
      final refreshed = _nodeAtPath(current, path)!;
      final rawRanges = refreshed['ranges'];
      if (rawRanges is List && rawRanges.isNotEmpty) {
        final kept = _ddminSync<dynamic>(rawRanges, (subset) {
          final candidate = _replaceAtPath(current, path, _withField(refreshed, 'ranges', subset));
          return fails(candidate);
        }, budget);
        current = _replaceAtPath(current, path, _withField(refreshed, 'ranges', kept));
      }
    }

    final refreshed = _nodeAtPath(current, path);
    final children = refreshed?['children'];
    if (children is List) {
      for (var i = 0; i < children.length; i++) {
        if (budget.exhausted) break;
        if (_isElementNodeMap(children[i])) {
          prunePropsAt([...path, i]);
        }
      }
    }
  }

  prunePropsAt(const []);

  // Stage 3: Bottom-up child hoisting (replace wrapper node with its failing child).
  void hoistAt(List<int> path) {
    if (budget.exhausted) return;
    final initial = _nodeAtPath(current, path);
    if (initial == null) return;
    final children = initial['children'];
    if (children is List) {
      for (var i = 0; i < children.length; i++) {
        if (budget.exhausted) break;
        if (_isElementNodeMap(children[i])) {
          hoistAt([...path, i]);
        }
      }
    }

    while (!budget.exhausted) {
      final node = _nodeAtPath(current, path);
      if (node == null) break;
      final curChildren = node['children'];
      if (curChildren is! List || curChildren.isEmpty) break;
      var hoisted = false;
      for (final child in curChildren) {
        if (budget.exhausted) break;
        if (!_isElementNodeMap(child)) continue;
        final candidate = _replaceAtPath(current, path, child as Map<String, dynamic>);
        if (budget.probeSync(() => fails(candidate))) {
          current = candidate;
          hoisted = true;
          break;
        }
      }
      if (!hoisted) break;
    }
  }

  hoistAt(const []);

  return ShrinkResult<Map<String, dynamic>>(
    originalSize: originalSize,
    shrunkSize: countNodeTreeElements(current),
    steps: budget.steps,
    minimalValue: current,
    budgetExhausted: budget.budgetExhausted,
  );
}

/// Asynchronous version of [shrinkNodeTree] for predicates that run subprocesses (e.g. `flutter test`).
Future<ShrinkResult<Map<String, dynamic>>> shrinkNodeTreeAsync(
  Map<String, dynamic> root,
  Future<bool> Function(Map<String, dynamic> candidate) fails, {
  int maxSteps = 120,
  Duration maxDuration = const Duration(seconds: 45),
}) async {
  final originalSize = countNodeTreeElements(root);
  var current = deepCloneJson(root) as Map<String, dynamic>;
  final budget = _ShrinkBudget(maxSteps: maxSteps, maxDuration: maxDuration);

  if (!await budget.probeAsync(() => fails(deepCloneJson(current) as Map<String, dynamic>))) {
    return ShrinkResult<Map<String, dynamic>>(
      originalSize: originalSize,
      shrunkSize: originalSize,
      steps: budget.steps,
      minimalValue: current,
      budgetExhausted: budget.budgetExhausted,
    );
  }

  Future<void> shrinkChildrenAt(List<int> path) async {
    if (budget.exhausted) return;
    final node = _nodeAtPath(current, path);
    if (node == null) return;
    final rawChildren = node['children'];
    if (rawChildren is List && rawChildren.isNotEmpty) {
      final kept = await _ddminAsync<dynamic>(rawChildren, (subset) async {
        final updated = _withField(node, 'children', subset);
        final candidate = _replaceAtPath(current, path, updated);
        return fails(candidate);
      }, budget);
      current = _replaceAtPath(current, path, _withField(node, 'children', kept));
    }
    final refreshed = _nodeAtPath(current, path);
    final surviving = refreshed?['children'];
    if (surviving is List) {
      for (var i = 0; i < surviving.length; i++) {
        if (budget.exhausted) break;
        if (_isElementNodeMap(surviving[i])) {
          await shrinkChildrenAt([...path, i]);
        }
      }
    }
  }

  await shrinkChildrenAt(const []);

  Future<void> prunePropsAt(List<int> path) async {
    if (budget.exhausted) return;
    final node = _nodeAtPath(current, path);
    if (node == null) return;

    for (final field in _prunableMapFields) {
      if (budget.exhausted) return;
      final refreshed = _nodeAtPath(current, path)!;
      final rawMap = refreshed[field];
      if (rawMap is Map && rawMap.isNotEmpty) {
        final entries = [for (final e in rawMap.entries) MapEntry<String, dynamic>('${e.key}', e.value)];
        final kept = await _ddminAsync<MapEntry<String, dynamic>>(entries, (subset) async {
          final nextMap = <String, dynamic>{for (final e in subset) e.key: e.value};
          final candidate = _replaceAtPath(current, path, _withField(refreshed, field, nextMap));
          return fails(candidate);
        }, budget);
        final nextMap = <String, dynamic>{for (final e in kept) e.key: e.value};
        current = _replaceAtPath(current, path, _withField(refreshed, field, nextMap));
      }
    }

    if (!budget.exhausted) {
      final refreshed = _nodeAtPath(current, path)!;
      final rawRanges = refreshed['ranges'];
      if (rawRanges is List && rawRanges.isNotEmpty) {
        final kept = await _ddminAsync<dynamic>(rawRanges, (subset) async {
          final candidate = _replaceAtPath(current, path, _withField(refreshed, 'ranges', subset));
          return fails(candidate);
        }, budget);
        current = _replaceAtPath(current, path, _withField(refreshed, 'ranges', kept));
      }
    }

    final refreshed = _nodeAtPath(current, path);
    final children = refreshed?['children'];
    if (children is List) {
      for (var i = 0; i < children.length; i++) {
        if (budget.exhausted) break;
        if (_isElementNodeMap(children[i])) {
          await prunePropsAt([...path, i]);
        }
      }
    }
  }

  await prunePropsAt(const []);

  Future<void> hoistAt(List<int> path) async {
    if (budget.exhausted) return;
    final initial = _nodeAtPath(current, path);
    if (initial == null) return;
    final children = initial['children'];
    if (children is List) {
      for (var i = 0; i < children.length; i++) {
        if (budget.exhausted) break;
        if (_isElementNodeMap(children[i])) {
          await hoistAt([...path, i]);
        }
      }
    }

    while (!budget.exhausted) {
      final node = _nodeAtPath(current, path);
      if (node == null) break;
      final curChildren = node['children'];
      if (curChildren is! List || curChildren.isEmpty) break;
      var hoisted = false;
      for (final child in curChildren) {
        if (budget.exhausted) break;
        if (!_isElementNodeMap(child)) continue;
        final candidate = _replaceAtPath(current, path, child as Map<String, dynamic>);
        if (await budget.probeAsync(() => fails(candidate))) {
          current = candidate;
          hoisted = true;
          break;
        }
      }
      if (!hoisted) break;
    }
  }

  await hoistAt(const []);

  return ShrinkResult<Map<String, dynamic>>(
    originalSize: originalSize,
    shrunkSize: countNodeTreeElements(current),
    steps: budget.steps,
    minimalValue: current,
    budgetExhausted: budget.budgetExhausted,
  );
}

/// Prunes `stateIndex`, `openers`, and `closers` in a `page.json` map to keep only IDs present in `root`.
Map<String, dynamic> prunePageJsonMetadata(Map<String, dynamic> pageJson) {
  final cloned = deepCloneJson(pageJson) as Map<String, dynamic>;
  final survivingIds = <String>{};
  void walk(Object? n) {
    if (n is! Map) return;
    final id = n['id'];
    if (id is String && id.isNotEmpty) survivingIds.add(id);
    final children = n['children'];
    if (children is List) {
      for (final c in children) {
        walk(c);
      }
    }
  }

  walk(cloned['root']);

  for (final key in const ['stateIndex', 'openers', 'closers']) {
    final raw = cloned[key];
    if (raw is Map) {
      final filtered = <String, List<String>>{};
      for (final e in raw.entries) {
        if (e.value is! List) continue;
        final kept = [
          for (final id in e.value as List)
            if (survivingIds.contains('$id')) '$id',
        ];
        if (kept.isNotEmpty) filtered['${e.key}'] = kept;
      }
      cloned[key] = filtered;
    }
  }
  return cloned;
}

/// Shrinks a full `page.json` document by shrinking its `'root'` tree and pruning dangling metadata IDs.
ShrinkResult<Map<String, dynamic>> shrinkPageJson(
  Map<String, dynamic> pageJson,
  bool Function(Map<String, dynamic> candidatePageJson) fails, {
  int maxSteps = 200,
  Duration maxDuration = const Duration(seconds: 10),
}) {
  final root = pageJson['root'] as Map<String, dynamic>;
  Map<String, dynamic> wrap(Map<String, dynamic> nextRoot) {
    final copy = deepCloneJson(pageJson) as Map<String, dynamic>;
    copy['root'] = nextRoot;
    return prunePageJsonMetadata(copy);
  }

  final res = shrinkNodeTree(root, (nextRoot) => fails(wrap(nextRoot)), maxSteps: maxSteps, maxDuration: maxDuration);
  return ShrinkResult<Map<String, dynamic>>(
    originalSize: res.originalSize,
    shrunkSize: res.shrunkSize,
    steps: res.steps,
    minimalValue: wrap(res.minimalValue),
    budgetExhausted: res.budgetExhausted,
  );
}

/// Asynchronous version of [shrinkPageJson].
Future<ShrinkResult<Map<String, dynamic>>> shrinkPageJsonAsync(
  Map<String, dynamic> pageJson,
  Future<bool> Function(Map<String, dynamic> candidatePageJson) fails, {
  int maxSteps = 120,
  Duration maxDuration = const Duration(seconds: 45),
}) async {
  final root = pageJson['root'] as Map<String, dynamic>;
  Map<String, dynamic> wrap(Map<String, dynamic> nextRoot) {
    final copy = deepCloneJson(pageJson) as Map<String, dynamic>;
    copy['root'] = nextRoot;
    return prunePageJsonMetadata(copy);
  }

  final res = await shrinkNodeTreeAsync(
    root,
    (nextRoot) => fails(wrap(nextRoot)),
    maxSteps: maxSteps,
    maxDuration: maxDuration,
  );
  return ShrinkResult<Map<String, dynamic>>(
    originalSize: res.originalSize,
    shrunkSize: res.shrunkSize,
    steps: res.steps,
    minimalValue: wrap(res.minimalValue),
    budgetExhausted: res.budgetExhausted,
  );
}

// ---------------------------------------------------------------------------
// Multi-Section HTML Shrinker
// ---------------------------------------------------------------------------

const Set<String> _htmlVoidTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

const Set<String> _htmlRawTextTags = {'script', 'style', 'textarea', 'title'};

const Set<String> _htmlStructuralTags = {'html', 'head', 'body', 'meta', 'style', 'title', 'link'};

sealed class _HtmlPart {
  _HtmlPart clone();
  String toHtml();
}

final class _HtmlText extends _HtmlPart {
  _HtmlText(this.raw);
  final String raw;

  @override
  _HtmlText clone() => _HtmlText(raw);

  @override
  String toHtml() => raw;
}

final class _HtmlElement extends _HtmlPart {
  _HtmlElement({
    required this.tag,
    required this.openTag,
    required this.children,
    required this.closeTag,
    required this.isVoid,
  });

  final String tag;
  String openTag;
  List<_HtmlPart> children;
  final String closeTag;
  final bool isVoid;

  @override
  _HtmlElement clone() => _HtmlElement(
    tag: tag,
    openTag: openTag,
    children: [for (final c in children) c.clone()],
    closeTag: closeTag,
    isVoid: isVoid,
  );

  @override
  String toHtml() {
    if (isVoid) return openTag;
    final buf = StringBuffer(openTag);
    for (final c in children) {
      buf.write(c.toHtml());
    }
    buf.write(closeTag);
    return buf.toString();
  }
}

final class _HtmlDocument {
  _HtmlDocument(this.parts);
  List<_HtmlPart> parts;

  _HtmlDocument clone() => _HtmlDocument([for (final p in parts) p.clone()]);

  String toHtml() => [for (final p in parts) p.toHtml()].join();
}

int _findTagEnd(String html, int start) {
  String? quote;
  for (var i = start + 1; i < html.length; i++) {
    final ch = html[i];
    if (quote != null) {
      if (ch == quote) quote = null;
    } else if (ch == '"' || ch == "'") {
      quote = ch;
    } else if (ch == '>') {
      return i;
    }
  }
  return html.length - 1;
}

_HtmlDocument _parseHtmlDocument(String html) {
  final rootParts = <_HtmlPart>[];
  final stack = <_HtmlElement>[];

  void addPart(_HtmlPart part) {
    if (stack.isEmpty) {
      rootParts.add(part);
    } else {
      stack.last.children.add(part);
    }
  }

  var i = 0;
  final textBuf = StringBuffer();
  void flushText() {
    if (textBuf.isNotEmpty) {
      addPart(_HtmlText(textBuf.toString()));
      textBuf.clear();
    }
  }

  while (i < html.length) {
    final lt = html.indexOf('<', i);
    if (lt == -1) {
      textBuf.write(html.substring(i));
      break;
    }
    if (lt > i) {
      textBuf.write(html.substring(i, lt));
    }

    // HTML comment.
    if (html.startsWith('<!--', lt)) {
      final end = html.indexOf('-->', lt + 4);
      final next = end == -1 ? html.length : end + 3;
      textBuf.write(html.substring(lt, next));
      i = next;
      continue;
    }
    // DOCTYPE or processing instruction.
    if (lt + 1 < html.length && (html[lt + 1] == '!' || html[lt + 1] == '?')) {
      final end = _findTagEnd(html, lt);
      textBuf.write(html.substring(lt, end + 1));
      i = end + 1;
      continue;
    }
    // Closing tag.
    if (lt + 1 < html.length && html[lt + 1] == '/') {
      final end = _findTagEnd(html, lt);
      final rawClose = html.substring(lt, end + 1);
      final tagMatch = RegExp(r'^</\s*([a-zA-Z0-9:-]+)').firstMatch(rawClose);
      final closeName = tagMatch?.group(1)?.toLowerCase();
      if (closeName != null) {
        final idx = stack.lastIndexWhere((e) => e.tag == closeName);
        if (idx != -1) {
          flushText();
          // Pop any unclosed nested elements above the matched tag.
          while (stack.length - 1 > idx) {
            stack.removeLast();
          }
          final closed = stack.removeLast();
          final updated = _HtmlElement(
            tag: closed.tag,
            openTag: closed.openTag,
            children: closed.children,
            closeTag: rawClose,
            isVoid: false,
          );
          final parentList = stack.isEmpty ? rootParts : stack.last.children;
          final pos = parentList.lastIndexOf(closed);
          if (pos != -1) {
            parentList[pos] = updated;
          }
          i = end + 1;
          continue;
        }
      }
      textBuf.write(rawClose);
      i = end + 1;
      continue;
    }

    // Opening tag.
    final end = _findTagEnd(html, lt);
    final rawOpen = html.substring(lt, end + 1);
    final openMatch = RegExp(r'^<\s*([a-zA-Z0-9:-]+)').firstMatch(rawOpen);
    if (openMatch == null) {
      textBuf.write(rawOpen);
      i = end + 1;
      continue;
    }
    flushText();
    final tagName = openMatch.group(1)!.toLowerCase();
    final selfClosing = rawOpen.trimRight().endsWith('/>') || _htmlVoidTags.contains(tagName);
    if (selfClosing) {
      addPart(_HtmlElement(tag: tagName, openTag: rawOpen, children: const [], closeTag: '', isVoid: true));
      i = end + 1;
      continue;
    }

    // Raw text element (`<style>`, `<script>`, etc.): capture until matching close tag verbatim.
    if (_htmlRawTextTags.contains(tagName)) {
      final closeRe = RegExp('</\\s*$tagName\\s*>', caseSensitive: false);
      final match = closeRe.firstMatch(html.substring(end + 1));
      if (match != null) {
        final inner = html.substring(end + 1, end + 1 + match.start);
        final closeTag = match.group(0)!;
        addPart(
          _HtmlElement(
            tag: tagName,
            openTag: rawOpen,
            children: [if (inner.isNotEmpty) _HtmlText(inner)],
            closeTag: closeTag,
            isVoid: false,
          ),
        );
        i = end + 1 + match.end;
        continue;
      }
    }

    final el = _HtmlElement(tag: tagName, openTag: rawOpen, children: <_HtmlPart>[], closeTag: '', isVoid: false);
    addPart(el);
    stack.add(el);
    i = end + 1;
  }

  flushText();
  return _HtmlDocument(rootParts);
}

_HtmlElement? _findFirstElement(List<_HtmlPart> parts, String tagName) {
  for (final p in parts) {
    if (p is _HtmlElement) {
      if (p.tag == tagName) return p;
      final found = _findFirstElement(p.children, tagName);
      if (found != null) return found;
    }
  }
  return null;
}

List<_HtmlElement> _findAllElements(List<_HtmlPart> parts, String tagName) {
  final out = <_HtmlElement>[];
  void walk(List<_HtmlPart> list) {
    for (final p in list) {
      if (p is _HtmlElement) {
        if (p.tag == tagName) out.add(p);
        walk(p.children);
      }
    }
  }

  walk(parts);
  return out;
}

int _countHtmlContentElements(List<_HtmlPart> parts) {
  var count = 0;
  for (final p in parts) {
    if (p is _HtmlElement) {
      if (!_htmlStructuralTags.contains(p.tag)) count++;
      count += _countHtmlContentElements(p.children);
    }
  }
  return count;
}

/// Counts non-structural content HTML elements inside `<body>` (or the whole document).
int countHtmlElements(String html) {
  final doc = _parseHtmlDocument(html);
  final body = _findFirstElement(doc.parts, 'body');
  return _countHtmlContentElements(body?.children ?? doc.parts);
}

List<String> _splitCssDeclarations(String raw) {
  final out = <String>[];
  final buf = StringBuffer();
  String? quote;
  var parenDepth = 0;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (quote != null) {
      buf.write(ch);
      if (ch == quote && (i == 0 || raw[i - 1] != '\\')) quote = null;
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      buf.write(ch);
    } else if (ch == '(') {
      parenDepth++;
      buf.write(ch);
    } else if (ch == ')' && parenDepth > 0) {
      parenDepth--;
      buf.write(ch);
    } else if (ch == ';' && parenDepth == 0) {
      final decl = buf.toString().trim();
      if (decl.isNotEmpty) out.add(decl);
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  final tail = buf.toString().trim();
  if (tail.isNotEmpty) out.add(tail);
  return out;
}

List<String> _splitCssRules(String css) {
  final out = <String>[];
  final buf = StringBuffer();
  String? quote;
  var braceDepth = 0;
  for (var i = 0; i < css.length; i++) {
    final ch = css[i];
    if (quote != null) {
      buf.write(ch);
      if (ch == quote && (i == 0 || css[i - 1] != '\\')) quote = null;
      continue;
    }
    if (ch == '/' && i + 1 < css.length && css[i + 1] == '*') {
      final end = css.indexOf('*/', i + 2);
      if (end == -1) break;
      i = end + 1;
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      buf.write(ch);
    } else if (ch == '{') {
      braceDepth++;
      buf.write(ch);
    } else if (ch == '}') {
      if (braceDepth > 0) braceDepth--;
      buf.write(ch);
      if (braceDepth == 0) {
        final rule = buf.toString().trim();
        if (rule.isNotEmpty) out.add(rule);
        buf.clear();
      }
    } else if (ch == ';' && braceDepth == 0) {
      buf.write(ch);
      final stmt = buf.toString().trim();
      if (stmt.isNotEmpty) out.add(stmt);
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  final tail = buf.toString().trim();
  if (tail.isNotEmpty) out.add(tail);
  return out;
}

final RegExp _inlineStyleAttrRx = RegExp(r'''\s+style\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false);

String? _extractInlineStyle(String openTag) {
  final m = _inlineStyleAttrRx.firstMatch(openTag);
  if (m == null) return null;
  return m.group(1) ?? m.group(2);
}

String _replaceInlineStyle(String openTag, List<String> decls) {
  if (decls.isEmpty) {
    return openTag.replaceFirst(_inlineStyleAttrRx, '');
  }
  final joined = decls.join('; ');
  return openTag.replaceFirstMapped(_inlineStyleAttrRx, (m) {
    final quote = m.group(1) != null ? '"' : "'";
    return ' style=$quote$joined$quote';
  });
}

List<_HtmlPart> _getHtmlListAt(_HtmlDocument doc, List<int> path) {
  final body = _findFirstElement(doc.parts, 'body');
  var list = body?.children ?? doc.parts;
  for (final idx in path) {
    final el = list[idx] as _HtmlElement;
    list = el.children;
  }
  return list;
}

_HtmlElement? _getHtmlElementAt(_HtmlDocument doc, List<int> path) {
  if (path.isEmpty) return _findFirstElement(doc.parts, 'body');
  final parentList = _getHtmlListAt(doc, path.sublist(0, path.length - 1));
  final idx = path.last;
  if (idx < 0 || idx >= parentList.length) return null;
  final part = parentList[idx];
  return part is _HtmlElement ? part : null;
}

_HtmlDocument _withHtmlElementChildren(_HtmlDocument doc, List<int> path, List<_HtmlPart> nextChildren) {
  final cloned = doc.clone();
  final body = _findFirstElement(cloned.parts, 'body');
  if (path.isEmpty) {
    if (body != null) {
      body.children = [for (final c in nextChildren) c.clone()];
    } else {
      cloned.parts = [for (final c in nextChildren) c.clone()];
    }
    return cloned;
  }
  final target = _getHtmlElementAt(cloned, path)!;
  target.children = [for (final c in nextChildren) c.clone()];
  return cloned;
}

_HtmlDocument _replaceHtmlElementAt(_HtmlDocument doc, List<int> path, _HtmlPart replacement) {
  final cloned = doc.clone();
  final parentList = _getHtmlListAt(cloned, path.sublist(0, path.length - 1));
  parentList[path.last] = replacement.clone();
  return cloned;
}

/// Shrinks a multi-section HTML document while [fails] remains true.
///
/// Strategy:
/// 1. Top-down delta-debugging (`ddmin`) over HTML element sections/children inside `<body>`.
/// 2. Inline `style="..."` declaration pruning and `<style>` rule/declaration pruning via `ddmin`.
/// 3. Bottom-up child hoisting (replacing wrapper elements like `<main>`/`<section>` with a failing child).
///
/// Always terminates within [maxSteps] predicate evaluations and [maxDuration].
ShrinkResult<String> shrinkHtmlSections(
  String html,
  bool Function(String candidateHtml) fails, {
  int maxSteps = 200,
  Duration maxDuration = const Duration(seconds: 10),
}) {
  var current = _parseHtmlDocument(html);
  final originalSize = _countHtmlContentElements(_findFirstElement(current.parts, 'body')?.children ?? current.parts);
  final budget = _ShrinkBudget(maxSteps: maxSteps, maxDuration: maxDuration);

  if (!budget.probeSync(() => fails(html))) {
    return ShrinkResult<String>(
      originalSize: originalSize,
      shrunkSize: originalSize,
      steps: budget.steps,
      minimalValue: html,
      budgetExhausted: budget.budgetExhausted,
    );
  }

  // Stage 1: Top-down ddmin over element children inside <body>.
  void shrinkElementsAt(List<int> path) {
    if (budget.exhausted) return;
    final list = _getHtmlListAt(current, path);
    final elemIndices = [
      for (var i = 0; i < list.length; i++)
        if (list[i] is _HtmlElement) i,
    ];
    if (elemIndices.isNotEmpty) {
      final elems = [for (final i in elemIndices) list[i]];
      final hasNonWsText = list.any((p) => p is _HtmlText && p.raw.trim().isNotEmpty);
      final kept = _ddminSync<_HtmlPart>(elems, (subset) {
        final nextList = hasNonWsText
            ? <_HtmlPart>[
                for (final p in list)
                  if (p is _HtmlText || subset.contains(p)) p,
              ]
            : subset;
        final candidate = _withHtmlElementChildren(current, path, nextList);
        return fails(candidate.toHtml());
      }, budget);
      final nextList = hasNonWsText
          ? <_HtmlPart>[
              for (final p in list)
                if (p is _HtmlText || kept.contains(p)) p,
            ]
          : kept;
      current = _withHtmlElementChildren(current, path, nextList);
    }

    final refreshed = _getHtmlListAt(current, path);
    for (var i = 0; i < refreshed.length; i++) {
      if (budget.exhausted) break;
      final child = refreshed[i];
      if (child is _HtmlElement && !child.isVoid && !_htmlRawTextTags.contains(child.tag)) {
        shrinkElementsAt([...path, i]);
      }
    }
  }

  shrinkElementsAt(const []);

  // Stage 2A: Inline style="..." declaration pruning across surviving body elements.
  void pruneInlineStylesAt(List<int> path) {
    if (budget.exhausted) return;
    final list = _getHtmlListAt(current, path);
    for (var i = 0; i < list.length; i++) {
      if (budget.exhausted) break;
      final part = list[i];
      if (part is! _HtmlElement) continue;
      final elemPath = [...path, i];
      final rawStyle = _extractInlineStyle(part.openTag);
      if (rawStyle != null) {
        final decls = _splitCssDeclarations(rawStyle);
        if (decls.isNotEmpty) {
          final kept = _ddminSync<String>(decls, (subset) {
            final cloned = current.clone();
            final target = _getHtmlElementAt(cloned, elemPath)!;
            target.openTag = _replaceInlineStyle(target.openTag, subset);
            return fails(cloned.toHtml());
          }, budget);
          final cloned = current.clone();
          final target = _getHtmlElementAt(cloned, elemPath)!;
          target.openTag = _replaceInlineStyle(target.openTag, kept);
          current = cloned;
        }
      }
      if (!part.isVoid && !_htmlRawTextTags.contains(part.tag)) {
        pruneInlineStylesAt(elemPath);
      }
    }
  }

  pruneInlineStylesAt(const []);

  // Stage 2B: <style> rule and declaration pruning.
  final styleCount = _findAllElements(current.parts, 'style').length;
  for (var sIdx = 0; sIdx < styleCount; sIdx++) {
    if (budget.exhausted) break;
    final styleEl = _findAllElements(current.parts, 'style')[sIdx];
    final cssText = styleEl.children.map((c) => c.toHtml()).join();
    final rules = _splitCssRules(cssText);
    if (rules.isEmpty) continue;

    final keptRules = _ddminSync<String>(rules, (subset) {
      final cloned = current.clone();
      final target = _findAllElements(cloned.parts, 'style')[sIdx];
      target.children = subset.isEmpty ? [] : [_HtmlText('\n${subset.join('\n')}\n')];
      return fails(cloned.toHtml());
    }, budget);
    {
      final cloned = current.clone();
      final target = _findAllElements(cloned.parts, 'style')[sIdx];
      target.children = keptRules.isEmpty ? [] : [_HtmlText('\n${keptRules.join('\n')}\n')];
      current = cloned;
    }

    // Prune declarations inside surviving simple CSS rules.
    final mutableRules = List<String>.of(keptRules);
    for (var rIdx = 0; rIdx < mutableRules.length; rIdx++) {
      if (budget.exhausted) break;
      final rule = mutableRules[rIdx];
      if (rule.startsWith('@')) continue;
      final openBrace = rule.indexOf('{');
      final closeBrace = rule.lastIndexOf('}');
      if (openBrace == -1 || closeBrace <= openBrace) continue;
      final selector = rule.substring(0, openBrace).trim();
      final decls = _splitCssDeclarations(rule.substring(openBrace + 1, closeBrace));
      if (decls.length <= 1) continue;

      final keptDecls = _ddminSync<String>(decls, (subset) {
        final nextRules = List<String>.of(mutableRules);
        nextRules[rIdx] = subset.isEmpty ? '' : '$selector { ${subset.join('; ')}; }';
        final joined = nextRules.where((r) => r.isNotEmpty).join('\n');
        final cloned = current.clone();
        final target = _findAllElements(cloned.parts, 'style')[sIdx];
        target.children = joined.isEmpty ? [] : [_HtmlText('\n$joined\n')];
        return fails(cloned.toHtml());
      }, budget);
      mutableRules[rIdx] = keptDecls.isEmpty ? '' : '$selector { ${keptDecls.join('; ')}; }';
      final joined = mutableRules.where((r) => r.isNotEmpty).join('\n');
      final cloned = current.clone();
      final target = _findAllElements(cloned.parts, 'style')[sIdx];
      target.children = joined.isEmpty ? [] : [_HtmlText('\n$joined\n')];
      current = cloned;
    }
  }

  // Stage 3: Bottom-up child hoisting inside <body>.
  void hoistElementsAt(List<int> path) {
    if (budget.exhausted) return;
    final list = _getHtmlListAt(current, path);
    for (var i = 0; i < list.length; i++) {
      if (budget.exhausted) break;
      final part = list[i];
      if (part is _HtmlElement && !part.isVoid && !_htmlRawTextTags.contains(part.tag)) {
        hoistElementsAt([...path, i]);
      }
    }

    if (path.isEmpty) return; // Never hoist away <body> itself.
    while (!budget.exhausted) {
      final el = _getHtmlElementAt(current, path);
      if (el == null || el.isVoid) break;
      final childElems = el.children.whereType<_HtmlElement>().toList();
      if (childElems.isEmpty) break;
      var hoisted = false;
      for (final child in childElems) {
        if (budget.exhausted) break;
        final candidate = _replaceHtmlElementAt(current, path, child);
        if (budget.probeSync(() => fails(candidate.toHtml()))) {
          current = candidate;
          hoisted = true;
          break;
        }
      }
      if (!hoisted) break;
    }
  }

  hoistElementsAt(const []);

  final shrunkHtml = current.toHtml();
  final shrunkSize = _countHtmlContentElements(_findFirstElement(current.parts, 'body')?.children ?? current.parts);
  return ShrinkResult<String>(
    originalSize: originalSize,
    shrunkSize: shrunkSize,
    steps: budget.steps,
    minimalValue: shrunkHtml,
    budgetExhausted: budget.budgetExhausted,
  );
}

/// Asynchronous version of [shrinkHtmlSections] for predicates running external tools (e.g. `bun` + `flutter test`).
Future<ShrinkResult<String>> shrinkHtmlSectionsAsync(
  String html,
  Future<bool> Function(String candidateHtml) fails, {
  int maxSteps = 120,
  Duration maxDuration = const Duration(seconds: 60),
}) async {
  var current = _parseHtmlDocument(html);
  final originalSize = _countHtmlContentElements(_findFirstElement(current.parts, 'body')?.children ?? current.parts);
  final budget = _ShrinkBudget(maxSteps: maxSteps, maxDuration: maxDuration);

  if (!await budget.probeAsync(() => fails(html))) {
    return ShrinkResult<String>(
      originalSize: originalSize,
      shrunkSize: originalSize,
      steps: budget.steps,
      minimalValue: html,
      budgetExhausted: budget.budgetExhausted,
    );
  }

  Future<void> shrinkElementsAt(List<int> path) async {
    if (budget.exhausted) return;
    final list = _getHtmlListAt(current, path);
    final elemIndices = [
      for (var i = 0; i < list.length; i++)
        if (list[i] is _HtmlElement) i,
    ];
    if (elemIndices.isNotEmpty) {
      final elems = [for (final i in elemIndices) list[i]];
      final hasNonWsText = list.any((p) => p is _HtmlText && p.raw.trim().isNotEmpty);
      final kept = await _ddminAsync<_HtmlPart>(elems, (subset) async {
        final nextList = hasNonWsText
            ? <_HtmlPart>[
                for (final p in list)
                  if (p is _HtmlText || subset.contains(p)) p,
              ]
            : subset;
        final candidate = _withHtmlElementChildren(current, path, nextList);
        return fails(candidate.toHtml());
      }, budget);
      final nextList = hasNonWsText
          ? <_HtmlPart>[
              for (final p in list)
                if (p is _HtmlText || kept.contains(p)) p,
            ]
          : kept;
      current = _withHtmlElementChildren(current, path, nextList);
    }

    final refreshed = _getHtmlListAt(current, path);
    for (var i = 0; i < refreshed.length; i++) {
      if (budget.exhausted) break;
      final child = refreshed[i];
      if (child is _HtmlElement && !child.isVoid && !_htmlRawTextTags.contains(child.tag)) {
        await shrinkElementsAt([...path, i]);
      }
    }
  }

  await shrinkElementsAt(const []);

  Future<void> pruneInlineStylesAt(List<int> path) async {
    if (budget.exhausted) return;
    final list = _getHtmlListAt(current, path);
    for (var i = 0; i < list.length; i++) {
      if (budget.exhausted) break;
      final part = list[i];
      if (part is! _HtmlElement) continue;
      final elemPath = [...path, i];
      final rawStyle = _extractInlineStyle(part.openTag);
      if (rawStyle != null) {
        final decls = _splitCssDeclarations(rawStyle);
        if (decls.isNotEmpty) {
          final kept = await _ddminAsync<String>(decls, (subset) async {
            final cloned = current.clone();
            final target = _getHtmlElementAt(cloned, elemPath)!;
            target.openTag = _replaceInlineStyle(target.openTag, subset);
            return fails(cloned.toHtml());
          }, budget);
          final cloned = current.clone();
          final target = _getHtmlElementAt(cloned, elemPath)!;
          target.openTag = _replaceInlineStyle(target.openTag, kept);
          current = cloned;
        }
      }
      if (!part.isVoid && !_htmlRawTextTags.contains(part.tag)) {
        await pruneInlineStylesAt(elemPath);
      }
    }
  }

  await pruneInlineStylesAt(const []);

  final styleCount = _findAllElements(current.parts, 'style').length;
  for (var sIdx = 0; sIdx < styleCount; sIdx++) {
    if (budget.exhausted) break;
    final styleEl = _findAllElements(current.parts, 'style')[sIdx];
    final cssText = styleEl.children.map((c) => c.toHtml()).join();
    final rules = _splitCssRules(cssText);
    if (rules.isEmpty) continue;

    final keptRules = await _ddminAsync<String>(rules, (subset) async {
      final cloned = current.clone();
      final target = _findAllElements(cloned.parts, 'style')[sIdx];
      target.children = subset.isEmpty ? [] : [_HtmlText('\n${subset.join('\n')}\n')];
      return fails(cloned.toHtml());
    }, budget);
    {
      final cloned = current.clone();
      final target = _findAllElements(cloned.parts, 'style')[sIdx];
      target.children = keptRules.isEmpty ? [] : [_HtmlText('\n${keptRules.join('\n')}\n')];
      current = cloned;
    }

    final mutableRules = List<String>.of(keptRules);
    for (var rIdx = 0; rIdx < mutableRules.length; rIdx++) {
      if (budget.exhausted) break;
      final rule = mutableRules[rIdx];
      if (rule.startsWith('@')) continue;
      final openBrace = rule.indexOf('{');
      final closeBrace = rule.lastIndexOf('}');
      if (openBrace == -1 || closeBrace <= openBrace) continue;
      final selector = rule.substring(0, openBrace).trim();
      final decls = _splitCssDeclarations(rule.substring(openBrace + 1, closeBrace));
      if (decls.length <= 1) continue;

      final keptDecls = await _ddminAsync<String>(decls, (subset) async {
        final nextRules = List<String>.of(mutableRules);
        nextRules[rIdx] = subset.isEmpty ? '' : '$selector { ${subset.join('; ')}; }';
        final joined = nextRules.where((r) => r.isNotEmpty).join('\n');
        final cloned = current.clone();
        final target = _findAllElements(cloned.parts, 'style')[sIdx];
        target.children = joined.isEmpty ? [] : [_HtmlText('\n$joined\n')];
        return fails(cloned.toHtml());
      }, budget);
      mutableRules[rIdx] = keptDecls.isEmpty ? '' : '$selector { ${keptDecls.join('; ')}; }';
      final joined = mutableRules.where((r) => r.isNotEmpty).join('\n');
      final cloned = current.clone();
      final target = _findAllElements(cloned.parts, 'style')[sIdx];
      target.children = joined.isEmpty ? [] : [_HtmlText('\n$joined\n')];
      current = cloned;
    }
  }

  Future<void> hoistElementsAt(List<int> path) async {
    if (budget.exhausted) return;
    final list = _getHtmlListAt(current, path);
    for (var i = 0; i < list.length; i++) {
      if (budget.exhausted) break;
      final part = list[i];
      if (part is _HtmlElement && !part.isVoid && !_htmlRawTextTags.contains(part.tag)) {
        await hoistElementsAt([...path, i]);
      }
    }

    if (path.isEmpty) return;
    while (!budget.exhausted) {
      final el = _getHtmlElementAt(current, path);
      if (el == null || el.isVoid) break;
      final childElems = el.children.whereType<_HtmlElement>().toList();
      if (childElems.isEmpty) break;
      var hoisted = false;
      for (final child in childElems) {
        if (budget.exhausted) break;
        final candidate = _replaceHtmlElementAt(current, path, child);
        if (await budget.probeAsync(() => fails(candidate.toHtml()))) {
          current = candidate;
          hoisted = true;
          break;
        }
      }
      if (!hoisted) break;
    }
  }

  await hoistElementsAt(const []);

  final shrunkHtml = current.toHtml();
  final shrunkSize = _countHtmlContentElements(_findFirstElement(current.parts, 'body')?.children ?? current.parts);
  return ShrinkResult<String>(
    originalSize: originalSize,
    shrunkSize: shrunkSize,
    steps: budget.steps,
    minimalValue: shrunkHtml,
    budgetExhausted: budget.budgetExhausted,
  );
}

// ---------------------------------------------------------------------------
// Failure Diagnostic + IR Shrink Helper for Fuzz Harnesses
// ---------------------------------------------------------------------------

/// Runs [action] (typically `writePackage`) and, if it throws, shrinks any individually failing
/// page IR from [irDir] so the failure reports the exact seed and minimal reproducible IR JSON.
T runWithIrShrinkOnFailure<T>({
  required String harnessName,
  required int seed,
  required List<String> pageIds,
  required String irDir,
  required Options options,
  required T Function() action,
  int maxShrinkSteps = 80,
}) {
  try {
    return action();
  } on Object catch (error, stack) {
    final buf = StringBuffer()
      ..writeln('$harnessName failed (seed=$seed; reproduce with $defaultFuzzSeedEnvKey=$seed): $error');
    for (final id in pageIds) {
      final jsonFile = File('$irDir/$id/page.json');
      if (!jsonFile.existsSync()) continue;
      final raw = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;
      bool failsSingle(Map<String, dynamic> candidateJson) {
        try {
          final page = Page.fromJson(candidateJson, id: id);
          Emitter(page, Tokens(), options: options)
            ..lower()
            ..render();
          return false;
        } on Object {
          return true;
        }
      }

      if (failsSingle(raw)) {
        final shrunk = shrinkPageJson(raw, failsSingle, maxSteps: maxShrinkSteps);
        final pretty = const JsonEncoder.withIndent('  ').convert(shrunk.minimalValue);
        buf
          ..writeln(
            'Minimal IR repro for page "$id" '
            '(${shrunk.originalSize} -> ${shrunk.shrunkSize} nodes in ${shrunk.steps} steps):',
          )
          ..writeln(pretty);
        break;
      }
    }
    Error.throwWithStackTrace(StateError(buf.toString()), stack);
  }
}

// ---------------------------------------------------------------------------
// Shared Live-Overflow & Positive Control Test Harness
// ---------------------------------------------------------------------------

/// Parsed failure entry emitted by tests generated via [generateLiveOverflowTestSource].
class LiveOverflowFailure {
  const LiveOverflowFailure({
    required this.screenId,
    required this.width,
    required this.height,
    required this.scale,
    required this.message,
  });

  final String screenId;
  final double width;
  final double height;
  final double scale;
  final String message;

  @override
  String toString() => '$screenId @ ${width.toInt()}x${height.toInt()} ${scale}x: $message';
}

/// Captures the structural identity of an emit/verify exception so the shrinker
/// only accepts candidates reproducing the same root failure (rather than an
/// unrelated `FormatException` or `RangeError` from a mutated input).
class EmitFailureSignature {
  const EmitFailureSignature({
    required this.errorType,
    required this.messageKey,
    this.topFrame,
  });

  factory EmitFailureSignature.capture(Object error, StackTrace stackTrace) {
    return EmitFailureSignature(
      errorType: error.runtimeType.toString(),
      messageKey: _normalizeFailureMessage(error.toString()),
      topFrame: _firstEmitterFrame(stackTrace),
    );
  }

  final String errorType;
  final String messageKey;
  final String? topFrame;

  bool matches(Object error, StackTrace stackTrace) {
    if (error.runtimeType.toString() != errorType) return false;
    final candFrame = _firstEmitterFrame(stackTrace);
    if (topFrame != null && candFrame != null && candFrame != topFrame) return false;
    final candMsg = _normalizeFailureMessage(error.toString());
    return candMsg == messageKey;
  }

  static String _normalizeFailureMessage(String raw) {
    final firstLine = raw.split('\n').first.trim();
    return firstLine
        .replaceAll(RegExp(r'\b_[A-Za-z][A-Za-z0-9_]*\b'), '<_sym>')
        .replaceAll(RegExp(r'\b\d+(?:\.\d+)?\b'), '<n>')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static String? _firstEmitterFrame(StackTrace stackTrace) {
    final frameRx = RegExp(r'#\d+\s+([^\s(]+)\s+\((package:h2f/[^:)]+)');
    for (final line in stackTrace.toString().split('\n')) {
      final m = frameRx.firstMatch(line);
      if (m != null) return '${m.group(2)}::${m.group(1)}';
    }
    return null;
  }

  @override
  String toString() => '$errorType(${topFrame ?? 'no-frame'}): $messageKey';
}

/// Captures Dart analyzer diagnostic codes from an original `dart analyze`
/// failure so shrinking only accepts candidates reproducing at least one of the
/// original diagnostic codes (and rejects emit/parse crashes).
class AnalyzeFailureSignature {
  const AnalyzeFailureSignature({
    required this.codes,
    this.fallbackLine,
  });

  factory AnalyzeFailureSignature.parse(String output) {
    final codes = extractDiagnosticCodes(output);
    final firstDiag = output
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.startsWith('error') || l.startsWith('warning') || l.startsWith('info'))
        .firstOrNull;
    return AnalyzeFailureSignature(
      codes: codes,
      fallbackLine: firstDiag == null ? null : EmitFailureSignature._normalizeFailureMessage(firstDiag),
    );
  }

  final Set<String> codes;
  final String? fallbackLine;

  static final RegExp _diagCodeRx = RegExp(
    r'^\s*(?:error|warning|info)\s+(?:•|-)\s+.*?\s+(?:•|-)\s+([a-z][a-z0-9_]+)\s*$',
    multiLine: true,
  );

  static Set<String> extractDiagnosticCodes(String output) {
    return {
      for (final m in _diagCodeRx.allMatches(output)) m.group(1)!,
    };
  }

  bool matches(String output) {
    if (codes.isNotEmpty) {
      final candCodes = extractDiagnosticCodes(output);
      return candCodes.any(codes.contains);
    }
    if (fallbackLine != null) {
      return output
          .split('\n')
          .map((l) => EmitFailureSignature._normalizeFailureMessage(l.trim()))
          .contains(fallbackLine);
    }
    return false;
  }

  @override
  String toString() => codes.isNotEmpty ? 'AnalyzeFailure(${codes.join(', ')})' : 'AnalyzeFailure($fallbackLine)';
}

/// Captures a live `flutter test` failure's screen/config and normalized
/// message category so shrinking preserves the same overflow or runtime error.
class LiveFailureSignature {
  const LiveFailureSignature({
    required this.screenId,
    required this.width,
    required this.height,
    required this.scale,
    required this.category,
  });

  factory LiveFailureSignature.fromFailure(LiveOverflowFailure failure) {
    return LiveFailureSignature(
      screenId: failure.screenId,
      width: failure.width,
      height: failure.height,
      scale: failure.scale,
      category: classifyMessage(failure.message),
    );
  }

  final String screenId;
  final double width;
  final double height;
  final double scale;
  final String category;

  static String classifyMessage(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('overflowed by')) return 'renderflex_overflow';
    if (lower.contains('positioned')) return 'positioned_assertion';
    return EmitFailureSignature._normalizeFailureMessage(message);
  }

  bool matchesOutput(String output) {
    for (final f in parseLiveOverflowFailures(output)) {
      if (f.screenId == screenId &&
          f.width == width &&
          f.height == height &&
          f.scale == scale &&
          classifyMessage(f.message) == category) {
        return true;
      }
    }
    return false;
  }

  @override
  String toString() => 'LiveFailure($screenId @ ${width.toInt()}x${height.toInt()} ${scale}x: $category)';
}

final RegExp _fuzzFailLineRx = RegExp(r'FUZZ_FAIL\|([^|\s]+)\|(\d+)x(\d+)\|([0-9.]+)x\|([^\n]+)');

/// Parses structured `FUZZ_FAIL|...` lines from `flutter test` output.
List<LiveOverflowFailure> parseLiveOverflowFailures(String output) {
  final out = <LiveOverflowFailure>[];
  final seen = <String>{};
  for (final match in _fuzzFailLineRx.allMatches(output)) {
    final screenId = match.group(1)!;
    final width = double.parse(match.group(2)!);
    final height = double.parse(match.group(3)!);
    final scale = double.parse(match.group(4)!);
    final message = match.group(5)!.trim();
    final key = '$screenId|${width.toInt()}x${height.toInt()}|$scale|$message';
    if (seen.add(key)) {
      out.add(LiveOverflowFailure(screenId: screenId, width: width, height: height, scale: scale, message: message));
    }
  }
  return out;
}

/// Generates a Flutter widget test source that:
/// 1. Pumps two positive broken controls (`__control_row_overflow` and `__control_col_overflow`) at
///    EVERY `(width, height, scale)` configuration and asserts BOTH overflow errors ARE detected
///    (proving the overflow detector cannot silently go blind).
/// 2. Pumps EVERY generated screen in [screenClassesById] at EVERY `(width, height, scale)`
///    configuration and asserts ZERO uncaught exceptions and ZERO `FlutterError` overflows.
String generateLiveOverflowTestSource({
  required String harnessName,
  required String packageName,
  required Map<String, String> screenClassesById,
  required List<(double, double, double)> configs,
  bool loadRobotoForFamilies = false,
  List<String> robotoFamilies = const [],
  String? seedLabel,
}) {
  final screenEntries = [for (final e in screenClassesById.entries) "    '${e.key}': () => const ${e.value}(),"]
      .join('\n');
  final configEntries = [for (final (w, h, s) in configs) '    ($w, $h, $s),'].join('\n');

  final imports = StringBuffer();
  if (loadRobotoForFamilies) {
    imports
      ..writeln("import 'dart:io';")
      ..writeln()
      ..writeln("import 'package:flutter/services.dart' show ByteData, FontLoader;");
  }
  imports
    ..writeln("import 'package:flutter/widgets.dart';")
    ..writeln("import 'package:flutter_test/flutter_test.dart';")
    ..writeln("import 'package:$packageName/$packageName.dart';");

  final robotoSetup = loadRobotoForFamilies
      ? '''
  setUpAll(() async {
    final envRoot = Platform.environment['FLUTTER_ROOT'];
    final candidates = <File>[
      if (envRoot != null && envRoot.isNotEmpty)
        File('\$envRoot/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf'),
      File('\${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/Roboto-Regular.ttf'),
    ];
    final font = candidates.where((f) => f.existsSync()).firstOrNull;
    if (font == null) return;
    final bytes = font.readAsBytesSync();
    for (final family in const [${robotoFamilies.map((f) => "'$f'").join(', ')}]) {
      for (final name in [family, 'packages/$packageName/\$family']) {
        final loader = FontLoader(name)..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
    }
  });
'''
      : '';

  final seedInfo = seedLabel == null ? '' : ' [$seedLabel]';

  return '''
$imports
Widget _controlRowOverflow() => const Align(
  alignment: Alignment.topLeft,
  child: SizedBox(
    width: 100,
    height: 40,
    child: Row(
      children: [
        SizedBox(width: 90, height: 20),
        SizedBox(width: 90, height: 20),
      ],
    ),
  ),
);

Widget _controlColOverflow() => const Align(
  alignment: Alignment.topLeft,
  child: SizedBox(
    width: 100,
    height: 40,
    child: Column(
      children: [
        SizedBox(width: 20, height: 35),
        SizedBox(width: 20, height: 35),
      ],
    ),
  ),
);

void main() {
$robotoSetup  final controls = <String, Widget Function()>{
    '__control_row_overflow': _controlRowOverflow,
    '__control_col_overflow': _controlColOverflow,
  };

  final screens = <String, Widget Function()>{
$screenEntries
  };

  const configs = <(double, double, double)>[
$configEntries
  ];

  testWidgets('$harnessName positive overflow controls and zero-overflow matrix$seedInfo', (
    tester,
  ) async {
    addTearDown(tester.view.reset);

    Future<List<String>> pumpAndCollect(
      String id,
      Widget Function() build,
      double width,
      double height,
      double scale,
    ) async {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1.0;

      final errors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details.exceptionAsString().split('\\n').first);
      };
      try {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          WidgetsApp(
            key: ValueKey('\$id@\${width.toInt()}x\${height.toInt()}@\$scale'),
            color: const Color(0xFFFFFFFF),
            builder: (context, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: build(),
            ),
          ),
        );
        await tester.pump();
        final caught = tester.takeException();
        if (caught != null) {
          errors.add('threw: \$caught');
        }
      } finally {
        FlutterError.onError = prevOnError;
      }
      return errors;
    }

    // 1. Positive control assertions: BOTH broken controls MUST overflow at EVERY (width, height, scale).
    var controlChecks = 0;
    final controlFailures = <String>[];
    for (final entry in controls.entries) {
      for (final (width, height, scale) in configs) {
        final errors = await pumpAndCollect(entry.key, entry.value, width, height, scale);
        final caughtOverflow = errors.any((e) => e.toLowerCase().contains('overflowed'));
        if (!caughtOverflow) {
          controlFailures.add(
            'Positive control \${entry.key} was NOT caught at \${width.toInt()}x\${height.toInt()} \${scale}x '
            '(errors: \$errors)',
          );
        }
        controlChecks++;
      }
    }
    expect(controlChecks, controls.length * configs.length);
    expect(
      controlFailures,
      isEmpty,
      reason: '$harnessName positive control failures (\${controlFailures.length}):\\n\${controlFailures.join('\\n')}',
    );

    // 2. Real generated screens MUST render with 0 errors and 0 overflows at EVERY (width, height, scale).
    var renders = 0;
    final failures = <String>[];
    for (final entry in screens.entries) {
      for (final (width, height, scale) in configs) {
        final errors = await pumpAndCollect(entry.key, entry.value, width, height, scale);
        for (final err in errors) {
          failures.add('FUZZ_FAIL|\${entry.key}|\${width.toInt()}x\${height.toInt()}|\${scale}x|\$err');
        }
        renders++;
      }
    }

    expect(renders, screens.length * configs.length);
    expect(
      failures,
      isEmpty,
      reason: '$harnessName$seedInfo failures (\${failures.length}):\\n\${failures.join('\\n')}',
    );
  });
}
''';
}
