/// Size and nesting of the shipped code (`emit` without `--keys`), per page
/// of a fixture set, against the page's source.
///
/// `dart run tool/size.dart --set wild [--fixtures DIR] [--only a,b] [--out DIR] [--no-states]`
///
/// - **ratio**: non-whitespace bytes of the page's Dart and its tokens.dart
///   over the source's: page.json `sourceBytes` (FORMAT v2.3) where it is
///   given, else the HTML file alone. SVG is left out of both until then.
/// - **nest**: the most widgets one build method nests (a call of a widget
///   of the page's own counts one).
/// - **indent**: the widest indentation, in columns, after `dart format`.
/// - **css_box share**: of the calls of framework widgets (the page's own
///   widgets and value classes left out), the share that are css_box's.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:h2f/h2f.dart';
import 'package:h2f/src/defaults.dart' show cssBoxNames;

final _fixtures = Platform.environment['H2F_FIXTURES'] ?? 'scratch/fixtures';

void main(List<String> args) {
  String? set, dir, out;
  var only = <String>{};
  var states = true;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--set':
        set = args[++i];
      case '--fixtures':
        dir = args[++i];
      case '--only':
        only = args[++i].split(',').toSet();
      case '--out':
        out = args[++i];
      case '--no-states':
        states = false;
    }
  }
  set ??= 'dev';
  out ??= '${Directory.systemTemp.path}/h2f_size/${set.replaceAll('/', '_')}';
  final root = Directory(dir ?? '$_fixtures/$set');
  final folders = root.listSync().whereType<Directory>().where((d) => File('${d.path}/page.json').existsSync()).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final rows = <Map<String, Object?>>[];
  for (final f in folders) {
    final id = f.path.split('/').last;
    if (only.isNotEmpty && !only.contains(id)) continue;
    final json = jsonDecode(File('${f.path}/page.json').readAsStringSync()) as Map<String, dynamic>;
    final page = Page.read('${f.path}/page.json');
    final pkg = fileNameOf(id).replaceAll('.dart', '');
    final dest = '$out/$pkg';
    if (Directory(dest).existsSync()) Directory(dest).deleteSync(recursive: true);
    final watch = Stopwatch()..start();
    final emitted = emitPages([page], dest, Options(keys: false, states: states));
    final ms = watch.elapsedMilliseconds;
    Process.runSync(Platform.resolvedExecutable, ['format', dest]);
    final code = [
      for (final p in emitted.files)
        if (p.endsWith('.dart') && !p.endsWith('css_states.dart') && !p.endsWith('placeholders.dart'))
          File(p).readAsStringSync(),
    ];
    final dart = code.fold<int>(0, (s, c) => s + _bytes(_withoutSvgStrings(c)));
    final source = _source(json, f.path);
    final m = measure(code.first);
    final calls = _calls(code.join('\n'));
    rows.add({
      'page': id,
      'source': source,
      'dart': dart,
      'ratio': source == null || source == 0 ? null : dart / source,
      'nest': m.nest,
      'nestAt': m.nestAt,
      'indent': m.indent,
      'widgets': m.widgets,
      'calls': calls.all,
      'cssBoxCalls': calls.cssBox,
      'lines': code.first.split('\n').length,
      'ms': ms,
      ..._quality(code.first, json),
    });
    stdout.writeln(_row(rows.last));
  }
  final src = rows.fold<int>(0, (s, r) => s + ((r['source'] as int?) ?? 0));
  final dart = rows.fold<int>(0, (s, r) => s + (r['source'] == null ? 0 : r['dart'] as int));
  final total = {
    'pages': rows.length,
    'source': src,
    'dart': dart,
    'ratio': src == 0 ? null : dart / src,
    'maxNest': rows.fold<int>(0, (m, r) => math.max(m, r['nest'] as int)),
    'maxIndent': rows.fold<int>(0, (m, r) => math.max(m, r['indent'] as int)),
    for (final k in _qualityKeys) k: rows.fold<int>(0, (s, r) => s + (r[k] as int)),
    'cssBoxShare': () {
      final all = rows.fold<int>(0, (s, r) => s + (r['calls'] as int));
      return all == 0 ? null : rows.fold<int>(0, (s, r) => s + (r['cssBoxCalls'] as int)) / all;
    }(),
  };
  stdout.writeln('set $set: ${jsonEncode(total)}');
  File(
    '$out/size.json',
  ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert({'set': set, 'total': total, 'pages': rows}));
}

