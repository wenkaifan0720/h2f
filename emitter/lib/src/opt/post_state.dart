part of '../emitter.dart';

/// Branch facts and lexical bindings within one pruning owner. Each change
/// creates new collections, so equal scopes can share a rewritten subtree.
final class _PruneScope {
  _PruneScope([this.known = const {}, this.shadowed = const {}, this.inClosure = false]);

  final Map<String, bool> known;
  final Set<String> shadowed;
  final bool inClosure;

  @override
  late final int hashCode = Object.hash(
    Object.hashAllUnordered(known.entries.map((e) => (e.key, e.value))),
    Object.hashAllUnordered(shadowed),
    inClosure,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _PruneScope &&
          inClosure == other.inClosure &&
          known.length == other.known.length &&
          shadowed.length == other.shadowed.length &&
          shadowed.containsAll(other.shadowed) &&
          known.entries.every((e) => other.known[e.key] == e.value);
}

/// Post-state optimizations: hover/press collapse, dark factoring, def inlining and pruning.
extension _PostStateOpt on Emitter {
  void _inheritRefOrigin(Ref oldRef, Ref newRef) {
    if (_refNode[oldRef] case final origin?) _refNode[newRef] = origin;
  }

  static final _setterRx = RegExp(
    r'^\(_\)\s*=>\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*(true|false)\)$',
  );
  static final _trackedEnterRx = RegExp(
    r'^\(event\)\s*\{\s*if\s*\(mounted\s*&&\s*(_(?:hoverDevices|pressPointers)(?:[A-Z][a-z]*|\d+)?)\.add\(event\.(?:device|pointer)\)\s*&&\s*\1\.length\s*==\s*1\)\s*\{\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*true\);\s*\}\s*\}$',
  );
  static final _trackedExitRx = RegExp(
    r'^\(event\)\s*\{\s*if\s*\((_(?:hoverDevices|pressPointers)(?:[A-Z][a-z]*|\d+)?)\.remove\(event\.(?:device|pointer)\)\s*&&\s*\1\.isEmpty\s*&&\s*mounted\)\s*\{\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*false\);\s*\}\s*\}$',
  );

  String? _exactSetterField(X? fn, Set<String> pool, bool expected) {
    if (fn == null) return null;
    final code = fn.render(false).trim();
    if (_setterRx.firstMatch(code) case final m?) {
      final field = m[1]!;
      if ((m[2] == 'true') == expected && pool.contains(field)) return field;
    }
    if ((expected ? _trackedEnterRx : _trackedExitRx).firstMatch(code) case final m?) {
      final field = m[2]!;
      if (pool.contains(field)) return field;
    }
    return null;
  }

