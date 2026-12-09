import 'package:h2f/h2f.dart';

void main(List<String> args) {
  final sw = Stopwatch()..start();
  final page = Page.read(args[0]);
  final t0 = sw.elapsedMilliseconds;
  final e = Emitter(page, Tokens());
  final t1 = sw.elapsedMilliseconds;
  e.lower();
  final t2 = sw.elapsedMilliseconds;
  e.render();
  final t3 = sw.elapsedMilliseconds;
  print('read $t0 ctor ${t1 - t0} lower ${t2 - t1} render ${t3 - t2} elements ${page.elements.length}');
}
