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
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/engine/progression.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/ui/addon_view.dart';
import 'package:hes/hes/ui/brain_view.dart';
import 'package:hes/hes/ui/core_view.dart';
import 'package:hes/hes/ui/guard_view.dart';
import 'package:hes/hes/ui/hes_shell.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/launcher_view.dart';
import 'package:hes/hes/ui/onboarding_view.dart';
import 'package:hes/hes/ui/plan_view.dart';
import 'package:hes/hes/ui/system_tab.dart';
import 'package:hes/hes/signals/phone_signals.dart';
import 'package:hes/hes/sync/hes_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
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
  for (final (i, name) in ['today', 'week', 'skills', 'gym', 'score'].indexed) {
    testWidgets('24 plan $name', (t) {
      final p = Plan(hes.e)..importMap(Plan.starter());
      Progression(hes.e).applyProfile({'aim': 'doctor'});
      p.setTheme(p.weekday, 'Anatomy');
      p.setSkillPlan(hes.state.skills.first.id, {'group': 'Languages', 'share': 20, 'steps': ['Sounds', 'First 500 words', 'Past tense'], 'done': 1, 'make': 'A 5 minute talk with a patient'});
      p.setGymDay(p.weekday, 'Upper body', p.gymDay(1)!.items);
      p.logLift('Row', 30, [12, 12, 11]);
      p.setScore(p.week, p.criteria.first.id, true);
      p.setScore(p.week, p.criteria[1].id, false);
      return shot(t, '24-plan-$name', PlanView(initialTab: i));
    });
  }
  testWidgets('10 alarm ringing', (t) {
    hes.alarmRinging.value = {'id': 'a', 'at': DateTime.now().millisecondsSinceEpoch, 'label': 'Wake up'};
    return shot(t, '10-alarm-ringing', const HesShell());
  });
  testWidgets('11 system notice', (t) {
    hes.notices.add(const SystemNotice('QUEST', 'Daily quest cleared', '50 push-ups. +30 XP, +10 coins. STR +0.2', NoticeLevel.gold));
    return shot(t, '11-notice', const HesShell());
  });
  Map<String, dynamic> sugar() {
    final x = Addons(hes.e);
    final a = x.forge({
      'name': 'Sugar Tracker',
      'domain': 'nutrition',
      'description': 'Free sugar per day, aiming under 25 g',
      'accent': 'red',
      'fields': [
        {'key': 'sugar', 'label': 'Sugar', 'kind': 'number', 'unit': 'g'},
        {'key': 'source', 'label': 'From', 'kind': 'text'},
      ],
      'goal': {'field': 'sugar', 'op': 'max', 'value': 25, 'per': 'day'},
      'views': [
        {'kind': 'today'},
        {'kind': 'bars', 'field': 'sugar', 'days': 7},
        {'kind': 'list'},
      ],
      'log_words': ['sugar', 'soda', 'coke', 'candy'],
    }).addon;
    final now = DateTime.now();
    a['createdAt'] = now.subtract(const Duration(days: 8)).millisecondsSinceEpoch;
    final day = HesClock.dayStart(hes.e.today);
    for (final (d, g, src) in [(6, 48.0, 'iced tea + donut'), (5, 31.0, 'juice'), (4, 22.0, 'cereal'), (3, 18.0, 'yogurt'), (2, 24.0, 'granola bar'), (1, 12.0, 'ketchup + bread')]) {
      x.log(a, {'sugar': g, 'source': src}, at: day.subtract(Duration(days: d)).add(const Duration(hours: 10)));
    }
    x.log(a, {'sugar': 35, 'source': 'can of coke'}, at: day.add(const Duration(hours: 8)));
    return a;
  }

  testWidgets('17 addon', (t) {
    final a = sugar();
    return shot(t, '17-addon', AddonView(id: '${a['id']}'));
  });
  testWidgets('18 addon forged in chat', (t) {
    final a = sugar();
    hes.chat.addAll([
      ChatLine(true, 'i need to watch how much sugar i eat. just had a coke'),
      ChatLine(false, 'Sugar Tracker online. That coke was about 35 g: already over today\'s 25 g ideal. Logged.', source: 'ChatGPT account', cards: [addonPanel(hes.e, a)]),
    ]);
    hes.notices.add(const SystemNotice('SYSTEM // EVOLUTION', 'NEW ADDON INSTALLED', 'Sugar Tracker', NoticeLevel.gold));
    return shot(t, '18-addon-forged', const HesShell(), then: () => tab(t, 'CORE'));
  });
  testWidgets('20 addon suggestions', (t) {
    sugar();
    final x = Addons(hes.e);
    final days = [
      for (var d = 1; d <= 5; d++)
        DaySignals(date: HesClock.dayKey(DateTime.now().subtract(Duration(days: d))), sleepMin: 300 + d * 7, sleepStart: DateTime.now().subtract(Duration(days: d, hours: 6)), screenMin: 330, pickups: 120, apps: const {'com.zhiliaoapp.musically': 104}),
    ];
    for (final i in x.fromData(days, labels: const {'com.zhiliaoapp.musically': 'TikTok'}).take(2)) {
      x.suggest(i.design, why: i.why, from: 'phone data');
    }
    x.suggest({
      'name': 'Study Planner', 'domain': 'study', 'description': 'Plan the day in 25-minute blocks',
      'fields': [{'key': 'blocks', 'label': 'Focus blocks', 'kind': 'count'}],
      'goal': {'field': 'blocks', 'op': 'min', 'value': 4, 'per': 'day'},
      'rules': [{'when': 'daily', 'at': '19:00', 'if': {'goal': 'missed'}, 'do': 'quest', 'title': 'One more focus block'}],
      'html': '<div id=app></div>',
    }, why: 'You said exams start in 3 weeks; your study logs stopped 4 days ago.', from: 'ai');
    return shot(t, '20-addon-suggestions', const AddonsView());
  });
  testWidgets('21 addon from phone data', (t) {
    final x = Addons(hes.e);
    final a = x.forge({
      'name': 'TikTok Minutes', 'domain': 'mind', 'accent': 'purple', 'description': 'Time in TikTok each day, from the phone',
      'fields': [{'key': 'minutes', 'label': 'TikTok', 'kind': 'count', 'unit': 'min', 'auto': 'app:TikTok'}],
      'goal': {'field': 'minutes', 'op': 'max', 'value': 45, 'per': 'day'},
      'views': [{'kind': 'today'}, {'kind': 'bars', 'field': 'minutes', 'days': 7}],
      'rules': [
        {'when': 'daily', 'at': '20:00', 'if': {'goal': 'missed'}, 'do': 'notice', 'level': 'urgent', 'title': 'TikTok limit passed', 'body': '{value} of {target} min'},
        {'when': 'weekly', 'weekday': 7, 'at': '18:00', 'do': 'quest', 'title': 'Plan a TikTok-free evening'},
      ],
    }).addon;
    final today = DateTime.now();
    x.autofill([
      for (final (d, m) in [(6, 104), (5, 88), (4, 61), (3, 52), (2, 40), (1, 33), (0, 21)])
        DaySignals(date: HesClock.dayKey(today.subtract(Duration(days: d))), apps: {'com.zhiliaoapp.musically': m}, complete: d > 0),
    ], labels: const {'com.zhiliaoapp.musically': 'TikTok'});
    return shot(t, '21-addon-phone-data', AddonView(id: '${a['id']}'));
  });
  testWidgets('22 updates', (t) {
    PackageInfo.setMockInitialValues(appName: 'HES', packageName: 'com.assimilis.hes', version: '3.0.18', buildNumber: '1018', buildSignature: '');
    hes.update.value = HesRelease(build: 21, tag: 'build-21', apkName: 'hes-mobile-21-arm64.apk', apkUrl: 'https://github.com/wearecyberrock/hes-mobile/releases/download/build-21/hes-mobile-21-arm64.apk', size: 170000000, at: DateTime.now().subtract(const Duration(hours: 2)));
    hes.updateStatus.value = 'HES build 21 is ready to install.';
    return shot(t, '22-updates', const UpdatesView());
  });
  testWidgets('16 game master', (t) {
    hes.notices.add(const SystemNotice('SYSTEM // GAME MASTER', 'SLEEP DEBT', 'Three short nights in a row: 5h20, 4h50, 5h10. Recovery tonight: phone down by 23:00.', NoticeLevel.urgent));
    return shot(t, '16-game-master', const HesShell());
  });
  Future<void> coreChat(WidgetTester t, String name, String ask, String reply, Map<String, dynamic> card, {String source = 'ChatGPT account', double scroll = 260}) {
    hes.chat.addAll([ChatLine(true, ask), ChatLine(false, reply, source: source, cards: [card])]);
    return shot(t, name, const HesShell(), then: () async {
      await tab(t, 'CORE');
      await t.drag(find.byType(ListView).last, Offset(0, -scroll));
      await t.pump(const Duration(milliseconds: 300));
    });
  }

  testWidgets('13 food scan', (t) => coreChat(t, '13-food-scan', 'Scan this: lunch', 'Chicken rice bowl, about 690 kcal and 48 g protein. Logged. Drop the soda and you are on target.', {
        'template': 'food',
        'title': 'Chicken rice bowl',
        'data': {
          'items': [
            {'name': 'White rice', 'portion': '1 cup cooked', 'grams': 180, 'kcal': 230, 'protein': 4, 'carbs': 50, 'fat': 0},
            {'name': 'Grilled chicken thigh', 'portion': 'palm and a half', 'grams': 150, 'kcal': 280, 'protein': 38, 'carbs': 0, 'fat': 13},
            {'name': 'Teriyaki sauce + oil', 'portion': '2 tbsp', 'grams': 35, 'kcal': 90, 'protein': 1, 'carbs': 14, 'fat': 3},
            {'name': 'Broccoli', 'portion': '1 cup', 'grams': 90, 'kcal': 30, 'protein': 3, 'carbs': 6, 'fat': 0},
            {'name': 'Cola', 'portion': '330 ml can', 'grams': 330, 'kcal': 140, 'protein': 0, 'carbs': 35, 'fat': 0},
          ],
          'total': {'kcal': 690, 'protein': 46, 'carbs': 105, 'fat': 16},
          'scale': 'plate ~26 cm, fork for size',
          'confidence': 'medium',
          'sharpen': 'Weigh the rice once to calibrate the next scans.',
          'fit': '1,710 kcal and 104 g protein left today',
          'coach': 'Swap the cola for water: -140 kcal, same meal.',
        },
      }, scroll: 150));

  testWidgets('14 workout log', (t) => coreChat(t, '14-workout', 'bench 60x8 62.5x8 65x6, incline db 24x10 x3, dips bw 12 10 9', 'Push day logged. Bench 65×6 is a new best. +60 XP, STR +0.4.', {
        'template': 'workout',
        'title': 'Push day',
        'data': {
          'exercises': [
            {
              'name': 'Bench press',
              'sets': [
                {'reps': 8, 'kg': 60},
                {'reps': 8, 'kg': 62.5},
                {'reps': 6, 'kg': 65},
              ],
              'best': '65×6 · e1RM 78',
            },
            {
              'name': 'Incline DB press',
              'sets': [
                {'reps': 10, 'kg': 24},
                {'reps': 10, 'kg': 24},
                {'reps': 10, 'kg': 24},
              ],
              'best': '24×10',
            },
            {
              'name': 'Dips',
              'sets': [
                {'reps': 12, 'kg': 0},
                {'reps': 10, 'kg': 0},
                {'reps': 9, 'kg': 0},
              ],
            },
          ],
          'total': {'volume': 2810, 'sets': 9, 'minutes': 55},
          'muscles': ['chest', 'triceps', 'front delts'],
          'prs': ['Bench 65 kg × 6'],
          'next': 'Bench 67.5 kg for 5–6 next push day.',
        },
      }));

  testWidgets('15 sleep review', (t) => coreChat(t, '15-sleep-review', 'why am I so tired', 'Three short nights in a row, sir. The common thread is TikTok after midnight.', {
        'template': 'panel',
        'title': 'Sleep review',
        'subtitle': 'Phone-down estimate, last 7 nights',
        'accent': 'purple',
        'sections': [
          {
            'kind': 'metrics',
            'items': [
              {'label': 'Avg sleep', 'value': '5h40', 'delta': '-1h20 vs goal', 'tone': 'bad'},
              {'label': 'Bedtime', 'value': '01:35', 'delta': '±1h50', 'tone': 'warn'},
              {'label': 'Night use', 'value': '62m', 'delta': 'TikTok 48m', 'tone': 'bad'},
            ],
          },
          {
            'kind': 'bars',
            'title': 'Sleep per night',
            'max': 540,
            'items': [
              {'label': 'Thu', 'value': 470, 'text': '7h50', 'tone': 'good'},
              {'label': 'Fri', 'value': 455, 'text': '7h35', 'tone': 'good'},
              {'label': 'Sat', 'value': 300, 'text': '5h00', 'tone': 'bad'},
              {'label': 'Sun', 'value': 320, 'text': '5h20', 'tone': 'bad'},
              {'label': 'Mon', 'value': 290, 'text': '4h50', 'tone': 'bad'},
            ],
          },
          {'kind': 'steps', 'title': 'One change this week', 'items': ['Bedtime shield on TikTok from 23:30', 'Phone charges outside the bedroom', 'Alarm 07:00 every day, weekends too']},
        ],
      }, source: 'My Assimilis'));

  testWidgets('12 onboarding', (t) {
    hes.state.profile.onboarded = false;
    return shot(t, '12-onboarding', const OnboardingView());
  });
}
