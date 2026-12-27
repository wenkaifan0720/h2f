part of '../emitter.dart';

extension _HostLowering on Emitter {
  void _validateHost() {
    final host = options.hostTarget;
    final taken = <String>{...Emitter._reservedParams, 'size', 'controller', 'onNavigate', 'onRequest', '_'};
    for (final name in [...host.imports.keys, ...host.parameters.keys]) {
      if (!taken.add(_binding(name, identifier: true))) throw FormatException('Conflicting host name', name);
    }
    for (final uri in host.imports.values) {
      if (!const {'package', 'dart'}.contains(Uri.tryParse(uri)?.scheme)) {
        throw FormatException('Host imports must use a package or SDK URI', uri);
      }
    }
  }

  /// The same slot call is lowered in every variant. Keeping this as a single
  /// IR root lets state scoping see labels, hidden inputs and their readers
  /// together, even when all three end up in different files.
  X _hostShell(HostProjection plan) {
    final regions = options.hostTarget.regions!;
    X content(HostRegion region) {
      final children = <X>[];
      for (final id in plan.roots[region]!) {
        final n = _byId[id]!;
        if (_hidden(n) || _isSrHiddenInput(n)) continue;
        final fixed = _bb(n, 'width', horizontal: true)?.isPx ?? false;
        final box = _box(n, Ctx(Parent.column, tightW: !fixed));
        children.add(_wrapSlotLoop(n, box));
      }
      if (children.isEmpty) return Call('SizedBox.shrink');
      if (children.length == 1 && children.single is! ForX) return children.single;
      return region == HostRegion.layer
          ? Call('Stack', named: {'children': ListX(children)})
          : Call(
              'Column',
              named: {
                'mainAxisSize': const Lit('MainAxisSize.min'),
                'crossAxisAlignment': const Lit('CrossAxisAlignment.stretch'),
                'children': ListX(children),
              },
            );
    }

    X slot(HostRegion region) {
      final child = content(region);
      final limit = regions.maxHeights[region];
      if (limit == null || plan.roots[region]!.isEmpty) return child;
      return Call(
        'ConstrainedBox',
        named: {
          'constraints': Call('BoxConstraints', named: {'maxHeight': limit}),
          'child': Call('SingleChildScrollView', named: {'primary': const Lit('false'), 'child': child}),
        },
      );
    }

    return Call(
      _binding(regions.shell),
      named: {for (final region in HostRegion.values) region.name: slot(region)},
      hostCall: true,
      ctorConst: false,
    );
  }

  void _bindHostAssets() {
    final target = options.hostTarget;
    final before = _tree!;
    _tree = rewriteTree(
      before,
      (_) => null,
      after: (_, value) => target.bindAsset(value),
      onCopyRef: _inheritRefOrigin,
    );
    if (!identical(before, _tree)) _collectRefs(fit: false);
    if (target.font case final bind?) {
      if (_textBase case final base? when base.named.containsKey('fontFamily')) _textBase = bind(base);
      if (_textBaseDark case final dark? when dark.named.containsKey('fontFamily')) _textBaseDark = bind(dark);
    }
  }
}

extension _HostSections on Emitter {
  bool get _splitHostSections => projection != null && (options.hostTarget.splitSections || options.splitSections);

  /// Field references in slot parameters are expressions, including loop
  /// counts and selections. Preserve loop-local names and literal strings.
  X _bindHostFields(X root) {
    final fields = options.hostTarget.parameters;
    if (fields.isEmpty) return root;
    String bind(String code, Set<String> bound) {
      for (final name in fields.keys) {
        if (!bound.contains(name)) code = renameDartExpression(code, name, 'widget.$name');
      }
      return code;
    }

    return rewriteActiveDag<Set<String>>(root, const {}, (node, bound, visit) {
      if (node is Lit && node.hostExpr) {
        final code = bind(node.code, bound);
        return code == node.code ? node : Lit(code, k: false, hostExpr: true);
      }
      if (node is Call && node.hostCall) {
        final name = bind(node.name, bound);
        if (name != node.name) {
          return Call(
            name,
            pos: [for (final x in node.pos) visit(x, bound)],
            named: {for (final e in node.named.entries) e.key: visit(e.value, bound)},
            ctorConst: false,
            hostCall: true,
          );
        }
      }
      if (node is ForX) {
        final body = visit(node.body, {...bound, ...node.binders});
        if (node.countExpr case final count?) return ForX.indexed(node.binder, bind(count, bound), body);
        return node.withParts(node.data == null ? null : visit(node.data!, bound), body);
      }
      if (node is Fn) return Fn(node.params, visit(node.body, {...bound, ...node.binders}));
      return null;
    });
  }

  /// Projected sections close over the screen explicitly. The screen owns
  /// every callback and state slot for the lifetime of the whole composition.
  X _sectionCalls(Call root, Map<String, String> sections, Map<X, X> subst, _StyleSheet? sheet, bool stateful) {
    final regions = options.hostTarget.regions!;
    final names = DartNames({..._libraryReservedNames(), ..._defs.map((d) => d.name), ..._hostPageIds});
    final controller = _screenControllerClass;
    X section(HostRegion region, X child) {
      final hint = regions.sectionName?.call(region) ?? region.name;
      final words = screenClassOf(hint);
      final name = names.claim('_${words[0].toLowerCase()}${words.substring(1)}');
      final args = ['BuildContext context', '$screenClass widget', if (controller != null) '$controller controller'];
      final reserved = {'context', 'widget', 'controller', 'styles', 'pictures'};
      final (locals, value) = _renderWithHoistedLocals(
        controller == null ? child : _redirectReads(child, '_state.', 'controller.'),
        reserved: reserved,
        sheet: sheet,
        subst: subst,
      );
      final (sizes, body, hoisted) = _readSizeOnceSplit(locals, value, reserved: reserved);
      sections[name] = [
        'Widget $name(${args.join(', ')}) {',
        for (final l in [...sizes, ...hoisted]) '  $l',
        '  return $body;',
        '}',
      ].join('\n');
      return Call(
        name,
        pos: [
          const Param('context'),
          Param(stateful ? 'widget' : 'this'),
          if (controller != null) const Param('_state'),
        ],
        ctorConst: false,
      );
    }

    return root.rebuild(
      named: {for (final region in HostRegion.values) region.name: section(region, root.named[region.name]!)},
    );
  }
}
