/// The resolved page (`page.json`, contracts `h2f.page/1` through `h2f.page/3`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'fonts.dart';

/// One page as the resolver wrote it.
class Page {
  Page({
    required this.id,
    required this.source,
    required this.width,
    required this.height,
    required this.frame,
    required this.fonts,
    required this.tokens,
    this.darkTokens = const {},
    required this.root,
    this.components = const {},
    this.stateIndex = const {},
    this.openers = const {},
    this.closers = const {},
    this.keyframes = const {},
    this.pictureResources = const {},
    this.pictures = const {},
    this.picsDir,
  });

  /// The page id: the folder the page.json sits in.
  final String id;
  final String source;
  final double width, height;
  final String? frame;
  final List<Face> fonts;
  final Map<String, String> tokens;
  final Map<String, String> darkTokens;
  final Node root;
  final Map<String, ComponentDeclaration> components;

  /// Resolves a JSX component declaration by [name] and optional [source]
  /// module. When multiple modules export the same component name, `reader`
  /// emits module-qualified keys (`"<source>#<name>"`) so neither declaration
  /// overwrites the other.
  ComponentDeclaration? componentDeclaration(String name, {String? source}) {
    if (source != null) {
      if (components['$source#$name'] case final qualified?) return qualified;
      final bare = components[name];
      return bare != null && bare.source == source ? bare : null;
    }
    return components[name];
  }

  /// FORMAT v2: each state key and the ids holding an entry under it.
  final Map<String, List<String>> stateIndex;

  /// FORMAT v2.5: static HTML openers (`<summary>`, `popovertarget`, `commandfor`)
  /// and closers by open-state key.
  final Map<String, List<String>> openers, closers;

  /// FORMAT v2: `@keyframes` by name, each a list of frames in offset order.
  final Map<String, List<Keyframe>> keyframes;

  /// FORMAT v2.4: each picture's natural width and height, by id: the
  /// page's `pictures`, and an img's own `natural` where that is all
  /// there is.
  final Map<String, (double, double)> pictures;
  final Map<String, PictureResource> pictureResources;
  Map<String, double> get aspectRatios => {
    for (final e in pictureResources.entries)
      if (e.value.aspectRatio case final r?) e.key: r,
  };

  /// The folder the picture files are in (`<id>.<ext>`), as the resolver
  /// writes it ([_picsNear]). Null for a page not read from a file.
  final String? picsDir;

  /// The page with [key] on (a state key, or a combined one): each element
  /// under the entries the key brings.
  Page inState(String key) => _with(root.inState(key, null));

  /// The page with the element [id] styled as [frame] says.
  Page atFrame(String id, Map<String, String> frame) => _with(root.atFrame(id, frame, null));

  /// Deep-copies the mutable element tree so retrying emission starts from
  /// pristine base styles.
  Page clone() => _with(root.clone(null));

  /// Captures a snapshot of every node's mutable [Node.style] map (including
  /// pseudo-elements) so a retry pass can restore pristine base styles after
  /// `Emitter.lower` writes resolved lengths in place.
  Map<Node, Map<String, String>> snapshotStyles() {
    final out = Map<Node, Map<String, String>>.identity();
    void walk(Node n) {
      out[n] = Map<String, String>.of(n.style);
      if (n.placeholder case final p?) walk(p);
      if (n.marker case final m?) walk(m);
      if (n.backdrop case final b?) walk(b);
      for (final k in n.elementKids) {
        walk(k);
      }
    }

    walk(root);
    return out;
  }

  /// Restores [Node.style] maps previously captured by [snapshotStyles].
  void restoreStyles(Map<Node, Map<String, String>> snapshot) {
    for (final entry in snapshot.entries) {
      entry.key.style
        ..clear()
        ..addAll(entry.value);
    }
  }

  Page _with(Node root) => Page(
    id: id,
    source: source,
    width: width,
    height: height,
    frame: frame,
    fonts: fonts,
    tokens: tokens,
    darkTokens: darkTokens,
    components: components,
    root: root,
    stateIndex: stateIndex,
    openers: openers,
    closers: closers,
    keyframes: keyframes,
    pictures: pictures,
    pictureResources: pictureResources,
    picsDir: picsDir,
  );

  /// The page.json at [path], its id its folder's name. Its pictures are in
  /// the pictures folder nearest it, or nearest [source] (the HTML it was
  /// read from, its own folder first) where that is given.
  static Page read(String path, {String? source}) {
    final json = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    final dir = File(path).absolute.parent;
    final pics = json['resources'] != null
        ? null
        : _picsNear(dir) ?? (source == null ? null : _picsNear(Directory(File(source).absolute.path)));
    return Page.fromJson(json, id: dir.path.split(Platform.pathSeparator).last, picsDir: pics, source: source);
  }

