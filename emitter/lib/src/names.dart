/// Distinct identifiers allocated in one Dart namespace.
class DartNames {
  DartNames([Iterable<String> reserved = const []]) : _taken = {...reserved};

  final Set<String> _taken;

  bool contains(String name) => _taken.contains(name);

  /// Keep the preferred name when available. A caller can supply a more
  /// descriptive alternative before numeric suffixes are needed.
  String claim(String preferred, {String? alternative, Set<String> avoid = const {}}) {
    bool available(String name) => !avoid.contains(name) && _taken.add(name);
    if (available(preferred)) return preferred;
    final base = alternative ?? preferred;
    if (alternative != null && available(base)) return base;
    for (var suffix = 2; ; suffix++) {
      final name = '$base$suffix';
      if (available(name)) return name;
    }
  }
}
