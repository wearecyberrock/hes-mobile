// The Work page, projects, and HES remembering its own updates.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hes/hes/brain/hes_self.dart';
import 'package:hes/hes/chat/chat_sessions.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/engine/self_updates.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/ui/core_tab.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/plan_view.dart';
import 'package:hes/hes/ui/self_pages.dart';
import 'package:hes/hes/ui/work_view.dart';

const _one = '# x\n\n## Diagrams\n- I draw.\n';
const _two = '# x\n\n## Faster\n- Quick.\n\n## Work\n- A page.\n\n## Diagrams\n- I draw.\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HesController hes;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    hes = HesController()..state = HesEngine.newPlayer(name: 'Player One');
    hes.state.profile.onboarded = true;
    hes.state.settings.voiceOn = false;
    Get.put(hes);
  });
  tearDown(Get.reset);

  test('each build is remembered once, with only what is new since the last one', () {
    final ext = <String, dynamic>{}, u = SelfUpdates(ext), now = DateTime(2026, 12, 28);
    expect(u.saw(0, 'dev', _one, now), isNull);
    expect(u.saw(1103, '3.0.103', _one, now)!['notes'], ['I draw.']);
    expect(u.saw(1103, '3.0.103', _one, now), isNull);
    expect(u.saw(1104, '3.0.104', _one, now)!['notes'], isEmpty);
    expect(u.saw(1106, '3.0.106', _two, now)!['titles'], ['Faster', 'Work']);
    expect(u.all.length, 3);
    expect(u.brief(), allOf(contains('3.0.106'), contains('Quick. A page.'), isNot(contains('I draw'))));
  });

  test('the notes that ship are readable, and HES knows them when asked about itself', () async {
    final md = File('assets/whats_new.md').readAsStringSync();
    expect(SelfUpdates.parse(md).first.notes, isNotEmpty);
    expect(File('pubspec.yaml').readAsStringSync(), contains('assets/whats_new.md'));
    await hes.noteUpdate(code: 1103, version: '3.0.103', notes: md);
    for (final compact in [true, false]) {
      expect(HesSelf.manual(hes.e, compact: compact), allOf(contains('MY UPDATES'), contains('3.0.103')));
    }
    expect(hes.state.events.first.summary, contains('updated itself'));
  });

  test('projects group chats and survive a save', () {
    final c = ChatSessions([ChatSession(id: 'a', title: 'Logo', createdAt: 1, project: 'Murals'), ChatSession(id: 'b', title: 'Python', createdAt: 2)], 'a');
    final back = ChatSessions.fromJson(c.toJson());
    expect(back.projects.keys, ['Murals']);
    expect(back.search('mural').single.id, 'a');
  });

  Future<void> show(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: w));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.takeException(), isNull);
  }

  testWidgets('the Work page shows what runs, what is coming and what was made', (t) async {
    Plan(hes.e).importMap(Plan.starter());
    hes.e.addAlarm(6, 30, weekdays: [1, 2]);
    hes.building['Chess'] = 'writing the code…';
    hes.sessions = ChatSessions([
      ChatSession(id: 'old', title: 'Rain', createdAt: 1, project: 'School', lines: [
        {'me': false, 'text': 'Here', 'at': 5, 'cards': [{'template': 'diagram', 'title': 'How rain happens', 'boxes': ['Sun', 'Rain'], 'arrows': [['Sun', 'Rain']]}]},
      ]),
      ChatSession(id: 'now', createdAt: 2),
    ], 'now');
    await show(t, const PlanView(initialTab: PlanView.library));
    expect(SelfPages.keyFor('work'), 'library');
    expect(find.text('Chess'), findsOneWidget);
    expect(LibraryItem.all(hes).single.title, 'How rain happens');
    await t.enterText(find.byType(TextField), 'rain');
    await t.pump();
    expect(find.text('How rain happens'), findsOneWidget);
    expect(find.text('Rain'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the Core shows a waiting message with a way to take it back, and STOP', (t) async {
    final hold = ChatLine(true, 'and one more thing');
    hes.chat.addAll([ChatLine(true, 'hi'), hold]);
    hes.waiting.add(hold);
    hes.busy.value = true;
    await show(t, const Scaffold(body: CoreTab(active: false)));
    expect(find.text('TAKE BACK'), findsOneWidget);
    await t.tap(find.text('TAKE BACK'));
    await t.pump();
    expect(find.text('and one more thing'), findsNothing);
    hes.openCore(draft: '/diagram ');
    await t.pump();
    expect(find.text('/diagram '), findsOneWidget);
    hes.busy.value = false;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
