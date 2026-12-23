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
          return c.pos.any((e) => mentionsField(e, rx)) || c.named.values.any((e) => mentionsField(e, rx));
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
          return diff ? c.rebuild(pos: pos, named: named) : c;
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

      Call buildInteract({required X? cursor, String? hField, String? pField, required X inner}) {
        defUsesInteract = true;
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
          if (x.name == 'MouseRegion' && x.named['onHover'] == null) {
            final hf = exactSetterField(x.named['onEnter'], hoverFields, true);
            if (hf != null && exactSetterField(x.named['onExit'], hoverFields, false) == hf) {
              var inner = x.named['child'];
              if (inner != null) {
                var peeled = inner;
                while (peeled is Ref && peeled.call == null) {
                  peeled = peeled.body;
                }
                String? pf;
                if (peeled is Call && peeled.name == 'Listener' && peeled.named['key'] == null) {
                  final cand = exactSetterField(peeled.named['onPointerDown'], pressFields, true);
                  if (cand != null &&
                      exactSetterField(peeled.named['onPointerUp'], pressFields, false) == cand &&
                      (peeled.named['onPointerCancel'] == null ||
                          exactSetterField(peeled.named['onPointerCancel'], pressFields, false) == cand) &&
                      peeled.named['child'] != null) {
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
          }
          if (x.name == 'Listener') {
            final pf = exactSetterField(x.named['onPointerDown'], pressFields, true);
            if (pf != null &&
                exactSetterField(x.named['onPointerUp'], pressFields, false) == pf &&
                (x.named['onPointerCancel'] == null ||
                    exactSetterField(x.named['onPointerCancel'], pressFields, false) == pf)) {
              var inner = x.named['child'];
              if (inner != null) {
                var peeled = inner;
                while (peeled is Ref && peeled.call == null) {
                  peeled = peeled.body;
                }
                String? hf;
                X? cursor;
                if (peeled is Call &&
                    peeled.name == 'MouseRegion' &&
                    peeled.named['key'] == null &&
                    peeled.named['onHover'] == null) {
                  final cand = exactSetterField(peeled.named['onEnter'], hoverFields, true);
                  if (cand != null &&
                      exactSetterField(peeled.named['onExit'], hoverFields, false) == cand &&
                      peeled.named['child'] != null) {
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
    for (final (d, next, uI, uF, uS) in staged) {
      if (uI && interactCount < 3) continue;
      if (uF && fwCount < 2) continue;
      if (uS && fsCount < 2) continue;
      d.body = next;
      d.localStates.clear();
      d.localDisclosures.clear();
      if (uI) _usesInteractHelper = true;
      if (uF) _usesFocusWithinHelper = true;
      if (uS) _usesFocusStateHelper = true;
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
              final nextShadowed = f.binder.isNotEmpty && f.binder != '_' ? {...shadowed, f.binder} : shadowed;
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

      final toInline = <String, _Def>{};
      for (final d in _defs) {
        if (d.isStateful || d.owners.isNotEmpty || d.silent.isNotEmpty) continue;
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
        final maxWidgets = isRecordForward ? 36 : (d.doc == null ? 24 : 18);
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
        if (target.subst.isEmpty) return target.body;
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
            Named nm => Named(nm.name, sub(nm.inner, known, shadowed, inClosure: inClosure)),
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
              final nextShadowed = f.binder.isNotEmpty && f.binder != '_' ? {...shadowed, f.binder} : shadowed;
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
            final nextShadowed = f.binder.isNotEmpty && f.binder != '_' ? {...shadowed, f.binder} : shadowed;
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

  /// Unifies 0-param post-state `_Def` widgets whose lowered bodies became
  /// structurally identical after pure-states lowering and `!=` -> `==` /
  /// `<details open>` normalization (e.g. initially-checked radio cards or
  /// initially-open `<details>` panels).
  void _unifyPostStateDefs() {
    if (_defs.length < 2 || _tree == null) return;
    final scopePfx = _screenScopeClass == null ? null : '${_screenScopeClass!}.of(context).';

    X unwrap(X x) {
      var cur = x;
      while (cur is Ref) {
        cur = cur.call ?? cur.body;
      }
      return cur;
    }

    // Track defs called in root `_tree`, inside `ForX.data`, inside a `Fn`
    // shadowing `context`, or with non-empty call args (unsafe to rewrite).
    final unsafeScopeCall = <String>{};
    final hasNonEmptyCallArgs = <String>{};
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
          if (c.pos.isNotEmpty || c.named.isNotEmpty) hasNonEmptyCallArgs.add(c.name);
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

    final removed = <String>{};
    final intSlotRx = RegExp(
      r'^(.+\.value\s*(?:==|=)\s*)(-?\d+)((?:;\s*(?:return null;\s*\}\)\}|\}?))?)$',
      dotAll: true,
    );

    for (var i = 0; i < _defs.length; i++) {
      final d1 = _defs[i];
      if (removed.contains(d1.name)) continue;
      if (d1.params.isNotEmpty ||
          d1.owners.isNotEmpty ||
          d1.subst.isNotEmpty ||
          d1.silent.isNotEmpty ||
          d1.localStates.isNotEmpty ||
          d1.localGroups.isNotEmpty ||
          d1.localDisclosures.length > 1 ||
          (d1.localDisclosures.isNotEmpty && d1.sources.length > 1) ||
          hasNonEmptyCallArgs.contains(d1.name)) {
        continue;
      }
      final isDisc = d1.localDisclosures.length == 1;
      final group = <_Def>[d1];
      for (var j = i + 1; j < _defs.length; j++) {
        final d2 = _defs[j];
        if (removed.contains(d2.name)) continue;
        if (d2.params.isNotEmpty ||
            d2.owners.isNotEmpty ||
            d2.subst.isNotEmpty ||
            d2.silent.isNotEmpty ||
            d2.localStates.isNotEmpty ||
            d2.localGroups.isNotEmpty ||
            d2.localDisclosures.length != d1.localDisclosures.length ||
            (isDisc && d2.sources.length > 1) ||
            hasNonEmptyCallArgs.contains(d2.name)) {
          continue;
        }
        if (isDisc && d2.localDisclosures.single.fieldName != d1.localDisclosures.single.fieldName) continue;
        group.add(d2);
      }
      if (group.length < 2) continue;

      // Pairwise exact structural diff against `d1` (requiring >= 8 widgets so
      // we only unify substantial widgets like radio cards / disclosure rows).
      if (Emitter._widgets(d1.body) < 8) continue;

      final reserved = <String>{
        ...Emitter._reservedParams,
        ..._lexicalBinders(d1.body),
        'state',
        'width',
        'colors',
        'theme',
        'widget',
        'context',
        if (isDisc) d1.localDisclosures.single.fieldName,
      };

      for (final d2 in group.skip(1)) {
        final usedNames = Set<String>.from(reserved);
        final seriesMap = <String, ({String name, String type, X v1, X v2})>{};
        final paramList = <({String name, String type, X v1, X v2})>[];
        var ok = true;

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

        String? getOrAddParam(String type, String baseRole, X v1, X v2) {
          final key = '$type|${_exprKey(v1)}|${_exprKey(v2)}';
          if (seriesMap[key] case final hit?) return hit.name;
          if (paramList.length >= _maxExtractedParams - (isDisc ? 1 : 0)) {
            ok = false;
            return null;
          }
          final pName = claimParam(baseRole);
          if (pName == null) {
            ok = false;
            return null;
          }
          final rec = (name: pName, type: type, v1: v1, v2: v2);
          seriesMap[key] = rec;
          paramList.add(rec);
          return pName;
        }

        String? diffCodeExpr(String s1, String s2) {
          if (s1 == s2) return s1;
          // 1) Integer index in `...Index.value = k` or `...Index.value == k`.
          final m1 = intSlotRx.firstMatch(s1.trim());
          final m2 = intSlotRx.firstMatch(s2.trim());
          if (m1 != null && m2 != null && m1[1] == m2[1] && m1[3] == m2[3] && m1[2] != m2[2]) {
            final p = getOrAddParam('int', 'index', Lit(m1[2]!), Lit(m2[2]!));
            if (p == null) return null;
            final ref = isDisc ? 'widget.$p' : p;
            return '${m1[1]!}$ref${m1[3]!}';
          }
          // 2) `ValueNotifier<bool>` controller field difference (only when
          //    every call site of both defs is safely beneath `_StateScope`).
          if (scopePfx != null &&
              !unsafeScopeCall.contains(d1.name) &&
              !unsafeScopeCall.contains(d2.name) &&
              s1.contains(scopePfx) &&
              s2.contains(scopePfx)) {
            final fieldRx = RegExp('${RegExp.escape(scopePfx)}([A-Za-z_][A-Za-z0-9_]*)\\b');
            final ms1 = fieldRx.allMatches(s1).toList();
            final ms2 = fieldRx.allMatches(s2).toList();
            if (ms1.length == 1 && ms2.length == 1) {
              final f1 = ms1.single[1]!;
              final f2 = ms2.single[1]!;
              if (f1 != f2 &&
                  _controllerBoolNotifierFields.contains(f1) &&
                  _controllerBoolNotifierFields.contains(f2)) {
                final before1 = s1.substring(0, ms1.single.start);
                final after1 = s1.substring(ms1.single.end);
                final before2 = s2.substring(0, ms2.single.start);
                final after2 = s2.substring(ms2.single.end);
                if (before1 == before2 && after1 == after2) {
                  final p = getOrAddParam(
                    'ValueNotifier<bool>',
                    'focusVisible',
                    Lit('$scopePfx$f1', k: false),
                    Lit('$scopePfx$f2', k: false),
                  );
                  if (p == null) return null;
                  final ref = isDisc ? 'widget.$p' : p;
                  return '$before1$ref$after1';
                }
              }
            }
          }
          return null;
        }

        X? au(X rawA, X rawB, String roleHint) {
          if (!ok) return null;
          final a = unwrap(rawA), b = unwrap(rawB);
          if (_exprKey(a) == _exprKey(b)) return a;
          switch ((a, b)) {
            case (Lit l1, Lit l2):
              if (l1.stringValue != null && l2.stringValue != null) {
                final p = getOrAddParam('String', roleHint, l1, l2);
                if (p == null) return null;
                return Param(isDisc ? 'widget.$p' : p);
              }
              final codeDiff = diffCodeExpr(l1.code, l2.code);
              if (codeDiff != null) return Lit(codeDiff, k: false);
              ok = false;
              return null;
            case (Param p1, Param p2):
              final codeDiff = diffCodeExpr(p1.name, p2.name);
              if (codeDiff != null) return Param(codeDiff);
              ok = false;
              return null;
            case (Sel s1, Sel s2) when s1.renames.isEmpty && s2.renames.isEmpty:
              final nf = au(s1.flag, s2.flag, 'flag');
              final no = au(s1.on, s2.on, roleHint);
              final noff = au(s1.off, s2.off, roleHint);
              if (!ok || nf == null || no == null || noff == null) return null;
              return Sel(s1.attr, nf, no, noff);
            case (Call c1, Call c2)
                when c1.name == c2.name &&
                    c1.name != paletteColorCall &&
                    c1.ctorConst == c2.ctorConst &&
                    c1.hostCall == c2.hostCall &&
                    c1.pos.length == c2.pos.length &&
                    c1.named.length == c2.named.length &&
                    c1.named.keys.every(c2.named.containsKey):
              final pos = <X>[];
              for (var k = 0; k < c1.pos.length; k++) {
                final m = au(c1.pos[k], c2.pos[k], c1.name == 'Text' ? 'text' : roleHint);
                if (!ok || m == null) return null;
                pos.add(m);
              }
              final named = <String, X>{};
              for (final k in c1.named.keys) {
                final m = au(c1.named[k]!, c2.named[k]!, _RepeatLoops._isLegalRecordField(k) ? k : roleHint);
                if (!ok || m == null) return null;
                named[k] = m;
              }
              return c1.rebuild(pos: pos, named: named);
            case (TypedListX l1, TypedListX l2)
                when l1.elementType == l2.elementType && l1.items.length == l2.items.length:
              final items = <X>[];
              for (var k = 0; k < l1.items.length; k++) {
                final m = au(l1.items[k], l2.items[k], roleHint);
                if (!ok || m == null) return null;
                items.add(m);
              }
              return TypedListX(l1.elementType, items);
            case (ListX l1, ListX l2)
                when l1 is! MapX &&
                    l2 is! MapX &&
                    l1 is! TypedListX &&
                    l2 is! TypedListX &&
                    l1.items.length == l2.items.length:
              final items = <X>[];
              for (var k = 0; k < l1.items.length; k++) {
                final m = au(l1.items[k], l2.items[k], roleHint);
                if (!ok || m == null) return null;
                items.add(m);
              }
              return ListX(items);
            case (Named n1, Named n2) when n1.name == n2.name:
              final m = au(n1.inner, n2.inner, roleHint);
              return m == null ? null : Named(n1.name, m);
            case (Fn f1, Fn f2) when f1.params == f2.params:
              final m = au(f1.body, f2.body, roleHint);
              return m == null ? null : Fn(f1.params, m);
            case (Then t1, Then t2) when t1.suffix == t2.suffix:
              final m = au(t1.target, t2.target, roleHint);
              return m == null ? null : Then(m, t1.suffix);
            case (Cond c1, Cond c2):
              final testDiff = diffCodeExpr(c1.test, c2.test);
              if (testDiff == null) {
                ok = false;
                return null;
              }
              final m = au(c1.item, c2.item, roleHint);
              return m == null ? null : Cond(testDiff, m, emitterOwned: c1.emitterOwned && c2.emitterOwned);
            case (Pick p1, Pick p2) when p1.runs.length == p2.runs.length:
              final runs = <(int, X)>[];
              for (var k = 0; k < p1.runs.length; k++) {
                if (p1.runs[k].$1 != p2.runs[k].$1) {
                  ok = false;
                  return null;
                }
                final m = au(p1.runs[k].$2, p2.runs[k].$2, roleHint);
                if (!ok || m == null) return null;
                runs.add((p1.runs[k].$1, m));
              }
              return Pick(runs, p1.tokens);
            default:
              ok = false;
              return null;
          }
        }

        final unifiedBody = au(d1.body, d2.body, 'text');
        if (!ok || unifiedBody == null) continue;

        String? initParamName;
        String? init1, init2;
        if (isDisc && d1.localDisclosures.single.initialExpr != d2.localDisclosures.single.initialExpr) {
          init1 = d1.localDisclosures.single.initialExpr;
          init2 = d2.localDisclosures.single.initialExpr;
          if ((init1 == 'true' || init1 == 'false') && (init2 == 'true' || init2 == 'false')) {
            initParamName = claimParam('initialOpen');
            if (initParamName == null) continue;
          } else {
            continue;
          }
        }

        // Commit unification of `d2` into `d1` (1-to-1 pair; clean & exact).
        for (final p in paramList) {
          tokens.reserve(p.name);
        }
        if (initParamName != null) tokens.reserve(initParamName);

        final nextParams = <(String, String)>[
          if (initParamName != null) (initParamName, 'bool'),
          for (final p in paramList) (p.name, p.type),
        ];
        final key1 = isDisc ? Call(_skClassName, pos: [Lit("'u_${d1.name}'")], ctorConst: true) : null;
        final key2 = isDisc ? Call(_skClassName, pos: [Lit("'u_${d2.name}'")], ctorConst: true) : null;
        if (isDisc) d1.acceptKey = true;
        final callArgs1 = <String, X>{
          if (key1 != null) 'key': key1,
          if (initParamName != null) initParamName: Lit(init1!),
          for (final p in paramList) p.name: p.v1,
        };
        final callArgs2 = <String, X>{
          if (key2 != null) 'key': key2,
          if (initParamName != null) initParamName: Lit(init2!),
          for (final p in paramList) p.name: p.v2,
        };

        d1.params
          ..clear()
          ..addAll(nextParams);
        d1.body = unifiedBody;
        if (initParamName != null) {
          final dis = d1.localDisclosures.single;
          d1.localDisclosures[0] = _LocalDisclosureSlot(dis.fieldName, 'widget.$initParamName', isLate: true);
        }
        removed.add(d2.name);

        X rewriteCalls(X x) => switch (x) {
          Ref r => () {
            if (r.call != null) {
              r.call = rewriteCalls(r.call!) as Call;
            } else {
              r.body = rewriteCalls(r.body);
            }
            return r;
          }(),
          Sel s => Sel(
            s.attr,
            rewriteCalls(s.flag),
            rewriteCalls(s.on),
            rewriteCalls(s.off),
            renames: s.renames,
            otherOn: s.otherOn,
          ),
          Call c when c.name == d1.name && c.pos.isEmpty && c.named.isEmpty => Call(
            d1.name,
            named: callArgs1,
            ctorConst: c.ctorConst,
          )..why = c.why,
          Call c when c.name == d2.name && c.pos.isEmpty && c.named.isEmpty => Call(
            d1.name,
            named: callArgs2,
            ctorConst: c.ctorConst,
          )..why = c.why,
          Call c => c.rebuild(
            pos: [for (final p in c.pos) rewriteCalls(p)],
            named: {for (final e in c.named.entries) e.key: rewriteCalls(e.value)},
          ),
          ListX l => l.rebuild([for (final it in l.items) rewriteCalls(it)]),
          Named nm => Named(nm.name, rewriteCalls(nm.inner)),
          Fn f => Fn(f.params, rewriteCalls(f.body)),
          Then t => Then(rewriteCalls(t.target), t.suffix),
          Pick p => Pick([for (final (w, v) in p.runs) (w, rewriteCalls(v))], p.tokens),
          Cond c => c.withItem(rewriteCalls(c.item)),
          ForX f => f.withParts(f.data == null ? null : rewriteCalls(f.data!), rewriteCalls(f.body)),
          RecordX r => RecordX([for (final (k, v) in r.fields) (k, rewriteCalls(v))]),
          _ => x,
        };

        _tree = rewriteCalls(_tree!);
        for (final other in _defs) {
          if (removed.contains(other.name)) continue;
          other.body = rewriteCalls(other.body);
        }
        break; // Re-run only pairwise cleanly per outer def.
      }
    }

    if (removed.isNotEmpty) {
      _defs.removeWhere((d) => removed.contains(d.name));
    }
  }
}
