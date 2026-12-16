import 'dart:io';

import 'package:h2f/src/form_controls.dart';
import 'package:h2f/src/html_request.dart';
import 'package:test/test.dart';

void main() {
  test('generated form and request runtimes in a mixed widget tree', () async {
    final project = Directory.systemTemp.createTempSync('h2f_forms_');
    addTearDown(() => project.deleteSync(recursive: true));
    File('${project.path}/pubspec.yaml').writeAsStringSync('''
name: mixed_controls
environment:
  sdk: ^3.13.0
dependencies:
  flutter:
    sdk: flutter
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
    final dir = Directory('${project.path}/test')..createSync();
    File('${dir.path}/form_controls.dart').writeAsStringSync(formControlsSource);
    File('${dir.path}/html_request.dart').writeAsStringSync(htmlRequestSource);
    File('${dir.path}/mixed_test.dart').writeAsStringSync(_widgetTest);
    for (final args in [
      ['pub', 'get', '--offline'],
      ['test', '--no-pub', '--reporter', 'expanded'],
    ]) {
      final proc = await Process.run(
        Platform.environment['H2F_FLUTTER'] ?? 'flutter',
        args,
        workingDirectory: project.path,
      );
      expect(proc.exitCode, 0, reason: '${proc.stdout}\n${proc.stderr}');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

const _widgetTest = r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'form_controls.dart' as standalone;
import 'html_request.dart';

void main() {
  for(final request in [false,true]) {
    testWidgets('select in ${request ? "request scope" : "FormOverlay alone"}', (tester) async {
      String? changed;
      final select = HtmlSelect(
        options: const [
          HtmlSelectOption(label:"Choose"),
          HtmlSelectOption(label:"Locked", disabled:true),
          HtmlSelectOption(label:"Plan",value:"one"),
          HtmlSelectOption(label:"Plan",value:"two"),
        ],
        onChanged:(value)=>changed=value,
        child:const SizedBox(width:140,height:40,child:HtmlSelectValue(restChild:Text('Choose'))),
      );
      final page = Align(alignment:Alignment.topLeft,child:select);
      await tester.pumpWidget(request
          ? MaterialApp(theme:ThemeData.dark(),home:HtmlRequestScope(child:page))
          : Directionality(textDirection:TextDirection.ltr,child:MediaQuery(
              data:const MediaQueryData(size:Size(800,600)),
              child:Theme(data:ThemeData.dark(), child:standalone.FormOverlay(child:page)))));
      if (!request) expect(find.byType(Navigator), findsNothing);
      await tester.tap(find.byType(HtmlSelect));
      await tester.pumpAndSettle();
      expect(find.text('Locked'),findsOneWidget);
      await tester.tap(find.text('Locked'),warnIfMissed:false);
      await tester.pumpAndSettle();
      expect(changed,isNull);
      await tester.tap(find.text('Plan').last);
      await tester.pumpAndSettle();
      expect(find.text('Locked'),findsNothing);
      expect(find.text('Plan'),findsOneWidget);
      expect(changed,'two');
    });
  }
  testWidgets('legacy standalone options and dark default colors', (tester) async {
    await tester.pumpWidget(MaterialApp(theme:ThemeData.dark(),home:Column(children:[
      const SizedBox(width:140,height:40,child:standalone.HtmlSelect(options:['Old','New'],child:standalone.HtmlSelectValue(restChild:Text('Old')))),
      const SizedBox.square(dimension:20, child:HtmlCheckbox(checked:false)),
      const SizedBox.square(dimension:20, child:HtmlRadio(selected:false)),
      const SizedBox(width:180,height:20,child:HtmlRangeInput(initialValue:20,paintTrackAtRest:true)),
      const HtmlDateField(icon:HtmlDatePickerIcon(),child:Text('Today')),
    ])));
    for(final type in [HtmlCheckbox,HtmlRadio]) {
      final box = tester.widget<DecoratedBox>(find.descendant(of:find.byType(type),matching:find.byType(DecoratedBox)));
      expect((box.decoration as BoxDecoration).color!.computeLuminance(),lessThan(0.3));
    }
    dynamic painter(Type type) => tester.widget<CustomPaint>(find.descendant(of:find.byType(type),matching:find.byType(CustomPaint)).first).painter;
    expect(painter(HtmlDatePickerIcon).color.computeLuminance(),greaterThan(0.6));
    expect(painter(HtmlRangeInput).trackColor.computeLuminance(),lessThan(0.3));
    await tester.tap(find.byType(standalone.HtmlSelect));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    expect(find.text('New').hitTestable(),findsOneWidget);
  });
}
''';