  factory Page.fromJson(
    Map<String, dynamic> j, {
    required String id,
    String? picsDir,
    String? source,
    PageResources? resources,
  }) {
    // The original JSON-folder CLI also accepted the numeric v2 header.
    if (j.containsKey('format') && !const <Object>{2, 'h2f.page/1', 'h2f.page/2', 'h2f.page/3'}.contains(j['format'])) {
      throw FormatException("Unsupported page format ${j['format']}");
    }
    final resolved = resources ?? (j['resources'] is Map ? PageResources.fromJson(j['resources'] as Map) : null);
    final table = <String, PictureResource>{
      for (final e in (j['pictures'] as Map? ?? {}).entries)
        if (e.value is Map) '${e.key}': PictureResource.fromJson(e.value as Map),
      ...?resolved?.pictures,
    };
    final faces =
        resolved?.fonts ??
        [for (final f in (j['fonts'] as List? ?? const [])) Face.fromJson(f as Map<String, dynamic>)];
    final viewport = (j['viewport'] as Map?) ?? const {};
    return Page(
      pictureResources: table,
      pictures: {
        ..._pictureSizes(j),
        for (final e in table.entries)
          if ((e.value.width, e.value.height) case (final w?, final h?)) e.key: (w, h),
      },
      picsDir: picsDir ?? resolved?.picsDir,
      id: id,
      source: ((j['source'] as String?)?.isNotEmpty ?? false) ? j['source'] as String : (source ?? ''),
      width: ((viewport['width'] ?? 390) as num).toDouble(),
      height: ((viewport['height'] ?? 844) as num).toDouble(),
      frame: j['frame'] as String?,
      fonts: resolved == null ? _withSystemFaces(faces, j['root']) : faces,
      tokens: {for (final e in ((j['tokens'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
      darkTokens: {for (final e in ((j['darkTokens'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
      components: {
        for (final e in (j['components'] as Map? ?? const {}).entries)
          if (e.value is Map) '${e.key}': ComponentDeclaration.fromJson(e.value as Map),
      },
      root: Node.fromJson(j['root'] as Map<String, dynamic>, null),
      stateIndex: {
        for (final e in ((j['stateIndex'] as Map?) ?? const {}).entries)
          '${e.key}': [for (final id in (e.value as List)) '$id'],
      },
      openers: {
        for (final e in ((j['openers'] as Map?) ?? const {}).entries)
          '${e.key}': [for (final id in (e.value as List)) '$id'],
      },
      closers: {
        for (final e in ((j['closers'] as Map?) ?? const {}).entries)
          '${e.key}': [for (final id in (e.value as List)) '$id'],
      },
      keyframes: {
        for (final e in ((j['keyframes'] as Map?) ?? const {}).entries)
          '${e.key}': [
            for (final f in (e.value as List))
              Keyframe(((f as Map)['offset'] as num).toDouble(), _strings(f['style']), f['easing'] as String?),
          ],
      },
    );
  }

  /// Exact starts for rendering. An exclusive lower edge or inclusive upper
  /// edge starts the following run at the next representable Dart double.
  late final List<double> bandWidths = ({
    0.0,
    for (final e in elements)
      for (final r in e.ranges) ...[r.start, ?r.end],
  }.toList()..sort());

  /// Integer layout probes and package smoke-test widths. These can collapse
  /// a subpixel interval, so emission uses [bandWidths] for the actual runs.
  late final List<int> bands = bandWidths.map((w) => w.ceil()).toSet().toList();
  late final bool hasFractionalBands = bandWidths.any((w) => w != w.truncateToDouble());

  /// The page as it is at [width] with [key] overlaid onto an already-projected
  /// [refBand] (`atWidth(width)` for light or for a shared component like
  /// `scheme:dark`). Nodes outside [hintIds] reuse [refBand]'s computed maps
  /// directly, while nodes in [hintIds] apply [key] over [baseBandById] in
  /// exact FORMAT v2 layering order.
  Page overlayStateOnBand(String key, num width, Page refBand, Map<String, Node> baseBandById, Set<String> hintIds) =>
      Page(
        pictures: pictures,
        pictureResources: pictureResources,
        picsDir: picsDir,
        id: id,
        source: source,
        width: refBand.width,
        height: height,
        frame: frame,
        fonts: fonts,
        tokens: tokens,
        darkTokens: darkTokens,
        components: components,
        root: refBand.root._overlayOnBand(key, width, null, baseBandById, hintIds),
        stateIndex: stateIndex,
        openers: openers,
        closers: closers,
        keyframes: keyframes,
      );

  /// The page as it is at [width].
  Page atWidth(num width) => Page(
    pictures: pictures,
    pictureResources: pictureResources,
    picsDir: picsDir,
    id: id,
    source: source,
    width: width.toDouble(),
    height: height,
    frame: frame,
    fonts: fonts,
    tokens: tokens,
    darkTokens: darkTokens,
    components: components,
    root: root.atWidth(width, null),
    stateIndex: stateIndex,
    openers: openers,
    closers: closers,
    keyframes: keyframes,
  );

  /// The pictures folder nearest a page's folder going up: `pics` beside
  /// the page set folders, or `_shared/pics` in a corpus tree, or `H2F_PICTURES`.
  static String? _picsNear(Directory page) {
    for (var d = page.parent; d.parent.path != d.path; d = d.parent) {
      for (final p in ['${d.path}/pics', '${d.path}/_shared/pics']) {
        if (Directory(p).existsSync()) return p;
      }
    }
    final envPics = Platform.environment['H2F_PICTURES'];
    if (envPics != null && envPics.isNotEmpty && Directory(envPics).existsSync()) return envPics;
    return null;
  }

  /// The natural sizes the page states (FORMAT v2.4): `pictures`, {id:
  /// {width, height, ratio}}, and each img's `natural` under its picture
  /// id where `pictures` has none.
  static Map<String, (double, double)> _pictureSizes(Map<String, dynamic> j) {
    (double, double)? size(Object? v) {
      final (w, h) = switch (v) {
        {'width': final num w, 'height': final num h} => (w, h),
        [final num w, final num h, ...] => (w, h),
        _ => (null, null),
      };
      return w == null || h == null ? null : (w.toDouble(), h.toDouble());
    }

    final out = <String, (double, double)>{
      for (final e in ((j['pictures'] as Map?) ?? const {}).entries)
        if (size(e.value) case final s?) '${e.key}': s,
    };
    void walk(Object? n) {
      if (n is! Map) return;
      final src = '${(n['attrs'] as Map?)?['src'] ?? ''}';
      final natural = size(n['natural']);
      if (src.startsWith('picture:') && natural != null) {
        out.putIfAbsent(src.substring('picture:'.length), () => natural);
      }
      for (final r in (n['ranges'] as List? ?? const [])) {
        if (r is! Map) continue;
        final rSrc = '${(r['attrs'] as Map?)?['src'] ?? ''}';
        final rNat = size(r['natural']);
        if (rSrc.startsWith('picture:') && rNat != null) {
          out.putIfAbsent(rSrc.substring('picture:'.length), () => rNat);
        }
      }
      for (final c in (n['children'] as List? ?? const [])) {
        walk(c);
      }
    }

    walk(j['root']);
    return out;
  }

  /// Whether [face] is a system face of macOS's own. The platform's font
  /// manager has every weight and style of such a family under its canonical
  /// name ([Face.loadFamily]), which [familyKey] keeps; an app bundles none of
  /// it (`package.dart`) and the guard loads none of it.
  bool isSystemFamily(Face face) => face.system;

  /// [face]'s family marked with the author files the page gives that family,
  /// so a test process that loads many pages' faces keeps two pages' same-named
  /// author families apart ([Options.familyPerPage]) while keeping system faces
  /// canonical.
  String familyKey(Face face) {
    if (face.system) return face.loadFamily;
    final files = [
      for (final f in fonts)
        if (!f.system && f.loadFamily == face.loadFamily) '${f.fileIdentity}|${f.weight}|${f.style}|${f.stretch}',
    ]..sort();
    var h = 0x811c9dc5; // FNV-1a, stable from run to run.
    for (final c in files.join('|').codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${face.loadFamily}#${h.toRadixString(16)}';
  }

  /// Every element, in document order.
  late final List<Node> elements = () {
    final out = <Node>[];
    void walk(Node n) {
      out.add(n);
      for (final c in n.kids) {
        if (c is Node) walk(c);
      }
    }

    walk(root);
    return out;
  }();
}

/// Resolve after composition so inherited direction and conditional writing
/// modes apply equally to declarations in the base, a band or a state.
Map<String, String> physical(Map<String, String> style, {String? direction, String? writingMode}) {
  if (!style.keys.any(_logical.containsKey)) return style;
  final rtl = (direction ?? style['direction']) == 'rtl';
  final mode = writingMode ?? style['writing-mode'] ?? 'horizontal-tb';
  final vertical = !mode.startsWith('horizontal');
  final sides = {
    'left': vertical ? (rtl ? 'bottom' : 'top') : (rtl ? 'right' : 'left'),
    'right': vertical ? (rtl ? 'top' : 'bottom') : (rtl ? 'left' : 'right'),
    'top': vertical ? (mode.endsWith('lr') ? 'left' : 'right') : 'top',
    'bottom': vertical ? (mode.endsWith('lr') ? 'right' : 'left') : 'bottom',
    'width': vertical ? 'height' : 'width',
    'height': vertical ? 'width' : 'height',
  };
  final out = <String, String>{};
  for (final e in style.entries) {
    var key = e.key;
    if (_logical[e.key] case final logical?) {
      // In a border longhand 'width' is the thickness, not the inline size.
      final pieces = logical
          .split('-')
          .map((k) => k == 'width' && logical.startsWith('border-') ? k : sides[k] ?? k)
          .toList();
      if (pieces.last == 'radius' && vertical) {
        final x = pieces[1];
        pieces[1] = pieces[2];
        pieces[2] = x;
      }
      key = pieces.join('-');
    }
    out.remove(key);
    out[key] = e.value;
  }
  return out;
}

const _sides = {'inline-start': 'left', 'inline-end': 'right', 'block-start': 'top', 'block-end': 'bottom'};

final Map<String, String> _logical = {
  for (final s in _sides.entries) ...{
    'padding-${s.key}': 'padding-${s.value}',
    'margin-${s.key}': 'margin-${s.value}',
    'inset-${s.key}': s.value,
    'border-${s.key}-width': 'border-${s.value}-width',
    'border-${s.key}-style': 'border-${s.value}-style',
    'border-${s.key}-color': 'border-${s.value}-color',
  },
  'inline-size': 'width',
  'block-size': 'height',
  'min-inline-size': 'min-width',
  'max-inline-size': 'max-width',
  'min-block-size': 'min-height',
  'max-block-size': 'max-height',
  'border-start-start-radius': 'border-top-left-radius',
  'border-start-end-radius': 'border-top-right-radius',
  'border-end-start-radius': 'border-bottom-left-radius',
  'border-end-end-radius': 'border-bottom-right-radius',
};

/// [fonts] and, for each `font-family` list in [root] none of whose
/// families the page loads, the system faces of its first family macOS has
/// ([systemFaces]), under that family's name: the faces Chrome drew those
/// words in, for the metrics here and for the guard to load. Without system
/// faces, `monospace` code and `Arial` text fall back to Flutter's test font
/// (a 1em square per glyph).
final _svgFontFamilyTag = RegExp(r'''<(?:text|tspan|g|svg)\b(?:[^>"']|"[^"]*"|'[^']*')*>''');
final _svgFontFamilyAttr = RegExp(r'''\bfont-family\s*=\s*(["'])(.*?)\1''', dotAll: true);

List<Face> _withSystemFaces(List<Face> fonts, Object? root) {
  final haveAuthor = {for (final f in fonts) if (!f.system) f.family.toLowerCase()};
  final haveSystem = {for (final f in fonts) if (f.system) f.family.toLowerCase()};
  final lists = <String>{};
  void walk(Object? v) {
    if (v is Map) {
      for (final e in v.entries) {
        if (e.key == 'font-family' && e.value is String) {
          lists.add(e.value as String);
        } else if (e.key == 'svg' && e.value is String) {
          final svg = e.value as String;
          if (svg.contains('font-family') && svg.contains('<text')) {
            for (final tag in _svgFontFamilyTag.allMatches(svg)) {
              for (final attr in _svgFontFamilyAttr.allMatches(tag[0]!)) {
                lists.add(attr[2]!.replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&'));
              }
            }
          }
        } else {
          walk(e.value);
        }
      }
    } else if (v is List) {
      v.forEach(walk);
    }
  }

  walk(root);
  final out = [...fonts];
  const chromeQuotedSystemUi = {'system-ui', 'blinkmacsystemfont'};
  for (final list in lists) {
    for (final (:name, :quoted) in parseFontFamilyList(list)) {
      final lo = name.toLowerCase();
      // CSS Fonts 4 §5.2: unquoted generic keywords (other than BlinkMacSystemFont)
      // never match author @font-face declarations.
      final isGeneric = !quoted && genericFontAliases.containsKey(lo) && lo != 'blinkmacsystemfont';
      if (!isGeneric && (haveAuthor.contains(lo) || haveSystem.contains(lo))) break;
      final allowAlias = !quoted || chromeQuotedSystemUi.contains(lo);
      final alias = allowAlias ? genericFontAliases[lo] : null;
      // Generic aliases resolve strictly to macOS system faces, never to an
      // author @font-face that happens to be named `.SF NS` or `Helvetica`.
      if (alias != null && haveSystem.contains(alias.toLowerCase())) break;
      final allowSystem = allowAlias || !genericFontAliases.containsKey(lo);
      final faces = allowSystem ? systemFaces[lo] : null;
      if (faces != null && File('$systemFontsDir/${faces.first.$1}').existsSync()) {
        final canonical = alias ?? name;
        haveSystem.add(canonical.toLowerCase());
        for (final (file, weight, style) in faces) {
          if (File('$systemFontsDir/$file').existsSync()) {
            out.add(Face.system(canonical, '$systemFontsDir/$file', weight, style));
          }
        }
        break;
      }
    }
  }
  return out;
}

/// Resolved inputs opt out of ambient system font and picture discovery.
class PageResources {
  const PageResources({this.fonts, this.pictures = const {}, this.picsDir});
  final List<Face>? fonts;
  final Map<String, PictureResource> pictures;
  final String? picsDir;
  factory PageResources.fromJson(Map j) => PageResources(
    picsDir: j['picsDir'] as String?,
    fonts: j['fonts'] == null
        ? null
        : [for (final f in j['fonts'] as List) Face.fromJson(Map<String, dynamic>.from(f as Map))],
    pictures: {
      for (final e in (j['pictures'] as Map? ?? {}).entries) e.key.toString(): PictureResource.fromJson(e.value as Map),
    },
  );
}

class PictureResource {
  const PictureResource({this.width, this.height, this.aspectRatio, this.kind, this.sourcePath, this.contentHash});
  final double? width, height, aspectRatio;
  final String? sourcePath, contentHash, kind;
  factory PictureResource.fromJson(Map j) {
    final w = (j['width'] as num?)?.toDouble(), h = (j['height'] as num?)?.toDouble();
    return PictureResource(
      width: w,
      height: h,
      aspectRatio:
          ((j['aspectRatio'] ?? j['ratio']) as num?)?.toDouble() ?? (w != null && h != null && h > 0 ? w / h : null),
      kind: j['kind'] as String?,
      sourcePath: (j['sourcePath'] ?? j['file']) as String?,
      contentHash: j['contentHash'] as String?,
    );
  }
}

/// A font face both sides load.
class Face {
  Face(this.family, this.file, this.weight, this.style, [this.stretch = 'normal', this.contentHash]) : _platform = null;

  /// A face of [systemFaces] for the family a page names it by ([family]);
  /// it loads under the family macOS gives its file ([systemFamilyOf]).
  Face.system(this.family, this.file, this.weight, this.style)
    : stretch = 'normal',
      contentHash = null,
      _platform = systemFamilyOf(file);

  factory Face.fromJson(Map<String, dynamic> j) => Face(
    '${j['family']}',
    '${j['file'] ?? j['sourcePath'] ?? ''}',
    '${j['weight'] ?? '400'}',
    '${j['style'] ?? 'normal'}',
    '${j['stretch'] ?? 'normal'}',
    j['contentHash'] as String?,
  );

  /// `stretch` (FORMAT v1.4): a keyword or a percentage, `normal` where the
  /// page does not say.
  final String family, file, weight, style, stretch;
  final String? _platform, contentHash;

  /// A file of macOS's own ([systemFontsDir]).
  bool get system => file.startsWith(systemFontsDir);

  /// Stable identity for this face file across runs and staging directories:
  /// basename, byte length, and FNV-1a byte digest (falling back to [file]
  /// when the path does not exist on disk).
  String get fileIdentity =>
      contentHash ??
      _fileDigests.putIfAbsent(file, () {
        final name = file.split(Platform.pathSeparator).last;
        try {
          final f = File(file);
          if (f.existsSync()) {
            final bytes = f.readAsBytesSync();
            var h = 0x811c9dc5;
            for (final b in bytes) {
              h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
            }
            return '$name:${bytes.length}:${h.toRadixString(16)}';
          }
        } on Object {
          // Fall through to raw path for synthetic/non-existent paths.
        }
        return file;
      });

  static final Map<String, String> _fileDigests = {};

  /// The stretch as a percentage of the normal width.
  double get stretchPercent => stretchOf(stretch);

  /// The family the face is registered under: its own family, or for a
  /// stretched face `family@stretch` (a TextStyle cannot pick a face by its
  /// stretch).
  String get loadFamily => stretchPercent == 100 ? _platform ?? family : '${_platform ?? family}@$stretch';

  /// A variable face states a range of weights (`100 900`).
  bool get variable => weight.trim().contains(' ');

  /// The file's variation axes, tag → (min, default, max).
  Map<String, (double, double, double)> get axes => fontAxes(file);

  double get minWeight {
    final w = double.tryParse(weight.trim().split(RegExp(r'\s+')).first) ?? 400;
    return w <= 0 ? 400 : w;
  }

  double get maxWeight {
    final w = double.tryParse(weight.trim().split(RegExp(r'\s+')).last) ?? 400;
    return w <= 0 ? 400 : w;
  }
}

/// A child of an element: an element or a run of text.
sealed class Kid {}

/// A run of text, with the DOM's whitespace.
class Run extends Kid {
  Run(this.text);
  final String text;
}

/// The tag hooks (FORMAT v1.1, v2.2) whose element the emitter keeps as a
/// box of its size: what the OS draws (`status-bar`, `home-indicator`) and
/// what the app puts there (`tab-bar`).
const tagHooks = {'status-bar', 'home-indicator', 'tab-bar'};

/// A declarative loop template for a dynamic slot child (emitted directly as a
/// Dart `for (var <varName> = 0; <varName> < <countExpr>; <varName>++)` loop in
/// its parent layout container without string/regex splicing).
class SlotLoop {
  const SlotLoop({required this.varName, required this.countExpr});
  final String varName;
  final String countExpr;
}

Map<String, String> _strings(Object? raw) => {for (final e in (raw as Map? ?? {}).entries) '${e.key}': '${e.value}'};
Set<String>? _uaProperties(Object? raw) => raw is List ? raw.cast<String>().toSet() : null;
Map<String, String?>? _changes(Object? raw) =>
    raw is! Map ? null : {for (final e in raw.entries) '${e.key}': e.value?.toString()};
typedef PartDelta = Map<String, Map<String, String>?>;
PartDelta? _partsOf(Object? raw) => raw is! Map
    ? null
    : {for (final e in raw.entries) '${e.key}': e.value == null ? null : _strings(e.value['style'] ?? e.value)};

Map<String, T> _patch<T>(Map<String, T> base, Map<String, T?>? patch) {
  if (patch == null || patch.isEmpty) return base;
  final result = {...base};
  for (final e in patch.entries) {
    if (e.value == null) {
      result.remove(e.key);
    } else {
      result[e.key] = e.value as T;
    }
  }
  return result;
}

class HostHook {
  const HostHook({required this.kind, this.attrs = const {}});
  final String kind;
  final Map<String, Object?> attrs;
  factory HostHook.fromJson(Map j) =>
      HostHook(kind: (j['kind'] ?? j['tag']) as String, attrs: Map<String, Object?>.from(j['attrs'] as Map? ?? {}));
  Map<String, Object?> toJson() => {'kind': kind, 'attrs': attrs};
}

/// Parameters are JSON literals or structured reference objects with a ref key.
class HostSlot {
  const HostSlot({required this.role, this.owner, this.params = const {}, this.actionId});
  final String role;
  final String? owner, actionId;
  final Map<String, Object?> params;
  factory HostSlot.fromJson(Map j) => HostSlot(
    role: j['role'] as String,
    owner: j['owner'] as String?,
    params: Map<String, Object?>.from(j['params'] as Map? ?? {}),
    actionId: j['actionId'] as String?,
  );
  Map<String, Object?> toJson() => {
    'role': role,
    if (owner != null) 'owner': owner,
    if (params.isNotEmpty) 'params': params,
    if (actionId != null) 'actionId': actionId,
  };
}

class HostRepeat {
  const HostRepeat({
    required this.collection,
    this.itemVar = 'i',
    this.countExpr,
    this.itemId,
    this.selectionPredicate,
    this.templateRef,
    this.measuredBy,
  });
  final String collection, itemVar;
  final String? countExpr, itemId, selectionPredicate, templateRef, measuredBy;
  factory HostRepeat.fromJson(Map j) => HostRepeat(
    collection: j['collection'] as String,
    itemVar: j['itemVar'] as String? ?? 'i',
    countExpr: j['countExpr']?.toString(),
    itemId: j['itemId'] as String?,
    selectionPredicate: j['selectionPredicate'] as String?,
    templateRef: j['templateRef'] as String?,
    measuredBy: j['measuredBy'] as String?,
  );
  Map<String, Object?> toJson() => {
    'collection': collection,
    'itemVar': itemVar,
    if (countExpr != null) 'countExpr': countExpr,
    if (itemId != null) 'itemId': itemId,
    if (selectionPredicate != null) 'selectionPredicate': selectionPredicate,
    if (templateRef != null) 'templateRef': templateRef,
    if (measuredBy != null) 'measuredBy': measuredBy,
  };
}

/// The declared interface, including optional props omitted at a call site.
class ComponentDeclaration {
  ComponentDeclaration.fromJson(Map j)
    : props = List<String>.from(j['props'] as List? ?? const []),
      callbacks = List<String>.from(j['callbacks'] as List? ?? const []),
      defaults = Map<String, Object?>.from(j['defaults'] as Map? ?? const {}),
      source = j['source'] as String?;

  final List<String> props, callbacks;
  final Map<String, Object?> defaults;
  final String? source;
}

/// Explicit component provenance metadata stamped by structured UI frontends
/// (such as Pure UI-JSX, Paper, Figma, or Pencil importers).
class ComponentMeta {
  const ComponentMeta({
    this.name,
    this.chain = const [],
    this.frames = const [],
    this.bind = const {},
    this.cond = const [],
    this.owner,
    this.slotOwner,
    this.props = const {},
    this.callbacks = const [],
    this.repeat,
    this.itemOf,
    this.slot,
    this.sourceModule,
  });

  final String? name;
  final List<String> chain;

  /// Ordered outermost first. Older readers only supplied [name] and [chain].
  final List<ComponentMeta> frames;
  final Map<String, String> bind;
  final List<String> cond;
  final String? owner, slotOwner;
  final Map<String, Object?> props;
  final List<String> callbacks;
  final String? repeat;
  final String? itemOf;
  final String? slot;
  final String? sourceModule;

  factory ComponentMeta.fromJson(Map j, {bool frame = false}) => ComponentMeta(
    frames: [
      if (!frame && j['frames'] is List)
        for (final f in (j['frames'] as List).whereType<Map>())
          if (f['name'] is String) ComponentMeta.fromJson(f, frame: true),
    ],
    bind: {
      if (j['bind'] is Map)
        for (final e in (j['bind'] as Map).entries)
          if (e.value is String) '${e.key}': e.value as String,
    },
    cond: [if (j['cond'] is List) ...(j['cond'] as List).whereType<String>()],
    owner: j['owner'] as String?,
    slotOwner: j['slotOwner'] as String?,
    name: j['name'] as String?,
    chain: [for (final c in (j['chain'] as List? ?? const [])) '$c'],
    props: Map<String, Object?>.from(j['props'] as Map? ?? const {}),
    callbacks: [for (final c in (j['callbacks'] as List? ?? const [])) '$c'],
    repeat: (j['repeat'] ?? j['list']) as String?,
    itemOf: (j['itemOf'] ?? j['item']) as String?,
    slot: j['slot'] as String?,
    sourceModule: (j['sourceModule'] ?? j['source']) as String?,
  );

  Map<String, Object?> toJson() => {
    if (name != null) 'name': name,
    if (chain.isNotEmpty) 'chain': chain,
    if (frames.isNotEmpty)
      'frames': [
        for (final f in frames)
          {
            'name': f.name,
            'props': f.props,
            'callbacks': f.callbacks,
            if (f.sourceModule != null) 'source': f.sourceModule,
            if (f.owner != null) 'owner': f.owner,
            if (f.bind.isNotEmpty) 'bind': f.bind,
            if (f.cond.isNotEmpty) 'cond': f.cond,
          },
      ],
    if (bind.isNotEmpty) 'bind': bind,
    if (cond.isNotEmpty) 'cond': cond,
    if (owner != null) 'owner': owner,
    if (slotOwner != null) 'slotOwner': slotOwner,
    if (props.isNotEmpty) 'props': props,
    if (callbacks.isNotEmpty) 'callbacks': callbacks,
    if (repeat != null) 'repeat': repeat,
    if (itemOf != null) 'itemOf': itemOf,
    if (slot != null) 'slot': slot,
    if (sourceModule != null) 'sourceModule': sourceModule,
  };
}

/// One element.
class Node extends Kid {
  Node({
    required this.id,
    required this.tag,
    required this.name,
    required this.attrs,
    this.vars = const {},
    this.logicalStyle = const {},
    this.uaProperties = const {},
    required this.style,
    required this.text,
    required this.svg,
    required this.parent,
    this.ranges = const [],
    this.states = const {},
    this.starting,
    this.control,
    this.parts,
    this.placeholder,
    this.marker,
    this.backdrop,
    this.markerPosition,
    this.markerSymbol,
    this.fileButton,
    this.hookAttrs = const {},
    this.natural,
    this.slotExpr,
    this.slotLoop,
    this.hostSlot,
    this.hostRepeat,
    this.hostHook,
    this.component,
    this.callback,
    this.accessibleName,
    this.accessibleDescription,
    this.interactive = false,
    String? originalTag,
  }) : originalTag = originalTag ?? tag;

  factory Node.fromJson(Map<String, dynamic> j, Node? parent) {
    String? str(Object? v) => v == null ? null : '$v';
    Map<String, String> strs(Object? m) => {
      for (final e in ((m as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
    };
    (double, double)? natSize(Object? v) => switch (v) {
      {'width': final num w, 'height': final num h} => (w.toDouble(), h.toDouble()),
      [final num w, final num h, ...] => (w.toDouble(), h.toDouble()),
      _ => null,
    };
    SlotLoop? parseSlotLoop(Object? v) {
      if (v is! Map) return null;
      final vn = str(v['var']);
      final ce = str(v['count']);
      if (vn == null || vn.isEmpty || ce == null || ce.isEmpty) return null;
      return SlotLoop(varName: vn, countExpr: ce);
    }

    // A tag hook (FORMAT v2.2) is the element its host put in place of the
    // placeholder: a status bar, a home indicator or a tab bar is that, of
    // whatever HTML the host drew it with.
    final rawHook = j['hostHook'] ?? j['hook'];
    final hostHook = rawHook is Map ? HostHook.fromJson(rawHook) : null;
    final hook = hostHook?.kind;
    final tag = (str(j['tag']) ?? 'div').toLowerCase();
    // An unhooked self-closing `<status-bar/>` or `<icon .../>` in raw HTML5 is
    // parsed as an open element wrapping its following siblings; replacing it
    // with an empty placeholder would silently drop real page content.
    final hasRealKids = (j['children'] as List? ?? const []).any(
      (c) => c is Map && (c.containsKey('tag') || (c['text'] is String && (c['text'] as String).trim().isNotEmpty)),
    );
    final resolvedTag = tagHooks.contains(hook)
        ? hook!
        : (hook == 'icon' && tag != 'svg'
              ? 'icon'
              : (hook == null && hasRealKids && (tagHooks.contains(tag) || tag == 'icon') ? 'span' : tag));
    final rawParts = j['parts'] as Map?;
    final parsedParts = _partsOf(rawParts);
    final n = Node(
      id: str(j['id']),
      // An icon the host drew as an svg is that svg; one it left as the
      // placeholder is an icon (`<icon name size color>`).
      tag: resolvedTag,
      originalTag: str(j['originalTag'] ?? j['tag']),
      hookAttrs: strs(hostHook?.attrs),
      hostHook: hostHook,
      hostSlot: j['hostSlot'] is Map ? HostSlot.fromJson(j['hostSlot'] as Map) : null,
      hostRepeat: j['hostRepeat'] is Map ? HostRepeat.fromJson(j['hostRepeat'] as Map) : null,
      component: j['component'] is Map ? ComponentMeta.fromJson(j['component'] as Map) : null,
      callback: str(j['callback']),
      interactive: j['interactive'] == true,
      accessibleName: str(j['accessibleName']),
      accessibleDescription: str(j['accessibleDescription']),
      name: str(j['name']),
      attrs: strs(j['attrs']),
      vars: strs(j['vars']),
      logicalStyle: strs(j['logicalStyle']),
      uaProperties: _uaProperties(j['uaProperties']) ?? const {},
      style: strs(j['style']),
      text: j['text'] == null ? null : strs(j['text']),
      svg: str(j['svg']),
      parent: parent,
      ranges: [
        for (final r in (j['ranges'] as List? ?? const []))
          Band(
            (((r as Map)['minExact'] ?? r['min']) as num).toDouble(),
            ((r['maxExact'] ?? r['max']) as num?)?.toDouble(),
            strs(r['style']),
            r['text'] == null ? null : strs(r['text']),
            _diffs(r['states']),
            str(r['svg']),
            _changes(r['attrs']),
            natSize(r['natural']),
            _changes(r['vars']),
            (r['control'] as Map?)?.cast<String, Object?>(),
            _partsOf(r['parts']),
            _changes(r['logicalStyle']),
            _uaProperties(r['uaProperties']),
            r['minExclusive'] == true,
            r['maxExclusive'] == true,
            r['maxExact'] != null,
          ),
      ],
      states: _diffs(j['states']),
      starting: j['starting'] == null ? null : strs((j['starting'] as Map)['style']),
      control: (j['control'] as Map?)?.cast<String, Object?>(),
      parts: parsedParts == null ? null : _patch<Map<String, String>>({}, parsedParts),
      natural: natSize(j['natural']),
      slotExpr: str(j['slotExpr']),
      slotLoop: parseSlotLoop(j['slotLoop']),
    );
    if (((j['pseudo'] as Map?) ?? const {})['placeholder'] case final Map<String, dynamic> p) {
      n.placeholder = Node.fromJson(p, n)..pseudo = 'placeholder';
    }
    if (((j['pseudo'] as Map?) ?? const {})['marker'] case final Map<String, dynamic> m) {
      n.marker = Node.fromJson(m, n)
        ..pseudo = 'marker'
        ..markerPosition = str(m['position']) ?? 'outside'
        ..markerSymbol = str(m['symbol']);
    }
    if (((j['pseudo'] as Map?) ?? const {})['backdrop'] case final Map<String, dynamic> bd) {
      n.backdrop = Node.fromJson(bd, n)..pseudo = 'backdrop';
    }
    if (((j['parts'] as Map?) ?? const {})['file-selector-button'] case final Map<String, dynamic> fb) {
      n.fileButton = Node(
        id: null,
        tag: 'button',
        name: null,
        attrs: const {},
        style: strs(fb['style']),
        text: fb['text'] == null ? null : strs(fb['text']),
        svg: null,
        parent: n,
      );
    }
    final pseudo = (j['pseudo'] as Map?) ?? const {};
    if (pseudo['before'] case final Map<String, dynamic> b) n.kids.add(Node.fromJson(b, n)..pseudo = 'before');
    for (final c in (j['children'] as List? ?? const [])) {
      final m = c as Map<String, dynamic>;
      if (m.containsKey('text') && !m.containsKey('tag')) {
        n.kids.add(Run('${m['text']}'));
      } else {
        n.kids.add(Node.fromJson(m, n));
      }
    }
    if (pseudo['after'] case final Map<String, dynamic> a) n.kids.add(Node.fromJson(a, n)..pseudo = 'after');
    return n;
  }

  final String? id;
  final String tag, originalTag;
  final HostHook? hostHook;
  final HostSlot? hostSlot;
  final HostRepeat? hostRepeat;
  final ComponentMeta? component;
  final String? callback;
  final String? accessibleName, accessibleDescription;
  String? get label => (accessibleName?.isNotEmpty ?? false) ? accessibleName : attrs['aria-label'];
  final bool interactive;
  bool get isControl =>
      interactive ||
      callback != null ||
      hostSlot?.actionId != null ||
      const {'button', 'input', 'textarea', 'select', 'summary'}.contains(tag) ||
      (tag == 'a' && attrs.containsKey('href')) ||
      const {'button', 'link', 'tab', 'option', 'menuitem', 'switch', 'checkbox', 'radio'}.contains(attrs['role']) ||
      attrs.keys.any((k) => k.startsWith('on') || k == 'data-action') ||
      style['cursor'] == 'pointer';
  late final Set<String> controlTags = {if (isControl) tag, for (final k in elementKids) ...k.controlTags};
  bool get hasRepeat => slotLoop != null || hostRepeat != null;
  bool get hasSlot => slotExpr != null || hostSlot != null;

  Map<String, Object?> toJson() => {
    'id': id,
    'tag': originalTag,
    if (name != null) 'name': name,
    'attrs': attrs,
    'style': style,
    if (vars.isNotEmpty) 'vars': vars,
    if (logicalStyle.isNotEmpty) 'logicalStyle': logicalStyle,
    if (uaProperties.isNotEmpty) 'uaProperties': uaProperties.toList(),
    if (text != null) 'text': text,
    if (svg != null) 'svg': svg,
    if (hostHook != null) 'hostHook': hostHook!.toJson(),
    if (hostSlot != null) 'hostSlot': hostSlot!.toJson(),
    if (hostRepeat != null) 'hostRepeat': hostRepeat!.toJson(),
    if (component != null) 'component': component!.toJson(),
    if (callback != null) 'callback': callback,
    if (slotExpr != null) 'slotExpr': slotExpr,
    if (slotLoop != null) 'slotLoop': {'var': slotLoop!.varName, 'count': slotLoop!.countExpr},
    if (control != null) 'control': control,
    if (parts != null) 'parts': _partsJson(parts!),
    if (accessibleName != null) 'accessibleName': accessibleName,
    if (accessibleDescription != null) 'accessibleDescription': accessibleDescription,
    if (interactive) 'interactive': true,
    if (starting != null) 'starting': {'style': starting},
    if (natural case final size?) 'natural': [size.$1, size.$2],
    if (ranges.isNotEmpty) 'ranges': [for (final r in ranges) r.toJson()],
    if (states.isNotEmpty) 'states': _statesJson(states),
    'children': [
      for (final k in kids)
        if (k is Run) {'text': k.text} else if (k is Node && k.pseudo == null) k.toJson(),
    ],
    if (placeholder != null || marker != null || backdrop != null || elementKids.any((k) => k.pseudo != null))
      'pseudo': {
        for (final k in [...elementKids, ?placeholder, ?marker, ?backdrop])
          if (k.pseudo != null) k.pseudo!: k.toJson(),
      },
  };
  final String? name;
  final Map<String, String> attrs;

  /// FORMAT v2.2 `hook.attrs`: the placeholder's own attributes (a tab
  /// bar's `on`, an icon's `name`, `size` and `color`).
  final Map<String, String> hookAttrs;

  /// FORMAT `vars`: the custom property each longhand's winning
  /// declaration took its value from, by longhand.
  final Map<String, String> vars;

  /// Logical spellings of winning author declarations. Layout uses [style].
  final Map<String, String> logicalStyle;

  /// Physical longhands supplied by the user agent, for diagnostic filtering.
  final Set<String> uaProperties;
  final Map<String, String> style;

  /// The computed inherited text properties, on an element with a text child.
  final Map<String, String>? text;
  final String? svg;
  final Node? parent;
  final List<Kid> kids = [];

  /// FORMAT v1.3: what changes over other viewport widths.
  final List<Band> ranges;

  /// FORMAT v2: what each state key changes on this element.
  final Map<String, StyleDiff> states;

  /// FORMAT v2: the `@starting-style` differences.
  final Map<String, String>? starting;

  /// FORMAT v2: what a form control holds (kind, value, checked, ...).
  final Map<String, Object?>? control;

  /// FORMAT v2.5: author-styled control shadow parts (`progress-value`, `meter-optimum`, etc.).
  final Map<String, Map<String, String>>? parts;

  /// FORMAT v2: an input's `::placeholder`: its style, text and words.
  Node? placeholder;

  /// FORMAT v2.5: a list item's `::marker` pseudo-element (`outside` or `inside`).
  Node? marker;

  /// FORMAT v2: a top-layer element's `::backdrop` pseudo-element.
  Node? backdrop;

  /// `outside` or `inside` for a `::marker` pseudo-element.
  String? markerPosition;

  /// Symbol keyword (`disc`, `circle`, `square`, `disclosure-open`, `disclosure-closed`) for a `::marker`.
  String? markerSymbol;

  /// FORMAT v2: a file input's `::file-selector-button` part style & text.
  Node? fileButton;

  /// The state keys this element is overlaid with, applied again over a
  /// range ([atWidth]).
  List<String> active = const [];
  Band? _projectedBand;

  /// The keyframe this element is styled with, applied over its ranges.
  Map<String, String>? frame;

  /// [style] and [text] under [key]: its own entry where it has one (a
  /// combined key replaces the layering of its parts), else each part's in
  /// turn, outermost first (preferring `scheme:dark <part>` when [key] is dark);
  /// [extra] are a range's differences from them.
  (Map<String, String>, Map<String, String>?) _overlaid(
    String key,
    Map<String, String> style,
    Map<String, String>? text, [
    Map<String, StyleDiff> extra = const {},
    Node? parent,
  ]) {
    if (states.isEmpty && extra.isEmpty) return (style, text);
    final parts = _parts(key);
    var s = style, t = text;
    void apply(StyleDiff? d) {
      if (d == null) return;
      s = {...s, ...d.style}..removeWhere((_, v) => v == 'unset');
      if (d.text != null) {
        // An element with no text of its own (a pseudo-element or live text
        // placeholder the key brings) has its parent's.
        var from = t;
        for (var anc = parent; from == null && anc != null; anc = anc.parent) {
          from = anc.text;
        }
        t = {...?from, ...d.text!};
      }
    }

    for (final p in parts) {
      apply(states[p]);
      apply(extra[p]);
    }
    if (!parts.contains(key)) apply(extra[key]);
    return (s, t);
  }

  /// The style with [key] on (at the base width).
  Map<String, String> styleIn(String key) => _overlaid(key, style, text).$1;

  /// The range [width] is in, if one is.
  Band? bandAt(num width) {
    Band? band;
    for (final r in ranges) {
      if (r.contains(width)) band = r;
    }
    return band;
  }

  /// The style and text at [width], with [key] on where one is given.
  (Map<String, String>, Map<String, String>?) at(num width, [String? key]) {
    final band = bandAt(width);
    var s = band == null ? style : ({...style, ...band.style}..removeWhere((_, v) => v == 'unset'));
    var t = band?.text == null || text == null ? text : {...text!, ...band!.text!};
    if (key != null) (s, t) = _overlaid(key, s, t, band?.states ?? const {}, parent);
    return (s, t);
  }

  /// The properties [key] changes here at [width]: its style's and its
  /// text's (an svg's currentColor), and the attributes inside an svg it
  /// writes again (`fill`).
  Set<String> changedAt(num width, String key) {
    final band = bandAt(width);
    final out = <String>{};
    void add(StyleDiff? d) {
      if (d == null) return;
      out
        ..addAll(d.style.keys)
        ..addAll(d.text?.keys ?? const <String>[]);
      if (d.svg case final s?) out.addAll(_svgChanges(svg ?? '', s));
    }

    final parts = _parts(key);
    for (final p in parts) {
      add(states[p]);
      add(band?.states[p]);
    }
    if (!parts.contains(key)) add(band?.states[key]);
    return out;
  }

  static List<String> _ownerAtomKeys(String part) {
    final at = part.indexOf(':');
    if (at <= 0 || part.startsWith('scheme:') || part.startsWith('media:')) return [part];
    final owner = part.substring(0, at);
    final s = part.substring(at + 1);
    final atoms = <String>[];
    var depth = 0, start = 0;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ':' && depth == 0) {
        if (i > start) atoms.add('$owner:${s.substring(start, i)}');
        start = i + 1;
      }
    }
    if (start < s.length) atoms.add('$owner:${s.substring(start)}');
    return atoms.isEmpty ? [part] : atoms;
  }

  /// Keys in [states] that layer under [key], outermost first, preferring
  /// `scheme:dark <part>` entries when [key] includes `scheme:dark` (matching
  /// FORMAT v2 composition `layerKeys`).
  List<String> _parts(String key) {
    if (states.isEmpty) return const [];
    if (states.containsKey(key)) return [key];
    final raw = key.split(' ');
    final dark = raw.first == 'scheme:dark';
    final owners = dark ? raw.sublist(1) : raw;
    final out = <String>[];
    if (dark && states.containsKey('scheme:dark')) out.add('scheme:dark');
    if (owners.isEmpty) return out;
    final hasDarkPart =
        dark &&
        owners.any(
          (p) =>
              states.containsKey('scheme:dark $p') ||
              _ownerAtomKeys(p).any((ak) => states.containsKey('scheme:dark $ak')),
        );
    final chain = owners.join(' ');
    if (chain != key && states.containsKey(chain) && !hasDarkPart) {
      out.add(chain);
      return out;
    }
    for (final p in owners) {
      final atoms = _ownerAtomKeys(p);
      if (dark && states.containsKey('scheme:dark $p')) {
        out.add('scheme:dark $p');
      } else if (atoms.length > 1 &&
          states.containsKey(p) &&
          !(dark && atoms.any((ak) => states.containsKey('scheme:dark $ak')))) {
        out.add(p);
      } else if (atoms.length == 1) {
        if (states.containsKey(p)) out.add(p);
      } else {
        for (final ak in atoms) {
          if (dark && states.containsKey('scheme:dark $ak')) {
            out.add('scheme:dark $ak');
          } else if (states.containsKey(ak)) {
            out.add(ak);
          }
        }
      }
    }
    return out;
  }

  /// The attributes whose values differ between two writings of one svg;
  /// all of them where the markup differs otherwise.
  static Set<String> _svgChanges(String a, String b) {
    final attr = RegExp(r'([\w:-]+)="([^"]*)"');
    final x = attr.allMatches(a).toList(), y = attr.allMatches(b).toList();
    if (x.length != y.length) {
      return {
        for (final m in [...x, ...y]) m[1]!,
      };
    }
    return {
      for (var i = 0; i < x.length; i++)
        if (x[i][1] != y[i][1] || x[i][2] != y[i][2]) ...{x[i][1]!, y[i][1]!},
    };
  }

  /// The svg markup with [key] on: the last a part of it writes again.
  String? _svgIn(String key, String? svg, [Map<String, StyleDiff> extra = const {}]) {
    if (states.isEmpty && extra.isEmpty) return svg;
    var out = svg;
    final parts = _parts(key);
    for (final p in parts) {
      for (final d in [states[p], extra[p]]) {
        if (d?.svg case final s?) out = s;
      }
    }
    if (!parts.contains(key)) {
      if (extra[key]?.svg case final s?) out = s;
    }
    return out;
  }

  Map<String, String> _attrsIn(String key, Map<String, String> base, [Map<String, StyleDiff> extra = const {}]) {
    if (states.isEmpty && extra.isEmpty) return base;
    Map<String, String>? out;
    void apply(StyleDiff? d) {
      final da = d?.attrs;
      if (da == null || da.isEmpty) return;
      out ??= {...base};
      for (final MapEntry(:key, :value) in da.entries) {
        if (value == null) {
          out!.remove(key);
        } else {
          out![key] = value;
        }
      }
    }

    final parts = _parts(key);
    for (final p in parts) {
      apply(states[p]);
      apply(extra[p]);
    }
    if (!parts.contains(key)) apply(extra[key]);
    return out ?? base;
  }

  /// Natural intrinsic dimensions `(width, height)` for an image/replaced element (FORMAT v2.4).
  final (double, double)? natural;

  /// Optional host-supplied non-const Dart expression replacing this node's body directly in the IR.
  final String? slotExpr;

  /// Optional host-supplied loop template wrapping this node's lowered parent cell directly in the IR.
  final SlotLoop? slotLoop;

  /// Whether this node or any descendant carries a host-bound slot expression or loop.
  late final bool hasSlots = hasSlot || hasRepeat || elementKids.any((k) => k.hasSlots);

  /// A view of the same element for an inner component on a shared root.
  Node forComponentFrame(ComponentMeta frame) =>
      _copy(parent, style, text, svg, attrs, null, null, const [], const {}, frame)..kids.addAll(kids);

  /// Deep-copies mutable per-element style/attr maps and the child subtree so
  /// retries or repeated emissions never observe in-place style mutations from
  /// an earlier lowering pass.
  Node clone([Node? parent]) {
    final copy = _copy(
      parent,
      Map<String, String>.of(style),
      text == null ? null : Map<String, String>.of(text!),
      svg,
      Map<String, String>.of(attrs),
    );
    copy.placeholder = placeholder?.clone(copy);
    copy.marker = marker?.clone(copy);
    copy.backdrop = backdrop?.clone(copy);
    for (final k in kids) {
      copy.kids.add(k is Node ? k.clone(copy) : k);
    }
    return copy;
  }

  Node _copy(
    Node? parent,
    Map<String, String> style,
    Map<String, String>? text, [
    String? markup,
    Map<String, String>? attrs,
    (double, double)? natural,
    Band? band,
    Iterable<String> keys = const [],
    Map<String, StyleDiff> extra = const {},
    ComponentMeta? frame,
  ]) {
    var nextVars = _patch(vars, band?.vars);
    var nextLogical = _patch(logicalStyle, band?.logicalStyle);
    var nextUa = band?.uaProperties ?? uaProperties;
    var nextParts = band?.parts == null ? parts : _patch<Map<String, String>>(parts ?? {}, band?.parts);
    var nextControl = band?.control ?? control;
    void apply(StyleDiff? d) {
      if (d == null) return;
      nextVars = _patch(nextVars, d.vars);
      nextLogical = _patch(nextLogical, d.logicalStyle);
      nextUa = d.uaProperties ?? nextUa;
      if (d.parts != null) nextParts = _patch<Map<String, String>>(nextParts ?? {}, d.parts);
      nextControl = d.control ?? nextControl;
    }

    for (final key in keys) {
      final layers = _parts(key);
      for (final layer in layers) {
        apply(states[layer]);
        apply(extra[layer]);
      }
      if (!layers.contains(key)) apply(extra[key]);
    }
    return Node(
        id: id,
        tag: tag,
        name: name,
        attrs: attrs ?? this.attrs,
        style: style,
        vars: nextVars,
        logicalStyle: nextLogical,
        uaProperties: nextUa,
        text: text,
        svg: markup ?? svg,
        parent: parent,
        ranges: ranges,
        states: states,
        starting: starting,
        control: nextControl,
        parts: nextParts,
        originalTag: originalTag,
        hostHook: hostHook,
        hostSlot: hostSlot,
        hostRepeat: hostRepeat,
        component: frame ?? component,
        callback: callback,
        accessibleName: accessibleName,
        accessibleDescription: accessibleDescription,
        interactive: interactive,
        fileButton: fileButton,
        hookAttrs: hookAttrs,
        natural: natural ?? this.natural,
        slotExpr: slotExpr,
        slotLoop: slotLoop,
      )
      ..pseudo = pseudo
      ..markerPosition = markerPosition
      ..markerSymbol = markerSymbol
      .._projectedBand = _projectedBand
      ..readProperties = readProperties
      ..unsupportedCss = unsupportedCss;
  }

  String? _contentIn(String key, [Map<String, StyleDiff> extra = const {}]) {
    if (states.isEmpty && extra.isEmpty) return null;
    String? out;
    final parts = _parts(key);
    for (final p in parts) {
      for (final d in [states[p], extra[p]]) {
        if (d?.content case final c?) out = c;
      }
    }
    if (!parts.contains(key)) {
      if (extra[key]?.content case final c?) out = c;
    }
    return out;
  }

  /// Whether [key] at [width] overrides this node's text content run.
  bool hasContentChange(String key, num width) {
    final band = bandAt(width);
    return _contentIn(key, band?.states ?? const {}) != null;
  }

  /// Fast band-overlaid state projection: reuses [this]'s already-band-projected
  /// maps verbatim outside [hintIds], applying [key] over [baseBandById] only on
  /// nodes in [hintIds].
  Node overlaySubtreeOnBand(String key, num width, Node? parent, Map<String, Node> baseBandById, Set<String> hintIds) =>
      _overlayOnBand(key, width, parent, baseBandById, hintIds);

  /// Computes only this single node's overlaid fields (without descending into
  /// children) for fast change detection and local visual patching.
  Node overlaySelfOnBand(String key, num width, Node? parent, Map<String, Node> baseBandById) {
    final base = baseBandById[id] ?? this;
    final band = base.bandAt(width);
    final extra = band?.states ?? const <String, StyleDiff>{};
    final baseStyle = {...base.style};
    var (s, t) = base._overlaid(key, baseStyle, base.text, extra, parent);
    final nextContent = base._contentIn(key, extra);
    if (nextContent != null && t == null) {
      for (var p = parent; t == null && p != null; p = p.parent) {
        t = p.text;
      }
    }
    final n =
        base._copy(parent, s, t, base._svgIn(key, base.svg, extra), base._attrsIn(key, base.attrs, extra), null, null, [
            key,
          ], extra)
          ..active = [...active, key]
          ..frame = frame;
    if (placeholder != null) {
      final phBase = base.placeholder ?? placeholder!;
      final phBand = phBase.bandAt(width);
      final phExtra = phBand?.states ?? const <String, StyleDiff>{};
      final (ps, pt) = phBase._overlaid(key, {...phBase.style}, phBase.text, phExtra, n);
      n.placeholder =
          phBase._copy(
              n,
              ps,
              pt,
              phBase._svgIn(key, phBase.svg, phExtra),
              phBase._attrsIn(key, phBase.attrs, phExtra),
              null,
              null,
              [key],
              phExtra,
            )
            ..active = [...phBase.active, key]
            ..frame = phBase.frame;
    }
    if (marker != null) {
      final mkBase = base.marker ?? marker!;
      final mkBand = mkBase.bandAt(width);
      final mkExtra = mkBand?.states ?? const <String, StyleDiff>{};
      final (ms, mt) = mkBase._overlaid(key, {...mkBase.style}, mkBase.text, mkExtra, n);
      final mk =
          mkBase._copy(
              n,
              ms,
              mt,
              mkBase._svgIn(key, mkBase.svg, mkExtra),
              mkBase._attrsIn(key, mkBase.attrs, mkExtra),
              null,
              null,
              [key],
              mkExtra,
            )
            ..active = [...mkBase.active, key]
            ..frame = mkBase.frame;
      for (final k in mkBase.kids) {
        mk.kids.add(k);
      }
      n.marker = mk;
    }
    if (backdrop != null) {
      final bdBase = base.backdrop ?? backdrop!;
      final bdBand = bdBase.bandAt(width);
      final bdExtra = bdBand?.states ?? const <String, StyleDiff>{};
      final (bs, bt) = bdBase._overlaid(key, {...bdBase.style}, bdBase.text, bdExtra, n);
      n.backdrop =
          bdBase._copy(
              n,
              bs,
              bt,
              bdBase._svgIn(key, bdBase.svg, bdExtra),
              bdBase._attrsIn(key, bdBase.attrs, bdExtra),
              null,
              null,
              [key],
              bdExtra,
            )
            ..active = [...bdBase.active, key]
            ..frame = bdBase.frame;
    }
    return n;
  }

  Node _overlayOnBand(String key, num width, Node? parent, Map<String, Node> baseBandById, Set<String> hintIds) {
    final touched = id != null && hintIds.contains(id);
    if (!touched) {
      final n = _copy(parent, style, text, svg, attrs)
        ..active = active
        ..frame = frame;
      n.placeholder = placeholder?._overlayOnBand(key, width, n, baseBandById, hintIds);
      n.marker = marker?._overlayOnBand(key, width, n, baseBandById, hintIds);
      n.backdrop = backdrop?._overlayOnBand(key, width, n, baseBandById, hintIds);
      for (final k in kids) {
        n.kids.add(k is Node ? k._overlayOnBand(key, width, n, baseBandById, hintIds) : k);
      }
      return n;
    }
    final base = baseBandById[id] ?? this;
    final band = base.bandAt(width);
    final extra = band?.states ?? const <String, StyleDiff>{};
    final baseStyle = {...base.style};
    var (s, t) = base._overlaid(key, baseStyle, base.text, extra, parent);
    final nextContent = base._contentIn(key, extra);
    if (nextContent != null && t == null) {
      for (var p = parent; t == null && p != null; p = p.parent) {
        t = p.text;
      }
    }
    final n =
        base._copy(parent, s, t, base._svgIn(key, base.svg, extra), base._attrsIn(key, base.attrs, extra), null, null, [
            key,
          ], extra)
          ..active = [...active, key]
          ..frame = frame;
    if (placeholder != null) {
      final phBase = base.placeholder ?? placeholder!;
      final phBand = phBase.bandAt(width);
      final phExtra = phBand?.states ?? const <String, StyleDiff>{};
      final (ps, pt) = phBase._overlaid(key, {...phBase.style}, phBase.text, phExtra, n);
      n.placeholder =
          phBase._copy(
              n,
              ps,
              pt,
              phBase._svgIn(key, phBase.svg, phExtra),
              phBase._attrsIn(key, phBase.attrs, phExtra),
              null,
              null,
              [key],
              phExtra,
            )
            ..active = [...phBase.active, key]
            ..frame = phBase.frame;
    }
    if (marker != null) {
      final mkBase = base.marker ?? marker!;
      final mkBand = mkBase.bandAt(width);
      final mkExtra = mkBand?.states ?? const <String, StyleDiff>{};
      final (ms, mt) = mkBase._overlaid(key, {...mkBase.style}, mkBase.text, mkExtra, n);
      final mk =
          mkBase._copy(
              n,
              ms,
              mt,
              mkBase._svgIn(key, mkBase.svg, mkExtra),
              mkBase._attrsIn(key, mkBase.attrs, mkExtra),
              null,
              null,
              [key],
              mkExtra,
            )
            ..active = [...mkBase.active, key]
            ..frame = mkBase.frame;
      for (final k in mkBase.kids) {
        mk.kids.add(k);
      }
      n.marker = mk;
    }
    if (backdrop != null) {
      final bdBase = base.backdrop ?? backdrop!;
      final bdBand = bdBase.bandAt(width);
      final bdExtra = bdBand?.states ?? const <String, StyleDiff>{};
      final (bs, bt) = bdBase._overlaid(key, {...bdBase.style}, bdBase.text, bdExtra, n);
      n.backdrop =
          bdBase._copy(
              n,
              bs,
              bt,
              bdBase._svgIn(key, bdBase.svg, bdExtra),
              bdBase._attrsIn(key, bdBase.attrs, bdExtra),
              null,
              null,
              [key],
              bdExtra,
            )
            ..active = [...bdBase.active, key]
            ..frame = bdBase.frame;
    }
    if (nextContent != null) {
      for (final k in kids) {
        if (k is Node) n.kids.add(k._overlayOnBand(key, width, n, baseBandById, hintIds));
      }
      if (nextContent.isNotEmpty) n.kids.add(Run(nextContent));
    } else {
      for (final k in kids) {
        n.kids.add(k is Node ? k._overlayOnBand(key, width, n, baseBandById, hintIds) : k);
      }
    }
    n._contentRun();
    return n;
  }

  /// This element and what it holds with [key] on.
  Node inState(String key, Node? parent) {
    final extra = _projectedBand?.states ?? const <String, StyleDiff>{};
    var (s, t) = _overlaid(key, style, text, extra, parent);
    final nextContent = _contentIn(key, extra);
    if (nextContent != null && t == null) {
      for (var p = parent; t == null && p != null; p = p.parent) {
        t = p.text;
      }
    }
    final n = _copy(parent, s, t, _svgIn(key, svg, extra), _attrsIn(key, attrs, extra), null, null, [key], extra)
      ..active = [...active, key]
      ..frame = frame;
    n.placeholder = placeholder?.inState(key, n);
    n.marker = marker?.inState(key, n);
    n.backdrop = backdrop?.inState(key, n);
    if (nextContent != null) {
      for (final k in kids) {
        if (k is Node) n.kids.add(k.inState(key, n));
      }
      if (nextContent.isNotEmpty) n.kids.add(Run(nextContent));
    } else {
      for (final k in kids) {
        n.kids.add(k is Node ? k.inState(key, n) : k);
      }
    }
    n._contentRun();
    return n;
  }

  /// A pseudo-element's text where it has none but its `content` string
  /// (one a state or a range brings).
  void _contentRun() {
    if ((pseudo != 'before' && pseudo != 'after') || kids.isNotEmpty) return;
    final m = RegExp(r'''^(["'])((?:\\.|(?!\1).)*)\1$''').firstMatch(style['content']?.trim() ?? '');
    if (m == null) return;
    final s = m[2]!.replaceAllMapped(RegExp(r'\\(.)'), (e) => e[1]!);
    if (s.isNotEmpty) kids.add(Run(s));
  }

  /// This element and what it holds with the element [target] styled as
  /// [keyframe] says.
  Node atFrame(String target, Map<String, String> keyframe, Node? parent) {
    final mine = id == target;
    final n = _copy(parent, mine ? ({...style, ...keyframe}) : style, text)
      ..active = active
      ..frame = mine ? keyframe : frame;
    n.placeholder = placeholder?.atFrame(target, keyframe, n);
    n.marker = marker?.atFrame(target, keyframe, n);
    n.backdrop = backdrop?.atFrame(target, keyframe, n);
    for (final k in kids) {
      n.kids.add(k is Node ? k.atFrame(target, keyframe, n) : k);
    }
    return n;
  }

  /// This element and what it holds as they are at [width]: each range's
  /// declarations over the base ones (`unset` taking one away), its text
  /// over the base text.
  Node atWidth(num width, Node? parent) {
    final band = bandAt(width);
    // A map of its own: the emitter writes resolved lengths (`ch`) into it.
    var style = band == null ? {...this.style} : ({...this.style, ...band.style}..removeWhere((_, v) => v == 'unset'));
    var text = band?.text == null || this.text == null ? this.text : {...this.text!, ...band!.text!};
    // A state's entry is at the base width: over a range it goes on top of
    // the range's own declarations, with the range's differences from it.
    var markup = band?.svg ?? svg;
    var nextAttrs = _patch(attrs, band?.attrs);
    final nextNatural = band?.natural ?? natural;
    for (final key in active) {
      (style, text) = _overlaid(key, style, text, band?.states ?? const {}, parent);
      markup = _svgIn(key, markup, band?.states ?? const {});
      nextAttrs = _attrsIn(key, nextAttrs, band?.states ?? const {});
    }
    if (frame case final f?) style = {...style, ...f};
    final n = _copy(parent, style, text, markup, nextAttrs, nextNatural, band, active, band?.states ?? const {})
      .._projectedBand = band
      ..active = active
      ..frame = frame;
    n.placeholder = placeholder?.atWidth(width, n);
    n.marker = marker?.atWidth(width, n);
    n.backdrop = backdrop?.atWidth(width, n);
    for (final k in kids) {
      n.kids.add(k is Node ? k.atWidth(width, n) : k);
    }
    n._contentRun();
    return n;
  }

  /// `before` or `after` for a pseudo-element.
  String? pseudo;

  Iterable<Node> get elementKids => kids.whereType<Node>();

  // Share reads between projected copies. Bulk map copies made during
  // cascade and cache comparisons do not count as CSS consumption.
  Set<String> readProperties = {};
  Set<(String, String)> unsupportedCss = {};
  String get direction {
    final dir = (style['direction'] ?? attrs['dir'])?.trim().toLowerCase();
    if (dir == 'rtl' || dir == 'ltr') return dir!;
    if (dir == 'auto') return _autoDirection() ?? parent?.direction ?? 'ltr';
    return parent?.direction ?? 'ltr';
  }

  static final _strongLetter = RegExp(r'[\p{L}\u200e\u200f]', unicode: true);
  static final _rtlLetter = RegExp(
    r'[\u0590-\u08ff\u200f\ufb1d-\ufdff\ufe70-\ufeff\u{10800}-\u{10fff}\u{1e800}-\u{1efff}]',
    unicode: true,
  );

  String? _autoDirection() {
    String? first(String text) {
      final strong = _strongLetter.firstMatch(text)?[0];
      return strong == null
          ? null
          : _rtlLetter.hasMatch(strong)
          ? 'rtl'
          : 'ltr';
    }

    if (tag == 'input') return first(attrs['value'] ?? control?['value']?.toString() ?? '');
    for (final child in kids) {
      if (child is Node &&
          (child.attrs.containsKey('dir') || const {'bdi', 'script', 'style', 'textarea'}.contains(child.tag))) {
        continue;
      }
      final dir = child is Run ? first(child.text) : (child as Node)._autoDirection();
      if (dir != null) return dir;
    }
    return null;
  }

  String get writingMode => style['writing-mode'] ?? parent?.writingMode ?? 'horizontal-tb';

  // Hand-written IR may contain logical names in style. Cache only their
  // mapping, never values: layout resolves ch and injects control sizes later.
  late final Map<String, String>? _sourceKeys = style.keys.any(_logical.containsKey)
      ? physical({for (final k in style.keys) k: k}, direction: direction, writingMode: writingMode)
      : null;

  void setUsedSize(String property, String value) {
    style[property] = value;
    _sourceKeys?[property] = property;
  }

  /// The name [property] is declared by in [style]: its own, or the logical one
  /// that counts here.
  String sourceKey(String property) => _sourceKeys?[property] ?? property;

  String? operator [](String property) {
    final value = style[sourceKey(property)];
    if (value != null) readProperties.add(property);
    return value;
  }
}

/// One viewport-width range. Legacy integer maxima include the entire pixel.
/// Exact bounds respect the reader's open/closed interval flags.
class Band {
  const Band(
    this.min,
    this.max,
    this.style,
    this.text, [
    this.states = const {},
    this.svg,
    this.attrs,
    this.natural,
    this.vars,
    this.control,
    this.parts,
    this.logicalStyle,
    this.uaProperties,
    this.minExclusive = false,
    this.maxExclusive = false,
    this.hasExactMax = false,
  ]);
  final double min;
  final double? max;
  final bool minExclusive, maxExclusive, hasExactMax;

  // CSS viewport widths are non-negative. Advancing one IEEE 754 value
  // handles even a single-point range without an arbitrary epsilon.
  static double _after(double value) {
    if (value == 0) return double.minPositive;
    final bits = ByteData(8)..setFloat64(0, value);
    bits.setUint64(0, bits.getUint64(0) + 1);
    return bits.getFloat64(0);
  }

  double get start => minExclusive ? _after(min) : min;
  double? get end {
    final hi = max;
    if (hi == null || maxExclusive) return hi;
    return hasExactMax || hi != hi.truncateToDouble() ? _after(hi) : hi + 1;
  }

  bool contains(num width) => width >= start && (end == null || width < end!);

  final Map<String, String> style;
  final Map<String, String>? text;

  /// FORMAT v2: each state entry's differences over this range.
  final Map<String, StyleDiff> states;

  /// Responsive SVG markup override for this viewport-width range.
  final String? svg;

  /// Responsive element attribute overrides (e.g. `<picture>` / `<img src>` per width band).
  final Map<String, String?>? attrs, vars;
  final Map<String, Object?>? control;
  final PartDelta? parts;
  final Map<String, String?>? logicalStyle;
  final Set<String>? uaProperties;
  Map<String, Object?> toJson() => {
    'min': min,
    'max': max,
    ...StyleDiff(style, text, svg, attrs, null, vars, control, parts, logicalStyle, uaProperties).toJson(),
    if (states.isNotEmpty) 'states': _statesJson(states),
    if (natural case final size?) 'natural': [size.$1, size.$2],
  };

  /// Responsive intrinsic natural size `(width, height)` when `attrs['src']` switches per band.
  final (double, double)? natural;
}

/// What a state key changes on an element (FORMAT v2): style declarations
/// (`unset` taking one away) and inherited text properties.
class StyleDiff {
  const StyleDiff(
    this.style,
    this.text, [
    this.svg,
    this.attrs,
    this.content,
    this.vars,
    this.control,
    this.parts,
    this.logicalStyle,
    this.uaProperties,
  ]);
  final Map<String, String> style;
  final Map<String, String>? text;

  /// An svg's markup written again whole where the state changes what is
  /// inside it (a path's fill).
  final String? svg;

  /// FORMAT v2.5: attribute changes under an open state (e.g. `open: ""` or `open: null`).
  final Map<String, String?>? attrs;

  /// Live hydrated leaf text content change under a WAI-ARIA interactive state.
  final String? content;
  final Map<String, String?>? vars;
  final Map<String, Object?>? control;
  final PartDelta? parts;
  final Map<String, String?>? logicalStyle;
  final Set<String>? uaProperties;
  Map<String, Object?> toJson() => {
    'style': style,
    if (text != null) 'text': text,
    if (svg != null) 'svg': svg,
    if (attrs != null) 'attrs': attrs,
    if (content != null) 'content': content,
    if (vars != null) 'vars': vars,
    if (logicalStyle != null) 'logicalStyle': logicalStyle,
    if (uaProperties != null) 'uaProperties': uaProperties!.toList(),
    if (control != null) 'control': control,
    if (parts != null) 'parts': _partsJson(parts!),
  };
}

Map<String, Object?> _statesJson(Map<String, StyleDiff> states) => {
  for (final e in states.entries) e.key: e.value.toJson(),
};
Map<String, Object?> _partsJson(PartDelta parts) => {
  for (final e in parts.entries) e.key: e.value == null ? null : {'style': e.value},
};

/// One frame of a `@keyframes` rule (FORMAT v2).
class Keyframe {
  const Keyframe(this.offset, this.style, this.easing);
  final double offset;
  final Map<String, String> style;
  final String? easing;
}

Map<String, StyleDiff> _diffs(Object? m) => {
  for (final e in ((m as Map?) ?? const {}).entries)
    '${e.key}': StyleDiff(
      _strings((e.value as Map)['style']),
      (e.value as Map)['text'] == null
          ? null
          : {for (final s in ((e.value as Map)['text'] as Map).entries) '${s.key}': '${s.value}'},
      (e.value as Map)['svg'] as String?,
      (e.value as Map)['attrs'] == null
          ? null
          : {for (final a in ((e.value as Map)['attrs'] as Map).entries) '${a.key}': a.value?.toString()},
      (e.value as Map)['content'] as String?,
      _changes(e.value['vars']),
      (e.value['control'] as Map?)?.cast<String, Object?>(),
      _partsOf(e.value['parts']),
      _changes(e.value['logicalStyle']),
      _uaProperties(e.value['uaProperties']),
    ),
};

/// A font-stretch keyword or percentage as a percentage (css-fonts-4 2.4).
double stretchOf(String? v) => switch ((v ?? 'normal').trim()) {
  'ultra-condensed' => 50,
  'extra-condensed' => 62.5,
  'condensed' => 75,
  'semi-condensed' => 87.5,
  'normal' => 100,
  'semi-expanded' => 112.5,
  'expanded' => 125,
  'extra-expanded' => 150,
  'ultra-expanded' => 200,
  final s => double.tryParse(s.replaceAll('%', '')) ?? 100,
};
