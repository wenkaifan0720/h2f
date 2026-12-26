import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/page.dart';
import 'package:test/test.dart';

import 'wave26c_support.dart';

Page _page([Map<String, String> style = const {}]) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'div',
    'style': {'display': 'block', ...style},
  },
}, id: 'layout');

Call _stack(List<X> items) => Call('Stack', named: {'children': ListX(items)});
Call _box(String name, X child, [Map<String, X> args = const {}]) => Call(name, named: {...args, 'child': child});

// The synthetic flags and breakpoints have no enclosing Dart library.
List<String> _violations(X tree, [List<IrDef> defs = const []]) => [
  for (final v in verifyIrInvariants(tree: tree, defs: defs, sources: const {})) '${v.invariant} ${v.message}',
];

Matcher _i7(String description) => allOf(hasLength(1), everyElement(allOf(startsWith('I7 '), contains(description))));

const _zero = Lit('0'), _width = Lit('50'), _none = Lit('null'), _flag = Param('flag');
Sel _choose(X on, X off) => Sel('active', _flag, on, off);
Pick _responsive(X narrow, X wide) => Pick([(0, narrow), (640, wide)], Tokens());

void main() {
  group('content height', () {
    test('a rejected sibling rolls back the whole candidate, including element origins', () {
      final page = _page();
      final column = Call('Column');
      final first = Ref(_box('Align', column), hint: 'item', forced: false);
      final last = Call('LayoutBuilder', named: {'builder': Fn('context, limits', Call('SizedBox'))});
      for (final root in [
        _stack([first, last]),
        _choose(first, last),
        _responsive(first, last),
      ]) {
        final before = IrGraphFingerprint.capture([root]);
        final graph = PostStateGraphForTest(page, root, origins: {first: page.root});
        expect(graph.contentHighCandidate(), isNull);
        expect(graph.atContentHeight(), same(root));
        expect(graph.originCount, 1);
        before.verifyUnchanged();
      }
    });

    test('rebuilds only successful paths, sharing copies and preserving metadata and dormant bodies', () {
      final page = _page();
      final column = Call('Column')
        ..why = 'flow'
        ..sourceNode = page.root;
      final dormant = Call('Column');
      final shared = Ref(dormant, call: _box('Align', column), hint: 'item', forced: true);
      final unchanged = _box('Positioned.fill', column);
      final builder = Call('ListenableBuilder', named: {'builder': Fn('context, child', Named('item', shared))});
      final root = _stack([_choose(builder, _responsive(shared, shared)), shared, unchanged]);
      final before = IrGraphFingerprint.capture([root, dormant]);
      final graph = PostStateGraphForTest(page, root, origins: {shared: page.root});
      final result = graph.contentHighCandidate()! as Call;
      expect(result, isNot(same(root)));
      final children = (result.named['children']! as ListX).items;
      final choice = children.first as Sel;
      final copy = children[1] as Ref;
      expect(copy, isNot(same(shared)));
      expect(copy.body, same(dormant));
      expect(graph.originOf(copy), same(page.root));
      expect(copy.call!.named['heightFactor']!.render(), '1');
      final flow = copy.call!.named['child']! as Call;
      expect(flow.named['mainAxisSize']!.render(), 'MainAxisSize.min');
      expect(flow.why, 'flow');
      expect(flow.sourceNode, same(page.root));
      final rebuiltBuilder = (choice.on as Call).named['builder']! as Fn;
      expect((rebuiltBuilder.body as Named).inner, same(copy));
      expect((choice.off as Pick).runs.map((r) => r.$2), everyElement(same(copy)));
      expect(children.last, same(unchanged));
      expect(PostStateGraphForTest(page, result).contentHighCandidate(), same(result));
      before.verifyUnchanged();
    });

    test('the intrinsic fallback rebuilds the path inside the width and measures the original stack', () {
      final page = _page();
      final stack = _stack([Call('Column'), Call('Unknown')]);
      final box = _box('SizedBox', stack, const {'width': _width});
      final root = Ref(Named('fixed', _box('Padding', box)), hint: 'item', forced: false);
      final before = IrGraphFingerprint.capture([root]);
      final graph = PostStateGraphForTest(page, root, origins: {root: page.root});
      expect(graph.contentHighCandidate(), isNull);
      final result = graph.atContentHeight() as Ref;
      expect(graph.originOf(result), same(page.root));
      final padding = (result.body as Named).inner as Call;
      final rebuilt = padding.named['child']! as Call;
      expect(rebuilt.named['width'], same(_width));
      final measured = rebuilt.named['child']! as Call;
      expect(measured.name, 'IntrinsicHeight');
      expect(measured.named['child'], same(stack));
      before.verifyUnchanged();
    });

    test('a shared ratio needs a width on every path', () {
      final ratio = Call('AspectRatio', named: const {'aspectRatio': Lit('2')});
      final fixed = _box('SizedBox', ratio, const {'width': _width});
      expect(PostStateGraphForTest(_page(), fixed).contentHighCandidate(), same(fixed));
      expect(PostStateGraphForTest(_page(), _stack([fixed, ratio])).contentHighCandidate(), isNull);
      final spill = _box('Spill', ratio, const {'axis': Lit('Axis.horizontal')});
      final opened = _box('SizedBox', spill, const {'width': _width});
      expect(PostStateGraphForTest(_page(), opened).contentHighCandidate(), isNull);
    });
  });

  group('I7 positioned axes', () {
    Call placed(Map<String, X> args, [String name = 'Positioned']) => _box(name, Call('SizedBox'), args);
    for (final name in ['Positioned', 'Positioned.directional', 'PositionedDirectional', 'AnimatedPositioned']) {
      final directional = name == 'Positioned.directional' || name == 'PositionedDirectional';
      final start = directional ? 'start' : 'left', end = directional ? 'end' : 'right';
      test('$name permits two of the three lengths on each axis', () {
        List<String> check(Map<String, X> args) => _violations(_stack([placed(args, name)]));
        expect(check({start: _zero, end: _zero, 'width': _width}), _i7('$start, $end, width'));
        expect(check({'top': _zero, 'bottom': _zero, 'height': _width}), _i7('top, bottom, height'));
        expect(check({start: _zero, end: _zero}), isEmpty);
        expect(check({start: _zero, 'width': _width}), isEmpty);
        expect(check({'top': _zero, 'bottom': _none, 'height': _width}), isEmpty);
      });
    }

    test('only reachable simultaneous lengths count', () {
      Call item(X right, X width) => placed({'left': _choose(_zero, _none), 'right': right, 'width': width});
      final together = item(_choose(_zero, _none), _width);
      expect(_violations(_stack([together])), _i7('left, right, width'));
      expect(_violations(_stack([_choose(Call('SizedBox'), together)])), isEmpty);
      expect(_violations(_stack([item(_choose(_none, _zero), _width)])), isEmpty);
      expect(_violations(_stack([item(_zero, _choose(_none, _width))])), isEmpty);
      expect(_violations(_stack([item(_zero, const Param('unknown'))])), isEmpty);
    });

    test('a breakpoint selecting the flag also constrains the other lengths', () {
      final narrow = _responsive(const Lit('true'), const Lit('false'));
      final left = Sel('active', narrow, _zero, _none);
      List<String> check(X right) => _violations(
        _stack([
          placed({'left': left, 'right': right, 'width': _width}),
        ]),
      );
      expect(check(_responsive(_none, _zero)), isEmpty);
      expect(check(_responsive(_zero, _none)), _i7('left, right, width'));
    });

    test('arguments retain the caller’s width intervals and flags', () {
      final def = IrDef(
        '_Place',
        placed(const {'left': Param('a'), 'right': Param('b'), 'width': Param('size')}),
        params: const [('a', 'double?'), ('b', 'double?'), ('size', 'double?')],
      );
      Call use(X a, X b, [X size = _width]) => Call('_Place', named: {'a': a, 'b': b, 'size': size});
      final left = _responsive(_choose(_zero, _none), _none);
      expect(_violations(_stack([use(left, _choose(_none, _zero))]), [def]), isEmpty);
      expect(_violations(_stack([use(left, _responsive(_none, _zero))]), [def]), isEmpty);
      expect(_violations(_stack([use(left, _choose(_zero, _none))]), [def]), _i7('left, right, width'));
      expect(_violations(_stack([use(_zero, _zero, _none), use(_zero, _zero)]), [def]), _i7('left, right, width'));
    });

    test('a forwarded boolean and an offset supplied by the caller refer to the same flag', () {
      final def = IrDef(
        '_Place',
        placed({
          'left': Sel('active', const Param('enabled'), _zero, _none),
          'right': const Param('offset'),
          'width': _width,
        }),
        params: const [('enabled', 'bool'), ('offset', 'double?')],
      );
      final forwarded = IrDef(
        '_Forward',
        Call('_Place', named: const {'enabled': Param('active'), 'offset': Param('end')}),
        params: const [('active', 'bool'), ('end', 'double?')],
      );
      Call use(X end) => Call('_Forward', named: {'active': _flag, 'end': end});
      final valid = use(_choose(_none, _zero));
      final invalid = use(_choose(_zero, _none));
      expect(_violations(_stack([valid]), [def, forwarded]), isEmpty);
      expect(_violations(_stack([valid, invalid]), [def, forwarded]), _i7('left, right, width'));
    });
  });

  group('I7 constraint bounds', () {
    Call constrained(X min, X max, {String axis = 'Width'}) => _box('ConstrainedBox', Call('SizedBox'), {
      'constraints': Call('BoxConstraints', named: {'min$axis': min, 'max$axis': max}),
    });
    const a = Lit('100'), b = Lit('200');
    test('only concrete reversed bounds violate the invariant', () {
      for (final axis in ['Width', 'Height']) {
        List<String> check(X min, X max) => _violations(constrained(min, max, axis: axis));
        expect(check(b, a), _i7('min$axis'));
        expect(check(a, b), isEmpty);
        expect(check(a, a), isEmpty);
        expect(check(a, const Param('limit')), isEmpty);
        expect(check(a, const Lit('double.infinity')), isEmpty);
        expect(check(_choose(a, b), _choose(a, b)), isEmpty);
        expect(check(_choose(a, b), _choose(b, a)), _i7('max$axis'));
        expect(check(_responsive(a, b), _responsive(a, b)), isEmpty);
        expect(check(_responsive(a, b), _responsive(b, a)), _i7('max$axis'));
      }
    });
    test('bounds supplied as parameters stay correlated', () {
      final def = IrDef(
        '_Limits',
        constrained(const Param('lo'), const Param('hi')),
        params: const [('lo', 'double'), ('hi', 'double')],
      );
      List<String> check(X hi) => _violations(Call('_Limits', named: {'lo': _choose(a, b), 'hi': hi}), [def]);
      expect(check(_choose(a, b)), isEmpty);
      expect(check(_choose(b, a)), _i7('minWidth'));
    });

    test('a whole constraints value is checked only where it is used', () {
      final reversed = Call('BoxConstraints', named: const {'minWidth': b, 'maxWidth': a});
      final valid = Call('BoxConstraints', named: const {'minWidth': a, 'maxWidth': b});
      final box = _box('Container', Call('SizedBox'), {'constraints': _choose(reversed, valid)});
      expect(_violations(_choose(Call('SizedBox'), box)), isEmpty);
      expect(_violations(box), _i7('maxWidth'));
      final def = IrDef(
        '_Box',
        _box('ConstrainedBox', Call('SizedBox'), const {'constraints': Param('limits')}),
        params: const [('limits', 'BoxConstraints')],
      );
      expect(_violations(Call('_Box', named: {'limits': _responsive(valid, reversed)}), [def]), _i7('minWidth'));
    });
  });

  test('shape roles use background alpha independently of the last color channel', () {
    String role(String color) {
      final page = _page({'background-color': color});
      return PostStateGraphForTest(page, Call('SizedBox')).roleOf(page.root);
    }

    for (final color in ['rgb(255, 255, 0)', 'rgb(255, 0, 0)', 'hsl(0, 0%, 0%)', 'rgb(0 0 0 / 25%)']) {
      expect(role(color), 'block', reason: color);
    }
    for (final color in ['rgba(255, 255, 0, 0)', 'transparent', '#ffff0000', 'rgb(255 255 0 / 0%)']) {
      expect(role(color), 'spacer', reason: color);
    }
  });

  test('a ratio under unbounded width must retain a finite height on each path', () {
    final page = _page();
    bool hazard(X tree) => PostStateGraphForTest(page, tree).hasUnboundedHorizHazard;
    final ratio = Call('AspectRatio', named: const {'aspectRatio': Lit('2')});
    Call high(X child) => _box('SizedBox', child, const {'height': _width});
    expect(hazard(ratio), isTrue);
    expect(hazard(high(ratio)), isFalse);
    expect(hazard(_box('SizedBox', ratio, const {'width': _width})), isFalse);
    expect(hazard(_box('SizedBox', ratio, {'height': _choose(_width, _none)})), isTrue);
    final bounded = _box('ConstrainedBox', ratio, {
      'constraints': Call('BoxConstraints', named: const {'maxHeight': _width}),
    });
    expect(hazard(bounded), isFalse);
    expect(hazard(_stack([bounded, ratio])), isTrue);
    expect(hazard(high(_box('SingleChildScrollView', ratio))), isTrue);
    expect(
      hazard(
        high(
          Call(
            'Column',
            named: {
              'children': ListX([ratio]),
            },
          ),
        ),
      ),
      isTrue,
    );
  });

  test('a percentage-height inline image needs another axis for a native ratio', () {
    final src = Uri.dataFromString(
      '<svg viewBox="0 0 20 10"><rect width="20" height="10"/></svg>',
      mimeType: 'image/svg+xml',
    );
    String code(String width) => withPages({
      'inline_ratio': htmlPage('<p>A<img src="$src" style="width:$width;height:100%">B</p>'),
    }, (pages) => codeOf(pages));
    expect(code('auto'), contains('RatioBox('));
    expect(code('40px'), contains('AspectRatio('));
  });

  test('a ratio with min-width max-content lays out in a vertical scroller', () {
    final html = htmlPage('<div style="min-width:max-content;aspect-ratio:2;background:#234567"></div>');
    withPages({'scrolled_ratio': html}, (pages) {
      const widths = [320, 640];
      final drawn = drawPages(pages, widths: widths);
      for (final width in widths) {
        final page = drawn['scrolled_ratio $width']!;
        expect(page.errors, isEmpty, reason: 'width $width');
        expect(page.box('234567'), [0, 0, width, width ~/ 2]);
      }
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