String _row(Map<String, Object?> r) {
  final ratio = r['ratio'] as double?;
  return '${r['page']}: ratio ${ratio?.toStringAsFixed(2) ?? '-'} (dart ${r['dart']} / source ${r['source']}), '
      'nest ${r['nest']} (${r['nestAt']}), indent ${r['indent']}, widgets ${r['widgets']}, '
      'css_box ${r['cssBoxCalls']}/${r['calls']}, lines ${r['lines']}, ${r['ms']} ms; '
      '${[for (final k in _qualityKeys) '$k ${r[k]}'].join(', ')}';
}

const _qualityKeys = [
  'classes',
  'numberedClasses',
  'numberedParams',
  'idParams',
  'stateCalls',
  'texts',
  'inlineFlows',
  'controls',
  'callbacks',
];

/// What M1's code quality (lane E, item 2) counts in a page's code:
/// - **numberedClasses**: its own classes whose name ends in a number
///   (`_Div2`), less those whose element's name has it (`/// Week 2.`);
/// - **numberedParams**: fields so named (`color2`); **idParams**: the ids
///   handed down for states (`final String divId`);
/// - **stateCalls**: lookups of a CSS state by its string
///   (`context.stateOf`, `context.isOn`);
/// - **texts** (`Text`, `Text.rich`) against **inlineFlows** (css_box's
///   line layout);
/// - **controls**: the page's links, buttons and form controls; and
///   **callbacks**, what its code hands them to call (`onTap: () {}`,
///   `onBuy: () {}` where a widget of the page takes it).
Map<String, int> _quality(String code, Map<String, dynamic> page) {
  final lines = code.split('\n');
  var numbered = 0, classes = 0;
  for (final (i, l) in lines.indexed) {
    final m = RegExp(r'^class (\w+) ').firstMatch(l);
    if (m == null) continue;
    classes++;
    final n = RegExp(r'(\d+)$').firstMatch(m[1]!);
    if (n == null) continue;
    final doc = i > 0 ? lines[i - 1] : '';
    // The screen's class (the page's id) and a number of the element's
    // name (`/// Week 2.`, `/// Skeleton · 4:5.`) are the source's.
    if (classes == 1) continue;
    final digits = doc.startsWith('///') ? doc.replaceAll(RegExp(r'[^0-9 ]'), '') : '';
    if (!RegExp('\\b${n[1]}\\b').hasMatch(digits)) numbered++;
  }
  int count(String re) => RegExp(re, multiLine: true).allMatches(code).length;
  var controls = 0;
  void walk(Map<String, dynamic> n) {
    final tag = '${n['tag']}'.toLowerCase();
    final role = '${(n['attrs'] as Map?)?['role']}';
    if (const {'a', 'button', 'input', 'select', 'textarea', 'summary'}.contains(tag) ||
        const {'button', 'link', 'checkbox', 'switch', 'tab', 'radio'}.contains(role) ||
        n['control'] != null) {
      controls++;
    }
    for (final c in (n['children'] as List? ?? const [])) {
      if (c is Map<String, dynamic> && c.containsKey('tag')) walk(c);
    }
  }

  walk(page['root'] as Map<String, dynamic>);
  return {
    'classes': classes,
    'numberedClasses': numbered,
    'numberedParams': count(r'^\s+final [\w<>?, ]+ [a-z]\w*\d+;'),
    'idParams': count(r'^\s+final String\?? \w*Id\d*;'),
    'stateCalls': count(r'context\.(stateOf|isOn)\('),
    'texts': count(r'\bText(\.rich)?\('),
    'inlineFlows': count(r'\bInlineFlow\('),
    'controls': controls,
    'callbacks': count(r'\bon[A-Z]\w*: \([\w, ]*\) \{'),
  };
}

/// The calls of framework widgets in [code] and how many of them are
/// css_box's: a capitalised name called, other than a value class, a widget
/// of the page's own or a lookup (`MediaQuery.paddingOf`).
({int all, int cssBox}) _calls(String code) {
  final own = {for (final m in RegExp(r'^class (\w+)', multiLine: true).allMatches(code)) m[1]!};
  final bare = code.replaceAll(RegExp(r"'''[\s\S]*?'''|'(?:\\.|[^'\\\n])*'|//[^\n]*"), "''");
  var all = 0, cssBox = 0;
  for (final m in RegExp(r'(?<![\w.])([A-Z]\w*)(?:\.([a-z]\w*))?\(').allMatches(bare)) {
    final name = m[1]!, method = m[2];
    if (own.contains(name) || _value.hasMatch(name)) continue;
    if (method != null && (method == 'of' || method.endsWith('Of'))) continue;
    all++;
    if (cssBoxNames.contains(name)) cssBox++;
  }
  return (all: all, cssBox: cssBox);
}

