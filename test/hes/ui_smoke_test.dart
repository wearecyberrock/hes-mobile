import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/auto_mode.dart';
import 'package:hes/hes/ui/addon_view.dart';
import 'package:hes/hes/ui/auto_view.dart';
import 'package:hes/hes/ui/brain_view.dart';
import 'package:hes/hes/ui/connectors_view.dart';
import 'package:hes/hes/ui/guard_view.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/launcher_view.dart';
import 'package:hes/hes/ui/onboarding_view.dart';
import 'package:hes/hes/ui/plan_view.dart';
import 'package:hes/hes/ui/quests_tab.dart';
import 'package:hes/hes/ui/status_tab.dart';
import 'package:hes/hes/ui/system_tab.dart';

/// Renders every HES screen on a phone-sized surface: catches overflow and build errors without a device.
void main() {
  late HesController hes;

  setUp(() {
    Get.testMode = true;
    hes = HesController();
    final s = HesEngine.newPlayer(name: 'Player One', paths: [MaxPath.looksmax, MaxPath.moneymax, MaxPath.physiquemax]);
    s.profile.onboarded = true;
    s.profile.titles.add('Early Riser');
    s.profile.activeTitle = 'Early Riser';
    hes.state = s;
    final e = HesEngine(s);
    e.rollover();
    e.addQuest(title: 'Ship the landing page', kind: QuestKind.urgent, stat: StatId.INT, expiresIn: const Duration(hours: 5));
    e.addQuest(title: 'Boss: 5K under 25 min', kind: QuestKind.boss, stat: StatId.STR, target: 5, unit: 'km');
    e.logMeal('Chicken rice bowl', 650, protein: 45);
    e.addSkill('Spanish', StatId.INT);
    e.addAlarm(6, 30, weekdays: [1, 2, 3, 4, 5]);
    s.addons.add({'id': 'a1', 'name': 'Skincare', 'description': 'AM/PM routine', 'items': [{'label': 'Cleanser', 'done': true}, {'label': 'SPF', 'done': false}]});
    s.ap = 3;
    Get.put(hes);
  });

  tearDown(Get.reset);

  Future<void> show(WidgetTester t, Widget w, {bool scaffold = true}) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: scaffold ? Scaffold(body: w) : w));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.takeException(), isNull);
  }

  testWidgets('Status tab', (t) => show(t, const StatusTab()));
  testWidgets('Quests tab', (t) => show(t, const QuestsTab()));
  testWidgets('System tab', (t) => show(t, const SystemTab()));
  testWidgets('Focus Shield', (t) => show(t, const GuardView(), scaffold: false));
  testWidgets('Alarms', (t) => show(t, const AlarmsView(), scaffold: false));
  testWidgets('Plan, before there is one', (t) => show(t, const PlanView(), scaffold: false));
  for (final (i, name) in ['today', 'calendar', 'week', 'skills', 'gym', 'score', 'library'].indexed) {
    testWidgets('Plan: $name', (t) {
      final p = Plan(hes.e)..importMap(Plan.starter());
      p.setSkillPlan(hes.state.skills.first.id, {'group': 'Languages', 'share': 20, 'steps': ['Sounds', 'First 500 words'], 'make': 'A 5 minute talk'});
      p.setScore(p.week, p.criteria.first.id, false);
      return show(t, PlanView(initialTab: i), scaffold: false);
    });
  }
  testWidgets('Quests tab with a plan', (t) {
    Plan(hes.e).importMap(Plan.starter());
    return show(t, const QuestsTab());
  });
  testWidgets('A block opens, and saving it changes the plan', (t) async {
    final p = Plan(hes.e)..importMap(Plan.starter());
    await show(t, const PlanView(initialTab: PlanView.week), scaffold: false);
    await t.tap(find.textContaining('Wake up').first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Rise and pray');
    await t.tap(find.text('SAVE'));
    await t.pump(const Duration(seconds: 4));
    expect(t.takeException(), isNull);
    expect(p.blocks.any((b) => b.title == 'Rise and pray'), isTrue);
  });
  testWidgets('Shop', (t) => show(t, const ShopView(), scaffold: false));
  testWidgets('Skills', (t) => show(t, const SkillsView(), scaffold: false));
  testWidgets('Addons', (t) => show(t, const AddonsView(), scaffold: false));
  testWidgets('Connected apps with the post queue', (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    SharedPreferences.setMockInitialValues({});
    hes.postQueueAuto = true;
    await show(t, const ConnectorsView(), scaffold: false);
    await t.scrollUntilVisible(find.text('CHECK QUEUE'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('CHECK QUEUE'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });
  testWidgets('Brain: the order can be changed and a brain switched off', (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    SharedPreferences.setMockInitialValues({});
    await show(t, const BrainView(), scaffold: false);
    await t.scrollUntilVisible(find.byTooltip('Ask My Assimilis sooner'), 200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(t.element(find.byTooltip('Ask My Assimilis sooner')), alignment: 0.5);
    await t.pump();
    await t.tap(find.byTooltip('Ask My Assimilis sooner'));
    await t.pump(const Duration(milliseconds: 300));
    expect((await HesBrain.instance.autoOrder).take(3), [BrainSource.chatgpt, BrainSource.assimilis, BrainSource.cli]);
    final row = find.ancestor(of: find.byTooltip('Ask My Assimilis sooner'), matching: find.byType(ListTile));
    final flip = find.descendant(of: row, matching: find.byType(Switch));
    await t.tap(flip);
    await t.pump(const Duration(milliseconds: 300));
    expect(await HesBrain.instance.autoOrder, isNot(contains(BrainSource.assimilis)));
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });
  testWidgets('Settings', (t) => show(t, const SettingsView(), scaffold: false));
  testWidgets('Auto mode with a log', (t) {
    final am = AutoMode(hes.state.ext)..setOn('like', true);
    am.record('like', now: DateTime.now().millisecondsSinceEpoch, auto: true, app: 'instagram', target: 'like @agentsar', result: 'Liked.');
    am.record('send', now: DateTime.now().millisecondsSinceEpoch, auto: false, app: 'whatsapp', target: 'Mom', text: 'On my way', result: 'could not press Send', ok: false);
    return show(t, const AutoModeView(), scaffold: false);
  });
  testWidgets('Auto mode, kill switch on', (t) {
    AutoMode(hes.state.ext).killed = true;
    return show(t, const AutoModeView(), scaffold: false);
  });
  testWidgets('A chat object in a chat answer, and KEEP makes it an addon', (t) async {
    final card = {'template': 'object', 'title': 'Sleep this week', 'html': '<div id=c>7h</div>', 'data': {'mon': 7}};
    await show(t, ChatObjectView(card));
    final a = ChatObjectView.asAddon(card);
    expect(identical(a, ChatObjectView.asAddon(card)), isTrue);
    final kept = ChatObjectView.keep(hes, card, quiet: true)!;
    expect(kept['html'], '<div id=c>7h</div>');
    expect(hes.state.addons.where((x) => x['name'] == 'Sleep this week'), hasLength(1));
    expect(identical(ChatObjectView.keep(hes, card, quiet: true), kept), isTrue); // no duplicate
    await t.pump(const Duration(seconds: 1)); // let the save timer run
  });
  testWidgets('Achievements', (t) {
    HesEngine(hes.state).logActivity('did 40 push-ups', StatId.STR);
    return show(t, const AchievementsView(), scaffold: false);
  });
  testWidgets('Sync', (t) => show(t, const SyncView(), scaffold: false));
  testWidgets('Onboarding', (t) => show(t, const OnboardingView(), scaffold: false));
  testWidgets('Home screen (classic)', (t) async {
    hes.state.settings.launcherClassic = true;
    await show(t, const HomeScreen(preview: true), scaffold: false);
  });
}
