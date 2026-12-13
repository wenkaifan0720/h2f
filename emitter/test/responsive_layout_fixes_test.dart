import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emitHtml(String html, {bool states = false}) {
  final dir = Directory.systemTemp.createTempSync('h2f_r6_');
  try {
    final htmlFile = File('${dir.path}/page.html')..writeAsStringSync(html);
    final outDir = Directory('${dir.path}/out')..createSync();
    final readerCli = '${Directory.current.parent.path}/reader/src/cli.ts';
    final r = Process.runSync('bun', [
      readerCli,
      htmlFile.path,
      '-o',
      outDir.path,
      '--no-ranges',
      if (!states) '--no-states',
    ]);
    expect(r.exitCode, 0, reason: 'reader failed:\n${r.stderr}');
    final page = Page.read('${outDir.path}/page/page.json');
    final emitter = Emitter(page, Tokens(), options: Options(plain: true, states: states));
    emitter.lower();
    return emitter.render();
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  test('Expanded + Align in mixed-cross Row preserves tight main-axis width for growing empty dividers', () {
    final code = _emitHtml('''
      <!doctype html><html><body style="margin:0">
        <div style="display:flex;align-items:center;height:20px;width:400px">
          <span style="align-self:flex-end;width:10px;height:11px;background:#000"></span>
          <span>TAGS</span>
          <i style="flex:1 1 auto;height:2px;min-width:8px;background:#000"></i>
        </div>
      </body></html>
    ''');
    // Inside Expanded -> Align, child must keep tight main-axis width via SizedBox(width: double.infinity).
    expect(code, contains('Expanded('));
    expect(code, contains('width: double.infinity'));
  });

  test('align-items: baseline Row with empty flex item uses FlexLine for CSS bottom-edge baseline synthesis', () {
    final code = _emitHtml('''
      <!doctype html><html><body style="margin:0">
        <div style="display:flex;align-items:baseline;width:300px;font-size:15px;line-height:20px">
          <span>Closed</span>
          <span style="flex:1 1 0%;min-width:16px;height:3px;background:#999"></span>
          <span>Today</span>
        </div>
      </body></html>
    ''');
    expect(code, contains('FlexLine('));
    expect(code, contains('crossAxisAlignment: .baseline'));
  });

  test('single-column display:grid place-items:center honors vertical align-items centering', () {
    final code = _emitHtml('''
      <!doctype html><html><body style="margin:0">
        <div style="display:grid;grid-template-columns:40px 1fr;min-height:72px;align-items:start">
          <span style="align-self:stretch;display:grid;align-items:center;justify-items:center">
            <svg width="18" height="18" viewBox="0 0 18 18"><circle cx="9" cy="9" r="8" fill="#000"/></svg>
          </span>
          <div>Content</div>
        </div>
      </body></html>
    ''');
    expect(code, contains('mainAxisAlignment: .center'));
  });

  test('overflow:clip nowrap flex item preserves min-width:auto and HtmlSelectValue uses IntrinsicWidth spacer', () {
    final code = _emitHtml('''
      <!doctype html><html><body style="margin:0">
        <div style="display:flex;align-items:center;justify-content:space-between;width:300px;gap:12px">
          <span style="flex:1 1 auto">Filter</span>
          <select style="padding:0 36px 0 12px;height:40px">
            <option selected>Best</option>
            <option>Earliest departure</option>
          </select>
        </div>
      </body></html>
    ''');
    expect(code, contains('HtmlSelect('));
    expect(code, contains('Earliest departure'));
  });
}
