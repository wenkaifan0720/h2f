/// Regression tests for wave 26C: the columns of a table under a cell of
/// several, whose widths here are those of Chrome.
library;

import 'package:h2f/h2f.dart';
import 'package:h2f/src/emitter.dart' show TableColumnAsk, TableSpanAsk, spannedColumns, tableBoxColumns;
import 'package:test/test.dart';

import 'wave26c_support.dart';

/// A header over two columns that is wider than both, where the second is a
/// word on its own or a phrase.
String _table({String cell = 'T + 2', String layout = ''}) =>
    '<table style="border-collapse:collapse;$layout"><thead><tr><th colspan="2" style="white-space:nowrap;padding:0">'
    'Pair and its reference rates</th><th style="padding:0">Bid</th></tr></thead><tbody><tr>'
    '<td style="background:#110000;padding:0">Counterparty</td><td style="background:#120000;padding:0">$cell</td>'
    '<td style="background:#130000;padding:0">1.0842</td></tr></tbody></table>';

void main() {
  /// Columns by the px of their longest word and of their text on one line.
  List<TableColumnAsk> asks(List<(double, double)> of, {Map<int, double> stated = const {}}) => [
    for (final (i, (min, max)) in of.indexed) (min: min, max: max, stated: stated[i]),
  ];
  TableSpanAsk span(int at, int columns, double min, [double? max]) =>
      (at: at, columns: columns, min: min, max: max ?? min);
  // Chrome keeps its widths in 64ths of a px.
  Matcher widths(List<double> of) => pairwiseCompare<double, double>(of, (a, b) => (a - b).abs() < 0.05, 'as wide as');

  group('a cell of several columns widens them', () {
    test('up to their text on one line first', () {
      final columns = asks([(120, 120), (20, 60)]), spans = [span(0, 2, 160)];
      expect(spannedColumns(columns, spans), widths([120, 40]));
      // `TableBox` widens them by their longest words: the phrase is broken.
      expect(tableBoxColumns(columns, spans), widths([137.14, 22.86]));
    });

    test('and by that text from there on', () {
      expect(spannedColumns(asks([(120, 120), (20, 60)]), [span(0, 2, 240)]), widths([160, 80]));
      expect(spannedColumns(asks([(0, 0), (0, 0)]), [span(0, 2, 100)]), widths([50, 50]));
    });

    test('a stated width comes before the others', () {
      final columns = asks([(50, 50), (20, 60)], stated: {0: 100});
      expect(spannedColumns(columns, [span(0, 2, 140)]), widths([100, 40]));
      expect(spannedColumns(columns, [span(0, 2, 300)]), widths([100, 200]));
    });

    test('those of fewer columns come first, in whatever order they are written', () {
      final columns = asks([(60, 90), (20, 40), (40, 80), (10, 30)]);
      final wide = span(0, 3, 200), narrow = span(2, 2, 90);
      const chrome = [85.25, 36.83, 77.92, 23.34];
      expect(spannedColumns(columns, [wide, narrow]), widths(chrome));
      expect(spannedColumns(columns, [narrow, wide]), widths(chrome));
    });

    test('by its longest word, which its own text may outgrow', () {
      expect(spannedColumns(asks([(60, 90), (20, 40)]), [span(0, 2, 100, 160)]), widths([72, 28]));
      expect(
        spannedColumns(asks([(60, 90), (20, 40), (30, 30)]), [span(0, 2, 70, 140), span(0, 3, 180)]),
        widths([102.61, 45.61, 31.78]),
      );
    });

    test('and not at all where they are as wide', () {
      final columns = asks([(60, 60), (40, 40)]), spans = [span(0, 2, 80)];
      expect(spannedColumns(columns, spans), widths([60, 40]));
      expect(tableBoxColumns(columns, spans), widths([60, 40]));
    });
  });

  test('only cells that would be broken are held to one line', () {
    // The cells of the second row, by their colours, that are.
    List<String> held(String table) => [
      for (final m in RegExp(
        r'IntrinsicWidth\( child: ColoredBox\( color: Color\(0xFF(\w+)\)',
      ).allMatches(withPages({'table': htmlPage(table)}, codeOf)))
        m.group(1)!,
    ];
    expect(held(_table()), ['120000']);
    expect(held(_table(cell: 'T')), isEmpty);
    // The widths of its columns are those of the first row.
    expect(held(_table(layout: 'table-layout:fixed;width:300px')), isEmpty);
    expect(held(_table().replaceFirst(RegExp('<thead>.*</thead>'), '')), isEmpty);
  });

  for (final policy in LayoutPolicy.values) {
    test('${policy.name}: a phrase under a cell of several stays on one line', () {
      final table = withPages({'table': htmlPage(_table())}, (pages) => drawPages(pages, policy: policy))['table 390']!;
      expect(table.errors, isEmpty);
      for (final color in ['110000', '120000', '130000']) {
        final [_, top, _, height] = table.box(color);
        expect((top, height), (24, 24), reason: color);
      }
    });
  }
}
