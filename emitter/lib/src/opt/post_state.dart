part of '../emitter.dart';

/// Post-state optimizations: hover/press collapse, dark factoring, def inlining and pruning.
extension _PostStateOpt on Emitter {
  /// Consolidates pure hover/press/focus/focus-visible/focus-within local
  /// [StatefulWidget] slots (from both `_lowerLocalStatefulWidgets` and
  /// `_eliminateCssStates`) into shared `_Interact`, `_FocusWithin`, and
  /// `_FocusState` helpers when >= 2 widgets use them.
  void _collapseHoverPressWidgets() {
    final hpFieldRx = RegExp(r'^_(?:hovered|pressed|focusWithin|focused|focusVisible)(?:[A-Z][a-z]*|\d+)?$');
    final setterRx = RegExp(
      r'^\(_\)\s*=>\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*(true|false)\)$',
    );
    final trackedEnterRx = RegExp(
      r'^\(event\)\s*\{\s*if\s*\(mounted\s*&&\s*(_(?:hoverDevices|pressPointers)(?:[A-Z][a-z]*|\d+)?)\.add\(event\.(?:device|pointer)\)\s*&&\s*\1\.length\s*==\s*1\)\s*\{\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*true\);\s*\}\s*\}$',
    );
    final trackedExitRx = RegExp(
      r'^\(event\)\s*\{\s*if\s*\((_(?:hoverDevices|pressPointers)(?:[A-Z][a-z]*|\d+)?)\.remove\(event\.(?:device|pointer)\)\s*&&\s*\1\.isEmpty\s*&&\s*mounted\)\s*\{\s*setState\(\(\)\s*=>\s*(_(?:hovered|pressed)(?:[A-Z][a-z]*|\d+)?)\s*=\s*false\);\s*\}\s*\}$',
    );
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

    String? exactSetterField(X? fn, Set<String> pool, bool expected) {
      if (fn == null) return null;
      final code = fn.render(false).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (setterRx.firstMatch(code) case final m?) {
        final field = m[1]!;
        if ((m[2] == 'true') == expected && pool.contains(field)) return field;
      }
      if ((expected ? trackedEnterRx : trackedExitRx).firstMatch(code) case final m?) {
        final field = m[2]!;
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

    bool mentionsField(X x, RegExp rx) {
      switch (x) {
        case Lit l:
          return rx.hasMatch(l.code);
        case Param p:
          return rx.hasMatch(p.name);
        case Ref r:
          return mentionsField(r.call ?? r.body, rx);
        case Sel s:
          return mentionsField(s.flag, rx) || mentionsField(s.on, rx) || mentionsField(s.off, rx);
        case Call c:
          return rx.hasMatch(c.name) ||
              c.pos.any((e) => mentionsField(e, rx)) ||
              c.named.values.any((e) => mentionsField(e, rx));
        case ListX l:
          return l.items.any((e) => mentionsField(e, rx));
        case Named nm:
          return mentionsField(nm.inner, rx);
        case Fn f:
          return mentionsField(f.body, rx);
        case Then t:
          return mentionsField(t.target, rx) || rx.hasMatch(t.suffix);
        case Pick p:
          return p.runs.any((r) => mentionsField(r.$2, rx));
        case Cond c:
          return rx.hasMatch(c.test) || mentionsField(c.item, rx);
        case ForX f:
          return (f.data != null && mentionsField(f.data!, rx)) || mentionsField(f.body, rx);
        case RecordX r:
          return r.fields.any((f) => mentionsField(f.$2, rx));
        case Tap _ || Tok _:
          return false;
      }
    }

    Ref cloneRef(Ref r, {X? body, Call? call}) => Ref(
      body ?? r.body,
      hint: r.hint,
      forced: r.forced,
      name: r.name,
      id: r.id,
      extractable: r.extractable,
      pinned: r.pinned,
      paintBoundary: r.paintBoundary,
    )..call = call ?? r.call;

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

      switch (x) {
        case Lit l:
          final r = ren(l.code);
          return r == l.code ? l : Lit(r, k: l.k);
        case Param p:
          final r = ren(p.name);
          return r == p.name ? p : Param(r);
        case Ref r:
          if (r.call != null) {
            final nc = renameRegex(r.call!, replacements, protected) as Call;
            return identical(nc, r.call) ? r : cloneRef(r, call: nc);
          } else {
            final nb = renameRegex(r.body, replacements, protected);
            return identical(nb, r.body) ? r : cloneRef(r, body: nb);
          }
        case Sel s:
          final nf = renameRegex(s.flag, replacements, protected);
          final no = renameRegex(s.on, replacements, protected);
          final noff = renameRegex(s.off, replacements, protected);
          if (identical(nf, s.flag) && identical(no, s.on) && identical(noff, s.off)) return s;
          return Sel(s.attr, nf, no, noff, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final newName = ren(c.name);
          if (newName != c.name) diff = true;
          final pos = [
            for (final p in c.pos)
              () {
                final np = renameRegex(p, replacements, protected);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = renameRegex(e.value, replacements, protected);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          if (!diff) return c;
          if (newName == c.name) return c.rebuild(pos: pos, named: named);
          return Call(newName, pos: pos, named: named, ctorConst: c.ctorConst, hostCall: c.hostCall)
            ..why = c.why
            ..sourceNode = c.sourceNode;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = renameRegex(i, replacements, protected);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = renameRegex(nm.inner, replacements, protected);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = renameRegex(f.body, replacements, protected);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = renameRegex(t.target, replacements, protected);
          final ns = ren(t.suffix);
          return identical(nt, t.target) && ns == t.suffix ? t : Then(nt, ns);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = renameRegex(v, replacements, protected);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final nt = ren(c.test);
          final ni = renameRegex(c.item, replacements, protected);
          return nt == c.test && identical(ni, c.item)
              ? c
              : c.withParts(nt, ni, disjointTags: c.disjointTags, emitterOwned: c.emitterOwned);
        case ForX f:
          final nd = f.data == null ? null : renameRegex(f.data!, replacements, protected);
          final nb = renameRegex(f.body, replacements, protected);
          if (identical(nd, f.data) && identical(nb, f.body)) return f;
          return f.withParts(nd, nb);
        case RecordX r:
          var diff = false;
          final fields = [
            for (final (k, v) in r.fields)
              () {
                final nv = renameRegex(v, replacements, protected);
                if (!identical(nv, v)) diff = true;
                return (k, nv);
              }(),
          ];
          return diff ? RecordX(fields) : r;
        case Tap _ || Tok _:
          return x;
      }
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
              final hf = exactSetterField(c.named['onEnter'], hoverFields, true);
              if (hf != null && exactSetterField(c.named['onExit'], hoverFields, false) == hf) return hf;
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
              final pf = exactSetterField(c.named['onPointerDown'], pressFields, true);
              if (pf != null &&
                  exactSetterField(c.named['onPointerUp'], pressFields, false) == pf &&
                  (c.named['onPointerCancel'] == null ||
                      exactSetterField(c.named['onPointerCancel'], pressFields, false) == pf)) {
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
        switch (x) {
          case Ref r:
            if (r.call != null) return r;
            final nb = rewrite(r.body);
            return identical(nb, r.body) ? r : cloneRef(r, body: nb);
          case Sel sel:
            final no = rewrite(sel.on), noff = rewrite(sel.off);
            return identical(no, sel.on) && identical(noff, sel.off)
                ? sel
                : Sel(sel.attr, sel.flag, no, noff, renames: sel.renames, otherOn: sel.otherOn);
          case Call c:
            var diff = false;
            final pos = [
              for (final p in c.pos)
                () {
                  final np = rewrite(p);
                  if (!identical(np, p)) diff = true;
                  return np;
                }(),
            ];
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final nv = rewrite(e.value);
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            return diff ? c.rebuild(pos: pos, named: named) : c;
          case ListX l:
            var diff = false;
            final items = [
              for (final i in l.items)
                () {
                  final ni = rewrite(i);
                  if (!identical(ni, i)) diff = true;
                  return ni;
                }(),
            ];
            return diff ? l.rebuild(items) : l;
          case Pick p:
            var diff = false;
            final runs = [
              for (final (bp, v) in p.runs)
                () {
                  final nv = rewrite(v);
                  if (!identical(nv, v)) diff = true;
                  return (bp, nv);
                }(),
            ];
            return diff ? Pick(runs, p.tokens) : p;
          case Cond c:
            final ni = rewrite(c.item);
            return identical(ni, c.item) ? c : c.withItem(ni);
          case Fn f:
            final nb = rewrite(f.body);
            return identical(nb, f.body) ? f : Fn(f.params, nb);
          case Named nm:
            final ni = rewrite(nm.inner);
            return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case Lit _ || Param _ || Tap _ || Tok _ || Then _ || ForX _ || RecordX _:
            return x;
        }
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
    final protected = Set<X>.identity();
    for (final d in _defs) {
      protected.addAll(d.subst.keys);
    }

    String stripOuterParens(String s) {
      var cur = s.trim();
      while (cur.startsWith('(') && cur.endsWith(')')) {
        var depth = 0, wraps = true;
        for (var i = 0; i < cur.length; i++) {
          final ch = cur[i];
          if (ch == '(') {
            depth++;
          } else if (ch == ')') {
            depth--;
            if (depth == 0 && i < cur.length - 1) {
              wraps = false;
              break;
            }
          }
        }
        if (!wraps) break;
        cur = cur.substring(1, cur.length - 1).trim();
      }
      return cur;
    }

    String? flagCode(X flag, Map<X, X> subst, {required bool isStateful}) {
      final eff = subst[flag] ?? flag;
      return switch (eff) {
        Param p => isStateful && subst.containsKey(flag) ? 'widget.${p.name}' : p.name,
        Lit l => l.code,
        _ => null,
      };
    }

    X walk(X x, Map<X, X> subst, {required bool isStateful}) {
      if (protected.contains(x)) return x;
      switch (x) {
        case Sel s when s.renames.isEmpty && !s.otherOn && flagCode(s.flag, subst, isStateful: isStateful) != null:
          final branches = <(String attr, X flagNode, String cond, X val)>[];
          X cur = s;
          while (cur is Sel && !protected.contains(cur) && cur.renames.isEmpty && !cur.otherOn) {
            final fc = flagCode(cur.flag, subst, isStateful: isStateful);
            if (fc == null) break;
            branches.add((cur.attr, cur.flag, fc, walk(cur.on, subst, isStateful: isStateful)));
            cur = cur.off;
          }
          var base = walk(cur, subst, isStateful: isStateful);
          var changed = false;
          var factored = true;
          while (factored) {
            factored = false;
            for (var i = 0; i < branches.length && !factored; i++) {
              final maxK = (branches.length - i) ~/ 2;
              for (var k = maxK; k >= 1; k--) {
                var match = true;
                for (var r = 0; r < k; r++) {
                  final stripped = _PureStates._stripDarkConjunct(branches[i + r].$3);
                  if (stripped == null || stripOuterParens(stripped) != stripOuterParens(branches[i + k + r].$3)) {
                    match = false;
                    break;
                  }
                }
                if (!match) continue;
                for (var r = 0; r < k; r++) {
                  final attr = branches[i + k + r].$1;
                  final baseFlag = branches[i + k + r].$2;
                  final baseCond = branches[i + k + r].$3;
                  final darkVal = branches[i + r].$4;
                  final lightVal = branches[i + k + r].$4;
                  branches[i + r] = (attr, baseFlag, baseCond, _dark(lightVal, darkVal));
                }
                branches.removeRange(i + k, i + 2 * k);
                factored = true;
                changed = true;
                break;
              }
            }
          }
          if (branches.isNotEmpty && stripOuterParens(branches.last.$3) == darkScheme) {
            base = _dark(base, branches.removeLast().$4);
            changed = true;
          }
          if (!changed) {
            final no = walk(s.on, subst, isStateful: isStateful), noff = walk(s.off, subst, isStateful: isStateful);
            return identical(no, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, s.flag, no, noff, renames: s.renames, otherOn: s.otherOn);
          }
          var out = base;
          for (var i = branches.length - 1; i >= 0; i--) {
            final (attr, flagNode, _, val) = branches[i];
            out = Sel(attr, flagNode, val, out);
          }
          return out;
        case Sel s:
          final no = walk(s.on, subst, isStateful: isStateful), noff = walk(s.off, subst, isStateful: isStateful);
          return identical(no, s.on) && identical(noff, s.off)
              ? s
              : Sel(s.attr, s.flag, no, noff, renames: s.renames, otherOn: s.otherOn);
        case Call c:
          var diff = false;
          final pos = [
            for (final p in c.pos)
              () {
                final np = walk(p, subst, isStateful: isStateful);
                if (!identical(np, p)) diff = true;
                return np;
              }(),
          ];
          final named = <String, X>{};
          for (final e in c.named.entries) {
            final nv = walk(e.value, subst, isStateful: isStateful);
            if (!identical(nv, e.value)) diff = true;
            named[e.key] = nv;
          }
          return diff ? c.rebuild(pos: pos, named: named) : c;
        case ListX l:
          var diff = false;
          final items = [
            for (final i in l.items)
              () {
                final ni = walk(i, subst, isStateful: isStateful);
                if (!identical(ni, i)) diff = true;
                return ni;
              }(),
          ];
          return diff ? l.rebuild(items) : l;
        case Named nm:
          final ni = walk(nm.inner, subst, isStateful: isStateful);
          return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
        case Fn f:
          final nb = walk(f.body, subst, isStateful: isStateful);
          return identical(nb, f.body) ? f : Fn(f.params, nb);
        case Then t:
          final nt = walk(t.target, subst, isStateful: isStateful);
          return identical(nt, t.target) ? t : Then(nt, t.suffix);
        case Pick p:
          var diff = false;
          final runs = [
            for (final (bp, v) in p.runs)
              () {
                final nv = walk(v, subst, isStateful: isStateful);
                if (!identical(nv, v)) diff = true;
                return (bp, nv);
              }(),
          ];
          return diff ? Pick(runs, p.tokens) : p;
        case Cond c:
          final ni = walk(c.item, subst, isStateful: isStateful);
          return identical(ni, c.item) ? c : c.withItem(ni);
        case Ref r:
          if (r.call == null) r.body = walk(r.body, subst, isStateful: isStateful);
          return r;
        default:
          return x;
      }
    }

    if (_tree != null) _tree = walk(_tree!, const {}, isStateful: false);
    for (final d in _defs) {
      d.body = walk(d.body, d.subst, isStateful: d.isStateful);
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

    // Prune any stale `d.subst` entries referencing parameters already dropped
    // from `d.params` (e.g. by pure-state pruning) so inlining an inner widget
    // can never re-expose an undefined parameter identifier.
    for (final d in _defs) {
      if (d.subst.isEmpty) continue;
      final liveParams = {for (final p in d.params) p.$1};
      d.subst.removeWhere((_, v) {
        final root = switch (v) {
          Param p => p.name.split('.').first,
          Then(target: Param p) => p.name.split('.').first,
          _ => null,
        };
        return root != null && !liveParams.contains(root);
      });
    }

    var changed = true;
    while (changed) {
      changed = false;
      final defNameSet = {for (final d in _defs) d.name};
      final useCount = <String, int>{};
      final sharedSameScopeDefs = <String>{};
      final usedInRoot = <String>{};
      final singleCall = <String, Call>{};
      final singleCallOwner = <String, _Def?>{};
      final singleCallKnown = <String, Map<String, bool>>{};
      final singleCallShadowed = <String, Set<String>>{};
      final singleCallInClosure = <String, bool>{};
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
        final seenInScope = <Fn?, Set<X>>{};
        void walk(
          X x, {
          bool inLoop = false,
          Fn? scope,
          Map<String, bool> known = const {},
          Set<String> shadowed = const {},
          bool inClosure = false,
        }) {
          final scopeSet = seenInScope.putIfAbsent(scope, Set<X>.identity);
          if (!inLoop && !scopeSet.add(x)) {
            if (x is Ref && x.call != null && defNameSet.contains(x.call!.name)) {
              sharedSameScopeDefs.add(x.call!.name);
            }
            return;
          }
          switch (x) {
            case Ref r:
              walk(
                r.call ?? r.body,
                inLoop: inLoop,
                scope: scope,
                known: known,
                shadowed: shadowed,
                inClosure: inClosure,
              );
            case Sel s:
              walk(s.flag, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              var onKnown = known;
              var offKnown = known;
              if (s.renames.isEmpty) {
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
                  singleCall[c.name] = c;
                  singleCallOwner[c.name] = owner;
                  singleCallKnown[c.name] = known;
                  singleCallShadowed[c.name] = shadowed;
                  singleCallInClosure[c.name] = inClosure;
                }
                if (inRoot) usedInRoot.add(c.name);
              }
              for (final p in c.pos) {
                walk(p, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
              for (final v in c.named.values) {
                walk(v, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
            case ListX l:
              for (final i in l.items) {
                walk(i, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
            case Named nm:
              walk(nm.inner, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
            case Fn f:
              final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
              walk(f.body, inLoop: inLoop, scope: f, known: nextKnown, shadowed: nextShadowed, inClosure: true);
            case Then t:
              walk(t.target, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
            case Pick p:
              for (final (_, v) in p.runs) {
                walk(v, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
            case Cond c:
              walk(c.item, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
            case ForX f:
              if (f.data != null) {
                walk(f.data!, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
              final nextShadowed = {
                ...shadowed,
                if (f.binder.isNotEmpty && f.binder != '_') f.binder,
                if (f.indexBinder != null && f.indexBinder!.isNotEmpty && f.indexBinder != '_') f.indexBinder!,
              };
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: inClosure);
              walk(f.body, inLoop: true, scope: scope, known: nextKnown, shadowed: nextShadowed, inClosure: inClosure);
            case RecordX r:
              for (final (_, v) in r.fields) {
                walk(v, inLoop: inLoop, scope: scope, known: known, shadowed: shadowed, inClosure: inClosure);
              }
            case Lit _ || Param _ || Tap _ || Tok _:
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
      // Count calls inside hoisted `_dataDecls` and `_toneDecls` as multi-use
      // (`inLoop: true`) so inlining never removes a `_Def` still referenced by
      // a `const` data table.
      void countDataRefs(X x, Set<X> seen) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            countDataRefs(r.call ?? r.body, seen);
          case Sel s:
            countDataRefs(s.flag, seen);
            countDataRefs(s.on, seen);
            countDataRefs(s.off, seen);
          case Call c:
            if (defNameSet.contains(c.name)) {
              useCount[c.name] = (useCount[c.name] ?? 0) + 2;
              usedInRoot.add(c.name);
            }
            for (final p in c.pos) {
              countDataRefs(p, seen);
            }
            for (final v in c.named.values) {
              countDataRefs(v, seen);
            }
          case ListX l:
            for (final it in l.items) {
              countDataRefs(it, seen);
            }
          case RecordX r:
            for (final (_, v) in r.fields) {
              countDataRefs(v, seen);
            }
          case Named nm:
            countDataRefs(nm.inner, seen);
          case Fn f:
            countDataRefs(f.body, seen);
          case Then t:
            countDataRefs(t.target, seen);
          case Pick p:
            for (final (_, v) in p.runs) {
              countDataRefs(v, seen);
            }
          case Cond c:
            countDataRefs(c.item, seen);
          case ForX f:
            if (f.data != null) countDataRefs(f.data!, seen);
            countDataRefs(f.body, seen);
          case Tok t:
            countDataRefs(t.value, seen);
          case Lit _ || Param _ || Tap _:
        }
      }

      for (final dd in _dataDecls) {
        for (final item in dd.items) {
          countDataRefs(item, Set<X>.identity());
        }
      }
      for (final (_, rec) in _toneDecls) {
        countDataRefs(rec, Set<X>.identity());
      }

      X? resolveParamPath(String path, Call call) {
        final parts = path.split('.');
        var cur = call.named[parts.first];
        if (cur == null) return null;
        for (var idx = 1; idx < parts.length; idx++) {
          if (cur is! RecordX) return null;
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
            Call c when isValueCall(c.name) =>
              c.named.length <= 2 && c.pos.length <= 4 ? 1 : 1 + c.named.length,
            Call c =>
              1 +
                  c.pos.fold<int>(0, (acc, p) => acc + walkEst(p)) +
                  c.named.entries.fold<int>(
                    0,
                    (acc, e) => acc + (e.key == 'child' || e.key == 'children' || e.key == 'builder' ? walkEst(e.value) : 1),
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

      final toInline = <String, _Def>{};
      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty) continue;
        final isTinyParameterless =
            d.params.isEmpty &&
            d.subst.isEmpty &&
            !hasExplicitComponentBoundary(d) &&
            estAstLines(d.body) <= 28;
        if (d.silent.isNotEmpty && !isTinyParameterless) continue;
        if (options.sourceShapeOnly && d.recordFields.isNotEmpty && d.sources.any(_hasSourceName)) continue;
        if (d.params.any((p) => p.$2 == 'bool')) continue;
        if (useCount[d.name] != 1) continue;
        final callSite = singleCall[d.name];
        if (callSite == null) continue;
        if (d.params.isNotEmpty) {
          if (callSite.pos.isNotEmpty ||
              !d.params.every((p) => p.$2.endsWith('?') || callSite.named.containsKey(p.$1))) {
            continue;
          }
        }
        final owner = singleCallOwner[d.name];
        final ownerRoot = owner == null ? _tree! : owner.body;
        if (isTinyParameterless && _buildDepth(ownerRoot) + _buildDepth(d.body) > 38) continue;
        final ownerSubst = owner?.subst ?? const <X, X>{};
        final ownerSilent = owner?.silent ?? const <X>{};
        final ownerOwners = owner?.owners ?? const <String, String>{};
        final ownerTypes = _defParamPathTypes(owner);
        final isShared = sharedSameScopeDefs.contains(d.name);
        final initKnown = isShared ? const <String, bool>{} : (singleCallKnown[d.name] ?? const <String, bool>{});
        final initShadowed = isShared ? const <String>{} : (singleCallShadowed[d.name] ?? const <String>{});
        final initInClosure = isShared ? true : (singleCallInClosure[d.name] ?? false);

        final paramNames = {for (final p in d.params) p.$1};
        final paramRx = paramNames.isEmpty ? null : RegExp('\\b(?:${paramNames.map(RegExp.escape).join('|')})\\b');
        final substParamUseCount = <String, int>{};
        final substResolvedByPath = <String, List<X>>{};
        final isRecordForward = d.recordFields.isNotEmpty && owner != null;
        final maxWidgets = isRecordForward ? 36 : (isTinyParameterless ? 28 : (d.doc == null ? 24 : 18));
        var widgetCalls = 0;
        var ok = true;
        var usesStateScope = false;
        final seenByCtx = <String, Set<X>>{};
        final countedWidgets = Set<X>.identity();

        String ctxKey(Map<String, bool> known, Set<String> shadowed, bool inClosure) {
          if (known.isEmpty && shadowed.isEmpty) return inClosure ? '1' : '0';
          final ks = known.keys.toList()..sort();
          final ss = shadowed.toList()..sort();
          return '${inClosure ? 1 : 0}|${[for (final k in ks) '$k=${known[k]!}'].join(',')}|${ss.join(',')}';
        }

        X? resolveFlagInOwner(X flag, Map<String, bool> known, Set<String> shadowed, {required bool inClosure}) {
          if (d.subst.containsKey(flag)) {
            final sub = d.subst[flag]!;
            final String? pPath = sub is Param
                ? sub.name
                : (sub is Then && sub.suffix == '!' && sub.target is Param ? (sub.target as Param).name : null);
            if (pPath == null) return null;
            final resolved = resolveParamPath(pPath, callSite);
            if (resolved == null) return null;
            return _simplifySelArgWithKnown(
              resolved,
              known,
              ownerSubst,
              ownerSilent,
              ownerOwners,
              shadowed,
              inClosure: inClosure,
            );
          }
          if (flag is Lit || flag is Param) return flag;
          return null;
        }

        void inspect(X x, Map<String, bool> known, Set<String> shadowed, {required bool inClosure}) {
          if (!ok) return;
          if (d.subst.containsKey(x)) {
            final sub = d.subst[x]!;
            final String? pPath;
            final bool nonNullBang;
            if (sub is Param) {
              pPath = sub.name;
              nonNullBang = false;
            } else if (sub is Then && sub.suffix == '!' && sub.target is Param) {
              pPath = (sub.target as Param).name;
              nonNullBang = true;
            } else {
              ok = false;
              return;
            }
            final resolved = resolveParamPath(pPath, callSite);
            if (resolved == null) {
              ok = false;
              return;
            }
            final simplified = _simplifySelArgWithKnown(
              resolved,
              known,
              ownerSubst,
              ownerSilent,
              ownerOwners,
              shadowed,
              inClosure: inClosure,
            );
            // Never strip `!` when substituting a nullable expression (e.g.
            // `flag ? null : text!` or a nullable caller parameter) into a
            // non-nullable parameter slot.
            if (nonNullBang && !_isProvablyNonNullExpr(simplified, ownerSubst, ownerTypes)) {
              ok = false;
              return;
            }
            substParamUseCount[pPath] = (substParamUseCount[pPath] ?? 0) + 1;
            (substResolvedByPath[pPath] ??= []).add(simplified);
            return;
          }
          if (!seenByCtx.putIfAbsent(ctxKey(known, shadowed, inClosure), Set<X>.identity).add(x)) return;
          switch (x) {
            case Ref r:
              inspect(r.call ?? r.body, known, shadowed, inClosure: inClosure);
            case ForX _:
              ok = false;
            case Pick p:
              if (sharedSameScopeDefs.contains(d.name)) {
                ok = false;
                return;
              }
              for (final (_, v) in p.runs) {
                inspect(v, known, shadowed, inClosure: inClosure);
              }
            case Sel s:
              inspect(s.flag, known, shadowed, inClosure: inClosure);
              if (!ok) return;
              var onKnown = known;
              var offKnown = known;
              if (s.renames.isEmpty) {
                final ownerFlag = resolveFlagInOwner(s.flag, known, shadowed, inClosure: inClosure);
                if (ownerFlag != null) {
                  final info = _classifyPureBoolFlag(
                    ownerFlag,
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
              }
              inspect(s.on, onKnown, shadowed, inClosure: inClosure);
              inspect(s.off, offKnown, shadowed, inClosure: inClosure);
            case Cond c:
              if (c.test.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(c.test)) ok = false;
              inspect(c.item, known, shadowed, inClosure: inClosure);
            case Lit l:
              if (l.code.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(l.code)) ok = false;
            case Param p:
              if (p.name.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(p.name)) ok = false;
            case Call c:
              if (c.name.contains('StateScope.of')) usesStateScope = true;
              if (c.name == 'StateOwner' || c.name == 'CssStates' || c.name == 'Builder') {
                ok = false;
                return;
              }
              if (!isValueCall(c.name) && countedWidgets.add(c)) {
                widgetCalls++;
                if (widgetCalls > maxWidgets) {
                  ok = false;
                  return;
                }
              }
              for (final p in c.pos) {
                inspect(p, known, shadowed, inClosure: inClosure);
              }
              for (final v in c.named.values) {
                inspect(v, known, shadowed, inClosure: inClosure);
              }
            case ListX l:
              for (final it in l.items) {
                inspect(it, known, shadowed, inClosure: inClosure);
              }
            case Named nm:
              inspect(nm.inner, known, shadowed, inClosure: inClosure);
            case Fn f:
              final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
              inspect(f.body, nextKnown, nextShadowed, inClosure: true);
            case Then t:
              if (t.suffix.contains('StateScope.of(')) usesStateScope = true;
              if (paramRx != null && paramRx.hasMatch(t.suffix)) ok = false;
              inspect(t.target, known, shadowed, inClosure: inClosure);
            case RecordX r:
              for (final (_, v) in r.fields) {
                inspect(v, known, shadowed, inClosure: inClosure);
              }
            case Tap _ || Tok _:
          }
        }

        inspect(d.body, initKnown, initShadowed, inClosure: initInClosure);
        if (ok && substParamUseCount.isNotEmpty) {
          for (final entry in substParamUseCount.entries) {
            if (entry.value <= 1) continue;
            final resolvedList = substResolvedByPath[entry.key];
            if (resolvedList == null ||
                resolvedList.any((arg) => arg is! Lit && arg is! Param && !ownerSubst.containsKey(arg))) {
              ok = false;
              break;
            }
          }
        }
        if (usesStateScope && usedInRoot.contains(d.name)) ok = false;
        if (ok && widgetCalls > 0) toInline[d.name] = d;
      }
      if (toInline.isEmpty) break;

      X instantiateDef(
        _Def target,
        Call call,
        _Def? owner,
        Map<String, bool> initKnown,
        Set<String> initShadowed, {
        required bool initInClosure,
      }) {
        if (target.subst.isEmpty && target.silent.isEmpty) return target.body;
        final ownerSubst = owner?.subst ?? const <X, X>{};
        final ownerSilent = owner?.silent ?? const <X>{};
        final ownerOwners = owner?.owners ?? const <String, String>{};
        X sub(X x, Map<String, bool> known, Set<String> shadowed, {required bool inClosure}) {
          if (target.subst.containsKey(x)) {
            final mapped = target.subst[x]!;
            final String? pPath = mapped is Param
                ? mapped.name
                : (mapped is Then && mapped.suffix == '!' && mapped.target is Param
                      ? (mapped.target as Param).name
                      : null);
            if (pPath != null) {
              final resolved = resolveParamPath(pPath, call);
              if (resolved != null) {
                return _simplifySelArgWithKnown(
                  resolved,
                  known,
                  ownerSubst,
                  ownerSilent,
                  ownerOwners,
                  shadowed,
                  inClosure: inClosure,
                );
              }
              final rootName = pPath.split('.').first;
              if (target.params.any((p) => p.$1 == rootName && p.$2.endsWith('?'))) {
                return x is Tap ? x : const Lit('null', k: false);
              }
            }
            return mapped;
          }
          return switch (x) {
            Ref r =>
              r.call != null
                  ? (Ref(
                      r.body,
                      hint: r.hint,
                      forced: r.forced,
                      name: r.name,
                      id: r.id,
                      extractable: r.extractable,
                      pinned: r.pinned,
                      paintBoundary: r.paintBoundary,
                    )..call = sub(r.call!, known, shadowed, inClosure: inClosure) as Call)
                  : Ref(
                      sub(r.body, known, shadowed, inClosure: inClosure),
                      hint: r.hint,
                      forced: r.forced,
                      name: r.name,
                      id: r.id,
                      extractable: r.extractable,
                      pinned: r.pinned,
                      paintBoundary: r.paintBoundary,
                    ),
            Sel s => () {
              final nf = sub(s.flag, known, shadowed, inClosure: inClosure);
              var onKnown = known;
              var offKnown = known;
              if (s.renames.isEmpty) {
                final info = _classifyPureBoolFlag(
                  nf,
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
              return Sel(
                s.attr,
                nf,
                sub(s.on, onKnown, shadowed, inClosure: inClosure),
                sub(s.off, offKnown, shadowed, inClosure: inClosure),
                renames: s.renames,
                otherOn: s.otherOn,
              );
            }(),
            Call c => c.rebuild(
              pos: [for (final p in c.pos) sub(p, known, shadowed, inClosure: inClosure)],
              named: {for (final e in c.named.entries) e.key: sub(e.value, known, shadowed, inClosure: inClosure)},
            ),
            ListX l => l.rebuild([for (final i in l.items) sub(i, known, shadowed, inClosure: inClosure)]),
            Named nm => target.silent.contains(nm)
                ? sub(nm.inner, known, shadowed, inClosure: inClosure)
                : Named(nm.name, sub(nm.inner, known, shadowed, inClosure: inClosure)),
            Fn f => () {
              final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
              return Fn(f.params, sub(f.body, nextKnown, nextShadowed, inClosure: true));
            }(),
            Then t => Then(sub(t.target, known, shadowed, inClosure: inClosure), t.suffix),
            Pick p => Pick([for (final (w, v) in p.runs) (w, sub(v, known, shadowed, inClosure: inClosure))], p.tokens),
            Cond c => c.withItem(sub(c.item, known, shadowed, inClosure: inClosure)),
            ForX f => () {
              final nd = f.data == null ? null : sub(f.data!, known, shadowed, inClosure: inClosure);
              final nextShadowed = {
                ...shadowed,
                if (f.binder.isNotEmpty && f.binder != '_') f.binder,
                if (f.indexBinder != null && f.indexBinder!.isNotEmpty && f.indexBinder != '_') f.indexBinder!,
              };
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: inClosure);
              return f.withParts(nd, sub(f.body, nextKnown, nextShadowed, inClosure: inClosure));
            }(),
            RecordX r => RecordX([for (final (k, v) in r.fields) (k, sub(v, known, shadowed, inClosure: inClosure))]),
            _ => x,
          };
        }

        return sub(target.body, initKnown, initShadowed, inClosure: initInClosure);
      }

      // Avoid cascading an inline target into another target in the same pass.
      final inlined = <String>{};
      final parentSubst = Set<X>.identity();
      for (final d in _defs) {
        parentSubst.addAll(d.subst.keys);
      }
      X replace(X x, _Def? owner, Map<String, bool> known, Set<String> shadowed, {required bool inClosure}) {
        if (parentSubst.contains(x)) return x;
        final ownerSubst = owner?.subst ?? const <X, X>{};
        final ownerSilent = owner?.silent ?? const <X>{};
        final ownerOwners = owner?.owners ?? const <String, String>{};
        return switch (x) {
          Ref r when r.call != null && toInline.containsKey(r.call!.name) => () {
            final target = toInline[r.call!.name]!;
            final call = r.call!;
            final isShared = sharedSameScopeDefs.contains(target.name);
            inlined.add(target.name);
            r.call = null;
            r.body = instantiateDef(
              target,
              call,
              owner,
              isShared ? const {} : known,
              isShared ? const {} : shadowed,
              initInClosure: isShared ? true : inClosure,
            );
            return r;
          }(),
          Ref r => () {
            if (r.call != null) {
              r.call = replace(r.call!, owner, known, shadowed, inClosure: inClosure) as Call;
            } else {
              r.body = replace(r.body, owner, known, shadowed, inClosure: inClosure);
            }
            return r;
          }(),
          Sel s => () {
            final nf = replace(s.flag, owner, known, shadowed, inClosure: inClosure);
            var onKnown = known;
            var offKnown = known;
            if (s.renames.isEmpty) {
              final info = _classifyPureBoolFlag(
                nf,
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
            return Sel(
              s.attr,
              nf,
              replace(s.on, owner, onKnown, shadowed, inClosure: inClosure),
              replace(s.off, owner, offKnown, shadowed, inClosure: inClosure),
              renames: s.renames,
              otherOn: s.otherOn,
            );
          }(),
          Call c when toInline.containsKey(c.name) => () {
            final target = toInline[c.name]!;
            final isShared = sharedSameScopeDefs.contains(target.name);
            inlined.add(target.name);
            return instantiateDef(
              target,
              c,
              owner,
              isShared ? const {} : known,
              isShared ? const {} : shadowed,
              initInClosure: isShared ? true : inClosure,
            );
          }(),
          Call c => c.rebuild(
            pos: [for (final p in c.pos) replace(p, owner, known, shadowed, inClosure: inClosure)],
            named: {
              for (final e in c.named.entries) e.key: replace(e.value, owner, known, shadowed, inClosure: inClosure),
            },
          ),
          ListX l => l.rebuild([for (final i in l.items) replace(i, owner, known, shadowed, inClosure: inClosure)]),
          Named nm => Named(nm.name, replace(nm.inner, owner, known, shadowed, inClosure: inClosure)),
          Fn f => () {
            final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
            final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
            return Fn(f.params, replace(f.body, owner, nextKnown, nextShadowed, inClosure: true));
          }(),
          Then t => Then(replace(t.target, owner, known, shadowed, inClosure: inClosure), t.suffix),
          Pick p => Pick([
            for (final (w, v) in p.runs) (w, replace(v, owner, known, shadowed, inClosure: inClosure)),
          ], p.tokens),
          Cond c => c.withItem(replace(c.item, owner, known, shadowed, inClosure: inClosure)),
          ForX f => () {
            final nd = f.data == null ? null : replace(f.data!, owner, known, shadowed, inClosure: inClosure);
            final nextShadowed = {
              ...shadowed,
              if (f.binder.isNotEmpty && f.binder != '_') f.binder,
              if (f.indexBinder != null && f.indexBinder!.isNotEmpty && f.indexBinder != '_') f.indexBinder!,
            };
            final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: inClosure);
            return f.withParts(nd, replace(f.body, owner, nextKnown, nextShadowed, inClosure: inClosure));
          }(),
          RecordX r => RecordX([
            for (final (k, v) in r.fields) (k, replace(v, owner, known, shadowed, inClosure: inClosure)),
          ]),
          _ => x,
        };
      }

      // Only substitute into non-inline defs and root first so chained targets resolve cleanly across passes.
      _tree = replace(_tree!, null, const {}, const {}, inClosure: false);
      for (final d in _defs) {
        if (!toInline.containsKey(d.name)) {
          d.body = replace(d.body, d, const {}, const {}, inClosure: false);
        }
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) {
          ad.builderBody = replace(ad.builderBody, null, const {}, const {}, inClosure: false);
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
    bool containsDefCall(X node) {
      final seen = Set<X>.identity();
      var found = false;
      void w(X x) {
        if (found || !seen.add(x)) return;
        switch (x) {
          case Ref r:
            w(r.call ?? r.body);
          case Sel s:
            w(s.flag);
            w(s.on);
            w(s.off);
          case Call c:
            if (defNames.contains(c.name)) {
              found = true;
              return;
            }
            c.pos.forEach(w);
            c.named.values.forEach(w);
          case ListX l:
            l.items.forEach(w);
          case Named nm:
            w(nm.inner);
          case Fn f:
            w(f.body);
          case Then t:
            w(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              w(v);
            }
          case Cond c:
            w(c.item);
          case ForX f:
            if (f.data != null) w(f.data!);
            w(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              w(v);
            }
          default:
        }
      }

      w(node);
      return found;
    }

    X pruneTree(X root, Map<X, X> subst, Set<X> silent, Map<String, String> owners) {
      final prevSubst = X.subst, prevSilent = X.silent, prevOwners = X.owners;
      X.subst = subst;
      X.silent = silent;
      X.owners = owners;
      try {
        X walk(X x, {Map<String, bool> known = const {}, Set<String> shadowed = const {}, bool inClosure = false}) {
          if (subst.containsKey(x)) return x;
          switch (x) {
            case Sel s:
              final nf = walk(s.flag, known: known, shadowed: shadowed, inClosure: inClosure);
              var onKnown = known;
              var offKnown = known;
              if (!options.referenceOnly && s.renames.isEmpty) {
                final info = _classifyPureBoolFlag(nf, subst, silent, owners, shadowed, inClosure: inClosure);
                final ev = _evalKnownBoolFlag(info, known);
                if (ev == true && !containsDefCall(s.off)) {
                  return walk(s.on, known: known, shadowed: shadowed, inClosure: inClosure);
                }
                if (ev == false && !containsDefCall(s.on)) {
                  return walk(s.off, known: known, shadowed: shadowed, inClosure: inClosure);
                }
                if (info case (constVal: _, atom: final atom?, valWhenTrue: final valWhenTrue)) {
                  onKnown = {...known, atom: valWhenTrue};
                  offKnown = {...known, atom: !valWhenTrue};
                }
              }
              final non = walk(s.on, known: onKnown, shadowed: shadowed, inClosure: inClosure);
              final noff = walk(s.off, known: offKnown, shadowed: shadowed, inClosure: inClosure);
              if (s.renames.isEmpty) {
                final fCode = nf.render(false);
                if (fCode == 'true') return non;
                if (fCode == 'false') return noff;
                if (non.render(false) == noff.render(false)) return noff;
                if (nf is Param || nf is Lit) {
                  final negM = RegExp(
                    r"^([A-Za-z_][A-Za-z0-9_.]*(?:\.of\(context\))?[A-Za-z0-9_.]*)\s*!=\s*(-?\d+|'[^']*'|[A-Za-z_][A-Za-z0-9_.]*)$",
                  ).firstMatch(fCode.trim());
                  if (negM != null) {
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
                  : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
            case Pick p:
              if (p.runs.length == 1) {
                return walk(p.runs.single.$2, known: known, shadowed: shadowed, inClosure: inClosure);
              }
              var diff = false;
              final runs = [
                for (final (bp, v) in p.runs)
                  () {
                    final nv = walk(v, known: known, shadowed: shadowed, inClosure: inClosure);
                    if (!identical(nv, v)) diff = true;
                    return (bp, nv);
                  }(),
              ];
              return diff ? Pick(runs, p.tokens) : p;
            case Call c:
              var diff = false;
              final pos = [
                for (final p in c.pos)
                  () {
                    final np = walk(p, known: known, shadowed: shadowed, inClosure: inClosure);
                    if (!identical(np, p)) diff = true;
                    return np;
                  }(),
              ];
              final named = <String, X>{};
              for (final e in c.named.entries) {
                final nv = walk(e.value, known: known, shadowed: shadowed, inClosure: inClosure);
                if (!identical(nv, e.value)) diff = true;
                named[e.key] = nv;
              }
              if (c.name == 'Stack' && named['children'] is ListX && !subst.containsKey(named['children'])) {
                final kids = (named['children']! as ListX).items;
                bool isDeadShrink(X item) {
                  if (subst.containsKey(item)) return false;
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
                    named['children'] = ListX(activeKids);
                    diff = true;
                  }
                }
                if (activeKids.length == 1 &&
                    !subst.containsKey(activeKids.single) &&
                    isUnconditionalNonPositioned(activeKids.single) &&
                    c.pos.isEmpty &&
                    named['key'] == null &&
                    named['alignment'] == null &&
                    named['textDirection'] == null &&
                    (named['clipBehavior'] == null ||
                        (named['clipBehavior'] is Lit &&
                            const {'.none', 'Clip.none'}.contains((named['clipBehavior']! as Lit).code))) &&
                    named['fit'] is Lit &&
                    const {'.passthrough', 'StackFit.passthrough'}.contains((named['fit']! as Lit).code)) {
                  return activeKids.single;
                }
              }
              return diff ? c.rebuild(pos: pos, named: named) : c;
            case MapX m:
              var diff = false;
              final items = [
                for (final i in m.items)
                  () {
                    final ni = walk(i, known: known, shadowed: shadowed, inClosure: inClosure);
                    if (!identical(ni, i)) diff = true;
                    return ni;
                  }(),
              ];
              return diff ? MapX(m.keys, items) : m;
            case TypedListX tl:
              var diff = false;
              final items = [
                for (final i in tl.items)
                  () {
                    final ni = walk(i, known: known, shadowed: shadowed, inClosure: inClosure);
                    if (!identical(ni, i)) diff = true;
                    return ni;
                  }(),
              ];
              return diff ? TypedListX(tl.elementType, items) : tl;
            case ListX l:
              var diff = false;
              final items = [
                for (final i in l.items)
                  () {
                    final ni = walk(i, known: known, shadowed: shadowed, inClosure: inClosure);
                    if (!identical(ni, i)) diff = true;
                    return ni;
                  }(),
              ];
              return diff ? ListX(items) : l;
            case Named nm:
              final ni = walk(nm.inner, known: known, shadowed: shadowed, inClosure: inClosure);
              return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
            case Fn f:
              final nextShadowed = {...shadowed, ..._fnParamIdentifiers(f.params)};
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: true);
              final nb = walk(f.body, known: nextKnown, shadowed: nextShadowed, inClosure: true);
              return identical(nb, f.body) ? f : Fn(f.params, nb);
            case Then t:
              final nt = walk(t.target, known: known, shadowed: shadowed, inClosure: inClosure);
              return identical(nt, t.target) ? t : Then(nt, t.suffix);
            case Cond c:
              final ni = walk(c.item, known: known, shadowed: shadowed, inClosure: inClosure);
              return identical(ni, c.item) ? c : c.withItem(ni);
            case ForX f:
              final nd = f.data == null ? null : walk(f.data!, known: known, shadowed: shadowed, inClosure: inClosure);
              final nextShadowed = f.binder.isNotEmpty && f.binder != '_' ? {...shadowed, f.binder} : shadowed;
              final nextKnown = _filterKnownFlags(known, nextShadowed, inClosure: inClosure);
              final nb = walk(f.body, known: nextKnown, shadowed: nextShadowed, inClosure: inClosure);
              return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
            case RecordX r:
              var diff = false;
              final fields = [
                for (final (k, v) in r.fields)
                  () {
                    final nv = walk(v, known: known, shadowed: shadowed, inClosure: inClosure);
                    if (!identical(nv, v)) diff = true;
                    return (k, nv);
                  }(),
              ];
              return diff ? RecordX(fields) : r;
            case Ref r:
              if (r.call == null) {
                r.body = walk(r.body, known: known, shadowed: shadowed, inClosure: inClosure);
              }
              return r;
            default:
              return x;
          }
        }

        return walk(root);
      } finally {
        X.subst = prevSubst;
        X.silent = prevSilent;
        X.owners = prevOwners;
      }
    }

    if (_tree != null) _tree = pruneTree(_tree!, const {}, const {}, const {});
    for (final d in _defs) {
      d.body = pruneTree(d.body, d.subst, d.silent, d.owners);
    }

    // Trim unused local pointer/focus state fields and their dead wrappers.
    for (final d in _defs) {
      if (d.localStates.isEmpty) continue;
      final slotList = d.localStates;
      final allFocusFields = {
        for (final s in slotList) ...[
          if (s.focus) s.focusField,
          if (s.focusVisible) s.focusVisibleField,
          if (s.focusWithin) s.focusWithinField,
        ],
      };
      final allHoverFields = {
        for (final s in slotList)
          if (s.hover) s.hoverField,
      };
      final allPressFields = {
        for (final s in slotList)
          if (s.press) s.pressField,
      };

      bool isPureWriteCallback(X? cb, Set<String> allowedFields) {
        if (cb == null || allowedFields.isEmpty) return false;
        final code = cb.render(false);
        if (code.contains('.value =') || !code.contains('setState(')) return false;
        return allowedFields.any((f) => RegExp('\\b${RegExp.escape(f)}\\s*=').hasMatch(code));
      }

      final readText = StringBuffer();
      void collectReads(X x) {
        if (d.subst.containsKey(x)) return;
        switch (x) {
          case Param p:
            readText
              ..write(' ')
              ..write(p.name);
          case Lit l:
            readText
              ..write(' ')
              ..write(l.code);
          case Tok t:
            collectReads(t.value);
          case Ref r:
            collectReads(r.call ?? r.body);
          case Call c:
            final skipFocus = c.name == 'Focus' && isPureWriteCallback(c.named['onFocusChange'], allFocusFields);
            final skipHover =
                c.name == 'MouseRegion' &&
                (isPureWriteCallback(c.named['onEnter'], allHoverFields) ||
                    isPureWriteCallback(c.named['onExit'], allHoverFields));
            final skipPress =
                c.name == 'Listener' &&
                (isPureWriteCallback(c.named['onPointerDown'], allPressFields) ||
                    isPureWriteCallback(c.named['onPointerUp'], allPressFields) ||
                    isPureWriteCallback(c.named['onPointerCancel'], allPressFields));
            for (final p in c.pos) {
              collectReads(p);
            }
            for (final e in c.named.entries) {
              if (skipFocus && (e.key == 'onFocusChange' || e.key == 'focusNode')) continue;
              if (skipHover && (e.key == 'onEnter' || e.key == 'onExit')) continue;
              if (skipPress && (e.key == 'onPointerDown' || e.key == 'onPointerUp' || e.key == 'onPointerCancel')) {
                continue;
              }
              collectReads(e.value);
            }
          case ListX l:
            l.items.forEach(collectReads);
          case Named nm:
            collectReads(nm.inner);
          case Fn f:
            collectReads(f.body);
          case Then t:
            readText
              ..write(' ')
              ..write(t.suffix);
            collectReads(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              collectReads(v);
            }
          case Cond c:
            readText
              ..write(' ')
              ..write(c.test);
            collectReads(c.item);
          case ForX f:
            if (f.data != null) collectReads(f.data!);
            collectReads(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              collectReads(v);
            }
          default:
        }
      }

      collectReads(d.body);
      final readsStr = readText.toString();
      bool isRead(String field) => RegExp('\\b${RegExp.escape(field)}\\b').hasMatch(readsStr);

      final nextSlots = <_LocalStateSlot>[];
      final changedSlots = <(_LocalStateSlot oldSlot, _LocalStateSlot newSlot)>[];
      for (final s in slotList) {
        final liveHover = s.hover && isRead(s.hoverField);
        final livePress = s.press && isRead(s.pressField);
        final liveFocus = s.focus && isRead(s.focusField);
        final liveFocusVisible = s.focusVisible && isRead(s.focusVisibleField);
        final liveFocusWithin = s.focusWithin && isRead(s.focusWithinField);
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
          changedSlots.add((s, ns));
          if (ns.fieldNames.isNotEmpty) nextSlots.add(ns);
        } else {
          nextSlots.add(s);
        }
      }
      if (changedSlots.isEmpty) continue;
      // Guard against flipping a StatefulWidget to StatelessWidget if baked `widget.` refs exist.
      final wouldBecomeStateless = nextSlots.isEmpty && d.localGroups.isEmpty && d.localDisclosures.isEmpty;
      if (wouldBecomeStateless && d.params.isNotEmpty && RegExp(r'\bwidget\.').hasMatch(readsStr)) {
        continue;
      }

      X stripDeadWrappers(X x) {
        if (d.subst.containsKey(x)) return x;
        switch (x) {
          case Sel s:
            final nf = stripDeadWrappers(s.flag);
            final non = stripDeadWrappers(s.on);
            final noff = stripDeadWrappers(s.off);
            return identical(nf, s.flag) && identical(non, s.on) && identical(noff, s.off)
                ? s
                : Sel(s.attr, nf, non, noff, renames: s.renames, otherOn: s.otherOn);
          case Call c:
            final pos = [for (final p in c.pos) stripDeadWrappers(p)];
            final named = <String, X>{for (final e in c.named.entries) e.key: stripDeadWrappers(e.value)};
            var cur = c.rebuild(pos: pos, named: named);
            if (cur.name == 'Focus' && cur.named['child'] != null) {
              final cb = cur.named['onFocusChange'];
              final cbCode = cb?.render(false) ?? '';
              for (final (oldS, newS) in changedSlots) {
                final oldFields = {
                  if (oldS.focus) oldS.focusField,
                  if (oldS.focusVisible) oldS.focusVisibleField,
                  if (oldS.focusWithin) oldS.focusWithinField,
                };
                if (oldFields.isEmpty || !isPureWriteCallback(cb, oldFields)) continue;
                final matchesThis = oldFields.any((f) => RegExp('\\b${RegExp.escape(f)}\\s*=').hasMatch(cbCode));
                if (!matchesThis) continue;
                if (!newS.needsFocusWidget) return cur.named['child']!;
                final updates = <String>[
                  if (newS.focus) '${newS.focusField} = ${newS.focusNodeField}.hasPrimaryFocus;',
                  if (newS.focusVisible)
                    '${newS.focusVisibleField} = ${newS.focusNodeField}.hasPrimaryFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;',
                  if (newS.focusWithin) '${newS.focusWithinField} = hasFocus;',
                ];
                final focusCallback = updates.length == 1
                    ? Fn(
                        newS.focusWithin ? 'hasFocus' : '_',
                        Call(
                          'setState',
                          pos: [Fn('', Lit(updates.single.substring(0, updates.single.length - 1), k: false))],
                          ctorConst: false,
                        ),
                      )
                    : Lit(
                        '(${newS.focusWithin ? 'hasFocus' : '_'}) => setState(() { ${updates.join(' ')} })',
                        k: false,
                      );
                return Call(
                  'Focus',
                  named: {
                    if (newS.needsFocusNode) 'focusNode': Param(newS.focusNodeField),
                    if (!newS.needsFocusNode) 'canRequestFocus': const Lit('false'),
                    if (!newS.needsFocusNode) 'skipTraversal': const Lit('true'),
                    'onFocusChange': focusCallback,
                    'child': cur.named['child']!,
                  },
                  ctorConst: false,
                );
              }
            }
            if (cur.name == 'MouseRegion' && cur.named['child'] != null) {
              for (final (oldS, newS) in changedSlots) {
                if (!oldS.hover || newS.hover) continue;
                final f = {oldS.hoverField};
                if (!isPureWriteCallback(cur.named['onEnter'], f) && !isPureWriteCallback(cur.named['onExit'], f)) {
                  continue;
                }
                final nextNamed = {...cur.named}
                  ..remove('onEnter')
                  ..remove('onExit');
                if (nextNamed.keys.every((k) => k == 'child' || k == 'opaque')) {
                  return nextNamed['child']!;
                }
                cur = Call('MouseRegion', named: nextNamed, ctorConst: cur.ctorConst);
              }
            }
            if (cur.name == 'Listener' && cur.named['child'] != null) {
              for (final (oldS, newS) in changedSlots) {
                if (!oldS.press || newS.press) continue;
                final f = {oldS.pressField};
                if (isPureWriteCallback(cur.named['onPointerDown'], f) ||
                    isPureWriteCallback(cur.named['onPointerUp'], f) ||
                    isPureWriteCallback(cur.named['onPointerCancel'], f)) {
                  return cur.named['child']!;
                }
              }
            }
            return cur;
          case ListX l:
            return l.rebuild([for (final i in l.items) stripDeadWrappers(i)]);
          case Named nm:
            return Named(nm.name, stripDeadWrappers(nm.inner));
          case Fn f:
            return Fn(f.params, stripDeadWrappers(f.body));
          case Then t:
            return Then(stripDeadWrappers(t.target), t.suffix);
          case Pick p:
            return Pick([for (final (bp, v) in p.runs) (bp, stripDeadWrappers(v))], p.tokens);
          case Cond c:
            return c.withItem(stripDeadWrappers(c.item));
          case ForX f:
            return f.withParts(f.data == null ? null : stripDeadWrappers(f.data!), stripDeadWrappers(f.body));
          case RecordX r:
            return RecordX([for (final (k, v) in r.fields) (k, stripDeadWrappers(v))]);
          case Ref r:
            if (r.call == null) r.body = stripDeadWrappers(r.body);
            return r;
          default:
            return x;
        }
      }

      d.body = stripDeadWrappers(d.body);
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
          case Tok t:
            collectAllText(t.value);
          case Ref r:
            collectAllText(r.call ?? r.body);
          case Sel s:
            collectAllText(s.flag);
            collectAllText(s.on);
            collectAllText(s.off);
          case Call c:
            bodyText
              ..write(' ')
              ..write(c.name);
            c.pos.forEach(collectAllText);
            c.named.values.forEach(collectAllText);
          case MapX m:
            m.items.forEach(collectAllText);
          case ListX l:
            l.items.forEach(collectAllText);
          case Named nm:
            collectAllText(nm.inner);
          case Fn f:
            collectAllText(f.body);
          case Then t:
            bodyText
              ..write(' ')
              ..write(t.suffix);
            collectAllText(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              collectAllText(v);
            }
          case Cond c:
            bodyText
              ..write(' ')
              ..write(c.test);
            collectAllText(c.item);
          case ForX f:
            if (f.data != null) collectAllText(f.data!);
            collectAllText(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              collectAllText(v);
            }
          default:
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
    // Re-run peephole cleanup right after `_pruneDegenerateSelsAndDeadLocalStates`
    // so newly exposed no-op wrappers (`Opacity(1)`, `Padding(zero)`, etc.)
    // are stripped before unifying defs.
    if (!options.keys && !options.referenceOnly) {
      _fuseContainersFinal();
    }
    if (_defs.length < 2 || _tree == null) return;
    final scopePfx = _screenScopeClass == null ? null : '${_screenScopeClass!}.of(context).';
    final defNameSet = {for (final d in _defs) d.name};

    X unwrap(X x) {
      var cur = x;
      while (cur is Ref) {
        cur = cur.call ?? cur.body;
      }
      return cur;
    }

    // Track defs called in root `_tree`, inside `ForX.data` / `_dataDecls`,
    // inside a `Fn` shadowing `context`, or with non-empty call args.
    final unsafeScopeCall = <String>{};
    final hasPosCallArgs = <String>{};
    void scanCalls(X x, Set<X> seen, {required bool canReadScope}) {
      if (!seen.add(x)) return;
      switch (x) {
        case Ref r:
          scanCalls(r.call ?? r.body, seen, canReadScope: canReadScope);
        case Sel s:
          scanCalls(s.flag, seen, canReadScope: canReadScope);
          scanCalls(s.on, seen, canReadScope: canReadScope);
          scanCalls(s.off, seen, canReadScope: canReadScope);
        case Call c:
          if (!canReadScope) unsafeScopeCall.add(c.name);
          if (c.pos.isNotEmpty) hasPosCallArgs.add(c.name);
          for (final p in c.pos) {
            scanCalls(p, seen, canReadScope: canReadScope);
          }
          for (final v in c.named.values) {
            scanCalls(v, seen, canReadScope: canReadScope);
          }
        case ListX l:
          for (final it in l.items) {
            scanCalls(it, seen, canReadScope: canReadScope);
          }
        case Named nm:
          scanCalls(nm.inner, seen, canReadScope: canReadScope);
        case Fn f:
          final shadowsCtx = RegExp(r'\bcontext\b').hasMatch(f.params);
          scanCalls(f.body, seen, canReadScope: canReadScope && !shadowsCtx);
        case Then t:
          scanCalls(t.target, seen, canReadScope: canReadScope);
        case Pick p:
          for (final (_, v) in p.runs) {
            scanCalls(v, seen, canReadScope: canReadScope);
          }
        case Cond c:
          scanCalls(c.item, seen, canReadScope: canReadScope);
        case ForX f:
          if (f.data != null) scanCalls(f.data!, seen, canReadScope: false);
          scanCalls(f.body, seen, canReadScope: canReadScope);
        case RecordX r:
          for (final (_, v) in r.fields) {
            scanCalls(v, seen, canReadScope: canReadScope);
          }
        default:
      }
    }

    scanCalls(_tree!, Set<X>.identity(), canReadScope: false);
    for (final d in _defs) {
      scanCalls(d.body, Set<X>.identity(), canReadScope: true);
    }
    for (final ad in _animWidgetDefs) {
      if (!ad.usesBuilder) scanCalls(ad.builderBody, Set<X>.identity(), canReadScope: true);
    }
    for (final dd in _dataDecls) {
      for (final item in dd.items) {
        scanCalls(item, Set<X>.identity(), canReadScope: false);
      }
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
      final seen = Set<X>.identity();
      void w(X x) {
        if (!seen.add(x)) return;
        switch (x) {
          case Ref r:
            w(r.call ?? r.body);
          case Sel s:
            w(s.flag);
            w(s.on);
            w(s.off);
          case Call c:
            if (defNameSet.contains(c.name)) out.add(c.name);
            c.pos.forEach(w);
            c.named.values.forEach(w);
          case ListX l:
            l.items.forEach(w);
          case Named nm:
            w(nm.inner);
          case Fn f:
            w(f.body);
          case Then t:
            w(t.target);
          case Pick p:
            for (final (_, v) in p.runs) {
              w(v);
            }
          case Cond c:
            w(c.item);
          case ForX f:
            if (f.data != null) w(f.data!);
            w(f.body);
          case RecordX r:
            for (final (_, v) in r.fields) {
              w(v);
            }
          default:
        }
      }

      w(root);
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
      final seen = Set<X>.identity();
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

      void walk(X x) {
        if (!safe || !seen.add(x)) return;
        switch (x) {
          case Tap _ || ForX _:
            safe = false;
          case Lit l:
            if (l.stringValue == null) checkIdentCode(l.code);
          case Param p:
            checkIdentCode(p.name);
          case Tok t:
            if (!allowContext && t.screenVars != null && t.cssVar != null && t.screenVars!.themedColors.containsKey(t.cssVar)) {
              safe = false;
              return;
            }
            walk(t.value);
          case Ref r:
            walk(r.call ?? r.body);
          case Sel s:
            walk(s.flag);
            walk(s.on);
            walk(s.off);
          case Call c:
            if (!allowContext && (c.name == darkScheme || c.name == paletteColorCall || c.name.startsWith('context.'))) {
              safe = false;
              return;
            }
            if (c.name == _skClassName || c.name.startsWith('widget.') || c.name == 'setState') {
              safe = false;
              return;
            }
            checkIdentCode(c.name);
            c.pos.forEach(walk);
            c.named.values.forEach(walk);
          case ListX l:
            l.items.forEach(walk);
          case Named nm:
            walk(nm.inner);
          case Fn f:
            final inner = {...boundHere}..removeAll(_fnParamIdentifiers(f.params));
            if (!canLiftExpr(f.body, inner, allowContext: allowContext)) safe = false;
          case Then t:
            walk(t.target);
            checkIdentCode(t.suffix);
          case Pick p:
            if (!allowContext) {
              safe = false;
              return;
            }
            for (final (_, v) in p.runs) {
              walk(v);
            }
          case Cond c:
            checkIdentCode(c.test);
            walk(c.item);
          case RecordX r:
            for (final (_, v) in r.fields) {
              walk(v);
            }
        }
      }

      walk(root);
      return safe;
    }

    const maxUnifyParams = 6;
    final removed = <String>{};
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
        Sel s => Sel(s.attr, walk(s.flag), walk(s.on), walk(s.off), renames: s.renames, otherOn: s.otherOn),
        Call c => () {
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
        ListX l => l.rebuild([for (final it in l.items) walk(it)]),
        Named nm => Named(nm.name, walk(nm.inner)),
        Fn f => Fn(f.params, walk(f.body)),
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
          inlineReps.isEmpty ? c.test : replInline(c.test),
          walk(c.item),
          disjointTags: c.disjointTags,
          emitterOwned: c.emitterOwned,
        ),
        ForX f => f.withParts(f.data == null ? null : walk(f.data!), walk(f.body)),
        RecordX r => RecordX([for (final (k, v) in r.fields) (k, walk(v))]),
        _ => x,
      };

      return walk(root);
    }

    _UnifyPlan? tryUnifyGroup(List<_Def> members) {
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
        var cand = base;
        if (!RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(cand) || usedNames.contains(cand) || tokens.isTaken(cand)) {
          cand = '';
          for (var s = 1; s <= 26; s++) {
            final c = '$base${Emitter._alphaSuffix(s)}';
            if (RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(c) && !usedNames.contains(c) && !tokens.isTaken(c)) {
              cand = c;
              break;
            }
          }
        }
        if (cand.isEmpty) return null;
        usedNames.add(cand);
        return cand;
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
              final declByName = {for (final dd in _dataDecls) dd.name: dd};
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
        for (final m in members) m.subst.isEmpty ? m.body : _substCopy(m.body, m.subst),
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
      final defMap = {for (final d in _defs) d.name: d};
      final declMap = {for (final dd in _dataDecls) dd.name: dd.items};
      final toneMap = {for (final (nm, rec) in _toneDecls) nm: rec};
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

    for (var i = 0; i < _defs.length; i++) {
      final d1 = _defs[i];
      if (removed.contains(d1.name)) continue;
      if (d1.params.length > 7 ||
          (d1.params.isNotEmpty && (d1.isStateful || d1.recordFields.isNotEmpty)) ||
          d1.owners.isNotEmpty ||
          d1.silent.isNotEmpty ||
          d1.localGroups.isNotEmpty ||
          d1.localDisclosures.length > 1 ||
          (d1.localDisclosures.isNotEmpty && d1.sources.length > 1) ||
          (d1.localStates.isNotEmpty && d1.sources.length > 1) ||
          hasPosCallArgs.contains(d1.name)) {
        continue;
      }
      if (Emitter._widgets(d1.body) < 2) continue;
      final sig1 = localStateSig(d1);
      final comp1 = authoredCompName(d1);
      final calls1 = calledDefNames(d1.body);
      final candidates = <_Def>[];
      for (var j = i + 1; j < _defs.length; j++) {
        final d2 = _defs[j];
        if (removed.contains(d2.name)) continue;
        if (!sameParams(d1.params, d2.params) ||
            (d2.params.isNotEmpty && (d2.isStateful || d2.recordFields.isNotEmpty)) ||
            d2.owners.isNotEmpty ||
            d2.silent.isNotEmpty ||
            d2.localGroups.isNotEmpty ||
            d2.localDisclosures.length != d1.localDisclosures.length ||
            (d2.localDisclosures.isNotEmpty && d2.sources.length > 1) ||
            (d2.localStates.isNotEmpty && d2.sources.length > 1) ||
            hasPosCallArgs.contains(d2.name)) {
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
      _UnifyPlan? bestPlan;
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

      // Commit multi-member unification into `d1`.
      for (final p in bestPlan.params) {
        tokens.reserve(p.name);
      }
      if (bestPlan.initParamName != null) tokens.reserve(bestPlan.initParamName!);

      final nextParams = <(String, String)>[
        ...d1.params,
        if (bestPlan.initParamName != null) (bestPlan.initParamName!, 'bool'),
        for (final p in bestPlan.params) (p.name, p.type),
      ];
      if (bestPlan.isStateful) d1.acceptKey = true;

      final callArgsByName = <String, Map<String, X>>{};
      for (var m = 0; m < bestPlan.members.length; m++) {
        final mem = bestPlan.members[m];
        callArgsByName[mem.name] = <String, X>{
          if (bestPlan.isStateful) 'key': Call(_skClassName, pos: [Lit("'u_${mem.name}'")], ctorConst: true),
          if (bestPlan.initParamName != null) bestPlan.initParamName!: Lit(bestPlan.initExprs![m]),
          for (final p in bestPlan.params)
            if (!(p.type.endsWith('?') && p.vals[m] is Lit && (p.vals[m] as Lit).code == 'null')) p.name: p.vals[m],
        };
      }

      d1.params
        ..clear()
        ..addAll(nextParams);
      d1.subst.clear();
      d1.body = bestPlan.unifiedBody;
      if (bestPlan.initParamName != null) {
        final dis = d1.localDisclosures.single;
        d1.localDisclosures[0] = _LocalDisclosureSlot(dis.fieldName, 'widget.${bestPlan.initParamName!}', isLate: true);
      }
      for (final mem in bestPlan.members.skip(1)) {
        removed.add(mem.name);
      }

      final visitedRefs = Set<Ref>.identity();
      X rewriteCalls(X x, Map<X, X>? keepSubst) {
        if (keepSubst != null && keepSubst.containsKey(x)) return x;
        switch (x) {
          case Ref r:
            if (!visitedRefs.add(r)) return r;
            if (r.call != null) {
              final nc = rewriteCalls(r.call!, keepSubst) as Call;
              if (!identical(nc, r.call)) r.call = nc;
            } else {
              final nb = rewriteCalls(r.body, keepSubst);
              if (!identical(nb, r.body)) r.body = nb;
            }
            return r;
          case Sel s:
            final nf = rewriteCalls(s.flag, keepSubst);
            final no = rewriteCalls(s.on, keepSubst);
            final nof = rewriteCalls(s.off, keepSubst);
            return identical(nf, s.flag) && identical(no, s.on) && identical(nof, s.off)
                ? s
                : Sel(s.attr, nf, no, nof, renames: s.renames, otherOn: s.otherOn);
          case Call c when callArgsByName.containsKey(c.name) && c.pos.isEmpty:
            return Call(
              d1.name,
              named: {
                for (final e in c.named.entries) e.key: rewriteCalls(e.value, keepSubst),
                ...callArgsByName[c.name]!,
              },
              ctorConst: c.ctorConst,
            )..why = c.why;
          case Call c:
            var diff = false;
            final pos = [
              for (final p in c.pos)
                () {
                  final np = rewriteCalls(p, keepSubst);
                  if (!identical(np, p)) diff = true;
                  return np;
                }(),
            ];
            final named = <String, X>{};
            for (final e in c.named.entries) {
              final nv = rewriteCalls(e.value, keepSubst);
              if (!identical(nv, e.value)) diff = true;
              named[e.key] = nv;
            }
            return diff ? c.rebuild(pos: pos, named: named) : c;
          case ListX l:
            var diff = false;
            final items = [
              for (final it in l.items)
                () {
                  final ni = rewriteCalls(it, keepSubst);
                  if (!identical(ni, it)) diff = true;
                  return ni;
                }(),
            ];
            return diff ? l.rebuild(items) : l;
          case Named nm:
            final ni = rewriteCalls(nm.inner, keepSubst);
            return identical(ni, nm.inner) ? nm : Named(nm.name, ni);
          case Fn f:
            final nb = rewriteCalls(f.body, keepSubst);
            return identical(nb, f.body) ? f : Fn(f.params, nb);
          case Then t:
            final nt = rewriteCalls(t.target, keepSubst);
            return identical(nt, t.target) ? t : Then(nt, t.suffix);
          case Pick p:
            var diff = false;
            final runs = <(int, X)>[];
            for (final (w, v) in p.runs) {
              final nv = rewriteCalls(v, keepSubst);
              if (!identical(nv, v)) diff = true;
              runs.add((w, nv));
            }
            return diff ? Pick(runs, p.tokens) : p;
          case Cond c:
            final ni = rewriteCalls(c.item, keepSubst);
            return identical(ni, c.item) ? c : c.withItem(ni);
          case ForX f:
            final nd = f.data == null ? null : rewriteCalls(f.data!, keepSubst);
            final nb = rewriteCalls(f.body, keepSubst);
            return identical(nd, f.data) && identical(nb, f.body) ? f : f.withParts(nd, nb);
          case RecordX r:
            var diff = false;
            final fields = <(String, X)>[];
            for (final (k, v) in r.fields) {
              final nv = rewriteCalls(v, keepSubst);
              if (!identical(nv, v)) diff = true;
              fields.add((k, nv));
            }
            return diff ? RecordX(fields) : r;
          default:
            return x;
        }
      }

      _tree = rewriteCalls(_tree!, null);
      for (final other in _defs) {
        if (removed.contains(other.name)) continue;
        other.body = rewriteCalls(other.body, other.subst.isEmpty ? null : other.subst);
      }
      for (final ad in _animWidgetDefs) {
        if (!ad.usesBuilder) ad.builderBody = rewriteCalls(ad.builderBody, null);
      }
      for (final dd in _dataDecls) {
        for (var k = 0; k < dd.items.length; k++) {
          dd.items[k] = rewriteCalls(dd.items[k], null);
        }
      }
      for (var k = 0; k < _toneDecls.length; k++) {
        final (nm, rec) = _toneDecls[k];
        final nr = rewriteCalls(rec, null);
        if (!identical(nr, rec) && nr is RecordX) _toneDecls[k] = (nm, nr);
      }
    }

    if (removed.isNotEmpty) {
      _defs.removeWhere((d) => removed.contains(d.name));
    }
    // Re-run single-use tiny wrapper inlining after `Sel` pruning and post-state
    // unification (both of which can drop helper defs down to a single call site).
    final beforeInlineCount = _defs.length;
    _inlineTrivialSingleUseDefs();
    if (_defs.length != beforeInlineCount && !options.keys && !options.referenceOnly) {
      _fuseContainersFinal();
    }
  }
}

typedef _UnifyParam = ({String name, String type, List<X> vals, bool inlineCode});
typedef _UnifyPlan = ({
  List<_Def> members,
  X unifiedBody,
  List<_UnifyParam> params,
  String? initParamName,
  List<String>? initExprs,
  bool isStateful,
});
