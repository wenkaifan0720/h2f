import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('generated form and request runtimes in a mixed widget tree', () async {
    final project = Directory.systemTemp.createTempSync('h2f_forms_');
    addTearDown(() => project.deleteSync(recursive: true));
    writeControlProject(project);
    for (final args in [
      // Fresh CI runners may not have Flutter's pinned test dependencies cached.
      ['pub', 'get', if (Platform.environment['GITHUB_ACTIONS'] != 'true') '--offline'],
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

void writeControlProject(Directory project) {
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
  // Use the actual runtime selected and configured by package emission.
  for (final dark in [false, true]) {
    for (final request in [false, true]) {
      final page = Page.fromJson({
        if (dark) 'darkTokens': {'--ink': 'white'},
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'flex', 'flex-direction': 'column', 'width': '320px'},
          'children': [
            {
              'id': 'mail',
              'tag': 'input',
              'style': {'display': 'block'},
              'attrs': {'type': 'email'},
              'control': {'kind': 'email'},
            },
            {
              'id': 'rng',
              'tag': 'input',
              'style': {'display': 'block'},
              'attrs': {'type': 'range', 'value': '20'},
              'control': {'kind': 'range', 'value': '20'},
            },
            {
              'id': 'chk',
              'tag': 'input',
              'style': {'display': 'block', 'width': '16px', 'height': '16px'},
              'attrs': {'type': 'checkbox'},
              'control': {'kind': 'checkbox', 'checked': false},
            },
            {
              'id': 'rad',
              'tag': 'input',
              'style': {'display': 'block', 'width': '16px', 'height': '16px'},
              'attrs': {'type': 'radio'},
              'control': {'kind': 'radio', 'checked': false},
            },
            {
              'id': 'dt',
              'tag': 'input',
              'style': {'display': 'block'},
              'attrs': {'type': 'date', 'value': '2026-12-21'},
              'control': {'kind': 'date', 'value': '2026-12-21'},
            },
            {
              'id': 'sel',
              'tag': 'select',
              'style': {'display': 'block'},
              'control': {
                'kind': 'select',
                'options': [
                  {'label': 'Choose', 'value': 'choose'},
                  {'label': 'Next', 'value': 'next'},
                ],
              },
              'children': [
                {'id': 'o1', 'tag': 'option', 'style': {}, 'children': [{'text': 'Choose'}]},
                {'id': 'o2', 'tag': 'option', 'style': {}, 'children': [{'text': 'Next'}]},
              ],
            },
          ],
        },
      }, id: 'sample');
      final out = '${project.path}/build/$dark-$request';
      final emitted = emitPagesDetailed([page], out, Options(webLinks: request, useCssBoxRuntime: false));
      final file = request ? 'html_request.dart' : 'form_controls.dart';
      File(emitted.files.singleWhere((path) => path.endsWith('/$file')))
          .copySync('${dir.path}/${dark ? '' : 'light_'}$file');
    }
  }
  File('${dir.path}/mixed_test.dart').writeAsStringSync(_widgetTest);
}

const _widgetTest = r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'form_controls.dart' as standalone;
import 'html_request.dart';
import 'light_form_controls.dart' as light;
import 'light_html_request.dart' as lightRequest;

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
    await tester.pumpWidget(MaterialApp(theme:ThemeData.dark(),home:DefaultTextStyle(style:const TextStyle(),child:Column(children:[
      const SizedBox(width:140,height:40,child:standalone.HtmlSelect(options:['Old','New'],child:standalone.HtmlSelectValue(restChild:Text('Old')))),
      const SizedBox.square(dimension:20, child:HtmlCheckbox(checked:false)),
      const SizedBox.square(dimension:20, child:HtmlRadio(selected:false)),
      const SizedBox(width:180,height:20,child:HtmlRangeInput(initialValue:20,paintTrackAtRest:true)),
      const HtmlDateField(icon:HtmlDatePickerIcon(),child:Text('Today')),
    ]))));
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
  for (final (themeDark, platformDark, inherited, override) in [
    (false, false, Colors.white, null),
    (false, false, Colors.white, Colors.green),
    (false, true, null, null),
    (true, false, null, null),
  ]) {
    testWidgets('date and select ink - theme $themeDark, platform $platformDark, inherited $inherited, override $override', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: themeDark ? ThemeData.dark() : ThemeData.light(),
        home: MediaQuery(
          data: MediaQueryData(size: const Size(800,600), platformBrightness: platformDark ? Brightness.dark : Brightness.light),
          child: DefaultTextStyle(
            style: TextStyle(color: inherited),
            child: Column(children: [
              HtmlDateField(color: override, icon: const HtmlDatePickerIcon(), child: const Text('Today')),
              SizedBox(width: 180, height: 40, child: HtmlSelect(
                options: const ['Choice','Another'],
                child: HtmlSelectValue(style: TextStyle(color: override), showChevron: true, restChild: const Text('Choice')),
              )),
              const SizedBox.square(dimension:20, child:HtmlCheckbox(checked:false)),
            ]),
          ),
        ),
      ));
      final expected = override ?? inherited ?? const Color(0xFFF3F6FA);
      for (final label in ['Today','Choice']) {
        expect(DefaultTextStyle.of(tester.element(find.text(label))).style.color, expected);
      }
      for (final type in [HtmlDatePickerIcon,HtmlSelectValue]) {
        final dynamic painter = tester.widget<CustomPaint>(
          find.descendant(of: find.byType(type), matching: find.byType(CustomPaint)).first,
        ).painter;
        expect(painter.color, expected);
      }
      if (themeDark || platformDark) {
        final box = tester.widget<DecoratedBox>(find.descendant(of:find.byType(HtmlCheckbox),matching:find.byType(DecoratedBox)));
        expect((box.decoration as BoxDecoration).color!.computeLuminance(), lessThan(.3));
        await tester.tap(find.byType(HtmlSelect));
        await tester.pumpAndSettle();
        expect(find.byWidgetPredicate((w) => w is DecoratedBox && w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == const Color(0xFF1F242D)), findsOneWidget);
      }
    });
  }
  for (final request in [false, true]) {
    testWidgets('implicit first enabled option and stable popup on rebuild (request $request)', (tester) async {
      String? changed;
      Widget build() {
        final select = SizedBox(width: 180, height: 40, child: HtmlSelect(
          options: [
            HtmlSelectOption(label: 'Locked', disabled: true),
            HtmlSelectOption(label: 'First'),
            HtmlSelectOption(label: 'Last', value: 'end'),
          ],
          onChanged: (v) => changed = v,
          child: const HtmlSelectValue(restChild: Text('Locked')),
        ));
        final page = Align(alignment: Alignment.topLeft, child: select);
        return MaterialApp(home: Scaffold(body: request
            ? HtmlRequestScope(child: page)
            : standalone.FormOverlay(child: page)));
      }
      await tester.pumpWidget(build());
      expect(find.text('First').hitTestable(), findsOneWidget);
      await tester.tap(find.byType(HtmlSelect));
      await tester.pumpAndSettle();
      expect(find.text('Last'), findsOneWidget);
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Last'));
      await tester.pumpAndSettle();
      expect(changed, 'end');
      expect(find.text('Last').hitTestable(), findsOneWidget);
    });
  }
  for (final darkTheme in [false, true]) {
    testWidgets('light-only bundle on a dark phone with dark app theme $darkTheme', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: darkTheme ? ThemeData.dark() : ThemeData.light(),
        home: const MediaQuery(
          data: MediaQueryData(size: Size(800, 600), platformBrightness: Brightness.dark),
          child: DefaultTextStyle(
            style: TextStyle(fontSize: 16),
            child: Column(children: [
              SizedBox.square(dimension: 20, child: light.HtmlCheckbox(checked: false)),
              SizedBox(width: 180, height: 20, child: lightRequest.HtmlRangeInput(initialValue: 20, paintTrackAtRest: true)),
              SizedBox(width: 180, height: 40, child: lightRequest.HtmlSelect(
                options: ['First', 'Next'], child: lightRequest.HtmlSelectValue(restChild: Text('First')),
              )),
              SizedBox(width: 180, height: 40, child: light.HtmlTextInput(restChild: Text('Edit'))),
            ]),
          ),
        ),
      ));
      final checkbox = tester.widget<DecoratedBox>(find.descendant(
        of: find.byType(light.HtmlCheckbox), matching: find.byType(DecoratedBox)));
      expect((checkbox.decoration as BoxDecoration).color, darkTheme ? const Color(0xFF242831) : Colors.white);
      final dynamic track = tester.widget<CustomPaint>(find.descendant(
        of: find.byType(lightRequest.HtmlRangeInput), matching: find.byType(CustomPaint)).first).painter;
      expect(track.trackColor, darkTheme ? const Color(0xFF4A5361) : const Color(0xFFEFEFEF));
      await tester.tap(find.byType(lightRequest.HtmlSelect));
      await tester.pumpAndSettle();
      final popup = tester.widget<DecoratedBox>(find.ancestor(
        of: find.text('Next'), matching: find.byType(DecoratedBox)).first);
      expect((popup.decoration as BoxDecoration).color, darkTheme ? const Color(0xFF1F242D) : Colors.white);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(light.HtmlTextInput));
      await tester.pump();
      expect(tester.widget<EditableText>(find.byType(EditableText)).cursorColor,
          darkTheme ? const Color(0xFFF3F6FA) : const Color(0xFF1F1F1F));
    });
  }
  for (final request in [false, true]) {
    testWidgets('editing inherits text and caret ink and preserves field overrides (request $request)', (tester) async {
      for (final override in [null, Colors.blue]) {
        final style = TextStyle(color: override, fontWeight: FontWeight.bold);
        final field = request
            ? lightRequest.HtmlTextInput(restChild: const Text('Edit'), style: style)
            : light.HtmlTextInput(restChild: const Text('Edit'), style: style);
        await tester.pumpWidget(MaterialApp(home: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600), platformBrightness: Brightness.dark),
          child: DefaultTextStyle(
            style: const TextStyle(color: Colors.black, fontSize: 17),
            child: Center(child: SizedBox(key: ValueKey(override), width: 180, height: 40, child: field)),
          ),
        )));
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(EditableText), 'Visible');
        await tester.pump();
        final edit = tester.widget<EditableText>(find.byType(EditableText));
        expect(edit.controller.text, 'Visible');
        expect(edit.style.color, override ?? Colors.black);
        expect(edit.cursorColor, edit.style.color);
        expect(edit.style.fontSize, 17);
        expect(edit.style.fontWeight, FontWeight.bold);
      }
    });
  }
}
''';
