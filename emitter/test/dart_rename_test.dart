import 'package:h2f/src/dart_rename.dart';
import 'package:test/test.dart';

void main() {
  group('renameDartExpression', () {
    test('spread operands (tight, spaced, null-aware)', () {
      expect(
        renameDartExpression("Text([...width.toString().split('')].join())", 'width', 'width2'),
        "Text([...width2.toString().split('')].join())",
      );
      expect(
        renameDartExpression("Text([... width.toString().split('')].join())", 'width', 'width2'),
        "Text([... width2.toString().split('')].join())",
      );
      expect(
        renameDartExpression('Text([...?width].join())', 'width', 'width2'),
        'Text([...?width2].join())',
      );
    });

    test('string interpolations (adjacent, nested quotes/braces, raw, escaped)', () {
      expect(
        renameDartExpression(r"Text('$width$width'.substring(1))", 'width', 'width2'),
        r"Text('$width2$width2'.substring(1))",
      );
      expect(
        renameDartExpression(r'''Text("${'}'.length - 1 + width}")''', 'width', 'width2'),
        r'''Text("${'}'.length - 1 + width2}")''',
      );
      expect(
        renameDartExpression(
          r'''Text('$i$i|${[...i.toString().split('')].join()}|${'}'.length - 1 + i}')''',
          'i',
          'i2',
        ),
        r'''Text('$i2$i2|${[...i2.toString().split('')].join()}|${'}'.length - 1 + i2}')''',
      );
      expect(
        renameDartExpression(r'''Text(r'$width' '\$width' '$width')''', 'width', 'width2'),
        r'''Text(r'$width' '\$width' '$width2')''',
      );
    });

    test('comment trivia around named arguments and record labels', () {
      expect(
        renameDartExpression('SizedBox(/* size */ width: 10, child: Text(width.toString()))', 'width', 'width2'),
        'SizedBox(/* size */ width: 10, child: Text(width2.toString()))',
      );
      expect(
        renameDartExpression('Text((/* axis */ width: width).width.toString())', 'width', 'width2'),
        'Text((/* axis */ width: width2).width.toString())',
      );
      expect(
        renameDartExpression('Text((/* a */ width, /* b */ width /* c */ : width).width.toString())', 'width', 'width2'),
        'Text((/* a */ width2, /* b */ width /* c */ : width2).width.toString())',
      );
    });

    test('closure parameters, type parameters, and function-typed parameter signatures', () {
      expect(
        renameDartExpression('(({required int width}) => Text(width.toString()))(width: width)', 'width', 'width2'),
        '(({required int width}) => Text(width.toString()))(width: width2)',
      );
      expect(
        renameDartExpression('((int width) => Text(width.toString()))(width)', 'width', 'width2'),
        '((int width) => Text(width.toString()))(width2)',
      );
      expect(
        renameDartExpression('(([int width = 0]) => Text(width.toString()))(width)', 'width', 'width2'),
        '(([int width = 0]) => Text(width.toString()))(width2)',
      );
      expect(
        renameDartExpression('(<width>(width x) => x)(width)', 'width', 'width2'),
        '(<width>(width x) => x)(width2)',
      );
      expect(
        renameDartExpression('((int f(int width)) => f(width))((x) => x)', 'width', 'width2'),
        '((int f(int width)) => f(width2))((x) => x)',
      );
    });

    test('block locals, local functions, and catch clauses', () {
      expect(
        renameDartExpression('(() { final a = width; { final width = 9; a + width; } return a + width; })()', 'width', 'width2'),
        '(() { final a = width2; { final width = 9; a + width; } return a + width2; })()',
      );
      expect(
        renameDartExpression('(() { int width(int x) => x; return width(1); })()', 'width', 'width2'),
        '(() { int width(int x) => x; return width(1); })()',
      );
      expect(
        renameDartExpression('(() { int f(int width) => width; return f(width); })()', 'width', 'width2'),
        '(() { int f(int width) => width; return f(width2); })()',
      );
      expect(
        renameDartExpression('(() { try { return width; } catch (width, st) { return width; } finally { print(width); } })()', 'width', 'width2'),
        '(() { try { return width2; } catch (width, st) { return width; } finally { print(width2); } })()',
      );
      expect(
        renameDartExpression('(() { try { return width; } catch (e, width) { return width; } })()', 'width', 'width2'),
        '(() { try { return width2; } catch (e, width) { return width; } })()',
      );
    });

    test('switch expressions, switch statements, if-case, and record/object patterns', () {
      expect(
        renameDartExpression(
          'Text(switch ((width: width)) { (:final width) when width >= 0 => width.toString(), _ => width.toString() })',
          'width',
          'width2',
        ),
        'Text(switch ((width: width2)) { (:final width) when width >= 0 => width.toString(), _ => width2.toString() })',
      );
      expect(
        renameDartExpression(
          'Text(switch ((width: width)) { (width: final v) => (v + width).toString() })',
          'width',
          'width2',
        ),
        'Text(switch ((width: width2)) { (width: final v) => (v + width2).toString() })',
      );
      expect(
        renameDartExpression(
          '[if (width case final width when width > 0) width else width]',
          'width',
          'width2',
        ),
        '[if (width2 case final width when width > 0) width else width2]',
      );
      expect(
        renameDartExpression(
          '[if (width case (width: final v) when v == width) v + width else width]',
          'width',
          'width2',
        ),
        '[if (width2 case (width: final v) when v == width2) v + width2 else width2]',
      );
      expect(
        renameDartExpression(
          '(() { switch (width) { case (1, final width): case (2, final width): return width; default: return width; } })()',
          'width',
          'width2',
        ),
        '(() { switch (width2) { case (1, final width): case (2, final width): return width; default: return width2; } })()',
      );
    });

    test('pattern assignments including shorthand (:width) and wrapped unary patterns', () {
      expect(
        renameDartExpression('(() { (:width) = (width: 1); return width; })()', 'width', 'width2'),
        '(() { (width: width2) = (width: 1); return width2; })()',
      );
      expect(
        renameDartExpression('(() { (: /* keep */ width) = (width: 1); return width; })()', 'width', 'width2'),
        '(() { (width: /* keep */ width2) = (width: 1); return width2; })()',
      );
      expect(
        renameDartExpression('(() { final Object v = width; (:width as int) = (width: v); return width; })()', 'width', 'width2'),
        '(() { final Object v = width2; (width: width2 as int) = (width: v); return width2; })()',
      );
      expect(
        renameDartExpression('(() { (:(width)) = (width: width); return width; })()', 'width', 'width2'),
        '(() { (width:(width2)) = (width: width2); return width2; })()',
      );
      expect(
        renameDartExpression('(() { final int? v = width; (:width!) = (width: v); return width; })()', 'width', 'width2'),
        '(() { final int? v = width2; (width: width2!) = (width: v); return width2; })()',
      );
      expect(
        renameDartExpression('(() { final Object? v = width; (:((width!) as int)) = (width: v); return width; })()', 'width', 'width2'),
        '(() { final Object? v = width2; (width:((width2!) as int)) = (width: v); return width2; })()',
      );
      expect(
        renameDartExpression('(() { (width: width as int) = (width: width); return width; })()', 'width', 'width2'),
        '(() { (width: width2 as int) = (width: width2); return width2; })()',
      );
      expect(
        renameDartExpression('(() { ((width as int),) = (width,); return width; })()', 'width', 'width2'),
        '(() { ((width2 as int),) = (width2,); return width2; })()',
      );
      expect(
        renameDartExpression('(() { var width = 0; (:width) = (width: 1); return width; })()', 'width', 'width2'),
        '(() { var width = 0; (:width) = (width: 1); return width; })()',
      );
    });

    test('for loops and collection for elements', () {
      expect(
        renameDartExpression('[for (final width in [width]) width]', 'width', 'width2'),
        '[for (final width in [width2]) width]',
      );
      expect(
        renameDartExpression('[for (final (:width) in [(width: width)]) width]', 'width', 'width2'),
        '[for (final (:width) in [(width: width2)]) width]',
      );
      expect(
        renameDartExpression('[for (var width = 0; width < 3; width++) width]', 'width', 'width2'),
        '[for (var width = 0; width < 3; width++) width]',
      );
      expect(
        renameDartExpression('[for (var j = 0; j < width; j++) j + width]', 'width', 'width2'),
        '[for (var j = 0; j < width2; j++) j + width2]',
      );
      expect(
        renameDartExpression('(() { for (width in [width]) { print(width); } return width; })()', 'width', 'width2'),
        '(() { for (width2 in [width2]) { print(width2); } return width2; })()',
      );
      expect(
        renameDartExpression('(() { for (width = 0; width < 3; width++) {} return width; })()', 'width', 'width2'),
        '(() { for (width2 = 0; width2 < 3; width2++) {} return width2; })()',
      );
    });

    test('map keys, callable indices, cascades, dot shorthands, labels, symbols, constructors, and types', () {
      expect(
        renameDartExpression('Text({width: width.toString()}[width]!)', 'width', 'width2'),
        'Text({width2: width2.toString()}[width2]!)',
      );
      expect(
        renameDartExpression('styles()', 'styles', 'styles2'),
        'styles2()',
      );
      expect(
        renameDartExpression('Text(context.indexValue.toString())', 'context', 'context2'),
        'Text(context2.indexValue.toString())',
      );
      expect(
        renameDartExpression('Foo()..width = width..width(width)', 'width', 'width2'),
        'Foo()..width = width2..width(width2)',
      );
      expect(
        renameDartExpression('Align(alignment: .width, child: Text(width.toString()))', 'width', 'width2'),
        'Align(alignment: .width, child: Text(width2.toString()))',
      );
      expect(
        renameDartExpression('(() { width: for (var j = 0; j < width; j++) { break width; } return #width; })()', 'width', 'width2'),
        '(() { width: for (var j = 0; j < width2; j++) { break width; } return #width; })()',
      );
      expect(
        renameDartExpression('const SizedBox(width: 10)', 'SizedBox', 'sizedBox2'),
        'const SizedBox(width: 10)',
      );
      expect(
        renameDartExpression('<width>[width]', 'width', 'width2'),
        '<width>[width2]',
      );
    });

    test('wrapper sentinel collision safety and suffixes', () {
      expect(
        renameDartExpression('Text(__h2f_expr__.toString())', '__h2f_expr__', 'expr2'),
        'Text(expr2.toString())',
      );
      expect(renameDartSuffix('.width', 'width', 'width2'), '.width');
      expect(renameDartSuffix('[width]', 'width', 'width2'), '[width2]');
      expect(renameDartSuffix('.foo(width)', 'width', 'width2'), '.foo(width2)');
      expect(renameDartSuffix('..width = width', 'width', 'width2'), '..width = width2');
      expect(renameDartSuffix('[__h2f_recv__]', '__h2f_recv__', 'r2'), '[r2]');
    });
  });
}