  /// Consolidates pure hover/press/focus/focus-visible/focus-within local
  /// [StatefulWidget] slots (from both `_lowerLocalStatefulWidgets` and
  /// `_eliminateCssStates`) into shared `_Interact`, `_FocusWithin`, and
  /// `_FocusState` helpers when >= 2 widgets use them.
  void _collapseHoverPressWidgets() {
    final hpFieldRx = RegExp(r'^_(?:hovered|pressed|focusWithin|focused|focusVisible)(?:[A-Z][a-z]*|\d+)?$');
    final onChangedSetterRx = RegExp(
      r'^\(([A-Za-z_]\w*)\)\s*(?:=>|\{)\s*(?:if\s*\(mounted\)\s*\{?\s*)?setState\(\(\)\s*(?:=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*\1|\{\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*\1;\s*\})\)\s*;?\s*\}?\s*\}?$',
    );
    final localHoverNameRx = RegExp(r'^_LocalHoverRegion\d*$');
    final localPressNameRx = RegExp(r'^_LocalPressRegion\d*$');
    bool isHoverRegionName(String name) => name == 'HoverRegion' || localHoverNameRx.hasMatch(name);
    bool isPressRegionName(String name) => name == 'PressRegion' || localPressNameRx.hasMatch(name);
    final fwSetterRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>\s*setState\(\(\)\s*=>\s*(_focusWithin(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\)|\{\s*setState\(\(\)\s*=>\s*(_focusWithin(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus;\s*\})$',
    );
    final focusOnlyRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>|\{)\s*setState\(\(\)\s*=>\s*(_focused(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\)\s*;?\s*\}?$',
    );
    final focusVisOnlyRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>|\{)\s*setState\(\(\)\s*=>\s*(_focusVisible(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\s*&&\s*FocusManager\.instance\.highlightMode\s*==\s*FocusHighlightMode\.traditional\)\s*;?\s*\}?$',
    );
    final focusBothRx = RegExp(
      r'^\(hasFocus\)\s*(?:=>|\{)\s*setState\(\(\)\s*\{\s*(_focused(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus;\s*(_focusVisible(?:[A-Z][a-z]*|\d+)?)\s*=\s*hasFocus\s*&&\s*FocusManager\.instance\.highlightMode\s*==\s*FocusHighlightMode\.traditional;\s*\}\)\s*;?\s*\}?$',
    );

    bool isPureSlot(_LocalStateSlot s) =>
        !s.needsFocusNode && s.toggleAtom == null && (s.hover || s.press || s.focusWithin || s.focus || s.focusVisible);

    bool isPureDisclosure(_LocalDisclosureSlot dis) =>
        !dis.isLate && dis.initialExpr == 'false' && hpFieldRx.hasMatch(dis.fieldName);

    bool isPureDef(_Def d) =>
        d.localGroups.isEmpty &&
        (d.localStates.isNotEmpty || d.localDisclosures.isNotEmpty) &&
        d.localStates.every(isPureSlot) &&
        d.localDisclosures.every(isPureDisclosure);

    final eligible = [
      for (final d in _defs)
        if (isPureDef(d)) d,
    ];
    if (eligible.length < 3) return;

    String? exactOnChangedField(X? fn, Set<String> pool) {
      if (fn == null || pool.isEmpty) return null;
      final code = fn.render(false).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (onChangedSetterRx.firstMatch(code) case final m?) {
        final field = (m[2] ?? m[3])!;
        if (pool.contains(field)) return field;
      }
      return null;
    }

    String? exactFocusWithinField(X? fn, Set<String> pool) {
      if (fn == null) return null;
      final m = fwSetterRx.firstMatch(fn.render(false).trim());
      if (m == null) return null;
      final field = (m[1] ?? m[2])!;
      return pool.contains(field) ? field : null;
    }

    ({String? focused, String? focusVisible})? exactFocusStateFields(
      X? fn,
      Set<String> focusPool,
      Set<String> focusVisPool,
    ) {
      if (fn == null) return null;
      final code = fn.render(false).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (focusBothRx.firstMatch(code) case final m?) {
        final f = m[1]!, fv = m[2]!;
        if (focusPool.contains(f) && focusVisPool.contains(fv)) return (focused: f, focusVisible: fv);
      }
      if (focusVisOnlyRx.firstMatch(code) case final m?) {
        final fv = m[1]!;
        if (focusVisPool.contains(fv)) return (focused: null, focusVisible: fv);
      }
      if (focusOnlyRx.firstMatch(code) case final m?) {
        final f = m[1]!;
        if (focusPool.contains(f)) return (focused: f, focusVisible: null);
      }
      return null;
    }

    bool mentionsField(X root, RegExp rx) {
      var found = false;
      walkTree(root, (x) {
        if (found) return false;
        found = switch (x) {
          Lit l => rx.hasMatch(l.code),
          Param p => rx.hasMatch(p.name),
          Call c => rx.hasMatch(c.name),
          Then t => rx.hasMatch(t.suffix),
          Cond c => rx.hasMatch(c.test),
          ForX f when f.countExpr != null => rx.hasMatch(f.countExpr!),
          _ => false,
        };
        return !found;
      });
      return found;
    }

    X renameRegex(X x, List<(RegExp, String)> replacements, Set<X> protected) {
      if (protected.contains(x)) return x;
      String ren(String s) {
        var out = s;
        for (final (rx, to) in replacements) {
          out = out.replaceAll(rx, to);
        }
        if (out != s && out.contains(r'${')) {
          out = simplifyInterpolationBraces(out);
        }
        return out;
      }

      return rewriteTree(
        x,
        (_) => null,
        protected: protected,
        onCopyRef: _inheritRefOrigin,
        after: (_, node) {
          switch (node) {
            case Lit l when l.stringValue == null:
              final code = ren(l.code);
              return code == l.code ? l : Lit(code, k: l.k, hostExpr: l.hostExpr);
            case Param p:
              final name = ren(p.name);
              return name == p.name ? p : Param(name);
            case Call c when c is! Sel:
              final name = ren(c.name);
              if (name == c.name) return c;
              return Call(name, pos: c.pos, named: c.named, ctorConst: c.ctorConst, hostCall: c.hostCall)
                ..why = c.why
                ..sourceNode = c.sourceNode;
            case Then t:
              final suffix = ren(t.suffix);
              return suffix == t.suffix ? t : Then(t.target, suffix);
            case Cond c:
              final test = c.testExpr.mapExpressions(ren);
              return c.withParts(test, c.item, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
            case ForX f when f.countExpr != null:
              final count = ren(f.countExpr!);
              return count == f.countExpr ? f : ForX.indexed(f.binder, count, f.body);
            default:
              return node;
          }
        },
      );
    }

    final reserved = <String>{
      for (final d in _defs) ...[d.name, if (d.isStateful) '${d.name}State'],
      screenClass,
      '_${screenClass}State',
    };
    final canInteract = !reserved.contains('_Interact') && !reserved.contains('_InteractState');
    final canFocusWithin = !reserved.contains('_FocusWithin') && !reserved.contains('_FocusWithinState');
    final canFocusState = !reserved.contains('_FocusState') && !reserved.contains('_FocusStateState');
    if (!canInteract && !canFocusWithin && !canFocusState) return;

    // Stage collapsed bodies so we only emit each helper when >= 2 defs use it.
    final staged = <(_Def def, X body, bool usesInteract, bool usesFocusWithin, bool usesFocusState)>[];
    for (final d in eligible) {
      final protected = Set<X>.identity()..addAll(d.subst.keys);
      final paramNames = {for (final p in d.params) p.$1};
      final hoverFields = <String>{
        for (final s in d.localStates)
          if (s.hover) s.hoverField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_hovered')) dis.fieldName,
      };
      final pressFields = <String>{
        for (final s in d.localStates)
          if (s.press) s.pressField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_pressed')) dis.fieldName,
      };
      final fwFields = <String>{
        for (final s in d.localStates)
          if (s.focusWithin) s.focusWithinField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_focusWithin')) dis.fieldName,
      };
      final focusFields = <String>{
        for (final s in d.localStates)
          if (s.focus) s.focusField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_focused')) dis.fieldName,
      };
      final focusVisFields = <String>{
        for (final s in d.localStates)
          if (s.focusVisible) s.focusVisibleField,
        for (final dis in d.localDisclosures)
          if (dis.fieldName.startsWith('_focusVisible')) dis.fieldName,
      };
      if ((hoverFields.isNotEmpty || pressFields.isNotEmpty) && !canInteract) continue;
      if (fwFields.isNotEmpty && !canFocusWithin) continue;
      if ((focusFields.isNotEmpty || focusVisFields.isNotEmpty) && !canFocusState) continue;
      final allFields = {...hoverFields, ...pressFields, ...fwFields, ...focusFields, ...focusVisFields};
      if (allFields.any((f) => paramNames.contains(f.substring(1)))) continue;

      final matchedFields = <String>{};
      var defUsesInteract = false;
      var defUsesFocusWithin = false;
      var defUsesFocusState = false;

      X buildInteract({required X? cursor, String? hField, String? pField, required X inner}) {
        var curCursor = cursor;
        var curInner = inner;
        while (curInner is Call &&
            curInner.name == 'MouseRegion' &&
            curInner.named['key'] == null &&
            curInner.named['onEnter'] == null &&
            curInner.named['onExit'] == null &&
            curInner.named['onHover'] == null &&
            curInner.named['cursor'] != null &&
            curInner.named['child'] != null &&
            (curCursor == null || _same(curCursor, curInner.named['cursor']!))) {
          curCursor ??= curInner.named['cursor'];
          curInner = curInner.named['child']!;
        }
        final reps = <(RegExp, String)>[
          if (hField != null) (RegExp('\\b${RegExp.escape(hField)}\\b'), hField.substring(1)),
          if (pField != null) (RegExp('\\b${RegExp.escape(pField)}\\b'), pField.substring(1)),
        ];
        final renamed = renameRegex(curInner, reps, protected);
        final hParam = hField == null ? '_' : hField.substring(1);
        final pParam = pField == null ? '_' : pField.substring(1);
        final hUsed = hField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(hParam)}\\b'));
        final pUsed = pField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(pParam)}\\b'));
        if (!hUsed && !pUsed) {
          return curCursor == null
              ? renamed
              : Call(
                  'MouseRegion',
                  named: {'cursor': curCursor, 'opaque': const Lit('false'), 'child': renamed},
                  ctorConst: false,
                );
        }
        defUsesInteract = true;
        return Call(
          '_Interact',
          named: {
            'cursor': curCursor,
            'builder': Fn('context, ${hUsed ? hParam : '_'}, ${pUsed ? pParam : '_'}', renamed),
          },
          ctorConst: false,
        );
      }

      Call buildFocusWithin({required String fwField, required X inner}) {
        defUsesFocusWithin = true;
        final fwParam = fwField.substring(1);
        final renamed = renameRegex(inner, [(RegExp('\\b${RegExp.escape(fwField)}\\b'), fwParam)], protected);
        final fwUsed = mentionsField(renamed, RegExp('\\b${RegExp.escape(fwParam)}\\b'));
        return Call(
          '_FocusWithin',
          named: {'builder': Fn('context, ${fwUsed ? fwParam : '_'}', renamed)},
          ctorConst: false,
        );
      }

      Call buildFocusState({String? fField, String? fvField, required X inner}) {
        defUsesFocusState = true;
        final reps = <(RegExp, String)>[
          if (fField != null) (RegExp('\\b${RegExp.escape(fField)}\\b'), fField.substring(1)),
          if (fvField != null) (RegExp('\\b${RegExp.escape(fvField)}\\b'), fvField.substring(1)),
        ];
        final renamed = renameRegex(inner, reps, protected);
        final fParam = fField == null ? '_' : fField.substring(1);
        final fvParam = fvField == null ? '_' : fvField.substring(1);
        final fUsed = fField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(fParam)}\\b'));
        final fvUsed = fvField != null && mentionsField(renamed, RegExp('\\b${RegExp.escape(fvParam)}\\b'));
        return Call(
          '_FocusState',
          named: {'builder': Fn('context, ${fUsed ? fParam : '_'}, ${fvUsed ? fvParam : '_'}', renamed)},
          ctorConst: false,
        );
      }

      X rewrite(X x) {
        if (protected.contains(x)) return x;
        // First check Focus / MouseRegion / Listener wrapper pairs before recursing on inner,
        // recursing on the unwrapped inner subtree so nested slots use distinct names.
        if (x is Call && x.named['key'] == null) {
          if (x.name == 'Focus' &&
              x.named['focusNode'] == null &&
              x.named['autofocus'] == null &&
              x.named['onKeyEvent'] == null) {
            final inner = x.named['child'];
            if (inner != null) {
              if (_same(x.named['canRequestFocus'], const Lit('false')) &&
                  _same(x.named['skipTraversal'], const Lit('true'))) {
                final fwf = exactFocusWithinField(x.named['onFocusChange'], fwFields);
                if (fwf != null) {
                  matchedFields.add(fwf);
                  return buildFocusWithin(fwField: fwf, inner: rewrite(inner));
                }
              } else if (x.named['canRequestFocus'] == null && x.named['skipTraversal'] == null) {
                final fs = exactFocusStateFields(x.named['onFocusChange'], focusFields, focusVisFields);
                if (fs != null) {
                  if (fs.focused != null) matchedFields.add(fs.focused!);
                  if (fs.focusVisible != null) matchedFields.add(fs.focusVisible!);
                  return buildFocusState(fField: fs.focused, fvField: fs.focusVisible, inner: rewrite(inner));
                }
              }
            }
          }
          String? matchHoverRegion(Call c) {
            if (c.named['key'] != null) return null;
            if (c.name == 'MouseRegion' && c.named['onHover'] == null) {
              final hf = _exactSetterField(c.named['onEnter'], hoverFields, true);
              if (hf != null && _exactSetterField(c.named['onExit'], hoverFields, false) == hf) return hf;
              return null;
            }
            if (isHoverRegionName(c.name) && c.named['notifier'] == null) {
              return exactOnChangedField(c.named['onChanged'], hoverFields);
            }
            return null;
          }

          String? matchPressRegion(Call c) {
            if (c.named['key'] != null) return null;
            if (c.name == 'Listener') {
              final pf = _exactSetterField(c.named['onPointerDown'], pressFields, true);
              if (pf != null &&
                  _exactSetterField(c.named['onPointerUp'], pressFields, false) == pf &&
                  (c.named['onPointerCancel'] == null ||
                      _exactSetterField(c.named['onPointerCancel'], pressFields, false) == pf)) {
                return pf;
              }
              return null;
            }
            if (isPressRegionName(c.name) && c.named['notifier'] == null) {
              return exactOnChangedField(c.named['onChanged'], pressFields);
            }
            return null;
          }

          if (matchHoverRegion(x) case final hf?) {
            var inner = x.named['child'];
            if (inner != null) {
              var peeled = inner;
              while (peeled is Ref && peeled.call == null) {
                peeled = peeled.body;
              }
              String? pf;
              if (peeled is Call && peeled.named['child'] != null) {
                if (matchPressRegion(peeled) case final cand?) {
                  pf = cand;
                  inner = peeled.named['child']!;
                }
              }
              matchedFields.add(hf);
              if (pf != null) matchedFields.add(pf);
              final cursor = x.named['cursor'] == null ? null : rewrite(x.named['cursor']!);
              return buildInteract(cursor: cursor, hField: hf, pField: pf, inner: rewrite(inner));
            }
          }
          if (matchPressRegion(x) case final pf?) {
            var inner = x.named['child'];
            if (inner != null) {
              var peeled = inner;
              while (peeled is Ref && peeled.call == null) {
                peeled = peeled.body;
              }
              String? hf;
              X? cursor;
              if (peeled is Call && peeled.named['child'] != null) {
                if (matchHoverRegion(peeled) case final cand?) {
                  hf = cand;
                  cursor = peeled.named['cursor'] == null ? null : rewrite(peeled.named['cursor']!);
                  inner = peeled.named['child']!;
                }
              }
              matchedFields.add(pf);
              if (hf != null) matchedFields.add(hf);
              return buildInteract(cursor: cursor, hField: hf, pField: pf, inner: rewrite(inner));
            }
          }
        }
        if (x is Ref && x.call != null) return x;
        return x.mapChildren(rewrite);
      }

      var next = rewrite(d.body);
      if (matchedFields.length != allFields.length) continue;
      final trackedFields = {
        for (final s in d.localStates) ...[if (s.hover) s.hoverDevicesField, if (s.press) s.pressPointersField],
      };
      if (allFields.any((f) => mentionsField(next, RegExp('\\b${RegExp.escape(f)}\\b')))) continue;
      if (trackedFields.any((f) => mentionsField(next, RegExp('\\b${RegExp.escape(f)}\\b')))) continue;
      if (d.params.isNotEmpty) {
        final stripWidget = [for (final p in d.params) (RegExp('\\bwidget\\.${RegExp.escape(p.$1)}\\b'), p.$1)];
        next = renameRegex(next, stripWidget, protected);
      }
      if (mentionsField(next, RegExp(r'\bwidget\.')) || mentionsField(next, RegExp(r'\bsetState\s*\('))) continue;
      staged.add((d, next, defUsesInteract, defUsesFocusWithin, defUsesFocusState));
    }
    final interactCount = staged.where((e) => e.$3).length;
    final fwCount = staged.where((e) => e.$4).length;
    final fsCount = staged.where((e) => e.$5).length;
    var collapsedAny = false;
    for (final (d, next, uI, uF, uS) in staged) {
      if (uI && interactCount < 3) continue;
      if (uF && fwCount < 3) continue;
      if (uS && fsCount < 3) continue;
      d.body = next;
      d.localStates.clear();
      d.localDisclosures.clear();
      if (uI) _usesInteractHelper = true;
      if (uF) _usesFocusWithinHelper = true;
      if (uS) _usesFocusStateHelper = true;
      collapsedAny = true;
    }
    if (collapsedAny) {
      // Prune `_LocalHoverRegion` / `_LocalPressRegion` helper declarations if
      // collapsing hover/press widgets eliminated every remaining call site.
      bool isHelperUsed(String name, {int skipPureDeclIndex = -1}) {
        final rx = RegExp('\\b${RegExp.escape(name)}\\b');
        if (_tree != null && mentionsField(_tree!, rx)) return true;
        for (final d in _defs) {
          if (mentionsField(d.body, rx)) return true;
        }
        for (final ad in _animWidgetDefs) {
          if (!ad.usesBuilder && mentionsField(ad.builderBody, rx)) return true;
        }
        for (final disp in _screenStateDisposes) {
          if (rx.hasMatch(disp)) return true;
        }
        for (var idx = 0; idx < _pureStateDecls.length; idx++) {
          if (idx == skipPureDeclIndex) continue;
          if (rx.hasMatch(_pureStateDecls[idx])) return true;
        }
        return false;
      }

      if (_usesLocalHoverHelper && !isHelperUsed('_LocalHoverRegion')) {
        _usesLocalHoverHelper = false;
        _localHoverHelperSource = null;
      }
      final helperDeclRx = RegExp(r'^class\s+(_Local(?:Hover|Press)Region\d*)\s+extends\s+StatefulWidget\b');
      for (var idx = _pureStateDecls.length - 1; idx >= 0; idx--) {
        final m = helperDeclRx.firstMatch(_pureStateDecls[idx]);
        if (m != null && !isHelperUsed(m[1]!, skipPureDeclIndex: idx)) {
          _pureStateDecls.removeAt(idx);
        }
      }
    }
  }

  /// Factors paired light/dark conditional branches across all `Sel` chains:
  ///   `(context.isDark && P) ? darkVal : P ? lightVal : rest`
  ///   -> `P ? darkScheme(lightVal, darkVal) : rest`
  /// so `_StyleSheet` hoists a single theme-aware style instead of emitting
  /// duplicated dark/light branches and declarations.
  void _factorDarkStateBranches() {
    X factorTree(X root, Map<X, X> subst, {required bool isStateful, Set<X>? consumed}) {
      // An off-chain can enter a diamond. End the chain at that join and
      // rewrite the shared suffix through the memo like any other child.
      final seen = Set<X>.identity();
      final joins = Set<Sel>.identity();
      void findJoins(X x) {
        if (subst.containsKey(x)) return;
        if (!seen.add(x)) {
          if (x is Sel) joins.add(x);
          return;
        }
        x.forEachChild(findJoins);
      }

      findJoins(root);

      X combine(X light, X dark) {
        // _dark looks through matching constructors using raw equality. A
        // bound leaf can differ from an equal-looking literal in the other arm.
        if (touches(light, subst) || touches(dark, subst)) {
          return Call(darkScheme, pos: [light, dark], ctorConst: false);
        }
        return _dark(light, dark);
      }

      void consume(X flag) {
        if (subst.containsKey(flag)) consumed?.add(flag);
      }

      X? factor(X x, bool stateful, X Function(X, bool) visit) {
        if (subst.containsKey(x)) return x;
        if (x is! Sel) return null;

        // Keep the original Sel so an unchanged suffix keeps its identity
        // even if a different part of the chain was factored.
        final branches = <({Sel source, String cond, String? stripped, X value})>[];
        X cur = x;
        while (cur is Sel && cur.renames.isEmpty && !cur.otherOn && !subst.containsKey(cur)) {
          if (!identical(cur, x) && joins.contains(cur)) break;
          final flag = cur.flag;
          final code = switch (subst[flag] ?? flag) {
            Param p => stateful && subst.containsKey(flag) ? 'widget.${p.name}' : p.name,
            Lit l => l.code,
            _ => null,
          };
          if (code == null) break;
          final stripped = code.contains(darkScheme) ? _PureStates._stripDarkConjunct(code) : null;
          branches.add((
            source: cur,
            cond: stripOuterDartParens(code),
            stripped: stripped == null ? null : stripOuterDartParens(stripped),
            value: visit(cur.on, stateful),
          ));
          cur = cur.off;
        }
        if (branches.isEmpty) return null;
        var base = visit(cur, stateful);

        // Match adjacent dark/light blocks longest first. Parse each guard
        // only once, and skip the pair search for ordinary predicates.
        var factored = true;
        while (factored) {
          factored = false;
          for (var i = 0; i < branches.length && !factored; i++) {
            if (branches[i].stripped == null) continue;
            var maxK = 0;
            final half = (branches.length - i) ~/ 2;
            while (maxK < half && branches[i + maxK].stripped != null) {
              maxK++;
            }
            for (var k = maxK; k >= 1; k--) {
              var match = true;
              for (var r = 0; r < k; r++) {
                if (branches[i + r].stripped != branches[i + k + r].cond) {
                  match = false;
                  break;
                }
              }
              if (!match) continue;
              for (var r = 0; r < k; r++) {
                final dark = branches[i + r], light = branches[i + k + r];
                consume(dark.source.flag);
                branches[i + r] = (
                  source: light.source,
                  cond: light.cond,
                  stripped: light.stripped,
                  value: combine(light.value, dark.value),
                );
              }
              branches.removeRange(i + k, i + 2 * k);
              factored = true;
              break;
            }
          }
        }
        if (branches.last.cond == darkScheme) {
          final dropped = branches.removeLast();
          consume(dropped.source.flag);
          base = combine(base, dropped.value);
        }
        // This is also the no-match path. Never walk the original arms again.
        for (final (:source, :value, cond: _, stripped: _) in branches.reversed) {
          base = identical(value, source.on) && identical(base, source.off)
              ? source
              : source.rebuild(pos: [source.flag, value, base]);
        }
        return base;
      }

      return rewriteActiveDag(root, isStateful, factor, onCopyRef: _inheritRefOrigin);
    }

    if (_tree != null) _tree = factorTree(_tree!, const {}, isStateful: false);
    for (final d in _defs) {
      final consumed = Set<X>.identity();
      d.installBody(
        factorTree(d.body, d.subst, isStateful: d.isStateful, consumed: consumed),
        consumed: consumed,
      );
    }
  }

  void _inlineTrivialSingleUseDefs() {
    if (_defs.isEmpty || _tree == null) return;
    const valueCallNames = {
      'EdgeInsets',
      'EdgeInsetsDirectional',
      'BorderRadius',
      'Radius',
      'Border',
      'BorderSide',
      'BoxConstraints',
      'BoxDecoration',
      'TextStyle',
      'Color',
      'Offset',
      'Size',
      'Alignment',
      'LinearGradient',
      'RadialGradient',
      'SweepGradient',
      'GradientRotation',
      'BoxShadow',
      'Shadow',
      'FontFeature',
      'FontVariation',
      'Duration',
      'Cubic',
      'HtmlRequest',
      'Key',
      'TextSpan',
      'SvgTheme',
    };
    bool isValueCall(String name) => valueCallNames.contains(name.split('.').first);

    final invalid = {
      for (final d in _defs)
        if (d.subst.isNotEmpty && unreachableKeys(d.body, d.subst.keys).isNotEmpty) d,
    };
    var changed = true;
    while (changed) {
      changed = false;
      final defNameSet = {for (final d in _defs) d.name};
      final useCount = <String, int>{};
      final sharedSameScopeDefs = <String>{};
      final usedInRoot = <String>{};
      final singleCall = <String, ({Call site, _Def? owner, _PruneScope scope})>{};
      void countUses(X root, {bool inRoot = false, _Def? owner}) {
        // Track `(node, enclosingFn)` so a shared `Ref` rendered in two
        // DIFFERENT `Fn` scopes (e.g. one inside a `LayoutBuilder` and one
        // outside) is counted as 2 uses (never inlined + duplicated!), while a
        // shared `Ref` rendered twice in the SAME `Fn` scope is counted once
        // and tagged in `sharedSameScopeDefs` so only `Pick`-free small widgets
        // (which `code.dart` hoists into one `final` local) can inline.
        final ownerSubst = owner?.subst ?? const <X, X>{};
        final ownerSilent = owner?.silent ?? const <X>{};
        final ownerOwners = owner?.owners ?? const <String, String>{};
        final seenInScope = <(Fn?, bool), Set<X>>{};
        // Mark the entire shared closure before the first visit. A second
        // incoming edge may stop at an ancestor, never at the call itself.
        final shared = sharedDagNodes([root]);
        for (final node in shared) {
          if (node is Call && defNameSet.contains(node.name)) sharedSameScopeDefs.add(node.name);
        }
        void walk(
          X x, {
          bool inLoop = false,
          Fn? scope,
          Map<String, bool> known = const {},
          Set<String> shadowed = const {},
          bool inClosure = false,
        }) {
          final scopeSet = seenInScope.putIfAbsent((scope, inLoop), Set<X>.identity);
          if (!scopeSet.add(x)) return;
          switch (x) {
            case Sel s:
              walk(s.flag, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              var onKnown = known;
              var offKnown = known;
              if (s.renames.isEmpty && !identical(s.on, s.off)) {
                final info = _classifyPureBoolFlag(
                  s.flag,
                  ownerSubst,
                  ownerSilent,
                  ownerOwners,
                  shadowed,
                  inClosure: inClosure,
                );
                if (info case (constVal: _, atom: final atom?, valWhenTrue: final valWhenTrue)) {
                  onKnown = {...known, atom: valWhenTrue};
                  offKnown = {...known, atom: !valWhenTrue};
                }
              }
              walk(s.on, inLoop: inLoop, scope: scope, known: onKnown, shadowed: shadowed, inClosure: inClosure);
              walk(s.off, inLoop: inLoop, scope: scope, known: offKnown, shadowed: shadowed, inClosure: inClosure);
            case Call c:
              if (defNameSet.contains(c.name)) {
                useCount[c.name] = (useCount[c.name] ?? 0) + (inLoop ? 2 : 1);
                if (useCount[c.name] == 1) {
                  singleCall[c.name] = (site: c, owner: owner, scope: _PruneScope(known, shadowed, inClosure));
                }
                if (inRoot) usedInRoot.add(c.name);
              }
              c.forEachChild(
                (child) =>
                    walk(child, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure),
              );
            case Fn f:
              final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
              // A shared closure can be invoked in different outer scopes,
              // even though its body has the same immediate enclosing Fn.
              walk(
                f.body,
                inLoop: inLoop || shared.contains(f),
                scope: f,
                known: nextKnown,
                shadowed: nextShadowed,
                inClosure: true,
              );
            case ForX f:
              if (f.data != null) {
                walk(f.data!, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
              final nextShadowed = {...shadowed, ...f.binders};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: inClosure);
              walk(f.body, inLoop: true, scope: scope, known: nextKnown, shadowed: nextShadowed, inClosure: inClosure);
            default:
              x.forEachChild(
                (child) =>
                    walk(child, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure),
              );
          }
        }

        walk(root);
      }

      countUses(_tree!, inRoot: true);
      for (final d in _defs) {
        countUses(d.body, owner: d);
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) countUses(ad.builderBody);
      }
      // Calls in tables and opaque bindings cannot be replaced. Count
      // their descendants even when the same subtree is also a live use.
      final protected = Set<X>.identity();
      void protectCalls(X root) {
        walkTree(root, (x) {
          if (!protected.add(x)) return false;
          if (x is Call && defNameSet.contains(x.name)) {
            useCount[x.name] = 2;
          }
          return true;
        });
      }

      _hoistedRows.forEach(protectCalls);
      for (final d in _defs) {
        d.subst.keys.forEach(protectCalls);
        d.subst.values.forEach(protectCalls);
      }
      for (final ad in _animWidgetDefs) {
        for (final track in ad.tracks) {
          protectCalls(track.base);
          track.values.forEach(protectCalls);
        }
      }

      X? resolveParamPath(String path, Call call, Map<X, X> ownerSubst) {
        final parts = path.split('.');
        var cur = call.named[parts.first];
        if (cur == null) return null;
        for (var idx = 1; idx < parts.length; idx++) {
          if (cur is! RecordX || ownerSubst.containsKey(cur)) return null;
          X? next;
          for (final (k, v) in cur.fields) {
            if (k == parts[idx]) {
              next = v;
              break;
            }
          }
          if (next == null) return null;
          cur = next;
        }
        return cur;
      }

      int estAstLines(X root) {
        final seen = Set<X>.identity();
        int walkEst(X x) {
          if (!seen.add(x)) return 1;
          return switch (x) {
            Ref r => walkEst(r.call ?? r.body),
            Sel s => 1 + walkEst(s.on) + walkEst(s.off),
            Pick p => p.runs.fold<int>(1, (acc, r) => acc + walkEst(r.$2)),
            Cond c => 1 + walkEst(c.item),
            ForX f => 2 + (f.data == null ? 0 : walkEst(f.data!)) + walkEst(f.body),
            Named nm => walkEst(nm.inner),
            Fn f => 1 + walkEst(f.body),
            Then t => walkEst(t.target),
            ListX l => l.items.fold<int>(0, (acc, i) => acc + walkEst(i)),
            RecordX r => r.fields.fold<int>(1, (acc, f) => acc + walkEst(f.$2)),
            Call c when isValueCall(c.name) => c.named.length <= 2 && c.pos.length <= 4 ? 1 : 1 + c.named.length,
            Call c =>
              1 +
                  c.pos.fold<int>(0, (acc, p) => acc + walkEst(p)) +
                  c.named.entries.fold<int>(
                    0,
                    (acc, e) =>
                        acc + (e.key == 'child' || e.key == 'children' || e.key == 'builder' ? walkEst(e.value) : 1),
                  ),
            _ => 0,
          };
        }

        return walkEst(root);
      }

      bool hasExplicitComponentBoundary(_Def d) => d.sources.any(
        (s) =>
            (s.component?.name != null && s.component!.name!.trim().isNotEmpty) ||
            (s.attrs['data-h2f-component'] != null && s.attrs['data-h2f-component']!.trim().isNotEmpty),
      );

      final toInline = <String, ({X body, Set<X> consumed, Map<Ref, Node> origins})>{};
      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty) continue;
        final isTinyParameterless =
            d.params.isEmpty && d.subst.isEmpty && !hasExplicitComponentBoundary(d) && estAstLines(d.body) <= 28;
        if (d.silent.isNotEmpty && !isTinyParameterless) continue;
        if (options.sourceShapeOnly && d.recordFields.isNotEmpty && d.sources.any(_hasSourceName)) continue;
        if (d.params.any((p) => p.$2 == 'bool')) continue;
        if (useCount[d.name] != 1) continue;
        final (site: callSite, :owner, :scope) = singleCall[d.name]!;
        if (invalid.contains(d) || invalid.contains(owner)) continue;
        final paramNames = {for (final p in d.params) p.$1};
        if (callSite.pos.isNotEmpty ||
            !callSite.named.keys.every(paramNames.contains) ||
            !d.params.every((p) => p.$2.endsWith('?') || callSite.named.containsKey(p.$1))) {
          continue;
        }
        final ownerRoot = owner == null ? _tree! : owner.body;
        if (isTinyParameterless && _buildDepth(ownerRoot) + _buildDepth(d.body) > 38) continue;
        final ownerSubst = owner?.subst ?? const <X, X>{};
        final ownerSilent = owner?.silent ?? const <X>{};
        final ownerOwners = owner?.owners ?? const <String, String>{};
        final ownerTypes = _defParamPathTypes(owner);
        final isShared = sharedSameScopeDefs.contains(d.name);
        final initial = isShared ? _PruneScope(const {}, const {}, true) : scope;
        final paramRx = paramNames.isEmpty ? null : RegExp('\\b(?:${paramNames.map(RegExp.escape).join('|')})\\b');
        final isRecordForward = d.recordFields.isNotEmpty && owner != null;
        final maxWidgets = isRecordForward ? 36 : (isTinyParameterless ? 28 : (d.doc == null ? 24 : 18));
        var ok = true;
        var usesStateScope = false;
        final countedWidgets = Set<X>.identity();
        final origins = Map<Ref, Node>.identity();

        // Prove non-use on the template, before substituting a single
        // argument. A use of any record field counts as a use of the whole
        // parameter. Direct reads can't be substituted by identity.
        if (paramRx != null &&
            anyInTree(
              d.body,
              (node) => switch (node) {
                Param p => paramRx.hasMatch(p.name),
                Lit l when l.stringValue == null => paramRx.hasMatch(l.code),
                Call c => paramNames.contains(c.name.split('.').first),
                Cond c =>
                  c.testExpr.referencedParams.any(paramNames.contains) ||
                      (paramRx.hasMatch(c.test) && paramNames.any((name) => dartExprRefsIdentifier(c.test, name))),
                Then t => paramRx.hasMatch(t.suffix),
                _ => false,
              },
              skip: d.subst.containsKey,
            )) {
          continue;
        }
        final unused = {...paramNames};
        final paths = Map<X, String>.identity();
        for (final MapEntry(:key, :value) in d.subst.entries) {
          final path = switch (value) {
            Param p => p.name,
            Then(target: Param p, suffix: '!') => p.name,
            _ => null,
          };
          if (path == null || !paramNames.contains(path.split('.').first)) {
            ok = false;
            break;
          }
          paths[key] = path;
          unused.remove(path.split('.').first);
        }
        if (!ok) continue;

        final witnessed = Set<X>.identity(), required = Set<X>.identity();
        void collectBindings(X root, Set<X> keys) {
          if (ownerSubst.isEmpty) return;
          walkTree(root, (node) {
            if (ownerSubst.containsKey(node)) keys.add(node);
            return true;
          });
        }

        // Check the simplifier's result against the original branch facts.
        // Only a proven dead arm can retire bindings. In particular the
        // predicate itself and the selected arm are not discard witnesses.
        void witnessFolds(X before, X after, _PruneScope scope) {
          if (ownerSubst.isEmpty || !ok) return;
          if (identical(before, after)) return collectBindings(before, required);
          if (before is! Sel || before.renames.isNotEmpty || ownerSubst.containsKey(before)) {
            ok = false;
            return;
          }
          collectBindings(before.flag, required);
          final info = _classifyPureBoolFlag(
            before.flag,
            ownerSubst,
            ownerSilent,
            ownerOwners,
            scope.shadowed,
            inClosure: scope.inClosure,
          );
          if (_evalKnownBoolFlag(info, scope.known) case final on?) {
            collectBindings(on ? before.off : before.on, witnessed);
            witnessFolds(on ? before.on : before.off, after, scope);
          } else if (after is Sel && identical(before.flag, after.flag)) {
            _PruneScope branch(bool on) => info?.atom == null
                ? scope
                : _PruneScope({...scope.known, info!.atom!: on == info.valWhenTrue}, scope.shadowed, scope.inClosure);
            witnessFolds(before.on, after.on, branch(true));
            witnessFolds(before.off, after.off, branch(false));
          } else {
            ok = false;
          }
        }

        // Check and instantiate in the same scope. A missing path can
        // never turn into a bare callee parameter in the caller's body.
        final uses = <String, int>{};
        final complexArgs = <String>{};
        late final sharedTemplate = sharedDagNodes([d.body]);
        X? instantiate(X x, _PruneScope scope, X Function(X, _PruneScope) visit) {
          if (!ok) return x;
          final _PruneScope(:known, :shadowed, :inClosure) = scope;
          if (paths[x] case final path?) {
            final resolved = resolveParamPath(path, callSite, ownerSubst);
            if (resolved == null) {
              ok = false;
              return x;
            }
            final arg = _simplifySelArgWithKnown(
              resolved,
              known,
              ownerSubst,
              ownerSilent,
              ownerOwners,
              shadowed,
              inClosure: inClosure,
            );
            if (d.subst[x] is Then && !_isProvablyNonNullExpr(arg, ownerSubst, ownerTypes)) {
              ok = false;
              return x;
            }
            witnessFolds(resolved, arg, scope);
            uses[path] = (uses[path] ?? 0) + 1;
            if (arg is! Lit && arg is! Param && !ownerSubst.containsKey(arg)) {
              complexArgs.add(path);
              if (sharedTemplate.contains(x)) ok = false;
            }
            return arg;
          }
          if (x is Named && d.silent.contains(x)) return visit(x.inner, scope);
          switch (x) {
            case ForX _:
              ok = false;
            case Pick _:
              if (isShared) ok = false;
            case Sel s:
              final flag = visit(s.flag, scope);
              var onScope = scope, offScope = scope;
              if (s.renames.isEmpty && !identical(s.on, s.off)) {
                final info = _classifyPureBoolFlag(
                  flag,
                  ownerSubst,
                  ownerSilent,
                  ownerOwners,
                  shadowed,
                  inClosure: inClosure,
                );
                if (info case (constVal: _, atom: final atom?, valWhenTrue: final valWhenTrue)) {
                  onScope = _PruneScope({...known, atom: valWhenTrue}, shadowed, inClosure);
                  offScope = _PruneScope({...known, atom: !valWhenTrue}, shadowed, inClosure);
                }
              }
              final on = visit(s.on, onScope), off = visit(s.off, offScope);
              if (identical(flag, s.flag) && identical(on, s.on) && identical(off, s.off)) return s;
              return s.rebuild(pos: [flag, on, off]);
            case Cond c:
              if (c.test.contains('StateScope.of(')) usesStateScope = true;
            case Lit l:
              if (l.code.contains('StateScope.of(')) usesStateScope = true;
            case Param p:
              if (p.name.contains('StateScope.of(')) usesStateScope = true;
            case Call c:
              if (c.name.contains('StateScope.of')) usesStateScope = true;
              if (c.name == 'StateOwner' || c.name == 'CssStates' || c.name == 'Builder') ok = false;
              if (!isValueCall(c.name)) {
                countedWidgets.add(c);
                if (countedWidgets.length > maxWidgets) ok = false;
              }
            case Fn f:
              final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
              final body = visit(f.body, _PruneScope(nextKnown, nextShadowed, true));
              return identical(body, f.body) ? f : Fn(f.params, body);
            case Then t:
              if (t.suffix.contains('StateScope.of(')) usesStateScope = true;
            default:
          }
          return ok ? null : x;
        }

        final body = rewriteActiveDag(
          d.body,
          initial,
          instantiate,
          onCopyRef: (before, after) {
            if (_refNode[before] case final origin?) origins[after] = origin;
          },
        );
        if (!ok || countedWidgets.isEmpty || complexArgs.any((path) => uses[path]! > 1)) continue;
        if (usesStateScope && usedInRoot.contains(d.name)) continue;

        // A key shared by a discarded argument and an unprojected record
        // field still needs the latter use. Only an unused *parameter* can
        // retire its entire argument. No inline rule coalesces reads.
        if (ownerSubst.isNotEmpty) {
          void checkArgument(String path, X arg) {
            if (unused.contains(path)) return collectBindings(arg, witnessed);
            if (uses.containsKey(path)) return; // Checked by witnessFolds.
            if (arg is RecordX && uses.keys.any((p) => p.startsWith('$path.'))) {
              for (final (field, value) in arg.fields) {
                checkArgument('$path.$field', value);
              }
            } else {
              collectBindings(arg, required);
            }
          }

          callSite.named.forEach(checkArgument);
          witnessed.removeAll(required);
          // Keep the coverage check independent of the witness producers.
          final inCall = Set<X>.identity();
          collectBindings(callSite, inCall);
          if (!witnessed.containsAll(unreachableKeys(body, inCall))) continue;
        }
        toInline[d.name] = (body: body, consumed: witnessed, origins: origins);
      }
      if (toInline.isEmpty) break;

      final inlined = <String>{};
      final consumedByDef = <_Def, Set<X>>{};
      X replace(X root, _Def? owner) {
        return rewriteActiveDag(root, owner, (x, owner, visit) {
          if (owner?.subst.containsKey(x) ?? false) return x;
          if (x is Ref && x.call != null && toInline.containsKey(x.call!.name)) {
            final call = x.call!;
            if (owner?.subst.containsKey(call) ?? false) return x;
            // Even a Call result is an inline body, not an extracted use.
            final copy = x.copy(visit(call, owner), null);
            _inheritRefOrigin(x, copy);
            return copy;
          }
          if (x is! Call) return null;
          final plan = toInline[x.name];
          if (plan == null) return null;
          inlined.add(x.name);
          _refNode.addAll(plan.origins);
          if (owner != null && plan.consumed.isNotEmpty) {
            consumedByDef.putIfAbsent(owner, Set<X>.identity).addAll(plan.consumed);
          }
          return plan.body;
        }, onCopyRef: _inheritRefOrigin);
      }

      // Only substitute into non-inline defs and root first so chained targets resolve cleanly across passes.
      _tree = replace(_tree!, null);
      for (final d in _defs) {
        if (!toInline.containsKey(d.name)) {
          d.installBody(replace(d.body, d), consumed: consumedByDef[d] ?? const {});
        }
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) {
          ad.builderBody = replace(ad.builderBody, null);
        }
      }
      if (inlined.isEmpty) break;
      _defs.removeWhere((d) => inlined.contains(d.name));
      changed = true;
    }
  }

