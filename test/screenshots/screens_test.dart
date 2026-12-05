// Renders HES screens to PNGs on a 1080×2340 phone surface with the real fonts.
// Not part of CI. Run, with SHOTS_ASSETS a scratch folder holding icons/<App>.png:
//   1. flutter test test/screenshots --update-goldens          (writes $SHOTS_ASSETS/hud.json)
//   2. render assets/core/core.html with that data to core-home.png (393×470) and core-tab.png (393×210)
//   3. flutter test test/screenshots --update-goldens          (images land in test/screenshots/out/)
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/ui/brain_view.dart';
import 'package:hes/hes/ui/core_view.dart';
import 'package:hes/hes/ui/guard_view.dart';
import 'package:hes/hes/ui/hes_shell.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/launcher_view.dart';
import 'package:hes/hes/ui/onboarding_view.dart';
import 'package:hes/hes/ui/system_tab.dart';
import 'package:hes/services/download_service.dart';
import 'package:installed_apps/app_info.dart';
import 'package:installed_apps/platform_type.dart';
import 'package:installed_apps/app_category.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _assets = Platform.environment['SHOTS_ASSETS'] ?? '';

Future<void> _fonts() async {
  Future<void> fam(String name, List<String> files) async {
    final l = FontLoader(name);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await l.load();
  }

  const a = 'assets/fonts';
  await fam('Orbitron', ['$a/Orbitron-500.ttf', '$a/Orbitron-700.ttf', '$a/Orbitron-800.ttf']);
  await fam('JetBrainsMono', ['$a/JetBrainsMono-400.ttf', '$a/JetBrainsMono-600.ttf', '$a/JetBrainsMono-700.ttf']);
  await fam('Inter', ['$a/Inter-400.ttf', '$a/Inter-600.ttf', '$a/Inter-700.ttf']);
  await fam('Roboto', ['$a/Inter-400.ttf', '$a/Inter-600.ttf', '$a/Inter-700.ttf']);
  final flutter = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  await fam('MaterialIcons', ['$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

const _apps = {
  'TikTok': 'com.zhiliaoapp.musically',
  'Instagram': 'com.instagram.android',
  'YouTube': 'com.google.android.youtube',
  'Spotify': 'com.spotify.music',
  'Chrome': 'com.android.chrome',
  'Gmail': 'com.google.android.gm',
  'Maps': 'com.google.android.apps.maps',
  'Phone': 'com.google.android.dialer',
  'Messages': 'com.google.android.apps.messaging',
  'Camera': 'com.android.camera',
  'Calendar': 'com.google.android.calendar',
  'Clock': 'com.google.android.deskclock',
  'Settings': 'com.android.settings',
  'Notion': 'notion.id',
  'Strava': 'com.strava',
  'Duolingo': 'com.duolingo',
  'Netflix': 'com.netflix.mediaclient',
  'WhatsApp': 'com.whatsapp',
  'Photos': 'com.google.android.apps.photos',
  'Bank': 'com.example.bank',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HesController hes;

  setUpAll(() async {
    await _fonts();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async => switch (c.method) {
          'usageToday' => {'com.zhiliaoapp.musically': 23, 'com.instagram.android': 12, 'com.google.android.youtube': 41, 'com.spotify.music': 30, 'notion.id': 55},
          'drainGuardReports' => '[]',
          'calendarEvents' => <Object>[],
          'launchedAsHome' => false,
          'addCalendarEvent' => null,
          _ => true,
        });
    final tmp = Directory.systemTemp.createTempSync('hes-shots').path;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp);
    m.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'readAll' ? <String, String>{} : null);
  });

  setUp(() {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({});
    hes = HesController();
    final s = HesEngine.newPlayer(name: 'Jin', paths: [MaxPath.looksmax, MaxPath.moneymax, MaxPath.personalitymax]);
    s.profile.onboarded = true;
    s.profile.titles.add('Early Riser');
    s.profile.activeTitle = 'Early Riser';
    s.profile.mainClass = 'Shadow Monarch';
    s.coins = 340;
    s.streak = 12;
    s.xpTotal = 4200;
    hes.state = s;
    final e = HesEngine(s);
    e.rollover();
    e.addQuest(title: 'Ship the landing page', kind: QuestKind.urgent, stat: StatId.INT, expiresIn: const Duration(hours: 5));
    e.addQuest(title: 'Boss: 5K under 25 min', kind: QuestKind.boss, stat: StatId.STR, target: 5, unit: 'km');
    e.logMeal('Chicken rice bowl', 650, protein: 45);
    e.addSkill('Spanish', StatId.INT);
    e.addAlarm(6, 30, weekdays: [1, 2, 3, 4, 5]);
    s.ap = 3;
    s.stats.addAll({StatId.VIT: 34, StatId.STR: 41, StatId.INT: 58, StatId.WIS: 27, StatId.CHA: 46, StatId.DSC: 63});
    for (final q in e.todaysDailies.take(2)) {
      q.completed = true;
    }
    hes.debugApps = [
      for (final a in _apps.entries)
        AppInfo(
          name: a.key,
          icon: File('$_assets/icons/${a.key}.png').existsSync() ? File('$_assets/icons/${a.key}.png').readAsBytesSync() : null,
          packageName: a.value,
          versionName: '1',
          versionCode: 1,
          platformType: PlatformType.nativeOrOthers,
          installedTimestamp: 0,
          isSystemApp: false,
          isLaunchableApp: true,
          category: AppCategory.undefined,
        ),
    ]..sort((a, b) => a.name.compareTo(b.name));
    Get.put(hes);
    Get.put(DownloadService());
    CoreView.debugStills = {
      for (final k in {'HES': 'core-home', 'HES CORE': 'core-tab'}.entries)
        if (File('$_assets/${k.value}.png').existsSync()) k.key: MemoryImage(File('$_assets/${k.value}.png').readAsBytesSync()),
    };
  });

  tearDown(Get.reset);

  Future<void> shot(WidgetTester t, String name, Widget w, {Future<void> Function()? then}) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(debugShowCheckedModeBanner: false, theme: Hes.theme(), home: w));
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump(const Duration(milliseconds: 300));
    if (then != null) await then();
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(GetMaterialApp), matchesGoldenFile('out/$name.png'));
  }

  Future<void> tab(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await t.pump(const Duration(milliseconds: 400));
  }

  // The HUD stills are rendered in a browser from this data (see the header).
  test('00 core data', () => File('$_assets/hud.json').writeAsStringSync(jsonEncode({'hud': coreGraph(hes.state)['hud']})));
  testWidgets('01 home screen', (t) => shot(t, '01-home', const HomeScreen(preview: true)));
  testWidgets('02 status', (t) => shot(t, '02-status', const HesShell()));
  testWidgets('03 quests', (t) => shot(t, '03-quests', const HesShell(), then: () => tab(t, 'QUESTS')));
  testWidgets('04 core', (t) {
    hes.chat.addAll([
      ChatLine(false, 'Good morning, Jin. 3 dailies open, Boss fight: 5K under 25 min. Wake quest cleared at 06:31 (+40 XP).', source: 'briefing'),
      ChatLine(true, 'set an alarm for 6:30 on weekdays and block tiktok after 20 minutes'),
      ChatLine(false, 'Done. Alarm set for 06:30, Mon–Fri. TikTok shield: 20 min a day, then warnings, then I close it.', source: 'System Core'),
    ]);
    return shot(t, '04-core', const HesShell(), then: () => tab(t, 'CORE'));
  });
  testWidgets('05 system', (t) => shot(t, '05-system', const HesShell(), then: () => tab(t, 'SYSTEM')));
  testWidgets('06 focus shield', (t) => shot(t, '06-focus-shield', const GuardView()));
  testWidgets('07 app drawer', (t) => shot(t, '07-app-drawer', const HesPage(title: 'Apps', body: AppGrid())));
  testWidgets('08 brain', (t) => shot(t, '08-brain', const BrainView()));
  testWidgets('09 alarms', (t) => shot(t, '09-alarms', const AlarmsView()));
  testWidgets('10 alarm ringing', (t) {
    hes.alarmRinging.value = {'id': 'a', 'at': DateTime.now().millisecondsSinceEpoch, 'label': 'Wake up'};
    return shot(t, '10-alarm-ringing', const HesShell());
  });
  testWidgets('11 system notice', (t) {
    hes.notices.add(const SystemNotice('QUEST', 'Daily quest cleared', '50 push-ups. +30 XP, +10 coins. STR +0.2', NoticeLevel.gold));
    return shot(t, '11-notice', const HesShell());
  });
  testWidgets('12 onboarding', (t) {
    hes.state.profile.onboarded = false;
    return shot(t, '12-onboarding', const OnboardingView());
  });
}
