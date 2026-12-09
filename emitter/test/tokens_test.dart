/// A value is a constant by its kind (Tokens.nameOf), however many times it
/// is used: one first named while the declarations are written (a
/// responsive text style's picks) is declared too.
library;

import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

void main() {
  test('a text style first named as the declarations are written is declared', () {
    final tokens = Tokens()..frozen = true;
    final style = Tok(tokens, 't', Call('TextStyle', named: {'fontSize': const Lit('14')}));
    final name = tokens.nameOf(style);
    expect(name, isNotNull);
    expect(tokens.declarations(), contains('const $name = ${style.key};'));
  });

  test('breakpoint and responsive declarations share the color-token namespace', () {
    final tokens = Tokens()..frozen = true;
    final red = Tok(tokens, 'c', Call('Color', pos: [const Lit('0xFFFF0000')]));
    final blue = Tok(tokens, 'c', Call('Color', pos: [const Lit('0xFF0000FF')]));
    tokens.colorRoles.addAll({'ffff0000': 'md', 'ff0000ff': 'rt0'});
    expect(tokens.nameOf(red), 'md');
    expect(tokens.nameOf(blue), 'rt0');
    final small = Tok(tokens, 't', Call('TextStyle', named: {'fontSize': const Lit('14')}));
    final large = Tok(tokens, 't', Call('TextStyle', named: {'fontSize': const Lit('16')}));
    final pick = Pick([(0, small), (768, large)], tokens);
    final function = tokens.responsive(pick);
    expect(function, isNot('rt0'));
    final code = tokens.declarations().join('\n');
    expect(code, contains('const md2 = 768;'));
    expect(code, contains('context.w >= md2'));
    expect(code, contains('TextStyle $function(BuildContext context)'));
  });
}