/// The source's non-whitespace bytes: FORMAT v2.3's `sourceBytes`, else the
/// HTML file without its svg.
int? _source(Map<String, dynamic> json, String folder) {
  if (json['sourceBytes'] case final num n) return n.toInt();
  if (json['sourceBytes'] case final Map m) return m.values.whereType<num>().fold<num>(0, (s, v) => s + v).toInt();
  final path = json['source'];
  if (path is! String || !File(path).existsSync()) return null;
  final html = File(path).readAsStringSync().replaceAll(RegExp(r'<svg\b[\s\S]*?</svg>', caseSensitive: false), '');
  return _bytes(html);
}

int _bytes(String s) => utf8.encode(s.replaceAll(RegExp(r'\s+'), '')).length;

/// The code without svg markup in string literals.
String _withoutSvgStrings(String code) =>
    code.replaceAll(RegExp(r"r?'''\s*<svg[\s\S]*?'''"), "''").replaceAll(RegExp(r"r?'<svg[^'\n]*'"), "''");

/// Widget nesting per build method and the widest indentation.
({int nest, String nestAt, int indent, int widgets}) measure(String code) {
  var nest = 0, indent = 0;
  var nestAt = '';
  for (final line in code.split('\n')) {
    final n = line.length - line.trimLeft().length;
    if (line.trim().isNotEmpty && n > indent) indent = n;
  }
  final classes = RegExp(r'^class (\w+)', multiLine: true).allMatches(code).toList();
  for (var c = 0; c < classes.length; c++) {
    final end = c + 1 < classes.length ? classes[c + 1].start : code.length;
    final body = code.substring(classes[c].start, end);
    final b = body.indexOf('Widget build(BuildContext context) {');
    if (b < 0) continue;
    final d = _depth(body.substring(b));
    if (d > nest) {
      nest = d;
      nestAt = classes[c][1]!;
    }
  }
  return (nest: nest, nestAt: nestAt, indent: indent, widgets: classes.length);
}

/// Value classes: calls of these are arguments, not widgets.
final _value = RegExp(
  r'^(Color|EdgeInsets|EdgeInsetsDirectional|BorderRadius|Radius|Offset|Size|Alignment|AlignmentDirectional|'
  r'Cubic|Duration|ValueKey|Key|AssetImage|MemoryImage|SvgTheme|ColorFilter|ImageFilter|Matrix4|FontVariation|'
  r'FontFeature|TextStyle|StrutStyle|TextSpan|BoxShadow|Shadow|LinearGradient|RadialGradient|BoxConstraints|'
  r'Border|BorderSide|BoxDecoration|ShapeDecoration|Timing|CssAnimation|TextHeightBehavior|Rect|RRect|Interval|'
  r'TrackSize|GridTrack|Edges|Corners|FaceMetrics|Face|Track|Semantics.?Properties|TextScaler|Locale|'
  r'DecorationImage|NetworkImage|ExactAssetImage|ResizeImage)$|'
  r'(Style|Decoration|Insets|Radius|Border|Gradient|Shadow|Constraints|Metrics|Painter|Clipper|Delegate)$',
);

/// The most widget calls nested in the first method of [src] (a build).
int _depth(String src) {
  final stack = <bool>[];
  var depth = 0, max = 0;
  var i = src.indexOf('{');
  final start = i;
  for (; i < src.length; i++) {
    final ch = src[i];
    if (ch == "'" || ch == '"') {
      final triple = src.startsWith(ch * 3, i);
      final q = triple ? ch * 3 : ch;
      var j = i + q.length;
      while (j < src.length && !src.startsWith(q, j)) {
        if (src[j] == '\\') j++;
        j++;
      }
      i = j + q.length - 1;
      continue;
    }
    if (src.startsWith('//', i)) {
      i = src.indexOf('\n', i);
      if (i < 0) break;
      continue;
    }
    if (ch == '(' || ch == '[' || ch == '{') {
      var widget = false;
      if (ch == '(') {
        final m = RegExp(r'([A-Za-z_][\w]*)(\.[a-z]\w*)?\s*$').firstMatch(src.substring(math.max(start, i - 80), i));
        final name = m?[1];
        if (name != null && RegExp(r'^_?[A-Z]').hasMatch(name) && !_value.hasMatch(name)) widget = true;
        // A state's or an animation's choice between widgets nests them too.
        if (name == 'sv' || name == 'kv') widget = true;
      }
      stack.add(widget);
      if (widget) {
        depth++;
        if (depth > max) max = depth;
      }
    } else if (ch == ')' || ch == ']' || ch == '}') {
      if (stack.isEmpty) break;
      if (stack.removeLast()) depth--;
      if (stack.isEmpty && ch == '}') break;
    }
  }
  return max;
}