  /// Collapses degenerate `Sel` nodes (`a == b` or constant flag) and 1-run
  /// `Pick` nodes across the lowered AST, then trims any local `StatefulWidget`
  /// state fields (and their write-only `Focus`/`MouseRegion`/`Listener`
  /// wrappers) that are never read after lowering.
  void _pruneDegenerateSelsAndDeadLocalStates() {
    final defNames = {for (final d in _defs) d.name};
    bool containsDefCall(X node) => anyInTree(node, (x) => x is Call && defNames.contains(x.name));

    X pruneTree(X root, Map<X, X> subst, Set<X> silent, Map<String, String> owners, {Set<X>? consumed}) {
      void consumeKeys(X? node) {
        if (node == null || consumed == null || subst.isEmpty) return;
        walkTree(node, (n) {
          if (subst.containsKey(n)) {
            consumed.add(n);
            return false;
          }
          return true;
        });
      }

      X? prune(X x, _PruneScope scope, X Function(X, _PruneScope) visit) {
        if (subst.containsKey(x)) return x;
        final _PruneScope(:known, :shadowed, :inClosure) = scope;
        X walk(X child) => visit(child, scope);
        switch (x) {
          case Sel s:
            // An identical pair needs no branch facts. Splitting it first
            // would multiply contexts down a chain of redundant diamonds.
            if (s.renames.isEmpty && identical(s.on, s.off)) {
              consumeKeys(s.flag);
              return walk(s.on);
            }
            final nf = walk(s.flag);
            var onScope = scope;
            var offScope = scope;
            if (!options.referenceOnly && s.renames.isEmpty) {
              final info = _classifyPureBoolFlag(nf, subst, silent, owners, shadowed, inClosure: inClosure);
              final ev = _evalKnownBoolFlag(info, known);
              if (ev == true && !containsDefCall(s.off)) {
                consumeKeys(nf);
                consumeKeys(s.off);
                return walk(s.on);
              }
              if (ev == false && !containsDefCall(s.on)) {
                consumeKeys(nf);
                consumeKeys(s.on);
                return walk(s.off);
              }
              if (info case (constVal: _, atom: final atom?, valWhenTrue: final valWhenTrue)) {
                onScope = _PruneScope({...known, atom: valWhenTrue}, shadowed, inClosure);
                offScope = _PruneScope({...known, atom: !valWhenTrue}, shadowed, inClosure);
              }
            }
            final non = visit(s.on, onScope);
            final noff = visit(s.off, offScope);
            if (s.renames.isEmpty) {
              final fCode = switch (subst[nf] ?? nf) {
                Lit l => l.code,
                Param p => p.name,
                _ => null,
              };
              if (fCode == 'true') {
                consumeKeys(nf);
                consumeKeys(noff);
                return non;
              }
              if (fCode == 'false') {
                consumeKeys(nf);
                consumeKeys(non);
                return noff;
              }
              if (sameActiveExpression(non, noff, subst: subst)) {
                final duplicates = coalescedKeys(non, noff, subst);
                if (duplicates != null) {
                  consumeKeys(nf);
                  consumed?.addAll(duplicates);
                  return noff;
                }
              }
              if (fCode != null && !subst.containsKey(nf)) {
                final negM = RegExp(
                  r"^([A-Za-z_][A-Za-z0-9_.]*(?:\.of\(context\))?[A-Za-z0-9_.]*)\s*!=\s*(-?\d+|'[^']*'|[A-Za-z_][A-Za-z0-9_.]*)$",
                ).firstMatch(fCode.trim());
                if (negM != null) {
                  consumeKeys(nf);
                  return Sel(
                    s.attr,
                    Param('${negM[1]!} == ${negM[2]!}'),
                    noff,
                    non,
                    renames: s.renames,
                    otherOn: s.otherOn,
                  );
                }
              }
            }
            return identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                ? s
                : s.rebuild(pos: [nf, non, noff]);
          case Pick p when p.runs.length == 1:
            return walk(p.runs.single.$2);
          case Call c:
            var mapped = c.mapChildren(walk) as Call;
            if (mapped.name == 'Stack' &&
                mapped.named['children'] is ListX &&
                !subst.containsKey(mapped.named['children'])) {
              final kids = (mapped.named['children']! as ListX).items;
              bool isDeadShrink(X item) {
                if (subst.isNotEmpty && anyInTree(item, subst.containsKey)) return false;
                var cur = item;
                if (cur is Cond) cur = cur.item;
                while (cur is Ref && cur.call == null) {
                  cur = cur.body;
                }
                return cur is Call && cur.name == 'SizedBox.shrink' && cur.pos.isEmpty && cur.named.isEmpty;
              }

              bool isUnconditionalNonPositioned(X item) {
                if (item is Cond || item is ForX || item is Pick || item is Sel) return false;
                var cur = item;
                while ((cur is Ref && cur.call == null) || cur is Named) {
                  cur = cur is Ref ? cur.body : (cur as Named).inner;
                }
                if (cur is Ref && cur.call != null) return false;
                if (cur is Call &&
                    (cur.name == 'Positioned' ||
                        cur.name == 'Positioned.fill' ||
                        cur.name == 'Positioned.directional' ||
                        cur.name == 'Positioned.fromRect' ||
                        cur.name == 'Positioned.fromRelativeRect')) {
                  return false;
                }
                if (cur is Call && cur.name == 'SizedBox.shrink' && cur.pos.isEmpty && cur.named.isEmpty) {
                  return false;
                }
                return true;
              }

              var activeKids = kids;
              if (activeKids.length >= 2 && isDeadShrink(activeKids.last)) {
                var trimEnd = activeKids.length;
                while (trimEnd > 0 && isDeadShrink(activeKids[trimEnd - 1])) {
                  trimEnd--;
                }
                final hasBaseFlow = [for (var idx = 0; idx < trimEnd; idx++) activeKids[idx]]
                    .any(isUnconditionalNonPositioned);
                if (hasBaseFlow && trimEnd < activeKids.length) {
                  activeKids = activeKids.sublist(0, trimEnd);
                  mapped = mapped.rebuild(named: {...mapped.named, 'children': ListX(activeKids)});
                }
              }
              if (activeKids.length == 1 &&
                  !subst.containsKey(activeKids.single) &&
                  isUnconditionalNonPositioned(activeKids.single) &&
                  mapped.pos.isEmpty &&
                  mapped.named['key'] == null &&
                  mapped.named['alignment'] == null &&
                  mapped.named['textDirection'] == null &&
                  (mapped.named['clipBehavior'] == null ||
                      (mapped.named['clipBehavior'] is Lit &&
                          const {'.none', 'Clip.none'}.contains((mapped.named['clipBehavior']! as Lit).code))) &&
                  mapped.named['fit'] is Lit &&
                  const {'.passthrough', 'StackFit.passthrough'}.contains((mapped.named['fit']! as Lit).code)) {
                return activeKids.single;
              }
            }
            return mapped;
          case Fn f:
            final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
            final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
            final nb = visit(f.body, _PruneScope(nextKnown, nextShadowed, true));
            return identical(nb, f.body) ? f : Fn(f.params, nb);
          case ForX f:
            final nd = f.data == null ? null : walk(f.data!);
            final nextShadowed = {...shadowed, ...f.binders};
            final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: inClosure);
            final nb = visit(f.body, _PruneScope(nextKnown, nextShadowed, inClosure));
            return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
          default:
            return null;
        }
      }

      return rewriteActiveDag(root, _PruneScope(), prune, onCopyRef: _inheritRefOrigin);
    }

