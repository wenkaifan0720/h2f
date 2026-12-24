import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Future<void> _analyze(String path) async {
  Future<ProcessResult> flutter(List<String> args) =>
      Process.run(Platform.environment['H2F_FLUTTER'] ?? 'flutter', args, workingDirectory: path);
  var get = await flutter(['pub', 'get', '--offline']);
  if (get.exitCode != 0) get = await flutter(['pub', 'get']);
  expect(get.exitCode, 0, reason: '${get.stdout}\n${get.stderr}');
  final check = await flutter(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings']);
  expect(check.exitCode, 0, reason: '${check.stdout}\n${check.stderr}');
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('h2f_pre_extract_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('share nested roots, independent object fields and authored conditions before local extraction', () async {
    final src = Directory('${tmp.path}/src')..createSync();
    File('${src.path}/Cards.tsx').writeAsStringSync('''
export function Surface({children, onPress}) {
  return <section style={{display:'flex', padding:12, backgroundColor:'#f1f1ff'}} onClick={onPress}>
    {children}
  </section>;
}
export function PlanCard({title, price, onChoose}) {
  return <Surface onPress={onChoose}>
    <div style={{display:'flex', gap:10}}><strong>{title}</strong><span>{price}</span></div>
  </Surface>;
}
export function UserCard({user}) {
  return <article style={{display:'flex', padding:8, gap:12}}>
    <strong>{user.name}</strong><span>{user.avatar}</span>
  </article>;
}
export function UserRow({name, role, color, admin, active}) {
  return <div style={{display:'flex', gap:12}}>
    <span style={{color}}>{name}</span><span>{role}</span>{admin && <span>Admin</span>}
  </div>;
}
''');
    final inputs = <String>[];
    for (final (id, font, size, who) in [('Team', 'serif', 21, 'Eve'), ('Billing', 'monospace', 12, 'Ava')]) {
      final f = File('${src.path}/$id.tsx');
      f.writeAsStringSync('''
import {Surface, PlanCard, UserRow, UserCard} from './Cards';
export default function $id() {
  const user = { name: "$who", avatar: "$who" };
  return <main style={{fontFamily:"$font", fontSize:$size}}>
    <div>$id</div><div>Dashboard</div><div>Account</div><div>Overview</div><div>Menu</div>
    <div style={{fontSize:15, fontFamily:'sans-serif', color:'#222'}}>
      <PlanCard title="$id" price="$size USD" />
      <UserCard user={user} />
      <UserRow name="$who" role="$id lead" color="#317347" active={true} admin={true} />
      <UserRow name="$who B" role="$id member" color="#CD5511" active={false} admin={false} />
    </div>
  </main>;
}
''');
      inputs.add(f.path);
    }
    final read = await Process.run('bun', [
      'src/cli.ts',
      ...inputs,
      '-o',
      '${tmp.path}/ir',
      '--site-root',
      src.path,
    ], workingDirectory: '${Directory.current.parent.path}/reader');
    expect(read.exitCode, 0, reason: '${read.stdout}\n${read.stderr}');
    final pages = [
      for (final id in ['Billing', 'Team']) Page.read('${tmp.path}/ir/$id/page.json'),
    ];
    for (final page in pages) {
      expect(page.atWidth(768).components['UserCard']!.props, ['user']);
      final plan = page.elements.singleWhere((n) => n.component?.name == 'PlanCard');
      expect(plan.component!.frames.map((f) => f.name), ['PlanCard', 'Surface']);
      expect(plan.component!.frames.last.callbacks, contains('onPress'));
      expect(ComponentMeta.fromJson(plan.component!.toJson()).frames.last.sourceModule, 'Cards.tsx');
    }

    final pkg = '${tmp.path}/app';
    final result = withStrictIrVerification(
      () => writePackage(
        pages,
        pkg,
        name: 'shared_cards',
        options: const Options(
          verifyIr: true,
          layout: PackageLayout.modular,
          splitComponents: true,
          splitStyles: true,
          foldRepeats: true,
        ),
      ),
    );
    for (final e in result.emitted.emitters) {
      expect(e.verifyIr(), isEmpty);
    }
    String component(String name) => File('$pkg/lib/src/components/$name.dart').readAsStringSync();
    final surface = component('surface');
    expect(surface, contains('final Widget child;'));
    expect(surface, contains('final VoidCallback? onPress;'));
    final plan = component('plan_card');
    expect(plan, contains('Surface('));
    expect(plan, contains('final VoidCallback? onChoose;'));
    expect(plan, contains('onPress: onChoose'));
    expect(plan, contains('final String title;'));
    expect(plan, contains('final String price;'));
    final user = component('user_card');
    // Both fields deliberately have identical value series across the screens.
    expect(user, contains('final String userName;'));
    expect(user, contains('final String userAvatar;'));
    final row = component('user_row');
    expect(row, contains('final bool admin;'));
    expect(row, contains('if (admin)'));
    expect(row, isNot(contains('final bool active;')));
    expect(row, contains('final String role;'));
    for (final code in [plan, user, row]) {
      expect(code, isNot(contains('final TextStyle ')));
    }
    for (final screen in ['billing', 'team']) {
      final code = File('$pkg/lib/src/screens/$screen.dart').readAsStringSync();
      expect(code, contains('admin: true'));
      expect(code, contains('admin: false'));
      expect(code, isNot(contains('class _PlanCard ')));
    }
    await _analyze(pkg);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('legacy component-only pages share without a component table or frames', () async {
    Page legacy(String title) => Page.fromJson(
      jsonDecode('''
      {"root":{"id":"root","tag":"div","style":{"display":"block"},"children":[
        {"id":"tile","tag":"div","style":{"display":"flex","padding-left":"8px"},
         "component":{"name":"LegacyTile","props":{"heading":"$title"}},
         "children":[{"id":"label","tag":"span","style":{"display":"block"},"children":[{"text":"$title"}]},
                     {"id":"other","tag":"span","style":{"display":"block"},"children":[{"text":"fixed"}]}]}
      ]}}
    ''') as Map<String, dynamic>,
      id: title,
    );
    final pages = [legacy('Home'), legacy('News')];
    expect(pages.first.components, isEmpty);
    expect(pages.first.elements.firstWhere((n) => n.id == 'tile').component!.frames, isEmpty);
    final pkg = '${tmp.path}/legacy';
    withStrictIrVerification(
      () => writePackage(pages, pkg, name: 'legacy_app', options: const Options(verifyIr: true)),
    );
    final code = File('$pkg/lib/src/components.dart').readAsStringSync();
    expect(code, contains('class LegacyTile '));
    expect(code, contains('final String heading;'));
    await _analyze(pkg);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