    if (_tree != null) _tree = pruneTree(_tree!, const {}, const {}, const {});
    for (final d in _defs) {
      final consumed = Set<X>.identity();
      d.installBody(pruneTree(d.body, d.subst, d.silent, d.owners, consumed: consumed), consumed: consumed);
    }

    X focusSetter(_LocalStateSlot slot) {
      final updates = <String>[
        if (slot.focus) '${slot.focusField} = ${slot.focusNodeField}.hasPrimaryFocus;',
        if (slot.focusVisible)
          '${slot.focusVisibleField} = ${slot.focusNodeField}.hasPrimaryFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;',
        if (slot.focusWithin) '${slot.focusWithinField} = hasFocus;',
      ];
      return updates.length == 1
          ? Fn(
              slot.focusWithin ? 'hasFocus' : '_',
              Call(
                'setState',
                pos: [Fn('', Lit(updates.single.substring(0, updates.single.length - 1), k: false))],
                ctorConst: false,
              ),
            )
          : Lit('(${slot.focusWithin ? 'hasFocus' : '_'}) => setState(() { ${updates.join(' ')} })', k: false);
    }

    // Trim unused local pointer/focus state fields and their dead wrappers.
    for (final d in _defs) {
      if (d.localStates.isEmpty) continue;
      final slotList = d.localStates;
      final allHoverFields = {
        for (final s in slotList)
          if (s.hover) s.hoverField,
      };
      final allPressFields = {
        for (final s in slotList)
          if (s.press) s.pressField,
      };

      // A field name and even a wrapper identity can be shared by sibling
      // definitions. Classify each edge under this owner's substitutions,
      // then use exactly those write witnesses in the bottom-up rewrite.
      final pointerWrites = Map<Call, Map<String, String>>.identity();
      final focusWrites = Map<Call, _LocalStateSlot>.identity();
      final reads = <String>{};
      void readCode(String code) {
        if (code.contains('_') || code.contains('widget.')) reads.addAll(dartCodeReferencedIdentifiers(code));
      }

      void classifyWrites(Call c) {
        if (c.named['child'] == null || c.pos.isNotEmpty || c.hostCall) return;
        if (c.name == 'Focus') {
          final cb = c.named['onFocusChange'];
          if (cb == null || c.named.entries.any((e) => e.key != 'child' && touches(e.value, d.subst))) return;
          if (!c.named.keys.every(
            const {'child', 'focusNode', 'onFocusChange', 'canRequestFocus', 'skipTraversal'}.contains,
          )) {
            return;
          }
          for (final slot in slotList) {
            if (slot.needsFocusWidget && sameActiveExpression(cb, focusSetter(slot))) {
              focusWrites[c] = slot;
              break;
            }
          }
          return;
        }
        if (c.name != 'MouseRegion' && c.name != 'Listener') return;
        for (final MapEntry(:key, :value) in c.named.entries) {
          final expected = switch ((c.name, key)) {
            ('MouseRegion', 'onEnter') || ('Listener', 'onPointerDown') => true,
            ('MouseRegion', 'onExit') || ('Listener', 'onPointerUp' || 'onPointerCancel') => false,
            _ => null,
          };
          if (expected == null || touches(value, d.subst)) continue;
          final fields = c.name == 'MouseRegion' ? allHoverFields : allPressFields;
          if (_exactSetterField(value, fields, expected) case final field?) {
            (pointerWrites[c] ??= {})[key] = field;
          }
        }
      }

      final seenReads = Set<X>.identity();
      void collectReads(X x) {
        if (!seenReads.add(x)) return;
        if (d.subst[x] case final value? when !identical(value, x)) {
          collectReads(value);
          return;
        }
        switch (x) {
          case Call c when c is! Sel:
            readCode(c.name);
            classifyWrites(c);
            c.pos.forEach(collectReads);
            for (final MapEntry(:key, :value) in c.named.entries) {
              if (focusWrites.containsKey(c) && (key == 'onFocusChange' || key == 'focusNode')) continue;
              if (pointerWrites[c]?.containsKey(key) ?? false) continue;
              collectReads(value);
            }
            return;
          case Param p:
            readCode(p.name);
          case Lit l when l.stringValue == null:
            readCode(l.code);
          case Then t:
            readCode(t.suffix);
          case Cond c:
            readCode(c.test);
          case ForX f when f.countExpr != null:
            readCode(f.countExpr!);
          default:
        }
        x.forEachChild(collectReads);
      }

      collectReads(d.body);
      final nextSlots = <_LocalStateSlot>[];
      final changedSlots = <_LocalStateSlot, _LocalStateSlot>{};
      for (final s in slotList) {
        final liveHover = s.hover && reads.contains(s.hoverField);
        final livePress = s.press && reads.contains(s.pressField);
        final liveFocus = s.focus && reads.contains(s.focusField);
        final liveFocusVisible = s.focusVisible && reads.contains(s.focusVisibleField);
        final liveFocusWithin = s.focusWithin && reads.contains(s.focusWithinField);
        if (liveHover != s.hover ||
            livePress != s.press ||
            liveFocus != s.focus ||
            liveFocusVisible != s.focusVisible ||
            liveFocusWithin != s.focusWithin) {
          final ns = _LocalStateSlot(
            suffix: s.suffix,
            hover: liveHover,
            press: livePress,
            focus: liveFocus,
            focusVisible: liveFocusVisible,
            focusWithin: liveFocusWithin,
            toggleAtom: s.toggleAtom,
            toggleAltAtom: s.toggleAltAtom,
          );
          changedSlots[s] = ns;
          if (ns.fieldNames.isNotEmpty) nextSlots.add(ns);
        } else {
          nextSlots.add(s);
        }
      }
      if (changedSlots.isEmpty) continue;
      // Guard against flipping a StatefulWidget to StatelessWidget if baked `widget.` refs exist.
      final wouldBecomeStateless = nextSlots.isEmpty && d.localGroups.isEmpty && d.localDisclosures.isEmpty;
      if (wouldBecomeStateless && d.params.isNotEmpty && reads.contains('widget')) {
        continue;
      }

      X stripDeadWrappers(X before, X x) {
        if (before is! Call || x is! Call) return x;
        if (changedSlots[focusWrites[before]] case final slot?) {
          if (!slot.needsFocusWidget) return x.named['child']!;
          return x.rebuild(
            named: {
              if (slot.needsFocusNode) 'focusNode': Param(slot.focusNodeField),
              if (!slot.needsFocusNode) 'canRequestFocus': const Lit('false'),
              if (!slot.needsFocusNode) 'skipTraversal': const Lit('true'),
              'onFocusChange': focusSetter(slot),
              'child': x.named['child']!,
            },
          );
        }
        final writes = pointerWrites[before];
        if (writes == null) return x;
        final named = {...x.named};
        for (final e in writes.entries) {
          if (!reads.contains(e.value)) named.remove(e.key);
        }
        if (named.length == x.named.length) return x;
        final option = x.name == 'MouseRegion' ? 'opaque' : 'behavior';
        if (named.keys.every((key) => key == 'child' || key == option) &&
            (named[option] == null || !touches(named[option]!, d.subst))) {
          return named['child']!;
        }
        return x.rebuild(named: named);
      }

      d.body = rewriteTree(
        d.body,
        (_) => null,
        protected: Set<X>.identity()..addAll(d.subst.keys),
        onCopyRef: _inheritRefOrigin,
        after: stripDeadWrappers,
      );
      d.localStates
        ..clear()
        ..addAll(nextSlots);
    }

    // Hygiene for local disclosure fields: drop completely unused fields and
    // mark read-only (never-assigned) disclosure fields `final` so generated
    // StatefulWidgets never emit `prefer_final_fields` / `unused_field` infos.
    for (final d in _defs) {
      if (d.localDisclosures.isEmpty) continue;
      final bodyText = StringBuffer();
      final seenD = Set<X>.identity();
      void collectAllText(X x) {
        if (d.subst[x] case final mapped?) {
          collectAllText(mapped);
          return;
        }
        if (!seenD.add(x)) return;
        switch (x) {
          case Param p:
            bodyText
              ..write(' ')
              ..write(p.name);
          case Lit l:
            bodyText
              ..write(' ')
              ..write(l.code);
          case Call c when c is! Sel:
            bodyText
              ..write(' ')
              ..write(c.name);
            c.forEachChild(collectAllText);
          case Then t:
            bodyText
              ..write(' ')
              ..write(t.suffix);
            t.forEachChild(collectAllText);
          case Cond c:
            bodyText
              ..write(' ')
              ..write(c.test);
            c.forEachChild(collectAllText);
          default:
            x.forEachChild(collectAllText);
        }
      }

      collectAllText(d.body);
      final code = stripDartStringsAndComments(bodyText.toString());
      final kept = <_LocalDisclosureSlot>[];
      for (final dis in d.localDisclosures) {
        final esc = RegExp.escape(dis.fieldName);
        final used = RegExp('\\b$esc\\b').hasMatch(code);
        if (!used) continue;
        final written = RegExp('\\b$esc\\s*(?:=(?!=)|\\+\\+|--)').hasMatch(code);
        dis.isFinal = !written;
        kept.add(dis);
      }
      if (kept.length != d.localDisclosures.length) {
        final wouldBecomeStateless = kept.isEmpty && d.localStates.isEmpty && d.localGroups.isEmpty;
        if (!(wouldBecomeStateless && d.params.isNotEmpty && RegExp(r'\bwidget\.').hasMatch(code))) {
          d.localDisclosures
            ..clear()
            ..addAll(kept);
        }
      }
    }
  }

  /// Unifies equivalence groups (`>= 2`) of 0-param post-state `_Def` widgets
  /// whose lowered bodies became structurally compatible after pure-states
  /// lowering, hover/press collapse, and degenerate-`Sel` pruning — including
  /// defs with identical `localStates` structure — parameterizing differences
  /// in `String`, `int` slot, `ValueNotifier<bool>`, `Color`, `TextStyle`,
  /// `Decoration`, `EdgeInsets`, `double`, `VoidCallback`, and `Widget` slots
  /// (`<= 6` params), strictly gated by exact symbolic expansion verification.
  void _unifyPostStateDefs() {
    final cleanup = !options.keys && !options.referenceOnly;
    if (_defs.length < 2 || _tree == null) {
      if (cleanup) _fuseContainersFinal();
      return;
    }
    // Materialization erases the members' substitution maps. Verify them
    // while the input bindings are still available as evidence.
    if (_defs.any((d) => unreachableKeys(d.body, d.subst.keys).isNotEmpty)) return;
    final plan = _UnifyPlan(this);
    final scopePfx = _screenScopeClass == null ? null : '${_screenScopeClass!}.of(context).';
    final defNameSet = {for (final d in _defs) d.name};

    X unwrap(X x) {
      var cur = x;
      while (cur is Ref) {
        cur = cur.call ?? cur.body;
      }
      return cur;
    }

    // Track defs called at a site where a lifted parameter cannot read
    // the screen scope, including a closure shadowing context.
    final unsafeScopeCall = <String>{};
    final seenCalls = <(X, bool)>{};
    void scanCalls(X x, {required bool canReadScope}) {
      if (!seenCalls.add((x, canReadScope))) return;
      switch (x) {
        case Call c when c is! Sel:
          if (!canReadScope) unsafeScopeCall.add(c.name);
          c.forEachChild((child) => scanCalls(child, canReadScope: canReadScope));
        case Fn f:
          final shadowsCtx = RegExp(r'\bcontext\b').hasMatch(f.params);
          scanCalls(f.body, canReadScope: canReadScope && !shadowsCtx);
        case ForX f:
          if (f.data != null) scanCalls(f.data!, canReadScope: false);
          scanCalls(f.body, canReadScope: canReadScope);
        default:
          x.forEachChild((child) => scanCalls(child, canReadScope: canReadScope));
      }
    }

    for (final (root, canReadScope) in plan.roots) {
      scanCalls(root, canReadScope: canReadScope);
    }

    String localStateSig(_Def d) {
      final b = StringBuffer();
      for (final s in d.localStates) {
        b
          ..write('S(')
          ..write(s.suffix)
          ..write(':')
          ..write(s.hover ? 1 : 0)
          ..write(s.press ? 1 : 0)
          ..write(s.focus ? 1 : 0)
          ..write(s.focusVisible ? 1 : 0)
          ..write(s.focusWithin ? 1 : 0)
          ..write(':')
          ..write(s.toggleAtom ?? '')
          ..write(':')
          ..write(s.toggleAltAtom ?? '')
          ..write(')');
      }
      for (final dis in d.localDisclosures) {
        b
          ..write('D(')
          ..write(dis.fieldName)
          ..write(':')
          ..write(dis.isLate ? 1 : 0)
          ..write(')');
      }
      return b.toString();
    }

    Set<String> calledDefNames(X root) {
      final out = <String>{};
      walkTree(root, (x) {
        if (x is Call && defNameSet.contains(x.name)) out.add(x.name);
        return true;
      });
      return out;
    }

    const doubleNamedArgs = {
      'width',
      'height',
      'minWidth',
      'maxWidth',
      'minHeight',
      'maxHeight',
      'left',
      'top',
      'right',
      'bottom',
      'spacing',
      'runSpacing',
      'opacity',
      'fontSize',
      'letterSpacing',
      'wordSpacing',
      'radius',
      'blurRadius',
      'spreadRadius',
      'strokeWidth',
      'thickness',
      'sigma',
      'angle',
      'scale',
      'scaleX',
      'scaleY',
      'widthFactor',
      'heightFactor',
      'aspectRatio',
      'grow',
      'shrink',
      'x',
      'y',
      'dx',
      'dy',
      'horizontal',
      'vertical',
      'indent',
      'endIndent',
      'elevation',
    };

    const nonWidgetCallNames = {
      'TableRow',
      'TextSpan',
      'WidgetSpan',
      'InlineText',
      'InlineBox',
      'InlineAtom',
      'InlineBreak',
      'InlineFont',
      'FaceMetrics',
      'BoxDecoration',
      'LayeredDecoration',
      'GradientBand',
      'InnerShadow',
      'OuterShadow',
      'DashedBorder',
      'DashedBorder.fromBorderSide',
      'MiteredBorder',
      'BoxShadow',
      'Shadow',
      'Border',
      'Border.all',
      'Border.fromBorderSide',
      'BorderSide',
      'BorderRadius',
      'BorderRadius.all',
      'BorderRadius.circular',
      'BorderRadius.only',
      'Radius.circular',
      'Radius.elliptical',
      'EdgeInsets.all',
      'EdgeInsets.symmetric',
      'EdgeInsets.only',
      'EdgeInsets.fromLTRB',
      'EdgeInsetsDirectional.only',
      'EdgeInsetsDirectional.fromSTEB',
      'TextStyle',
      'StrutStyle',
      'Color',
      'Color.fromARGB',
      'Color.fromRGBO',
      'ColorFilter.matrix',
      'ColorFilter.mode',
      'ImageFilter.blur',
      'ImageFilter.compose',
      'Offset',
      'Size',
      'Alignment',
      'BoxConstraints',
      'BoxConstraints.tightFor',
      'LinearGradient',
      'RadialGradient',
      'SweepGradient',
      'GradientRotation',
      'GradientAngle',
      'GradientAngle.toward',
      'GradientStripe',
      'GradientStripe.toward',
      'GradientOval',
      'LengthStopsGradient',
      'LengthStopsRadialGradient',
      'Duration',
      'Cubic',
      'FontFeature',
      'FontVariation',
      'DecorationImage',
      'SvgTheme',
      'Matrix4',
      'ClipPoint',
      'PolygonClip',
      'InsetClip',
      'RoundInsetClip',
      'TrackSize',
      'AutoEdges',
      'HtmlRequest',
      'HtmlRequest.link',
      'HtmlRequest.form',
      'Key',
      'ValueKey',
      'Listenable.merge',
      'FocusNode',
      'ValueNotifier',
      'FixedColumnWidth',
      'FlexColumnWidth',
      'FractionColumnWidth',
      'IntrinsicColumnWidth',
      'TextDecoration.combine',
    };

    const widgetChildrenParents = {'Row', 'Column', 'Stack', 'Flex', 'Wrap', 'FlexLine', 'Tracks', 'TableRow'};

    ({String type, bool nullable})? slotSpec(String callName, String argName) {
      final base = callName.contains('<') ? callName.substring(0, callName.indexOf('<')) : callName;
      switch ((base, argName)) {
        case ('ColoredBox', 'color'):
          return (type: 'Color', nullable: false);
        case (
          'BoxDecoration' || 'TextStyle' || 'BorderSide' || 'BoxShadow' || 'Shadow' || 'Container' || 'Icon' || 'Divider' || 'SvgTheme',
          'color' || 'backgroundColor' || 'decorationColor',
        ):
          return (type: 'Color', nullable: true);
        case ('DefaultTextStyle' || 'HtmlTextInput' || 'HtmlSelectValue', 'style'):
          return (type: 'TextStyle', nullable: false);
        case ('Text' || 'Text.rich' || 'TextSpan' || 'DefaultTextStyle.merge' || 'InlineText' || 'InlineBox' || 'InlineFlow' || 'LineBox', 'style'):
          return (type: 'TextStyle', nullable: true);
        case ('DecoratedBox' || 'AnimatedDecoratedBox', 'decoration'):
          return (type: 'Decoration', nullable: false);
        case ('Container' || 'AnimatedContainer' || 'TableRow' || 'InlineBox', 'decoration' || 'foregroundDecoration'):
          return (type: 'Decoration', nullable: true);
        case ('Padding' || 'AnimatedPadding', 'padding'):
          return (type: 'EdgeInsets', nullable: false);
        case ('Container' || 'AnimatedContainer', 'padding' || 'margin'):
          return (type: 'EdgeInsets', nullable: true);
        case ('FlexCell' || 'TrackCell' || 'Sticky', 'margin'):
          return (type: 'EdgeInsets', nullable: false);
        case ('Inset' || 'InnerShadow', 'insets' || 'inset'):
          return (type: 'EdgeInsets', nullable: base == 'InnerShadow');
        case ('TapAction', 'onTap'):
          return (type: 'VoidCallback', nullable: false);
        case ('GestureDetector' || 'InkWell', 'onTap' || 'onDoubleTap' || 'onLongPress'):
          return (type: 'VoidCallback', nullable: true);
        case ('AnimatedContainer' || 'AnimatedDecoratedBox' || 'AnimatedOpacity' || 'AnimatedPadding' || 'AnimatedTranslate' || 'AnimatedRotate', 'onEnd'):
          return (type: 'VoidCallback', nullable: true);
        default:
          if (doubleNamedArgs.contains(argName)) {
            final nullable = const {
              'width',
              'height',
              'left',
              'top',
              'right',
              'bottom',
              'fontSize',
              'letterSpacing',
              'wordSpacing',
              'widthFactor',
              'heightFactor',
              'indent',
              'endIndent',
              'elevation',
            }.contains(argName);
            return (type: 'double', nullable: nullable);
          }
          return null;
      }
    }

    bool isPosDoubleSlot(String callName, int idx) => switch (callName) {
      'Offset' || 'Size' || 'Radius.elliptical' => idx == 0 || idx == 1,
      'Radius.circular' || 'EdgeInsets.all' => idx == 0,
      'EdgeInsets.fromLTRB' || 'EdgeInsetsDirectional.fromSTEB' => idx >= 0 && idx <= 3,
      _ => false,
    };

    bool isColorExpr(X x) => switch (x) {
      Tok t => isColorExpr(t.value),
      Lit l =>
        l.code.startsWith('Color(') ||
            l.code.startsWith('Colors.') ||
            l.code.startsWith('colors.') ||
            l.code.startsWith('AppColors.') ||
            l.code == 'null',
      Call c when c.name == 'Color' || c.name == 'Color.fromARGB' || c.name == 'Color.fromRGBO' => true,
      Call c when c.name == darkScheme && c.pos.length == 2 => c.pos.every(isColorExpr),
      Call c when c.name == paletteColorCall && c.pos.length >= 3 => isColorExpr(c.pos[1]) && isColorExpr(c.pos[2]),
      Sel s => isColorExpr(s.on) && isColorExpr(s.off),
      Pick p => p.runs.isNotEmpty && p.runs.every((r) => isColorExpr(r.$2)),
      _ => false,
    };

    bool isTextStyleExpr(X x) => switch (x) {
      Tok t => isTextStyleExpr(t.value),
      Lit l => l.code == 'null',
      Call c when c.name == 'TextStyle' => true,
      Call c when c.name == darkScheme && c.pos.length == 2 => c.pos.every(isTextStyleExpr),
      Sel s => isTextStyleExpr(s.on) && isTextStyleExpr(s.off),
      Pick p => p.runs.isNotEmpty && p.runs.every((r) => isTextStyleExpr(r.$2)),
      _ => false,
    };

    bool isDecorationExpr(X x) => switch (x) {
      Tok t => isDecorationExpr(t.value),
      Lit l => l.code == 'null',
      Call c
          when const {'BoxDecoration', 'LayeredDecoration', 'GradientBand', 'InnerShadow', 'OuterShadow'}.contains(
            c.name,
          ) =>
        true,
      Call c when c.name == darkScheme && c.pos.length == 2 => c.pos.every(isDecorationExpr),
      Sel s => isDecorationExpr(s.on) && isDecorationExpr(s.off),
      Pick p => p.runs.isNotEmpty && p.runs.every((r) => isDecorationExpr(r.$2)),
      _ => false,
    };

    bool isEdgeInsetsExpr(X x) => switch (x) {
      Tok t => isEdgeInsetsExpr(t.value),
      Lit l => l.code == 'EdgeInsets.zero' || l.code == 'null',
      Call c when c.name.startsWith('EdgeInsets.') => true,
      Call c when c.name == darkScheme && c.pos.length == 2 => c.pos.every(isEdgeInsetsExpr),
      Sel s => isEdgeInsetsExpr(s.on) && isEdgeInsetsExpr(s.off),
      Pick p => p.runs.isNotEmpty && p.runs.every((r) => isEdgeInsetsExpr(r.$2)),
      _ => false,
    };

    bool isVoidCallbackExpr(X x) => switch (x) {
      Lit l => l.code == 'null' || RegExp(r'^\(\s*\)\s*(?:=>|\{)').hasMatch(l.code.trim()),
      Fn f => f.params.trim().isEmpty,
      _ => false,
    };

    bool isWidgetExpr(X x) {
      final u = unwrap(x);
      return switch (u) {
        Named nm => isWidgetExpr(nm.inner),
        Sel s => isWidgetExpr(s.on) && isWidgetExpr(s.off),
        Pick p => p.runs.isNotEmpty && p.runs.every((r) => isWidgetExpr(r.$2)),
        Call c => () {
          if (c.name.isEmpty ||
              c.name == darkScheme ||
              c.name == paletteColorCall ||
              nonWidgetCallNames.contains(c.name) ||
              c.name.startsWith('context.') ||
              c.name.startsWith('styles.') ||
              c.name.startsWith('math.') ||
              c.name.startsWith('CssStates.') ||
              c.name.startsWith('HtmlRequestScope.') ||
              c.name.startsWith('RouteScope.') ||
              c.name.startsWith('pictures') ||
              c.name == _skClassName) {
            return false;
          }
          if (defNameSet.contains(c.name) ||
              const {'_Interact', '_FocusWithin', '_FocusState', '_LocalHoverRegion', '_LocalPressRegion'}.contains(
                c.name,
              )) {
            return true;
          }
          final first = c.name.codeUnitAt(0);
          return first >= 65 && first <= 90;
        }(),
        _ => false,
      };
    }

    bool canLiftExpr(X root, Set<String> boundHere, {required bool allowContext}) {
      var safe = true;
      void checkIdentCode(String code) {
        if (!safe) return;
        final stripped = stripDartStringsAndComments(code);
        if (stripped.contains('setState') || stripped.contains('widget.') || stripped.contains(_skClassName)) {
          safe = false;
          return;
        }
        if (!allowContext &&
            (RegExp(r'\b(?:context|MediaQuery|colors|styles)\b').hasMatch(stripped) ||
                stripped.contains(darkScheme) ||
                stripped.contains(paletteColorCall))) {
          safe = false;
          return;
        }
        for (final id in dartCodeReferencedIdentifiers(stripped)) {
          if (boundHere.contains(id)) {
            safe = false;
            return;
          }
        }
      }

      walkTree(root, (x) {
        if (!safe) return false;
        switch (x) {
          case Tap _ || ForX _:
            safe = false;
            return false;
          case Lit l:
            if (l.stringValue == null) checkIdentCode(l.code);
          case Param p:
            checkIdentCode(p.name);
          case Tok t:
            if (!allowContext && t.screenVars != null && t.cssVar != null && t.screenVars!.themedColors.containsKey(t.cssVar)) {
              safe = false;
              return false;
            }
          case Call c when c is! Sel:
            if (!allowContext && (c.name == darkScheme || c.name == paletteColorCall || c.name.startsWith('context.'))) {
              safe = false;
              return false;
            }
            if (c.name == _skClassName || c.name.startsWith('widget.') || c.name == 'setState') {
              safe = false;
              return false;
            }
            checkIdentCode(c.name);
          case Fn f:
            final inner = {...boundHere}..removeAll(_fnParamIdentifiers(f.params));
            if (!canLiftExpr(f.body, inner, allowContext: allowContext)) safe = false;
            return false;
          case Then t:
            checkIdentCode(t.suffix);
          case Pick _:
            if (!allowContext) {
              safe = false;
              return false;
            }
          case Cond c:
            checkIdentCode(c.test);
          default:
        }
        return safe;
      });
      return safe;
    }

    const maxUnifyParams = 6;
    final intSlotRx = RegExp(
      r'^(.+\.value\s*(?:==|=)\s*)(-?\d+)((?:;\s*(?:return null;\s*\}\)\}|\}?))?)$',
      dotAll: true,
    );

    // Symbolically substitutes each parameter back with member `m`'s value to
    // verify exact AST equivalence (Expansion Oracle) before committing.
    X reconstructForMember(X root, int m, List<_UnifyParam> params, {required bool isStateful}) {
      final paramByRef = <String, X>{};
      final inlineReps = <(RegExp, String)>[];
      for (final p in params) {
        final ref = isStateful ? 'widget.${p.name}' : p.name;
        paramByRef[ref] = p.vals[m];
        if (p.inlineCode) {
          inlineReps.add((RegExp('\\b${RegExp.escape(ref)}\\b'), p.vals[m].render(false)));
        }
      }

      String replInline(String s) {
        var out = s;
        for (final (rx, to) in inlineReps) {
          out = out.replaceAll(rx, to);
        }
        return out;
      }

      X walk(X x) => switch (x) {
        Param p when paramByRef.containsKey(p.name) => paramByRef[p.name]!,
        Param p => inlineReps.isEmpty ? p : Param(replInline(p.name)),
        Lit l => inlineReps.isEmpty || l.stringValue != null ? l : Lit(replInline(l.code), k: l.k),
        Ref r => r.call != null ? walk(r.call!) : walk(r.body),
        Call c when c is! Sel => () {
          final pos = [for (final p in c.pos) walk(p)];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final v = walk(e.value);
            // Omit `null` introduced only by an optional nullable param whose
            // member originally omitted the named argument.
            if (e.value is Param && paramByRef.containsKey((e.value as Param).name) && v is Lit && v.code == 'null') {
              continue;
            }
            named[e.key] = v;
          }
          return c.rebuild(pos: pos, named: named);
        }(),
        Then t => Then(walk(t.target), inlineReps.isEmpty ? t.suffix : replInline(t.suffix)),
        Pick p => () {
          final coalesced = <(int, X)>[];
          String? prevK;
          for (final (w, v) in p.runs) {
            final nv = walk(v);
            final nk = _exprKey(nv);
            if (coalesced.isEmpty || nk != prevK) {
              coalesced.add((w, nv));
              prevK = nk;
            }
          }
          return coalesced.length == 1 ? coalesced.single.$2 : Pick(coalesced, p.tokens);
        }(),
        Cond c => c.withParts(
          inlineReps.isEmpty ? c.testExpr : replInline(c.test),
          walk(c.item),
          disjointTags: c.disjointTags,
          emitterOwned: c.emitterOwned,
        ),
        _ => x.mapChildren(walk),
      };

      return walk(root);
    }

    _UnifyGroup? tryUnifyGroup(List<_Def> members) {
      final d1 = members.first;
      final isStateful = d1.isStateful;
      final hasDisc = d1.localDisclosures.length == 1;
      final anyUnsafeScope = members.any((m) => unsafeScopeCall.contains(m.name));
      final reserved = <String>{
        ...Emitter._reservedParams,
        for (final m in members) ..._lexicalBinders(m.body),
        for (final (pn, _) in d1.params) pn,
        'state',
        'width',
        'colors',
        'theme',
        'widget',
        'context',
        for (final s in d1.localStates) ...s.fieldNames,
        for (final dis in d1.localDisclosures) dis.fieldName,
      };
      final baseBound = <String>{
        for (final (pn, _) in d1.params) pn,
        for (final s in d1.localStates) ...s.fieldNames,
        for (final dis in d1.localDisclosures) dis.fieldName,
      };
      final effectiveMaxParams = Emitter._widgets(d1.body) >= 18 ? 10 : maxUnifyParams;
      final maxNewParams = d1.params.isEmpty
          ? effectiveMaxParams
          : math.min(5, effectiveMaxParams - d1.params.length);
      if (maxNewParams <= 0) return null;

      final usedNames = Set<String>.from(reserved);
      String? claimParam(String base) {
        if (!RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(base)) return null;
        for (var i = 0; i <= 26; i++) {
          final name = i == 0 ? base : '$base${Emitter._alphaSuffix(i)}';
          if (!tokens.isTaken(name) && usedNames.add(name)) return name;
        }
        return null;
      }

      String? initParamName;
      List<String>? initExprs;
      if (hasDisc) {
        final exprs = [for (final m in members) m.localDisclosures.single.initialExpr];
        if (exprs.toSet().length > 1) {
          if (exprs.every((e) => e == 'true' || e == 'false')) {
            initParamName = claimParam('initialOpen');
            if (initParamName == null) return null;
            initExprs = exprs;
          } else {
            return null;
          }
        }
      }

      final seriesMap = <String, _UnifyParam>{};
      final paramList = <_UnifyParam>[];
      final paramCap = maxUnifyParams - (initParamName != null ? 1 : 0);
      var widgetParamCount = 0;
      var ok = true;

      String? getOrAddParam(String type, String baseRole, List<X> vals, {bool inlineCode = false}) {
        final key = '$type|${vals.map(_exprKey).join('\u001F')}';
        if (seriesMap[key] case final hit?) return hit.name;
        if (paramList.length >= paramCap) {
          ok = false;
          return null;
        }
        final pName = claimParam(baseRole);
        if (pName == null) {
          ok = false;
          return null;
        }
        final rec = (name: pName, type: type, vals: vals, inlineCode: inlineCode);
        seriesMap[key] = rec;
        paramList.add(rec);
        return pName;
      }

      String? diffCodeExprN(List<String> codes) {
        if (codes.every((c) => c == codes.first)) return codes.first;
        // 1) Integer index in `...Index.value = k` or `...Index.value == k`.
        final matches = [for (final c in codes) intSlotRx.firstMatch(c.trim())];
        if (matches.every((m) => m != null)) {
          final m0 = matches.first!;
          if (matches.every((m) => m![1] == m0[1] && m[3] == m0[3])) {
            final vals = [for (final m in matches) Lit(m![2]!)];
            final p = getOrAddParam('int', 'index', vals, inlineCode: true);
            if (p == null) return null;
            final ref = isStateful ? 'widget.$p' : p;
            return '${m0[1]!}$ref${m0[3]!}';
          }
        }
        // 2) `ValueNotifier<bool>` controller field difference.
        if (scopePfx != null && !anyUnsafeScope && codes.every((c) => c.contains(scopePfx))) {
          final fieldRx = RegExp('${RegExp.escape(scopePfx)}([A-Za-z_][A-Za-z0-9_]*)\\b');
          final allMs = [for (final c in codes) fieldRx.allMatches(c).toList()];
          if (allMs.every((ms) => ms.length == 1)) {
            final fields = [for (final ms in allMs) ms.single[1]!];
            if (fields.every(_controllerBoolNotifierFields.contains)) {
              final before0 = codes.first.substring(0, allMs.first.single.start);
              final after0 = codes.first.substring(allMs.first.single.end);
              var sameFrame = true;
              for (var idx = 1; idx < codes.length; idx++) {
                if (codes[idx].substring(0, allMs[idx].single.start) != before0 ||
                    codes[idx].substring(allMs[idx].single.end) != after0) {
                  sameFrame = false;
                  break;
                }
              }
              if (sameFrame) {
                final vals = [for (final f in fields) Lit('$scopePfx$f', k: false)];
                final p = getOrAddParam('ValueNotifier<bool>', 'focusVisible', vals, inlineCode: true);
                if (p == null) return null;
                final ref = isStateful ? 'widget.$p' : p;
                return '$before0$ref$after0';
              }
            }
          }
        }
        return null;
      }

      X? tryLiftTyped(
        List<X> nodes,
        String roleHint,
        Set<String> boundHere, {
        String? expectedType,
        bool expectedNullable = false,
        bool allowWidget = false,
        required int depth,
      }) {
        final hasNull = nodes.any((n) => n is Lit && n.code == 'null');
        if (hasNull && !expectedNullable) return null;
        final suffix = hasNull ? '?' : '';

        if (expectedType == 'double' &&
            nodes.every((n) => (n is Lit && n.code == 'null') || ((n is Lit || n is Tok) && Emitter._staticNum(n) != null)) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('double$suffix', roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (expectedType == 'Color' &&
            nodes.every(isColorExpr) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('Color$suffix', roleHint == 'text' ? 'color' : roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (expectedType == 'TextStyle' &&
            nodes.every(isTextStyleExpr) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('TextStyle$suffix', roleHint == 'text' ? 'style' : roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (expectedType == 'Decoration' &&
            nodes.every(isDecorationExpr) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('Decoration$suffix', roleHint == 'text' ? 'decoration' : roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (expectedType == 'EdgeInsets' &&
            nodes.every(isEdgeInsetsExpr) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('EdgeInsets$suffix', roleHint == 'text' ? 'padding' : roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (expectedType == 'VoidCallback' &&
            nodes.every(isVoidCallbackExpr) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('VoidCallback$suffix', roleHint == 'text' ? 'onTap' : roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (allowWidget &&
            !hasNull &&
            depth > 0 &&
            widgetParamCount < 2 &&
            nodes.every(isWidgetExpr) &&
            nodes.every((n) => canLiftExpr(n, boundHere, allowContext: !anyUnsafeScope))) {
          final p = getOrAddParam('Widget', roleHint == 'text' ? 'child' : roleHint, nodes);
          if (p == null) return null;
          widgetParamCount++;
          return Param(isStateful ? 'widget.$p' : p);
        }
        return null;
      }

      X? au(
        List<X> rawNodes,
        String roleHint,
        Set<String> boundHere, {
        String? expectedType,
        bool expectedNullable = false,
        bool allowWidget = false,
        int depth = 0,
      }) {
        if (!ok) return null;
        final nodes = [for (final n in rawNodes) unwrap(n)];
        final k0 = _exprKey(nodes.first);
        if (nodes.skip(1).every((n) => _exprKey(n) == k0)) return nodes.first;

        // 1) Pure string literals (or top-level const SVG string identifiers).
        if (nodes.every((n) => n is Lit && n.stringValue != null)) {
          final p = getOrAddParam('String', roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }
        if (expectedType == 'String' &&
            nodes.every(
              (n) =>
                  n is Lit &&
                  (n.stringValue != null || RegExp(r'^_svg\d+$').hasMatch(n.code.trim())),
            )) {
          final p = getOrAddParam('String', roleHint, nodes);
          if (p == null) return null;
          return Param(isStateful ? 'widget.$p' : p);
        }

        // 2) Numeric literals in a double slot.
        if (expectedType == 'double' &&
            nodes.every((n) => (n is Lit && n.code == 'null') || ((n is Lit || n is Tok) && Emitter._staticNum(n) != null))) {
          final lifted = tryLiftTyped(
            nodes,
            roleHint,
            boundHere,
            expectedType: expectedType,
            expectedNullable: expectedNullable,
            depth: depth,
          );
          if (lifted != null) return lifted;
        }

        // 3) Code-diff on Lit or Param (int index slot or ValueNotifier<bool>).
        if (nodes.every((n) => n is Lit)) {
          final codeDiff = diffCodeExprN([for (final n in nodes) (n as Lit).code]);
          if (codeDiff != null) return Lit(codeDiff, k: false);
        } else if (nodes.every((n) => n is Param)) {
          final codeDiff = diffCodeExprN([for (final n in nodes) (n as Param).name]);
          if (codeDiff != null) return Param(codeDiff);
        }

        // Snapshot param state so we can fall back cleanly to lifting a whole
        // typed value/widget expression when deep structural recursion fails.
        final savedParamLen = paramList.length;
        final savedSeries = Map<String, _UnifyParam>.of(seriesMap);
        final savedUsed = Set<String>.of(usedNames);
        final savedWidgetCount = widgetParamCount;
        void restoreSnap() {
          ok = true;
          paramList.length = savedParamLen;
          seriesMap
            ..clear()
            ..addAll(savedSeries);
          usedNames
            ..clear()
            ..addAll(savedUsed);
          widgetParamCount = savedWidgetCount;
        }

        X? deep;
        final first = nodes.first;
        if (first is Sel && nodes.every((n) => n is Sel && n.renames.isEmpty)) {
          final sels = [for (final n in nodes) n as Sel];
          final nf = au([for (final s in sels) s.flag], 'flag', boundHere, depth: depth + 1);
          final no = au(
            [for (final s in sels) s.on],
            roleHint,
            boundHere,
            expectedType: expectedType,
            expectedNullable: expectedNullable,
            allowWidget: allowWidget,
            depth: depth + 1,
          );
          final noff = au(
            [for (final s in sels) s.off],
            roleHint,
            boundHere,
            expectedType: expectedType,
            expectedNullable: expectedNullable,
            allowWidget: allowWidget,
            depth: depth + 1,
          );
          if (ok && nf != null && no != null && noff != null) {
            deep = Sel(first.attr, nf, no, noff);
          }
        } else if (first is Call &&
            first.name != paletteColorCall &&
            nodes.every(
              (n) =>
                  n is Call &&
                  n.name == first.name &&
                  n.hostCall == first.hostCall &&
                  n.pos.length == first.pos.length,
            )) {
          final calls = [for (final n in nodes) n as Call];
          final allKeys = <String>{for (final c in calls) ...c.named.keys};
          var keysCompatible = true;
          for (final k in allKeys) {
            if (calls.any((c) => !c.named.containsKey(k))) {
              final spec = slotSpec(first.name, k);
              if (spec == null || !spec.nullable) {
                keysCompatible = false;
                break;
              }
            }
          }
          if (keysCompatible) {
            final pos = <X>[];
            for (var k = 0; k < first.pos.length; k++) {
              final isDbl = isPosDoubleSlot(first.name, k);
              final isSvgStr = first.name == 'SvgPicture.string' && k == 0;
              final m = au(
                [for (final c in calls) c.pos[k]],
                first.name == 'Text' ? 'text' : (isSvgStr ? 'svg' : roleHint),
                boundHere,
                expectedType: isDbl ? 'double' : (isSvgStr ? 'String' : null),
                depth: depth + 1,
              );
              if (!ok || m == null) {
                ok = false;
                break;
              }
              pos.add(m);
            }
            if (ok) {
              final named = <String, X>{};
              for (final k in allKeys) {
                final spec = slotSpec(first.name, k);
                final isChildWidget =
                    k == 'child' || (k == 'children' && widgetChildrenParents.contains(first.name));
                final vals = [for (final c in calls) c.named[k] ?? const Lit('null')];
                final m = au(
                  vals,
                  _RepeatLoops._isLegalRecordField(k) ? k : roleHint,
                  boundHere,
                  expectedType: spec?.type,
                  expectedNullable: spec?.nullable ?? false,
                  allowWidget: isChildWidget,
                  depth: depth + 1,
                );
                if (!ok || m == null) {
                  ok = false;
                  break;
                }
                named[k] = m;
              }
              if (ok) {
                final allConst = calls.every((c) => c.ctorConst);
                deep = first.rebuild(pos: pos, named: named, ctorConst: allConst);
              }
            }
          } else {
            ok = false;
          }
        } else if (first is TypedListX &&
            nodes.every((n) => n is TypedListX && n.elementType == first.elementType && n.items.length == first.items.length)) {
          final lists = [for (final n in nodes) n as TypedListX];
          final items = <X>[];
          for (var k = 0; k < first.items.length; k++) {
            final m = au(
              [for (final l in lists) l.items[k]],
              roleHint,
              boundHere,
              allowWidget: allowWidget || first.elementType == 'Widget',
              depth: depth + 1,
            );
            if (!ok || m == null) {
              ok = false;
              break;
            }
            items.add(m);
          }
          if (ok) deep = TypedListX(first.elementType, items);
        } else if (first is ListX &&
            first is! MapX &&
            first is! TypedListX &&
            nodes.every((n) => n is ListX && n is! MapX && n is! TypedListX && n.items.length == first.items.length)) {
          final lists = [for (final n in nodes) n as ListX];
          final items = <X>[];
          for (var k = 0; k < first.items.length; k++) {
            final m = au(
              [for (final l in lists) l.items[k]],
              roleHint,
              boundHere,
              allowWidget: allowWidget,
              depth: depth + 1,
            );
            if (!ok || m == null) {
              ok = false;
              break;
            }
            items.add(m);
          }
          if (ok) deep = ListX(items);
        } else if (first is Named && nodes.every((n) => n is Named && n.name == first.name)) {
          final m = au(
            [for (final n in nodes) (n as Named).inner],
            roleHint,
            boundHere,
            expectedType: expectedType,
            expectedNullable: expectedNullable,
            allowWidget: allowWidget,
            depth: depth,
          );
          if (ok && m != null) deep = Named(first.name, m);
        } else if (first is Fn && nodes.every((n) => n is Fn && n.params == first.params)) {
          final nextBound = {...boundHere, ..._fnParamIdentifiers(first.params)};
          final m = au(
            [for (final n in nodes) (n as Fn).body],
            roleHint,
            nextBound,
            allowWidget: first.params.contains('context'),
            depth: depth + 1,
          );
          if (ok && m != null) deep = Fn(first.params, m);
        } else if (first is Then && nodes.every((n) => n is Then && n.suffix == first.suffix)) {
          final m = au([for (final n in nodes) (n as Then).target], roleHint, boundHere, depth: depth + 1);
          if (ok && m != null) deep = Then(m, first.suffix);
        } else if (first is Cond && nodes.every((n) => n is Cond)) {
          final conds = [for (final n in nodes) n as Cond];
          final testDiff = diffCodeExprN([for (final c in conds) c.test]);
          if (testDiff != null) {
            final m = au([for (final c in conds) c.item], roleHint, boundHere, allowWidget: allowWidget, depth: depth + 1);
            if (ok && m != null) {
              deep = Cond(testDiff, m, emitterOwned: conds.every((c) => c.emitterOwned));
            }
          } else {
            ok = false;
          }
        } else if (nodes.any((n) => n is Pick)) {
          final bps = <int>{0};
          Tokens? pickTokens;
          for (final n in nodes) {
            if (n is Pick) {
              pickTokens ??= n.tokens;
              for (final (bp, _) in n.runs) {
                bps.add(bp);
              }
            }
          }
          final sortedBps = bps.toList()..sort();
          if (pickTokens != null && sortedBps.length <= 6) {
            X pickAt(X node, int bp) {
              if (node is! Pick) return node;
              var chosen = node.runs.first.$2;
              for (final (start, val) in node.runs) {
                if (start <= bp) chosen = val;
              }
              return chosen;
            }

            final runs = <(int, X)>[];
            for (final bp in sortedBps) {
              final m = au(
                [for (final n in nodes) pickAt(n, bp)],
                roleHint,
                boundHere,
                expectedType: expectedType,
                expectedNullable: expectedNullable,
                allowWidget: allowWidget,
                depth: depth + 1,
              );
              if (!ok || m == null) {
                ok = false;
                break;
              }
              runs.add((bp, m));
            }
            if (ok && runs.isNotEmpty) {
              deep = runs.length == 1 ? runs.single.$2 : Pick(runs, pickTokens);
            }
          } else {
            ok = false;
          }
        } else if (first is ForX &&
            nodes.every(
              (n) =>
                  n is ForX &&
                  n.binder == first.binder &&
                  n.indexBinder == first.indexBinder &&
                  n.count == first.count &&
                  n.countExpr == first.countExpr &&
                  (n.data == null) == (first.data == null),
            )) {
          final fors = [for (final n in nodes) n as ForX];
          X? nextData;
          if (first.data != null) {
            final dataNodes = [for (final f in fors) unwrap(f.data!)];
            final dk0 = _exprKey(dataNodes.first);
            if (dataNodes.skip(1).every((d) => _exprKey(d) == dk0)) {
              nextData = dataNodes.first;
            } else {
              final declByName = {for (final dd in plan.data) dd.name: dd};
              final decls = [
                for (final d in dataNodes)
                  if (d is Lit) declByName[d.code.trim()] else null,
              ];
              if (decls.every((dd) => dd != null && dd.elementType == decls.first!.elementType)) {
                final elemType = decls.first!.elementType;
                final p = getOrAddParam('List<$elemType>', 'items', dataNodes);
                if (p != null) nextData = Param(isStateful ? 'widget.$p' : p);
              } else {
                ok = false;
              }
            }
          }
          if (ok) {
            final nextBound = {
              ...boundHere,
              if (first.binder.isNotEmpty) first.binder,
              if (first.indexBinder != null && first.indexBinder!.isNotEmpty) first.indexBinder!,
            };
            final nb = au(
              [for (final f in fors) f.body],
              roleHint,
              nextBound,
              allowWidget: allowWidget,
              depth: depth + 1,
            );
            if (ok && nb != null) {
              deep = first.withParts(nextData, nb);
            }
          }
        } else {
          ok = false;
        }

        if (ok && deep != null) return deep;

        // Structural recursion failed: restore snapshot and try lifting as a
        // clean typed parameter (`Color`, `TextStyle`, `Decoration`,
        // `EdgeInsets`, `double`, `VoidCallback`, or `Widget`).
        restoreSnap();
        final lifted = tryLiftTyped(
          nodes,
          roleHint,
          boundHere,
          expectedType: expectedType,
          expectedNullable: expectedNullable,
          allowWidget: allowWidget,
          depth: depth,
        );
        if (lifted != null) return lifted;
        ok = false;
        return null;
      }

      final matBodies = [
        for (final m in members) m.subst.isEmpty ? m.body : _substCopy(m.body, m.subst, onCopyRef: plan.copyRef),
      ];
      final unifiedBody = au(matBodies, 'text', baseBound);
      if (!ok || unifiedBody == null || paramList.length > maxNewParams) return null;

      // Reject obscure merges where lifted Widget slots dominate the skeleton.
      if (widgetParamCount > 0) {
        final skelWidgets = Emitter._widgets(unifiedBody);
        final avgWidgets =
            matBodies.fold<int>(0, (acc, b) => acc + Emitter._widgets(b)) / members.length;
        final minSkel = members.length >= 3 ? 2 : 4;
        if (skelWidgets < minSkel || skelWidgets * 2 < avgWidgets) return null;
      }

      // Expansion Oracle gate: every member must expand identically to its
      // pre-unification AST under exact parameter substitution.
      final defMap = {for (final d in plan.survivors) d.name: d};
      final declMap = {for (final dd in plan.data) dd.name: dd.items};
      final toneMap = {for (final (nm, rec) in plan.tones) nm: rec};
      for (var m = 0; m < members.length; m++) {
        final reconstructed = reconstructForMember(unifiedBody, m, paramList, isStateful: isStateful);
        final gotKey = _wholeTreeKey(reconstructed, defs: defMap, dataDecls: declMap, toneDecls: toneMap);
        final expKey = _wholeTreeKey(matBodies[m], defs: defMap, dataDecls: declMap, toneDecls: toneMap);
        if (gotKey != expKey) return null;
      }

      return (
        members: members,
        unifiedBody: unifiedBody,
        params: paramList,
        initParamName: initParamName,
        initExprs: initExprs,
        isStateful: isStateful,
      );
    }

    bool sameParams(List<(String, String)> a, List<(String, String)> b) {
      if (a.length != b.length) return false;
      for (var k = 0; k < a.length; k++) {
        if (a[k].$1 != b[k].$1 || a[k].$2 != b[k].$2) return false;
      }
      return true;
    }

    String? authoredCompName(_Def d) {
      final names = <String>{
        for (final n in d.sources)
          if (n.component?.name case final cn? when cn.isNotEmpty) cn,
      };
      return names.length == 1 ? names.single : null;
    }

    for (var i = 0; i < plan.defs.length; i++) {
      final d1 = plan.defs[i];
      if (plan.removed.contains(d1.name)) continue;
      if (d1.params.length > 7 ||
          (d1.params.isNotEmpty && (d1.isStateful || d1.recordFields.isNotEmpty)) ||
          d1.owners.isNotEmpty ||
          d1.silent.isNotEmpty ||
          d1.localGroups.isNotEmpty ||
          d1.localDisclosures.length > 1 ||
          (d1.localDisclosures.isNotEmpty && d1.sources.length > 1) ||
          (d1.localStates.isNotEmpty && d1.sources.length > 1)) {
        continue;
      }
      if (Emitter._widgets(d1.body) < 2) continue;
      final sig1 = localStateSig(d1);
      final comp1 = authoredCompName(d1);
      final calls1 = calledDefNames(d1.body);
      final candidates = <_Def>[];
      for (var j = i + 1; j < plan.defs.length; j++) {
        final d2 = plan.defs[j];
        if (plan.removed.contains(d2.name)) continue;
        if (!sameParams(d1.params, d2.params) ||
            (d2.params.isNotEmpty && (d2.isStateful || d2.recordFields.isNotEmpty)) ||
            d2.owners.isNotEmpty ||
            d2.silent.isNotEmpty ||
            d2.localGroups.isNotEmpty ||
            d2.localDisclosures.length != d1.localDisclosures.length ||
            (d2.localDisclosures.isNotEmpty && d2.sources.length > 1) ||
            (d2.localStates.isNotEmpty && d2.sources.length > 1)) {
          continue;
        }
        if (localStateSig(d2) != sig1) continue;
        final comp2 = authoredCompName(d2);
        if (d1.params.isNotEmpty && comp1 != null && comp2 != null && comp1 != comp2) continue;
        if (calls1.contains(d2.name) || calledDefNames(d2.body).contains(d1.name)) continue;
        candidates.add(d2);
      }
      if (candidates.isEmpty) continue;

      // Greedily grow the maximal compatible equivalence group around `d1`.
      var matched = <_Def>[d1];
      _UnifyGroup? bestPlan;
      final matchedNames = <String>{d1.name};
      final matchedCalls = Set<String>.of(calls1);
      for (final cand in candidates) {
        final candCalls = calledDefNames(cand.body);
        if (matchedCalls.contains(cand.name) || candCalls.any(matchedNames.contains)) continue;
        final trial = tryUnifyGroup([...matched, cand]);
        if (trial != null) {
          matched = trial.members;
          bestPlan = trial;
          matchedNames.add(cand.name);
          matchedCalls.addAll(candCalls);
        }
      }
      if (bestPlan == null || bestPlan.members.length < 2) continue;

      // Require >= 8 widgets for 2-member groups so tiny pairs aren't merged noisily.
      if (bestPlan.members.length == 2 && Emitter._widgets(d1.body) < 8) continue;

      if (!plan.stage(bestPlan)) return;
    }

    if (plan.removed.isNotEmpty && !plan.publish()) return;
    // Cleanup is independent of unification. Do not let it change the
    // input tree, bindings or origin tables on a rejected transaction.
    if (cleanup) _fuseContainersFinal();
    // Re-run single-use tiny wrapper inlining after `Sel` pruning and post-state
    // unification (both of which can drop helper defs down to a single call site).
    final beforeInlineCount = _defs.length;
    _inlineTrivialSingleUseDefs();
    if (_defs.length != beforeInlineCount && cleanup) {
      _fuseContainersFinal();
    }
  }
}

typedef _UnifyParam = ({String name, String type, List<X> vals, bool inlineCode});
typedef _UnifyGroup = ({
  List<_Def> members,
  X unifiedBody,
  List<_UnifyParam> params,
  String? initParamName,
  List<String>? initExprs,
  bool isStateful,
});

/// Private working graph for the whole pass. Later groups see earlier
/// rewrites, but even a late rejection leaves all emitter roots untouched.
final class _UnifyPlan {
  _UnifyPlan(this.emitter)
    : tree = emitter._tree!,
      defs = [
        for (final d in emitter._defs)
          d._projectTemplate(const {})
            ..acceptKey = d.acceptKey
            ..localStates.addAll(d.localStates)
            ..localGroups.addAll(d.localGroups)
            ..localDisclosures.addAll(d.localDisclosures),
      ],
      animations = emitter._animWidgetDefs,
      data = emitter._dataDecls,
      tones = emitter._toneDecls;

  final Emitter emitter;
  X tree;
  final List<_Def> defs;
  List<_AnimWidgetDef> animations;
  List<_DataDecl> data;
  List<(String, RecordX)> tones;
  final removed = <String>{};
  final _reserved = <String>{};
  final _origins = Map<Ref, Node>.identity();

  Iterable<_Def> get survivors => defs.where((d) => !removed.contains(d.name));

  // Keep census and validation on the same roots. The boolean says whether
  // a lifted argument can read the screen scope at this use.
  Iterable<(X, bool)> get roots sync* {
    yield (tree, false);
    for (final d in survivors) {
      yield (d.body, true);
      for (final value in d.subst.values) {
        yield (value, true);
      }
    }
    for (final ad in animations) {
      yield (ad.builderBody, true);
      for (final track in ad.tracks) {
        yield (track.base, false);
        for (final value in track.values) {
          yield (value, false);
        }
      }
    }
    for (final dd in data) {
      for (final row in dd.items) {
        yield (row, false);
      }
    }
    for (final (_, record) in tones) {
      yield (record, false);
    }
  }

  void copyRef(Ref before, Ref after) {
    if ((_origins[before] ?? emitter._refNode[before]) case final node?) _origins[after] = node;
  }

  bool stage(_UnifyGroup group) {
    final first = group.members.first;
    final declared = {for (final (name, _) in first.params) name};
    final required = {
      for (final (name, type) in first.params)
        if (!type.endsWith('?')) name,
    };
    if (group.members.any((d) => d.acceptKey)) {
      declared.add('key');
      first.acceptKey = true;
    }
    final additions = [
      if (group.initParamName case final name?) (name, 'bool'),
      for (final p in group.params) (p.name, p.type),
    ];
    _reserved.addAll(additions.map((p) => p.$1));
    final arguments = <String, Map<String, X>>{};
    for (final (i, member) in group.members.indexed) {
      arguments[member.name] = {
        if (group.isStateful) 'key': Call(emitter._skClassName, pos: [Lit.string('u_${member.name}')]),
        if (group.initParamName case final name?) name: Lit(group.initExprs![i]),
        for (final p in group.params)
          if (!(p.type.endsWith('?') && p.vals[i] is Lit && (p.vals[i] as Lit).code == 'null')) p.name: p.vals[i],
      };
    }

    first.params.addAll(additions);
    first.acceptKey |= group.isStateful;
    first.subst.clear();
    first.body = group.unifiedBody;
    if (group.initParamName case final name?) {
      final slot = first.localDisclosures.single;
      first.localDisclosures[0] = _LocalDisclosureSlot(slot.fieldName, 'widget.$name', isLate: true)
        ..isFinal = slot.isFinal;
    }
    removed.addAll(group.members.skip(1).map((m) => m.name));

    var valid = true;
    bool memberCall(X node) => node is Call && arguments.containsKey(node.name);
    X rewriteCalls(X root, [Map<X, X> subst = const {}]) => rewriteTree(
      root,
      (node) {
        if (!subst.containsKey(node)) return null;
        // A binding is opaque. Rebuilding it would change its identity,
        // leaving it alone could retain a call with the obsolete schema.
        if (anyInTree(node, memberCall)) valid = false;
        return node;
      },
      onCopyRef: copyRef,
      after: (_, node) {
        if (node is! Call) return node;
        final args = arguments[node.name];
        if (args == null) return node;
        if (node.pos.isNotEmpty ||
            !node.named.keys.every(declared.contains) ||
            !required.every(node.named.containsKey) ||
            args.keys.any(node.named.containsKey)) {
          valid = false;
          return node;
        }
        return Call(first.name, named: {...node.named, ...args}, ctorConst: node.ctorConst, hostCall: node.hostCall)
          ..why = node.why
          ..sourceNode = node.sourceNode;
      },
    );

    tree = rewriteCalls(tree);
    for (final d in survivors) {
      final body = rewriteCalls(d.body, d.subst);
      if (unreachableKeys(body, d.subst.keys).isNotEmpty) return false;
      d.body = body;
      d.subst.updateAll((_, value) => rewriteCalls(value));
    }
    animations = [for (final ad in animations) _rewriteAnimation(ad, rewriteCalls)];
    data = [
      for (final dd in data)
        _DataDecl(dd.name, dd.elementType, [for (final item in dd.items) rewriteCalls(item)], dd.params, dd.sources),
    ];
    tones = [for (final (name, row) in tones) (name, rewriteCalls(row) as RecordX)];
    return valid;
  }

  _AnimWidgetDef _rewriteAnimation(_AnimWidgetDef ad, X Function(X) rewrite) =>
      _AnimWidgetDef(
          cls: ad.cls,
          stateCls: ad.stateCls,
          spec: ad.spec,
          hasDynamicPause: ad.hasDynamicPause,
          hasChild: ad.hasChild,
          usesBuilder: ad.usesBuilder,
          builderBody: rewrite(ad.builderBody),
          tracks: [
            for (final t in ad.tracks)
              (
                field: t.field,
                offsets: t.offsets,
                curves: t.curves,
                base: rewrite(t.base),
                values: t.values.map(rewrite).toList(),
              ),
          ],
        )
        ..sources.addAll(ad.sources)
        ..hasDurationParam = ad.hasDurationParam
        ..hasDelayParam = ad.hasDelayParam;

  bool publish() {
    final liveOrigins = Map<Ref, Node>.identity();
    final seen = Set<X>.identity();
    for (final (root, _) in roots) {
      if (anyInTree(root, (node) {
        if (node is Ref) {
          if (_origins[node] case final origin?) liveOrigins[node] = origin;
        }
        return node is Call && removed.contains(node.name);
      }, skip: (node) => !seen.add(node))) {
        return false;
      }
    }
    // Only non-fallible publication remains. No rewriting, binding checks,
    // name allocation or calls to definition setters below this boundary.
    emitter._tree = tree;
    emitter._defs
      ..clear()
      ..addAll(survivors);
    emitter._animWidgetDefs
      ..clear()
      ..addAll(animations);
    emitter._dataDecls
      ..clear()
      ..addAll(data);
    emitter._toneDecls
      ..clear()
      ..addAll(tones);
    emitter._refNode.addAll(liveOrigins);
    _reserved.forEach(emitter.tokens.reserve);
    return true;
  }
}

/// Isolate one post-state pass on a synthetic graph, before later passes can
/// remove definitions, change identities or hide a lost binding.
final class PostStateGraphForTest {
  PostStateGraphForTest(
    Page page,
    X tree, {
    List<IrDef> defs = const [],
    Map<Ref, Node> origins = const {},
    Options options = const Options(),
  }) : emitter = Emitter(page, Tokens(), options: options) {
    emitter._tree = tree;
    emitter._refNode.addAll(origins);
    for (final d in defs) {
      emitter._defs.add(_Def(d.name, d.params, d.body, Map.identity()..addAll(d.subst), d.silent, owners: d.owners));
    }
  }

  final Emitter emitter;
  X get tree => emitter._tree!;
  Node? originOf(Ref ref) => emitter._refNode[ref];
  int get originCount => emitter._refNode.length;

  void addData(String name, String type, List<X> rows) {
    emitter._dataDecls.add(_DataDecl(name, type, rows, const [], const []));
  }

  void addTone(String name, RecordX row) => emitter._toneDecls.add((name, row));
  Map<String, RecordX> get tones => Map.fromEntries(emitter._toneDecls.map((t) => MapEntry(t.$1, t.$2)));

  void addAnimation(String name, X body) {
    emitter._animWidgetDefs.add(
      _AnimWidgetDef(
        cls: name,
        stateCls: '${name}State',
        spec: _AnimSpec(
          animKey: name,
          source: emitter.page.root,
          ownerName: name,
          ms: 200,
          delay: 0,
          iterations: 1,
          direction: 'normal',
          fill: 'none',
          curve: 'Curves.linear',
          pausedAtRest: false,
          pauseKeys: const [],
          resumeKeys: const [],
        ),
        hasDynamicPause: false,
        hasChild: false,
        builderBody: body,
        tracks: const [],
      ),
    );
  }

  Map<String, X> get animationBodies => {for (final ad in emitter._animWidgetDefs) ad.cls: ad.builderBody};

  void addHoverState(String name) {
    emitter._defs
        .singleWhere((d) => d.name == name)
        .localStates
        .add(
          _LocalStateSlot(suffix: '', hover: true, press: false, focus: false, focusVisible: false, focusWithin: false),
        );
  }

  IrDef definition(String name) {
    final d = emitter._defs.singleWhere((d) => d.name == name);
    return IrDef(
      name,
      d.body,
      params: d.params,
      fields: [for (final slot in d.localStates) ...slot.fields],
      subst: d.subst,
      silent: d.silent,
      owners: d.owners,
    );
  }

  void scopeStates() {
    emitter._usesStates = true;
    emitter._scopeStates();
  }

  X paintBackdrop(Node node) => emitter._paintBackdrop(node, (2, null), null);
  X settleBackdrop(Node node, X body) => emitter._settleBackdrop(node, body)!;
  void keyBoundaries() => emitter._keyDynamicStatefulBoundaries();
  void tidy() => emitter._tidy();
  void fuseContainers() => emitter._fuseContainersFinal();
  void inlineDefs() => emitter._inlineTrivialSingleUseDefs();
  void unifyDefs() => emitter._unifyPostStateDefs();
  void optimizeSelParams() => emitter._optimizeSelDefParams();
  X unsized({X? width, X? height}) => emitter._unsized(tree, width: width, height: height);
  void prune() => emitter._pruneDegenerateSelsAndDeadLocalStates();
  void simplifyDeadLoops() => emitter._simplifyDeadLoops();
  void factorDark() => emitter._factorDarkStateBranches();
}
